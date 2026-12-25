# Relay proofs on Monad (GMFB-160)

Relay rewards ("Run a relay, earn Stardust") paid on one relay's word: Uplink's main relay looked at each claimed relay
every ten minutes and paid what it counted. Nobody else could check a payout, and the only thing standing between a
keeper and Stardust was that one relay's view. This page is the design that replaces that word with many: every
official relay watches every claimed relay, signs what it saw each day, and the day goes on Monad, where anyone can
hold a payout to it. Written 12 December 2026 for the feedback board's GMFB-160. **Live on Monad's testnet
since 13 December 2026** ([the record](https://github.com/UplinkMessenger/contracts/blob/main/deployments/monad-testnet.json), `relayProofs`), and in the app since 0.13.67.

| Where | What |
| --- | --- |
| `src/RelayProofs.sol` in [UplinkMessenger/contracts](https://github.com/UplinkMessenger/contracts) | The contract: watchers, the keeper, the quorum, one post a day, and the views anyone checks with |
| `test/RelayProofs.t.sol` there | Its Foundry tests (17), the first held to the bytes the relay's own code makes |
| relay `services/relay/lib/relay_proofs.dart` | The watcher, the keeper, the hashing and signing, the check, the `/proofs` answers, the settings |
| relay `services/relay/lib/rewards.dart` | Pays a day only once its watchers are known, and only relays a quorum saw up |
| relay `services/relay/tool/proofs_check.dart` | Anyone's check of a day against the chain |
| relay `services/relay/test/relay_proofs_test.dart` | The relay's tests (15), held to the contract's vector |
| `lib/net/relay_rewards.dart`, `lib/ui/network/community_relays.dart` | The app shows the quorum and how many relays saw each relay up |

## 1. What was there

`services/relay/lib/rewards.dart` on uplink-main (`GHOST_REWARDS=1`, with Stardust's buckets on):

- A keeper claims a relay from the app (`POST /rewards/claim`, signed by their account). Only an *established person*
  (a username and a verified number, both a month old) may claim, five relays at most.
- Every ten minutes the main relay asks the relay `GET /reward?c=<16 fresh random bytes>`. The answer counts as up
  only where it is signed over that number by the key the relay's name is made from (`RewardCard.check`). A static
  file can't sign a number it has never seen: the "farm it with a fixed `/reward`" gap of 4 December was closed this
  way on 8 December.
- What the relay carried over its link with the main relay is counted for *established people* only, at least three a
  day, 100 MB of each at most, each person for one relay a day.
- A daily pool (5,000) is shared by weight; one relay a network (/24 or /48); a keeper's relays count 1, ½, ¼, …; the
  project's own relays are never paid; a day's pay is held 30 days so it can be taken back.

All of that stays. What it lacked: every number came from one relay, the one that also pays. Nobody outside could see
whether a relay paid was up, and a fault (or a lie) in that one relay's view paid or starved a keeper with no trace.

## 2. The design in one picture

```
  claimed relay R  <── /reward?c=… every 10 min, signed by R's key ──  watcher W1 … W20 (official relays)
                                                                        │ each UTC day: a Merkle tree, one leaf
                                                                        │ per relay looked at; root signed with
                                                                        ▼ W's own secp256k1 key
                                         keeper (uplink-main) ── GET /proofs/watch/<day> from every watcher
                                                │  checks each tree and signature, asks the contract who is a
                                                │  watcher that day and the quorum; pays only relays ≥ quorum saw up
                                                ▼
                     RelayProofs on Monad ◄── postDay(day, every watcher's signed root, payouts' root)  (payer key)
                                                ▲
                       anyone ── services/relay/tool/proofs_check.dart <day>: /proofs/<day> + the chain → "Everything holds" or why not
```

## 3. Watchers

A **watcher** is a relay the contract names (`watchers[address]`), at first Uplink's 20 official relays
(`GHOST_PROOFS_WATCH=1` on each).

- **Its own key.** On first start a watcher makes a secp256k1 key in `<data>/proofs/watcher.key` (made mode 600 before the key is written into
  it; where that can't be done the watcher doesn't start). It never
  leaves the machine and is never printed; the relay prints only its address. It is not the relay's federation key
  (P-256, which Monad can't check cheaply), the payer key or any Stardust key: one key, one job.
- **What it looks at.** Every claimed relay, from the list the keeper serves at `GET /rewards` (relay names and hosts,
  already public; never keepers), and every relay that list has named in the last 40 days, whether it still does or
  not (kept in `watch-today.json`). Every ten minutes, sixteen at a time and in a new order each time, it asks each one `GET /reward?c=<a fresh
  number>` over https to a public address only (the same rule as rewards.dart's, audit L17), and counts:
  - `looks`, the times it asked;
  - `up`, the answers signed by that relay's own key over that number (`RewardCard.check`) and naming that relay;
  - `linked`, the looks at which that relay was linked to the watcher (federation.dart's mesh);
  - `carried`, the bytes their link carried that day.

  One look ends within 30 seconds in all (the name's lookup to the last byte), and a round within eight minutes, the
  rest left for the next round: a relay that answers slowly, or a byte at a time, costs one look and holds up nothing
  else (security review of 2026-12-13, H1). A relay whose look took more than 5 seconds sits out the next 1, 2, 4 …
  rounds, at most six hours, until a look at it is quick again: however many relays are made to answer slowly, they
  take a few looks a round between them and can't crowd out the rest (second review).
- **Its day.** When the UTC day ends it makes one leaf a relay, in rising order of relay name:

  `leaf = keccak256(keccak256(abi.encode(OBSERVATION_LEAF, day, watcher, relay, looks, up, linked, carried)))`

  builds a Merkle tree of them (pairs hashed in sorted order, OpenZeppelin's commutative hash, an odd last one carried
  up), and signs EIP-712 `DayRoot(uint32 day, address watcher, bytes32 root, uint32 leaves)` in the domain
  ("Uplink Relay Proofs", "1", chain id, the contract). The day, its leaves, the root and the signature are served at
  `GET /proofs/watch/<day>` for 40 days.
- **Seeing a relay up** means at least 72 looks (half a day) and 90% of them answered: `RelayProofs.sawUp`, the same
  rule as rewards.dart's 90%.

## 4. The keeper and the day's pay

The **keeper** is the relay that pays relay rewards (uplink-main, `GHOST_PROOFS=1`, with `GHOST_REWARDS=1` and
Stardust v2's payer). The contract names its payer address as the only one that may post days.

1. **A day is not paid when it ends.** With proofs on, rewards.dart sets each relay's closing day aside, as it stood,
   and keeps counting the new one.
2. **Twenty minutes after midnight UTC** the keeper asks every watcher in `GHOST_PROOFS_WATCHERS` (and its own watcher)
   for the day. Each answer is checked whole (`ProofCheck.watcherDay`): leaves in order, one per relay; the root made
   from them; the signature that watcher's over this contract and chain; and the contract asked whether that address
   is a watcher *on that day* (`activeOn`). An answer that fails any of this counts for nothing; one signed by an
   address the contract doesn't name is said on stderr. A watcher that hasn't answered is waited for three hours.
3. **Seen by a quorum.** For each relay, the number of watchers that saw it up. The contract's `quorum` (at least 2,
   never less: `LEAST_QUORUM`) is read from the chain. A relay seen by fewer earns nothing that day, whatever the
   keeper counted itself; the rest are weighed and paid exactly as before (pool, networks, keepers' halves, people,
   the 30-day hold).
4. **Every claimed relay gets a payout leaf**, paid or not:

   `keccak256(keccak256(abi.encode(PAYOUT_LEAF, day, relay, amount, seen, probes, up, people, counted)))`

   where `probes`, `up`, `people` (established people carried for, a count, never who) and `counted` (their bytes that
   counted) are the keeper's own inputs to `Rewards.due`.
5. **One call a day.** `postDay(day, roots[], payoutRoot, payouts, total)` from the payer key, the watchers' signed
   roots in rising order of address. The contract checks each signature and that each is a watcher that day, folds them
   into one `watchersRoot` (a tree of `WatcherRoot` leaves), and keeps the day: `{watchersRoot, payoutRoot, watchers,
   payouts, total, postedAt}`. Days go on in order, each once, at most seven days late. A day that paid anything must
   have at least `quorum` watchers' roots in it, and the payout figures must agree: no rows means no root and a total
   of 0; rows mean a root.
6. **Served** at `GET /proofs/<day>` (every watcher's day as posted, the payouts, the transaction), and `GET /proofs`
   lists the days. A day counts as posted once a send of it has a receipt that went through (a read of the root may
   come from an RPC behind the others, and a day that paid nothing has no root); only a send that reverted counts
   against it, and five of those give it up. Just before each send the day is gathered again against the watchers and
   the quorum the chain has *then*: a watcher removed since it was gathered is left out and named under `dropped`
   (and the checker then shows those relays' `seen` against the smaller set); where too few are left for a day that
   paid, the day waits, unsent, with `blocked` saying why, until the quorum allows it or the seven days pass. A day the
   chain already holds with *another* payouts' root is said on stderr and never posted over.

Where the watchers can't be had for six days (the chain down, say) the day closes paying nothing, so it can still be
posted inside the contract's seven. Where `GHOST_PROOFS=1` is set but the keeper can't start (no payer, no watchers
listed, or the proofs settings don't read: the contract not an address, the list not https) the relay says so at start, and every day closes paying nothing, saying so, until it is fixed or
`GHOST_PROOFS` is taken out: on, it never pays on its own count alone (review L4).

## 5. What a checker does

`dart run tool/proofs_check.dart <day> [--watchers host,…] [--pool 5000]`, from `services/relay`, needs no key and
sends nothing. It reads `/proofs/<day>` and the contract, and shows each of these that fails:

- each watcher's root is made from its leaves and signed by its key (so no leaf was changed after signing);
- the roots are the ones the contract took (`watchersRootOf`), and the payouts the ones it took (`payoutRootOf`);
- each payout's `seen` is what the watchers' leaves say;
- nothing was paid to a relay fewer than the quorum saw up;
- nothing was paid more than `Rewards.due` gives the keeper's own published count;
- the rows add up to the total, and the total is within the pool;
- no relay a quorum of watchers saw up is missing from the payouts;
- with `--watchers`, each watcher's own `/proofs/watch/<day>` is the one the keeper posted for it, so a watcher left
  out, or a root swapped, shows.

On the chain itself, `verifyObservation`, `verifyPayout` and `seenCount(day, relay, evidence[])` let anyone prove a
leaf with Merkle proofs; `seenCount` takes evidence in rising order of watcher, so none counts twice.

## 6. Why it holds

What each party can and can't do. "Shows" means the checker of section 5 finds it from public data.

**A relay lying about itself.** It can't be a watcher: watchers are named by the owner, and a new one waits seven days.
Its only part is to answer each watcher's fresh number with its own key, at its own address, most of the day, to
watchers in different places. It can't answer for a number it hasn't seen, so a file, a cache or a replay is down.

**A relay vouching for itself.** One vote is never enough: the quorum is at least 2 by the contract's own constant, and
we propose 5 of 20 (section 9). A keeper who also runs a watcher (later, if community watchers are added) still needs
other watchers.

**A watcher lying.** It can add one vote for a relay that was down, or drop one for a relay that was up. Alone that
changes nothing past the quorum. Every lie is signed: its leaf disagrees with the others' in public, and the owner
removes it at once (`removeWatcher`), which voids it for every day not yet posted.

**Watchers colluding.** A quorum of watchers saying a down relay was up gets it paid. Today the watchers are all
Uplink's own relays, so this design does not make the project trustless: it makes it **accountable**. No payout can go
out without a quorum of separately keyed relays having signed for it, on the chain, for good; and no relay can be
starved without the watchers' own signed leaves showing it was seen, *once the keeper has listed it*: watchers go on
looking at every relay the keeper's list has ever named (for 40 days after), the keeper never lets a claimed relay go,
and the checker flags a relay a quorum saw up that the payouts leave out. A claim the keeper never lists at all is not
seen by the watchers; its keeper sees that in the public `GET /rewards` list (and in the app) the same day. The way past this is community watchers (later:
named by the owner, with a stake to lose, and enough of them that a quorum is out of any one hand).

**The keeper lying.** It can't put a root in that a watcher didn't sign, a watcher the contract doesn't name that
day, a watcher twice, a day twice, a day still going, or a day that paid with fewer than a quorum of watchers. What it
*can* do, the checker shows: pay a relay too few saw up (`seen` against the leaves, and `seenCount` on the chain); pay
more than its own published count earns; pay more than the pool; leave out a watcher whose day was against it
(`--watchers`). Every relay's pay is held 30 days, so a payout shown false can be taken back before it is free.

**The payer key stolen.** It can post a day only with roots watchers signed. It could post a day early with fewer
watchers, or with a payouts' root that isn't what was paid; both show, and the owner drops the keeper at once
(`dropKeeper`). It mints nothing: Stardust is minted by the bridge against the signer's vouchers, never by this
contract.

**A watcher's key stolen.** The owner removes it; its roots for every day not yet posted are void. An address is a
watcher once, ever: it can't be named again or removed twice, so the days it was one never change (`activeOn` for a
posted day stays true). A watcher back after removal signs with a new key.

**The owner.** A multisig on mainnet (the contracts audit's choice). Everything that makes paying easier waits seven
days and is public before it takes effect (a new watcher, a new keeper, a lower quorum); everything that makes it
harder is at once (removing, dropping, raising). It can't be given up.

**Farming.** The proofs make uptime true, not cheap; what stops farming is still what rewards.dart already does, now
checked by others:

- a fixed `/reward` file or a proxy for one key earns nothing (fresh numbers; one key, one name);
- many relays need many keys, each up at its own address, each paid only for three established people carried for,
  one relay a network, a keeper's relays by halves, out of a pool that doesn't grow with them;
- a relay that answers watchers but carries nothing earns nothing (fewer than three people);
- a relay that answers only the keeper, not the watchers, earns nothing (fewer than a quorum).

**Time.** Days are UTC days counted the same way on the relay and in the contract (`block.timestamp / 1 days`). A watcher
seals a day when its own clock passes midnight; one with a clock minutes off moves a few looks between days, well inside
72 of 144.

## 7. What is published, and what isn't

Published: relay names and hosts (already at `/rewards`), how often each watcher found each relay up and linked, the
bytes each link carried, and per payout the amount, the count of established people and their bytes that counted.
Never published: who keeps a relay (their Uplink id), who the people carried for are, or anything of what they said.

## 8. What it costs

`postDay` for 20 watchers is about 421,000 gas (Foundry's gas report, Ethereum's schedule); the relay gives it
`120,000 + 30,000 a watcher` (720,000 for 20), and Monad bills the limit. That is one transaction a day from the payer,
which already pays mints and spends; at the payer's ceiling of 500 gwei the most a day could ever cost is 0.36 MON, and
at the testnet's usual price far less. Watchers send nothing to the chain.

Each watcher makes one small https request per claimed relay every ten minutes, as the main relay already does.

## 9. How it was rolled out

The steps as written on 12 December 2026, before the deploy of the 13th:

1. **A security review of `RelayProofs.sol` by another session**, before any deploy (the rule for contract changes),
   and of the relay's `relay_proofs.dart` and the `rewards.dart` change with it.
2. **Merge** the relay branch `gmfb-160-relay-proofs` into relay main and this branch into Uplink main. The
   GMFB-158 session may touch `rewards.dart` too: whichever lands second merges by hand.
3. **Choose the quorum.** Proposed: **5** of the 20 (a quarter; a relay in a region some watchers can't reach still
   clears it). The least the contract allows is 2.
4. **Make the watchers' keys and learn their addresses.** The watcher signs for one contract address, so it must be
   known first. Either:
   - *the same day* (proposed): work out the address the deploy will create (`cast compute-address <deployer>
     --nonce <its next nonce>`), set on all 20 relays `GHOST_PROOFS_CONTRACT=<that address>` and `GHOST_PROOFS_WATCH=1`
     with the relay build deployed (step 6), restart, and read each one's address from `GET /proofs` (or the start
     line "a relay-proofs watcher, signing as 0x…"); then deploy with those 20 as the constructor's watchers, watchers
     from that day. If the deployer's nonce moves before the deploy, the address differs and the env is set again; or
   - *a week later*: deploy with no watchers, then set the env, then `proposeWatcher` each address: watchers from the
     eighth day.
5. **Deploy `RelayProofs` on Monad testnet** with owner = the owner of the other contracts, keeper = the payer
   (`0xb53c…6528`), the quorum, and the watchers, by `script/DeployProofs.s.sol` (its head says how); record it in its `deployments/monad-testnet.json`
   and verify it on Sourcify. Testnet only.
6. **The relays.** Before deploying, check nothing live is unmerged (the relay audit's rule). Deploy relay main to all
   20, env edited in place, never `deploy-relay --env`:
   - the 19: `GHOST_PROOFS_CONTRACT=<address>`, `GHOST_PROOFS_WATCH=1`;
   - uplink-main: the same, plus `GHOST_PROOFS=1` and `GHOST_PROOFS_WATCHERS=<the 19 hosts, commas between>`
     (e.g. `ewr.deepspaceshipping.co,fra.deepspaceshipping.co,…`). It keeps its own `GHOST_REWARDS=1` and v2's payer.
   `tool/release/deploy-relay.mjs`'s list of names doesn't have these, as it doesn't have the other Stardust settings: they are
   added on the machines, not through `--env`.
7. **The first day.** After the first UTC midnight plus an hour: `GET https://deepspaceshipping.co/proofs` lists the
   day, then `dart run services/relay/tool/proofs_check.dart <day> --watchers <the 19 hosts>` should say "Everything holds". Check the
   transaction's receipt. The payer has about 1 MON: top it up from the faucet.
8. **The app.** The screen change rides the next release; older apps simply don't show the new lines.

Turning it off: remove `GHOST_PROOFS=1` on uplink-main and restart. Days set aside but not yet paid are then paid on its
own count at the next close, as before.

## 10. Not in this change

- Community relays as watchers (stake, slashing, enough of them): the way from accountable to trustless.
- The official relays watching each other for a public uptime page: cheap to add (they are in each other's mesh), but
  they are never paid, so it isn't needed for rewards.
- Comparing the keeper's `counted` bytes with what its own watcher saw its link carry: both come from the same link,
  but the watcher only starts a relay's count at its first look of the day, so the two can differ by a few minutes'
  bytes; worth adding once that edge is handled.
