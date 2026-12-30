# Paid circles

Matt, 2026-12-09: "This is a big feature but I want to start small, I want to be able to have paid circles where users
can deposit crypto into a contract (for now use stardust) in able to get access forever or for time gated (x tokens
per days) so that traders and such can share trades with users that pay to view the content."

His choices, the same day:

- **Pay with tokens, through a contract**: Stardust tokens from the member's Uplink wallet, on Monad mainnet ([stardust_token.md](stardust-token.md)).
- **Three ways to charge**: once for life, a price per number of days, and by the post: "deposit a disposable balance
  and each post a member makes takes a fraction of stardust (for announcement based channels don't bill people for
  replies)".
- **To the owner, minus a fee**: 5% to Uplink, to a treasury wallet set when the contract is deployed.
- **Members already in a circle that turns paid must pay**; the owner can let named people in free.
- **Not on iOS for now** ("skip iOS features for now"): the App Store wants content bought in an app paid through
  Apple. A member who paid elsewhere still reads on an iPhone.

## Mainnet handover

The app accepts new CirclePass payments only on chain 143, using
`0x3E0F20D250c43A0A513795D0E64e6d2a53060fBA` and the Stardust token
`0x6Dea2DbD05C2d5d535C861dEcc7d3C13263f93FD`. The owner is the Uplink Safe.
The Uplink treasury (`0xBEb2836305Ef8a5D8968200e344C8CC709252A45`) receives 5% of payments from the proceeds. A member pays the price shown in Stardust
and network gas in MON for the approval and purchase. Reading a circle or joining it does not charge the wallet.

The frozen Stardust block is 92,496,743. Both prior CirclePass contracts were checked from first deployment
through that block. Only the four initial ownership and fee events were present. Neither had a token balance.
There were no on-chain prices, lifetime or timed passes, posting credits, withdrawals or unpaid receipts to import.
The contracts repository's `tool/pass_history.py` verifies this history and checks for later activity.
Run it with `--since-cutoff` again before enabling payments. Any later activity requires reconciliation.

Signed circle records, free access, roles and chat history stay in place. An owner with archived terms
can sign new prices for the same tag and wallet in **Circle settings › Pricing** or clear archived terms
without a transaction. Old prices never trigger a mainnet payment. The app leaves historical receipt ledgers
untouched and starts separate counters for the new contract.

## Managing access

* An invite shows the owner's signed prices. A link containing only a name and seed shows that terms are pending. Joining never initiates a payment.
* In chat, the line beside the message box shows pass time, post price and posts remaining. Tap it to view the pass. An expired pass leaves previous messages in place. A depleted post balance still allows replies in announcement spaces.
* **My access** in Circles and Wallet groups passes and invites. **Needs attention** includes passes with a week or less remaining, fewer than three paid posts left and balances ready to reclaim. Open a Circle to extend a timed pass, put more Stardust aside or request a return. The wallet shows each approval separately.
* Owners can open **Circle settings › Pricing** to preview terms, review the proposed change, discard a draft or manage free access. Prices apply across the Circle. Individual spaces show the existing announcement and blend exceptions.

## How it works

