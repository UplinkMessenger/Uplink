# Tips on messages, and pay to DM me (GMFB-161)

**Historical design.** Message tips and paid first messages remain disabled on [Monad mainnet](stardust-mainnet.md). The previous escrow held no outstanding funds at cutover. A new escrow needs review before either feature can accept payment.

Board item: "Monad: tips on messages and pay-to-DM for strangers" (GMFB-161, raised 2026-12-10 while writing the
site's Built on Monad section). Two features, both paid in Stardust v2 on Monad testnet, both off on iPhone like the
rest of Stardust spending (docs/payments/stardust-token.md §8).

Status: **live on Monad's testnet since 13 December 2026, and in the app since 0.13.67.**
Matt answered the four questions on 2026-12-12 (at the end); §5 says what was built and where it differs from the
design below, and §6 what a deploy needs.

## What is there to build on

- **Stardust v2** (lib/stardust/stardust_v2.dart, services/relay/lib/stardust_v2.dart, and src/StardustV2.sol in UplinkMessenger/contracts).
  The chain is the only ledger. A person's built-in wallet signs an EIP-712 `Spend` or `Transfer`, the relay checks it
  and submits it with the payer key (the relay pays the gas). A `send` to a friend is a `transferWithSig` to the
  friend's wallet, or, where they have none yet, a spend whose Stardust the relay keeps for them until they link one.
  Sends have their limits already: so many a day, so many Stardust a day, a whole number each time.
- **The token cannot be pulled by a contract without gas.** `transferWithSig` and `spendWithSig` may be called only by
  the token's spender (the relay's payer key), and a contract that takes Stardust (CirclePass) takes it by
  `transferFrom`, which needs an `approve` the holder pays MON for (docs/payments/paid-circles.md: "a little MON for gas,
  twice"). A stranger who has never had MON can't do that.
- **Strangers.** On Uplink a stranger reaches you only by a friend request (lib/friends/buddies.dart, the `hello`
  envelope with `buddy: ask`), shown under Contacts › Requests. A request carries a profile and no message. The Spam
  tab (lib/plugins/spam.dart) is for texts and other networks' chats, judged on the phone.
- **Reactions.** In a chat by username they are texts ("Loved “…”", native/core/src/open_chat/words.rs) folded onto their message; in
  a circle space they are `{"t":"react"}` packets, sealed and signed (lib/voice/hangout.dart). The menu is
  lib/ui/chat/message_popover.dart (long press) and lib/ui/chat/message_hover_bar.dart (a computer's mouse).

## 1. Tips

**What the person sees.** In a message's menu, beside the reactions, a Stardust button ("Tip"). It opens a small
sheet: four amounts (5, 25, 100, 500), "Other", the balance, and Send. Once the tip is final on the chain the message
wears a badge under the bubble, beside its reactions: the Stardust sign and the sum, "✦ 130", and the number of
people where more than one tipped. Pressing the badge lists who tipped what. The author is told ("Maya tipped you ✦25
for “…”"). Your own messages can't be tipped, and nothing is offered on iPhone (the badge is still shown there).

**How it goes.** A tip is a send with one thing more: the message it is for.

1. The app asks the relay for a new kind of spend, `tip`: `{kind: tip, to, n, id, msg}`, where `msg` is a hash of the
   chat and the message's id (never its words). The relay quotes it as it quotes a `send` (same limits, same checks,
   the receiver must hold a username) and keeps the tip's receipt once final.
2. The person's wallet signs the `Transfer` (or the `Spend` where the author has no wallet yet), as for a send; the
   app checks the typed data first (stardust_typed.dart's `problemFor`, with `what: tip:<id>`).
3. Once final, the app tells the chat: in a DM a tip line folded onto the message as reactions are; in a space a
   `{"t":"tip","id":<message>,"tip":<tip id>,"n":…}` packet, signed like a reaction.
4. **Badges count only tips the relay vouches for.** A reader's app asks `GET /stardust/tips?m=<hash>,…` (at most
   50 a time, answered from the relay's own receipts) and counts what it confirms; a packet claiming a tip the relay
   doesn't know is not drawn. So a badge can't be faked by sending the packet alone.

Tip receipts are kept for a year (a send's are kept a day). The relay already learns who sent Stardust to whom; the
message hash adds only which message, and the hash can't be turned back into the chat or the words.

**Why not a contract.** A tip moves Stardust from one wallet to another at once; the token's own `transferWithSig`
does exactly that and is audited. Nothing has to be held.

## 2. Pay to DM me

**What the person sees.** In the settings (where: question 3), "Pay to DM me": off, or a price (5 to 1,000 Stardust).
A stranger who sends you a friend request sees the price on the request sheet and can add a first message and pay
it. A paid request lands in **Messages** as a chat with its first message and a line on top, "Paid ✦50 to reach you.
Refunded if you reply." with Accept, Reply and Block. An unpaid request stays in Contacts › Requests as now. Replying
or accepting gives the stranger their Stardust back; blocking, or "Spam", keeps it for you.

"Stranger": not a friend, and no circle in common. A friend, or someone in a circle with you, is never asked to pay.

**The hard part: who holds the Stardust until you reply.** Four ways:

| | Who holds it | Gas for the stranger | New contract | Refund certain? |
|---|---|---|---|---|
| A. Escrow contract now | the contract | yes (approve + pay, MON) | yes, audited | yes, by the contract |
| B. **The relay holds it** | a hold wallet the relay keys | none | none | as certain as the relay |
| C. Straight to you | you, from the start | none | none | only if your app sends it back |
| D. Escrow contract with a new token call | the contract | none | yes, and a token v3 | yes, by the contract |

- **A** asks strangers for MON, which nobody new has: it would make pay-to-DM unusable.
- **C** needs your wallet to sign the refund on the device you reply from (not on iPhone, not where another wallet is
  linked), and a changed app could keep every payment.
- **D** is the right end for mainnet: a `transferWithSigAndCall` on the token so a signed transfer lands in an escrow
  that books it, refunds by your signed word or by time. But it is a token change on top of the audited set, during the
  move to the fixed contracts, and needs its own review and audit.
- **B** works today, with no contract: the stranger signs a `Transfer` to a hold wallet of the relay's (its own key,
  not the payer's, kept beside it), and the relay moves it on with an ordinary transfer later, paying the gas. The
  relay is already the one who mints, spends and sends Stardust, so it asks for no trust it doesn't already have.

**Recommended: B now, on testnet, and D before mainnet.**

How B goes:

1. You set a price: `POST /stardust/dm-price {n}` (your account's own word; 0 is off). The relay keeps it and answers
   `GET /stardust/dm-price/<id>`, for anyone.
2. The stranger's app reads the price, asks a spend of kind `dm` (`{kind: dm, to, n, id}`), checks the typed data
   names the relay's hold wallet (from GET /stardust, as the token is named), signs it, and sends the request with the
   payment's id in it and a first message (at most 500 characters, sealed to your key like any first message).
3. Your app asks `GET /stardust/dm/<id>`: held, from whom, for whom, how much. A paid request whose payment the relay
   holds for you, at your price or more, goes to Messages; anything else to Requests.
4. **Refund.** When you reply to it or accept it, your app says `POST /stardust/dm/<id>/answer`; the relay sends the
   Stardust back to the stranger's wallet. **Keep.** When you block it or mark it spam, `POST /stardust/dm/<id>/keep`;
   the relay sends it to your wallet (or keeps it for you where you have none). Only you can say either.
5. **Unanswered** (question 2): after the time chosen, the relay does what was chosen, by itself.

What the relay holds is shown to anyone at GET /stardust (the hold wallet's balance against what it owes), and its
check of the chain's logs (stardust_v2.dart's watcher) is taught the hold wallet too, so a transfer out of it the
relay didn't make stops Stardust as an unknown spend does now.

## 3. What it costs, and limits

Recommended: no fee from Uplink on either while on testnet (Matt chose 5%: see his answers and §5). Tips: 1 to 1,000 a tip, inside the send limits. DM price:
5 to 1,000.

## 4. Where the code goes

- (As planned. The files that came of it are lib/stardust/tips.dart, lib/ui/wallet/tips_ui.dart and services/relay/lib/stardust_hold.dart; §5 has the rest.) App: `stardust_tips.dart` (tip spend, receipts asked of the relay, the badge's sums),
  lib/stardust/pay_to_dm.dart (price, paid requests, answer and keep), `tip_sheet.dart`, the badge beside
  reactions in lib/ui/chat/thread.dart and lib/ui/calls/hangout_screen.dart, the paid request's line in the chat, the setting.
- Relay: kinds `tip` and `dm` in services/relay/lib/stardust_v2.dart's StardustKindsOf; tip receipts and the dm holds in a
  new `stardust_tips.dart`; the routes under `/stardust`.
- No contract for now (B). D would be a new `StardustV3`/`DmEscrow` with its own review, after the contracts move.

## Questions for Matt, and his answers (2026-12-12)

1. **Who holds a stranger's Stardust until you reply?** Recommended: the relay, in a hold wallet of its own, now;
   an escrow contract before mainnet. — Matt: "Relay now".
2. **What happens to a payment nobody answers, and when?** Recommended: back to the stranger after 7 days (blocking
   or marking spam is what keeps it). — Matt: "Refund after 7 days".
3. **Where does the setting live?** Recommended: Settings › Privacy, beside who may send friend requests. — Matt:
   "Settings › Privacy".
4. **Fee and limits?** Recommended: no fee on testnet; tips 1–1,000; a DM price 5–1,000. — Matt: "5% fee like
   CirclePass". Uplink keeps 5% of each tip and of each payment kept by a block; nothing of a refund.

## 5. As built

**The fee moves tips through the hold wallet too.** A 5% cut can't be taken from a `transferWithSig` straight to the
author, so a tip is a signed `Transfer` to the relay's hold wallet, as a paid request is, and the relay pays on with
an ordinary ERC-20 `transfer`: 95% to the author's wallet, 5% to the treasury (`GHOST_STARDUST_TREASURY`). A paid
request kept by a block goes the same way to the receiver; one answered, declined or unanswered for 7 days goes back
whole to the wallet it came from.

- **Relay** (services/relay/lib/stardust_hold.dart, hooked into stardust_v2.dart and stardust_bridge.dart): kinds `tip` and
  `dm` quoted as spends whose `to` is the hold wallet (`SpendQuote.toWallet`); limits 1–1,000 a tip, 100 tips and
  5,000 Stardust of tips a day, a DM price 5–1,000, 20 paid requests a day. Payouts go waiting → sending → sent → done,
  one at a time with the hold key's nonce; one with no receipt after an hour is marked stuck and never sent twice.
  The v2 watcher alarms on any transfer out of the hold wallet the relay didn't record. Routes: `GET /stardust/tips?m=`
  (by message hash) and `?id=` (by tip id), `GET /stardust/dm-price/<id>`, `POST /stardust/dm-price {n}`,
  `POST /stardust/dm {op: look|answer|keep, id}`; GET /stardust says the hold wallet, fee and limits under `hold`.
  Kept split in the data folder (owner-only: mode `0600` on POSIX and owner-only NTFS ACL on Windows via
  `PrivateFile`, never following symlinks): active payouts, first messages, and an outbox (`pendingTips`) of tip
  receipts awaiting append in `stardust_hold.json`, historical tip receipts in `stardust_hold_tips.jsonl` (indexed by
  id in memory, appended idempotently after state commit, lazily removed from `stardust_hold.json` on the next
  snapshot, crash-truncated EOF tails repaired on load while interior corruption fails closed, and compacted on
  expiry), and DM prices in `stardust_hold_prices.json`. Legacy single-file `stardust_hold.json` archives are loaded
  and migrated automatically. Tests: services/relay/test/stardust_hold_test.dart.
- **Tips in a chat by username** (lib/stardust/tips.dart, lib/ui/wallet/tips_ui.dart, lib/ui/chat/thread.dart): "Tip stardust" in
  the message's menu opens the Tip page (5, 25, 100, 500 or another amount, and what reaches them after the 5%). Once
  paid, a line `Tipped ✦25 to “…” · tip <id>` is sent and folded onto the message as reactions are. A DM's messages have
  no shared id, so its badge is confirmed **by tip id** (`?id=`): the relay must say the tip was paid from the one who
  sent the line to the message's writer, or it adds nothing.
- **Tips in circle spaces** (lib/voice/hangout.dart, lib/ui/calls/hangout_screen.dart): a `{"t":"tip"}` packet kept by the
  relay like a reaction, confirmed the same way.
- **Pay to DM me** (lib/stardust/pay_to_dm.dart, lib/friends/buddies.dart, lib/ui/people/username_friends.dart,
  lib/ui/people/add_friend_drawer.dart, Settings › Privacy › Pay to DM me in lib/ui/wallet/tips_ui.dart): the add-friend drawer shows
  someone's price under them with "Pay {n}"; the request then carries the payment's id (`pay`). The receiver's app asks
  the relay of it, and a request whose payment the relay holds, from its sender to this account, is drawn at the top
  of Messages under "Paid to reach you" with Block and Accept, and left out of Contacts › Requests. Accept or Decline
  sends `answer` (back to them), Block sends `keep`.
- **Differences from the design above.** A paid request carries **no first message**: requests go in the clear (and
  on Android its keys are native), so a sealed note can't ride on one; words for someone new are for the sealed first
  message that stranger DMs will bring (a separate piece of work Matt asked for on 2026-12-12: DMs from non-friends on
  by default, with a switch in Settings). Declining refunds at once, as accepting does. "Stranger" is anyone not
  already a friend; a circle in common isn't checked. The Spam tab doesn't take paid requests.
- **Not on iPhone or in store builds**: no Tip, no Pay, no setting (`StardustHere.spends`, `StoreBuild.on`); badges
  are still drawn.

## A payout left for a person

The relay leaves a payout for a person when it can't be sure: no RPC took its transaction for an hour, it took one
and the chain gave no receipt for an hour, or the chain reverted it three times. The relay's log says so with the
payout's key, its transaction and nonce ("look at it by hand"), and GET /stardust counts them under `hold.stuck`.

**Never transfer from the hold wallet by hand.** The watcher checks every transfer out of it against what the relay
wrote down, and any other stops Stardust v2 and pauses the token and the bridge. Tell the relay instead, by a file in
its data folder holding the payout's key, one a line, which it reads within ten seconds and deletes:

1. Look up the transaction on the explorer.
2. **It landed** (status success): put the key in `stardust-hold-landed`. The relay checks the receipt itself and
   marks it done; nothing more is sent.
3. **It never landed and can't**: the explorer doesn't know the hash, and the hold wallet's nonce (its transaction
   count) is past the payout's nonce, so another transaction used it. Put the key in `stardust-hold-retry`. The relay
   signs and sends it afresh itself, so the watcher knows the new one; the old hash is kept too, so if it did land
   after all, Stardust is paid twice but nothing stops.
4. **Neither yet** (the hash unknown and the nonce not passed): wait. Sending afresh now could pay it twice.

A reverted payout (the hold wallet short of Stardust, or out of MON for gas): top the wallet up first, then
`stardust-hold-retry`.

Payments into the hold wallet the relay couldn't book (its record unreadable, or a save failing) are appended to a
private (owner-only, mode `0600` on POSIX), flushed emergency recovery journal (`stardust_hold_unbooked.jsonl`), and
counted under `hold.unbooked` / `hold.unsaved`. A failed save also writes there, at once, every payout not yet landed
and every first message held. **Reconciliation payloads (account IDs, wallet addresses, amounts, message hashes, raw
transactions) are never written to stdout or stderr**; ordinary logs record only the non-sensitive summary and recovery
file path.

To survive primary disk exhaustion, set `GHOST_STARDUST_HOLD_RECOVERY_DIR` to a dedicated directory on a separate
volume/mount: emergency recovery records are then mirrored there (mode `0700` directory, mode `0600` file on POSIX;
owner-only NTFS ACLs on Windows) and still succeed even when the primary data directory is full or unwritable. A
non-existent recovery directory is created as `0700`; a pre-existing directory must already be owner-only and its
permissions are never mutated automatically (and symlinks are refused). When `GHOST_STARDUST_HOLD_RECOVERY_DIR` is not
set and the primary data directory cannot be written, the relay falls back to a private (`0700`) temporary directory
and logs its path. If no private recovery target can be written durably, the relay logs a `CRITICAL` error on stderr
(without sensitive payload data), sets `hold.recoveryFailed: true` and increments `hold.recoveryFailures` on
`GET /stardust`, and retries flushing pending records once storage recovers.

Those unbooked/unsaved payments are paid on by putting the records right in `stardust_hold.json` while the relay is
stopped, never by a hand-made transfer.

## The files split, one way (PR #2003)

From the release after 0.13.71 the relay keeps a hold's state in three files in its data folder:
`stardust_hold.json` (DMs, payouts and the outbox of tips not yet booked), `stardust_hold_tips.jsonl` (tip receipts,
appended) and `stardust_hold_prices.json` (DM prices). It reads a 0.13.71 `stardust_hold.json` with `tips` and
`prices` in it, moves them to their own files, and once they are safely there writes `stardust_hold.json` without them.

**This migration is one way.** A relay at 0.13.71 reads only `stardust_hold.json`, so after a rollback to it:

- tip receipts and DM prices are gone from its view (still in the two files, untouched);
- a used tip id is no longer refused as `id_used`, so a tip could be booked twice;
- prices set while rolled back are lost when the newer relay comes back, since it reads `stardust_hold_prices.json`.

So never roll a relay that takes tips or paid DMs back past this release. If one must be: stop it, keep a copy of
the data folder, and merge `stardust_hold_tips.jsonl` (as a `tips` list) and `stardust_hold_prices.json` (as `prices`)
back into `stardust_hold.json` by hand before starting 0.13.71.

## 6. To deploy (each needs Matt's go-ahead; testnet only)

1. A new key for the hold wallet, made on uplink-main and kept beside the payer's (never the payer's, the signer's or
   the treasury's; the relay refuses to start it so), with a little MON for gas.
2. `GHOST_STARDUST_HOLD_KEY_FILE`, `GHOST_STARDUST_TREASURY`, and optionally `GHOST_STARDUST_HOLD_RECOVERY_DIR` (on a
   separate volume for emergency recovery) added to the relay's env by hand (appended, as the other Stardust lines
   were; `deploy-relay --env` would wipe them).
3. The relay branch merged into relay main and deployed, then the app released.
4. Before mainnet: an escrow contract (D above) in place of the relay's hold wallet, with its own review and audit.
