# The same on every device

What a person sets up on one device is so on their others: the rail's order and folders, friends removed or blocked,
circles left, chats pinned or muted, the look. It needs an Uplink account with its words kept on the device; nothing
else has to be switched on.

## How it works

The app's core keeps a record of small lines, each a thing's name and what is said of it (`native/core/src/account`,
`record.rs` for what it is and `shared.rs` for when it is read and written). It has some of what is in it itself: the
rail, friends, circles and the marks on conversations. `lib/account/shared_parts.dart` lists the rest, one `SharedPart`
a thing, which `lib/account/shared_choices.dart` reads and writes as the core asks. The record is sealed with the
account's key, in slots the relay has for every account, so a relay sees that something changed and never what.

- A change goes out two seconds after it was made. The other devices are told, and also look every ten minutes.
- Two devices that changed the same line without knowing of each other: the later change stands.
- Two devices that meet for the first time: what either has stays. A look waits, each device keeping its own, until
  the person changes it.
- A line goes only because a person took it away. A list that is empty, not loaded yet or can't be read says nothing.
- Another account signed in to on the same device is given none of the last one's things.
- With more than there is room for, what is in the record stays and the rest stays on its device until there is room.

## Adding something

| What it is | Where it goes |
|---|---|
| A choice of the app's, such as a setting | `sharedLook(app)` or `sharedParts(app)`, with the values it may have |
| A list of names (hidden, muted, saved) | `SharedNames`, with how to put one in and take one out |
| Something with a time of its own (left, blocked, pinned) | a `SharedPart` whose lines have it as `at`, or as `gone` for one taken away, and its name in `standing` (`native/core/src/account/parts.rs`) |

Written with `AppState.keep` and not `set`, it also needs `keptUnder`, or a change is seen only at the next look. Say
`isReady` where it is loaded after the app starts and `isDamaged` where it is kept as one text. What the app does by
itself is not the person's choice, and is not told to other devices.

## Each device's own

The size of the words, whether Enter sends, notifications, volumes, microphones and cameras, how wide a pane is, a
picture behind a chat, which AI model is on it, sign-in tokens (work apps' among them), wallets, locks, safety numbers compared, and a phone's
own text threads.

## Not yet

- What was read in WhatsApp and Signal: their helpers don't say.
- Groups of friends, on an iPhone and on computers.
- A browser tab, which keeps nothing of its own.

## Tests

`test/account/shared_*_test.dart`: the record by itself, what is in it, lists that can't be read, and devices over the
relay's own code, on one relay and on two. `native/core/src/account/shared_tests.rs` has devices of the core among those of
the app before it, by what those were recorded to do.