| Part | Where |
| --- | --- |
| The contract | [UplinkMessenger/contracts](https://github.com/UplinkMessenger/contracts): `src/CirclePass.sol`, its tests `test/CirclePass.t.sol`, its deploy `script/DeployCirclePass.s.sol` |
| Terms, call data, receipts, who paid | `native/core/src/money/passes.rs`, shown by `lib/circles/paid_circle.dart` (`CirclePay`, `PaidAccess`) |
| Who is handed the circle's key | `may_have_key` (`native/core/src/circles/people.rs`), told by `Circles` until when each has paid |
| A new key when time runs out | `has_lapsed` there, from `renew_keys` (`native/core/src/circles/doing.rs`) |
| Posts that cost | `Circles.billsIn`, `Circles.wirePaidPosts`; `HangoutRoom.stamp`, `.mayPay`, `.pays`; `HangoutMessage.paid` (`pr`) |
| Screens | `lib/ui/circles/circle_paid.dart` and `circle_pass_ui.dart` implement Pricing, invite terms, the chat indicator and My access |
| Tests | `test/circles/paid_circle_test.dart`, `test/circles/paid_circle_gate_test.dart`, `test/circles/paid_circle_ui_test.dart` |

### The contract

`CirclePass` sits beside the token and the bridge, which are unchanged. It knows a circle only as an owner's wallet and
a tag (32 random bytes the app makes when the circle first goes paid), so the chain can't be read for which circle is
which, and nobody can set or change another owner's terms.

- `setTerms(tag, payee, price, periodDays, postPrice)`, from the owner's wallet. `periodDays` 0 sells access once, for
  life; `price` 0 sells no access (reading is free); `postPrice` 0 bills no posts. Payee 0 takes the terms away; the
  contract itself or the token is refused as a payee (what it was paid would be stuck).
- `buy(owner, tag, member, periods, periodDays, maxCost)`: the payer's Stardust goes **straight to the payee, less the
  fee to the treasury**, in the same transaction. Access runs on from when it would end (or from now, once lapsed).
  `maxCost` stops a price raised while the transaction waited, and `periodDays` (the period the payer was shown) a
  period shortened at the same price. Anyone may pay for anyone. The contract holds none of it.
- `deposit(owner, tag, member, amount)`: a balance for posts, held by the contract in an account of **that member and
  the depositing wallet**. Only that wallet signs its receipts, adds to it, leaves and withdraws; someone else
  depositing for the member makes an account of their own wallet's, so nobody can take a member's place.
- `collect(owner, tag, member, wallet, total, post, signature)`: pays the payee (less the fee) what the newest receipt
  of that account says was spent beyond what was collected before. `post` is the post it was signed for; the contract
  only checks it was signed. Anyone may bring it.
- `leave`, then `withdraw` after `NOTICE` (7 days): the rest comes back to the wallet. The week lets the payee collect
  the receipts already given. A deposit calls a `leave` off. A withdraw ends the account's **epoch**: receipts name
  the epoch they were signed in, so none given before pays after, whatever is deposited later.
- The fee: `feeBps`, 500 at deploy, never above 1000 (10%); the owner (a multisig, in two steps, never given up) sets
  it and the treasury. A fee lowered, and a new treasury, stand at once; a fee raised waits 7 days (`setFee` proposes it,
  `acceptFee`, which anyone may send, sets it), as long as a member's leave. On mainnet the treasury is an address of
  its own, apart from the owner's Safe (Matt, 2026-12-11; `script/DeployCirclePass.s.sol` refuses otherwise).

`member` is `keccak256(tag ‖ Uplink id)`. The chain shows that a wallet paid for something, never who it is in Uplink,
though a wallet that pays is tied to that tag for anyone who reads the chain.

A receipt is EIP-712: `Spend(address circleOwner, bytes32 tag, bytes32 member, uint32 epoch, uint256 total, bytes32
post)` under the domain `("Uplink Circle Pass", "2", chain, contract)`, where `post` is `keccak256("uplink-post v1\n" ‖
the room's name ‖ "/" ‖ the post's id)`, so a receipt copied from one post is none for another (the contracts' audit of
2026-12-11, L8). The archived contracts used version `"1"` without a post. Their historical digest was
`0x5f090263a54e351a76cb6fa771174c3d93c124c9bd1dfee8d2c9959022204037`. The app and the contract's tests share a vector: chain 10143,
contract `0x5FbDB2315678afecb367f032d93F642f64180aa3`, owner `0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf`, tag
`0x0101…01`, member `0x0202…02`, epoch 2, total 1.5 Stardust, post `0x0303…03`:
digest `0xdf9c887865261c1316578b48e334ec255f721ae211ae050fa6c3e91c069935b3`.

### Who reads: the circle's key

A circle's words are sealed under its newest key ([FORWARD_SECRECY.md](../security/forward-secrecy.md)), and one gate decides who
is handed it, both when the owner or an admin makes it and when a member's device asks for it: `mayHaveKey`. In a
circle that sells access it now also asks `paidMay`:

- the owner and admins, and those the owner lets in free (manifest `pc`), always;
- anyone else only while the chain says their time covers now (`PaidAccess`, which asks `accessUntil` through the
  relay's `/chain` and keeps the answer five minutes). Where nothing is held yet the answer is no, the chain is asked,
  and the asker asks again (every 30 seconds, or at once after paying).

So no new server decides anything: every member's device checks the chain before handing on the key. The chain is
read through a relay, though, as the app reads every chain, and a relay that lies could say someone paid who didn't
(see below).

- **Making a circle paid** (or no longer letting someone in free) makes a new key at once. Members who haven't paid
  keep what they read before and get nothing after.
- **Time running out**: the owner's or an admin's device looks every half hour (`lookRenewKeys`). Where someone whose
  devices are in the circle's room had time that ran out after the newest key was made, and that key is an hour old, it
  makes a new one they aren't given. So a lapsed member reads at most about an hour and a half past their time, and a
  circle gets at most one new key an hour however many lapse.
- The manifest is sealed under the seed's key, so someone who joins by the link and hasn't paid reads the circle's
  name and its terms (`pay`), sees the price, and pays. The terms are acted on only where the **owner's own identity
  signed them** (`g`, over the terms; an admin can sign the manifest but not name where payments go) and they name the
  CirclePass this build knows (`native/core/src/circles/pay.rs`) on its chain. Terms that are neither leave the circle paid with
  no way to pay: only those who read it free do, until the owner sets them again. Only the owner's device offers
  Circle settings › Pricing.

### Posts that cost

Where a circle bills posts, each post a member makes in one of its chat spaces carries a receipt (`pr`: `n` the total,
`e` the epoch, `w` the wallet, `s` the signature, `p` the post hash) that the built-in wallet signs as it goes; the total goes up by the
post's price each time and is kept across restarts (`circles_paid_spent_143`). The wallet signs only while the post price
in the manifest is the one on the chain (`termsOf`), so a price raised in the manifest alone is never signed for.
Every reader checks a receipt before showing the post: signed by the wallet it names, for this very post, in that account's current epoch, within what is deposited, while it isn't
leaving, with `v` 27 or 28 as the contract takes it, and for a post's price nobody has spent yet: the stretch from the
total less the price up to the total may not overlap another post's. Which totals paid for which posts is kept across
restarts (`circles_paid_seen_143`, the newest 300 an account). A post without a good receipt isn't shown.

Never billed: the owner, admins, those let in free, and anything in a read-only space (announcements), replies there
included. Where the balance doesn't hold one more post, the chat indicator opens **My access** to put aside 10, 50
or 200 posts' worth.

Every device keeps the newest good receipt of each poster's account (`circles_paid_receipts_143`). On the owner's device
Circle settings › Pricing lists them under **Collect for posts**. The owner's wallet submits each receipt to `collect`.

A member takes back what is left on Settings › Wallet, under **Put aside for posts** (`PostBalancesSection`): Take back
asks (`leave`, and their posting there stops at once), the row then says how many days are left, and after the week Take
it withdraws. Putting more aside in the meantime calls it off, as the contract does.

## Operational limits

- The prior review below does not establish an independent audit of the mainnet deployment. Verify the
  deployment and obtain human review before relying on it for funds.
- **Builds from before this** hand a paid circle's key to anyone who asks, as for any circle. A circle should be made
  paid once most members have a build with this.
- **Collecting** happens only from the owner's device, and only for receipts it saw: posts made while it was away and
  never synced to it aren't listed. An owner who doesn't collect within a week of a member's `leave` loses those posts'
  pay.
- **What a reader can't know**: a total collected long ago, signed again for a new post by a member's changed app, is
  caught only by readers who still remember the post it paid for; and after the price goes up, someone new to the circle
  may not be shown a few older posts not collected yet.
- **Two devices of one person posting at once** can sign the same total; readers take the first and drop the second.
- **Someone who starts over with new keys** (COMPROMISE_RECOVERY.md) has a new id, so a new member hash: what they
  paid under the old one doesn't carry over.
- **The fee** in the screens' words is 5%; were it changed on the chain, the words would need changing too.
- A member's payment needs a little MON for gas, twice (allowing, then paying).

## Review (2026-12-09)

An adversarial review of `CirclePass` and the app's encoding before any deploy. Nothing could take tokens held by the
contract. Fixed, each with a test (`CirclePass.t.sol`, `paid_circle_test.dart`, `paid_circle_gate_test.dart`):

- **Anyone could lock a member out of paying by the post for 1 wei**, by depositing first and so binding the member to
  their own wallet for good. Accounts are now per member and wallet.
- **Old receipts came back** after a member withdrew and deposited again. Receipts now carry the account's epoch,
  which every withdraw moves on.
- **A period shortened at the same price** passed `maxCost` (a month's price for a day, or a lifetime's). `buy` now
  takes the period the payer was shown.
- **An admin could name where payments go**, saving the settings with their own wallet, or pointing the terms at a
  contract of their own. Terms now need the owner's identity signature and the known CirclePass.
- **A post price raised in the manifest** was signed for silently. The wallet now signs only at the chain's price.
- **Receipts with `v` 0 or 1** were shown though the contract refuses them. They're no receipts now.
- **No way to collect** left post pay to be withdrawn after a week. The owner's Collect list is the start of it.
- **Payee the contract or the token** stranded what was collected. Refused.

Left as they are, and known: the payee and the fee are read when a receipt is collected, not when it was given (it only
moves the owner's own income; the fee can't pass 10%); no smart-contract wallets (no ERC-1271), whose deposits can still
be withdrawn; the fee rounds down by under a unit per collect; chain reads go through a relay, which could lie (a
second RPC or state proofs would close it).
