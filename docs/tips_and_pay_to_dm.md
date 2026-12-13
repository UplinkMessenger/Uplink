# Tips on messages, and pay to DM me (GMFB-161)

Board item: "Monad: tips on messages and pay-to-DM for strangers" (GMFB-161, raised 2026-12-10 while writing the
site's Built on Monad section). Two features, both paid in Stardust v2 on Monad testnet, both off on iPhone like the
rest of Stardust spending (docs/stardust_token.md §8).

Status: **design, waiting on Matt's choices** (the questions at the end). Nothing here is deployed.

## What is there to build on

- **Stardust v2** (lib/stardust/stardust_v2.dart, relay/lib/stardust_v2.dart, contracts/stardust/src/StardustV2.sol).
  The chain is the only ledger. A person's built-in wallet signs an EIP-712 `Spend` or `Transfer`, the relay checks it
  and submits it with the payer key (the relay pays the gas). A `send` to a friend is a `transferWithSig` to the
  friend's wallet, or, where they have none yet, a spend whose Stardust the relay keeps for them until they link one.
  Sends have their limits already: so many a day, so many Stardust a day, a whole number each time.
- **The token cannot be pulled by a contract without gas.** `transferWithSig` and `spendWithSig` may be called only by
  the token's spender (the relay's payer key), and a contract that takes Stardust (CirclePass) takes it by
  `transferFrom`, which needs an `approve` the holder pays MON for (docs/paid_circles.md: "a little MON for gas,
  twice"). A stranger who has never had MON can't do that.
- **Strangers.** On Uplink a stranger reaches you only by a friend request (lib/friends/buddies.dart, the `hello`
  envelope with `buddy: ask`), shown under Contacts › Requests. A request carries a profile and no message. The Spam
  tab (lib/plugins/spam.dart) is for texts and other networks' chats, judged on the phone.
- **Reactions.** In a chat by username they are texts ("Loved “…”", lib/reactions.dart) folded onto their message; in
  a circle space they are `{"t":"react"}` packets, sealed and signed (lib/voice/hangout.dart). The menu is
  lib/ui/message_popover.dart (long press) and lib/ui/message_hover_bar.dart (a computer's mouse).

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

Recommended: no fee from Uplink on either while on testnet. Tips: 1 to 1,000 a tip, inside the send limits. DM price:
5 to 1,000.

## 4. Where the code goes

- App: lib/stardust/stardust_tips.dart (tip spend, receipts asked of the relay, the badge's sums),
  lib/stardust/pay_to_dm.dart (price, paid requests, answer and keep), lib/ui/tip_sheet.dart, the badge beside
  reactions in lib/ui/thread.dart and lib/ui/hangout_screen.dart, the paid request's line in the chat, the setting.
- Relay: kinds `tip` and `dm` in relay/lib/stardust_v2.dart's StardustKindsOf; tip receipts and the dm holds in a
  new relay/lib/stardust_tips.dart; the routes under `/stardust`.
- No contract for now (B). D would be a new `StardustV3`/`DmEscrow` with its own review, after the contracts move.

## Questions for Matt

1. **Who holds a stranger's Stardust until you reply?** Recommended: the relay, in a hold wallet of its own, now;
   an escrow contract before mainnet.
2. **What happens to a payment nobody answers, and when?** Recommended: back to the stranger after 7 days (blocking
   or marking spam is what keeps it).
3. **Where does the setting live?** Recommended: Settings › Privacy, beside who may send friend requests.
4. **Fee and limits?** Recommended: no fee on testnet; tips 1–1,000; a DM price 5–1,000.
