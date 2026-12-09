# Paid circles

Matt, 2026-12-09: "This is a big feature but I want to start small, I want to be able to have paid circles where users
can deposit crypto into a contract (for now use stardust) in able to get access forever or for time gated (x tokens
per days) so that traders and such can share trades with users that pay to view the content."

His choices, the same day:

- **Pay with tokens, through a contract**: Stardust tokens from the member's Uplink wallet, on Monad's testnet, where
  Stardust is ([stardust_token.md](stardust_token.md)).
- **Three ways to charge**: once for life, a price per number of days, and by the post: "deposit a disposable balance
  and each post a member makes takes a fraction of stardust (for announcement based channels don't bill people for
  replies)".
- **To the owner, minus a fee**: 5% to Uplink, to a treasury wallet set when the contract is deployed.
- **Members already in a circle that turns paid must pay**; the owner can let named people in free.
- **Not on iOS for now** ("skip iOS features for now"): the App Store wants content bought in an app paid through
  Apple. A member who paid elsewhere still reads on an iPhone.

**Where it stands:** built on branch `paid-circles`, with tests. The contract is not deployed, so `OwnChain.circlePass`
is null and the screens say paid circles aren't open yet. Nothing is released.

## How it works

| Part | Where |
| --- | --- |
| The contract | `contracts/stardust/src/CirclePass.sol`, its tests `test/CirclePass.t.sol`, its deploy `script/DeployCirclePass.s.sol` |
| Terms, call data, receipts, who paid | `lib/circles/paid_circle.dart` (`CirclePay`, `PassCalls`, `SpendReceipt`, `PaidAccess`, `PaidPosts`) |
| Who is handed the circle's key | `Circles.paidMay`, called from `Circles.mayHaveKey` (`lib/circles/circles.dart`) |
| A new key when time runs out | `Circles.paidLapsed`, from `Circles.lookRenewKeys` |
| Posts that cost | `Circles.billsIn`, `Circles.wirePaidPosts`; `HangoutRoom.stamp`, `.mayPay`, `.pays`; `HangoutMessage.paid` (`pr`) |
| Screens | `lib/ui/circles/circle_paid.dart`: Circle settings › Paid, and the card over a paid space's chat |
| Tests | `test/paid_circle_test.dart`, `test/paid_circle_gate_test.dart` |

### The contract

`CirclePass` sits beside the token and the bridge, which are unchanged. It knows a circle only as an owner's wallet and
a tag (32 random bytes the app makes when the circle first goes paid), so the chain can't be read for which circle is
which, and nobody can set or change another owner's terms.

- `setTerms(tag, payee, price, periodDays, postPrice)`, from the owner's wallet. `periodDays` 0 sells access once, for
  life; `price` 0 sells no access (reading is free); `postPrice` 0 bills no posts. Payee 0 takes the terms away.
- `buy(owner, tag, member, periods, maxCost)`: the payer's Stardust goes **straight to the payee, less the fee to the
  treasury**, in the same transaction. Access runs on from when it would end (or from now, once lapsed). `maxCost`
  stops a price raised while the transaction waited. Anyone may pay for anyone. The contract holds none of it.
- `deposit(owner, tag, member, amount)`: a balance for posts, held by the contract. The first deposit names the wallet
  that signs the member's receipts and alone may add to it, leave and withdraw.
- `collect(owner, tag, member, total, signature)`: pays the payee (less the fee) what the member's newest receipt says
  they spent beyond what was collected before. Anyone may bring it.
- `leave`, then `withdraw` after `NOTICE` (7 days): the rest comes back to the member's wallet. The week lets the
  payee collect the receipts already given. A deposit calls a `leave` off.
- The fee: `feeBps`, 500 at deploy, never above 1000 (10%); the owner (a multisig, in two steps, never given up) sets
  it and the treasury.

`member` is `keccak256(tag ‖ Uplink id)`. The chain shows that a wallet paid for something, never who it is in Uplink,
though a wallet that pays is tied to that tag for anyone who reads the chain.

A receipt is EIP-712: `Spend(address circleOwner, bytes32 tag, bytes32 member, uint256 total)` under the domain
`("Uplink Circle Pass", "1", chain, contract)`. The app and the contract's tests share a vector: chain 10143, contract
`0x5FbDB2315678afecb367f032d93F642f64180aa3`, owner `0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf`, tag `0x0101…01`, member
`0x0202…02`, total 1.5 Stardust: digest `0x686e6333fa51860a803884fd5631c8a832d7a5d5ed505eaa46c6cd726128426c`.

### Who reads: the circle's key

A circle's words are sealed under its newest key ([FORWARD_SECRECY.md](FORWARD_SECRECY.md)), and one gate decides who
is handed it, both when the owner or an admin makes it and when a member's device asks for it: `mayHaveKey`. In a
circle that sells access it now also asks `paidMay`:

- the owner and admins, and those the owner lets in free (manifest `pc`), always;
- anyone else only while the chain says their time covers now (`PaidAccess`, which asks `accessUntil` through the
  relay's `/chain` and keeps the answer five minutes). Where nothing is held yet the answer is no, the chain is asked,
  and the asker asks again (every 30 seconds, or at once after paying).

So no relay and no new server decides anything: every member's device checks the chain before handing on the key.

- **Making a circle paid** (or no longer letting someone in free) makes a new key at once. Members who haven't paid
  keep what they read before and get nothing after.
- **Time running out**: the owner's or an admin's device looks every half hour (`lookRenewKeys`). Where someone whose
  devices are in the circle's room had time that ran out after the newest key was made, and that key is an hour old, it
  makes a new one they aren't given. So a lapsed member reads at most about an hour and a half past their time, and a
  circle gets at most one new key an hour however many lapse.
- The manifest is sealed under the seed's key, so someone who joins by the link and hasn't paid reads the circle's
  name and its terms (`pay`, signed with the rest of the manifest by the owner or an admin, so nobody else can name
  where payments go), sees the price, and pays.

### Posts that cost

Where a circle bills posts, each post a member makes in one of its chat spaces carries a receipt (`pr`: `n` the total,
`s` the signature) that the built-in wallet signs as it goes; the total goes up by the post's price each time and is
kept across restarts (`circles_paid_spent`). Every reader checks it before showing the post: a whole number of posts,
signed by the wallet that holds the poster's balance, within what is deposited, while they aren't leaving, and not a
total already paying for another post. A post without a good receipt isn't shown.

Never billed: the owner, admins, those let in free, and anything in a read-only space (announcements), replies there
included. Where the balance doesn't hold one more post, the composer is shut and the card offers to put aside 10, 50
or 200 posts' worth.

The payee collects with the newest receipt they hold (`PassCalls.collectCall`). There is no button for that yet.

## Not yet, and what to know

- **Deploying the contract**: `script/DeployCirclePass.s.sol`, then `OwnChain.circlePass` set to its address. It holds
  members' post balances, so it should be reviewed by someone else first, as the token and bridge were.
- **Builds from before this** hand a paid circle's key to anyone who asks, as for any circle. A circle should be made
  paid once most members have a build with this.
- **Collecting** post receipts has no screen: the owner's device would keep the newest receipt per poster and offer
  Collect.
- **Leaving and withdrawing** a post balance has no screen either (the contract has both).
- **Two devices of one person posting at once** can sign the same total; readers take the first and drop the second.
- **Someone who starts over with new keys** (COMPROMISE_RECOVERY.md) has a new id, so a new member hash: what they
  paid under the old one doesn't carry over.
- **The fee** in the screens' words is 5%; were it changed on the chain, the words would need changing too.
- A member's payment needs a little MON for gas, twice (allowing, then paying).
