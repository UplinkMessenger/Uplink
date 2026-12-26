# Whether each network still answers

Being signed in to a network says nothing of the connection to it. One that had died still read "Signed in", and its
chats were only quiet. Since 2026-12-25 Uplink asks each network every few minutes, gets a lost connection back, and
shows where each stands in Settings › Connections and in the Connect window.

| Part | Where |
| --- | --- |
| The check: when each is asked, what is known of it, when it is begun afresh | `lib/inbox/connection_check.dart` |
| What a network answers: `canPing`, `ping`, `reconnect`, `afterSleep`, `LinkAnswer` | `lib/inbox/inbox_network.dart` |
| The networks run by a helper: op `ping`, and `connected` / `disconnected` said by themselves | `lib/inbox/helper_watch.dart`, `native/bridges/ACCOUNT_HELPERS.md` |
| The rows and their words | `lib/ui/inbox/connection_status.dart` |
| The Connect window's tiles, and setting up a new computer, in the same words | `SetupApps` in `lib/ui/account/desk_setup_steps.dart` |
| Tests | `test/inbox/connection_check_test.dart`, `connection_ping_test.dart`, `connection_status_test.dart`; `ping_test.go` in each helper |

## When

- Every 5 minutes with Uplink on the screen, every 15 with it put away. Every minute (5 put away) while one is down or
  gives no answer.
- At once: signed in to, after the computer or phone slept, on opening Connections or a network's own page (where the
  last check is over a minute old), and on Check now.
- With no network signed in to, nothing ticks. With Uplink closed, nothing is checked or kept.

## What a check costs the service

Most answer from what the connection's own keep-alive heard, and send nothing more: Discord, Messenger, Instagram.
Teams and Google Chat are asked for their chats every half minute anyway, and the last answer counts. Telegram is timed
by TDLib (`pingProxy` without a proxy). WhatsApp and Signal get the keep-alive their own apps send. Matrix, Slack and X
are asked who is signed in, and only where the live connection has gone quiet; X at most every ten minutes. Check now
asks the service itself wherever it can be. After no answer X is left alone for 2 minutes, then 4, 8 and 10. X refuses
in passing when it has a fault of its own, so a check signs nobody out over one refusal: only where X still refuses ten
minutes later. Teams' and Google Chat's adapters are asked only whether they still hear; one that doesn't in 20 seconds
is started again.

## Getting a connection back

1. Each helper connects again by itself, waiting longer each time. Where its library gives up for good, the helper starts
   it again. The wait begins from the shortest only once a connection has stood for half an hour.
2. Down for 10 minutes with the device online, the app begins the connection afresh: the helper is ended and started
   again, and TDLib reopens every connection. Then after 30 minutes more, then every hour. Time without a network does not
   count.
3. Never while the device has no network, while the service itself has paused the account, during a Discord voice call, or
   while anything asked of the helper is not answered yet: a message or a file on its way, a sign-in, a server being
   cloned. It is then tried again at the next look.
4. A helper let go of has up to 4 seconds to write down what it has to keep, and the next one waits for it.
5. Two copies of one linked WhatsApp device (a restored or moved computer) push each other off. The one pushed off waits an
   hour, and its row says "Paused", and why.

The sign-in is kept throughout. One the service has ended can't be mended from here: its row says "Signed out", and why.

## Adding a network

Say `canPing => true` and answer `ping` with what is known without asking the service more than its own app would. Tell
`ConnectionCheck.instance.said(this, up)` as its connection comes and goes. Mix in `HelperWatch` for one run by a helper:
its `ping` is `askLink(_ask, now: now)`.
