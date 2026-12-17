# Push notifications

> Wake a phone when a leader posts or someone answers it, with no words in the push: registering, opening a hint, and what the relay learns.

> **TypeScript compatibility.** Push registration requires a [newer source build](https://uplinkmessenger.com/docs/sdk/install/#source) than npm 0.1.0.

A phone that isn't in the chat can be woken when a leader posts, or when someone answers something it wrote, without the relay, Apple or Google reading a word. Each message that may wake someone goes with a **hint**: why it may wake someone, in the clear, and, sealed with a key made from the space's, the message's id and who wrote it. Never its words: the app opens the chat at the message to show them.

> **The relay's side is coming.** The libraries do the device's side today. Sending the pushes is the relay's, which `PROTOCOL.md` in the SDK specifies and Uplink's relay doesn't do yet. Until a relay says it sends pushes, registering fails and no hint is sent ([What the relay does](https://uplinkmessenger.com/docs/sdk/push/#relay)).

## Register a device

```ts
const wants: PushKind[] = ['leaderPost', 'replyToMe'];
await chat.registerPush({ platform: 'apns', token, wants, app: 'com.acme.app', env: 'production' });
// On Android: { platform: 'fcm', token, wants }. Again whenever the token changes.
```

```rust
let wants = vec![PushKind::LeaderPost, PushKind::ReplyToMe];
let reg = PushRegistration {
    platform: Platform::Apns, // on Android: Platform::Fcm, and no env or app
    token,
    wants: wants.clone(),
    env: Some("production".into()),
    app: Some("com.acme.app".into()),
    ios: None,
};
chat.register_push(&reg).await?; // again whenever the token changes
```

```go
wants := []uplink.PushKind{uplink.LeaderPost, uplink.ReplyToMe}
reg := uplink.PushRegistration{Platform: "apns", Token: token, Wants: wants, App: "com.acme.app", Env: "production"}
// On Android: Platform "fcm", and no Env or App. Again whenever the token changes.
if err := chat.RegisterPush(ctx, reg); err != nil {
	log.Fatal(err)
}
```

```dart
const wants = [PushKind.leaderPost, PushKind.replyToMe];
await chat.registerPush(
  PushRegistration(platform: 'apns', token: token, wants: wants, app: 'com.acme.app', env: 'production'),
);
// On Android: platform 'fcm', and no env or app. Again whenever the token changes.
```

Register for each space the device should be woken for, with the token APNs or Firebase Cloud Messaging gave your app, and what it wants to be woken for. Registering waits for the relay to take it, and fails where the relay sends no pushes or refuses: an `Error` in TypeScript, `Error::Refused` in Rust, `uplink.ErrRefused` in Go, a `HubException` in Dart. Register again whenever the token changes, and when the app starts: a relay drops a registration that hasn't been made again in 30 days.

| Field | What |
| --- | --- |
| `platform` | `apns` or `fcm`. |
| `token` | The device token: 1 to 4,096 printable characters. |
| `wants` | `leaderPost`, `replyToMe`, or both ([below](https://uplinkmessenger.com/docs/sdk/push/#kinds)). |
| `env` | APNs only: `sandbox` or `production`. |
| `app` | APNs only: the app's bundle id, the push's topic. |
| `ios` | APNs only: `bg`, a background push (the default), or `nse`, an alert that a notification service extension opens ([On iOS](https://uplinkmessenger.com/docs/sdk/push/#ios)). |

## What wakes a device

| Kind | When |
| --- | --- |
| `leaderPost` | A post, not in a thread, by a **leader**: the owner, or someone who may post and whose role ranks above the one newcomers get. In a [feed](https://uplinkmessenger.com/docs/sdk/moderation/#feed) that is whoever posts; in an open chat, the moderators and admins, so not every member's every line buzzes everyone's phone. |
| `replyToMe` | A message that answers something you wrote: a reply to it, a comment on your post, or a reply under your comment, at any depth ([Threads](https://uplinkmessenger.com/docs/sdk/chat/#threads)). It goes to the writer of what it answers. |

The library sends the hint itself, with each message your program or app sends, where the relay takes hints. None goes for a message the automod holds, and nobody is woken for answering themselves. A hint that fails to go never fails the send.

## Open a hint

```ts
const chats = new Map([[chat.pushKeys.scope, chat]]); // every chat this device registered, by scope
const which = chats.get(data.s ?? '');
const hint = which && openHint(which.pushKeys, data.h ?? ''); // null unless sealed for that space and signed
const why = hint && hintShows(hint, { me: hub.id, roster: which.roster, wants });
if (hint && why) {
  console.log(why === 'replyToMe' ? `${hint.name} replied to you` : `${hint.name} posted`);
  console.log(hint.id, hint.thread); // open the chat at this message: its words are only there
}
```

```rust
let chats = HashMap::from([(chat.push_keys().scope, &chat)]); // every chat this device registered, by scope
let s = data.get("s").cloned().unwrap_or_default();
let h = data.get("h").cloned().unwrap_or_default();
if let Some(which) = chats.get(&s) {
    // None unless sealed for that space and signed.
    if let Some(hint) = push::open_hint_b64(&which.push_keys(), &h) {
        match push::hint_shows(&hint, hub.id(), &which.roster(), &wants, now) {
            Some(PushKind::ReplyToMe) => println!("{} replied to you", hint.name),
            Some(PushKind::LeaderPost) => println!("{} posted", hint.name),
            None => {}
        }
        println!("{} {:?}", hint.id, hint.thread); // open the chat at this message: its words are only there
    }
}
```

```go
chats := map[string]*uplink.SpaceChat{chat.PushKeys().Scope: chat} // every chat this device registered, by scope
if which, ok := chats[data["s"]]; ok {
	// Not ok unless sealed for that space and signed.
	if hint, ok := uplink.OpenHintBase64(which.PushKeys(), data["h"]); ok {
		switch uplink.HintShows(hint, hub.ID(), which.Roster(), wants, uint64(time.Now().UnixMilli())) {
		case uplink.ReplyToMe:
			fmt.Println(hint.Name, "replied to you")
		case uplink.LeaderPost:
			fmt.Println(hint.Name, "posted")
		}
		fmt.Println(hint.ID, hint.Thread) // open the chat at this message: its words are only there
	}
}
```

```dart
final chats = {chat.pushKeys.scope: chat}; // every chat this device registered, by scope
final which = chats[data['s']];
final h = data['h'];
// Null unless sealed for that space and signed.
final hint = which == null || h is! String ? null : openHintBase64(which.pushKeys, h);
if (which != null && hint != null) {
  switch (hintShows(hint, me: hub.id, roster: which.roster, wants: wants)) {
    case PushKind.replyToMe:
      print('${hint.name} replied to you');
    case PushKind.leaderPost:
      print('${hint.name} posted');
    case null:
  }
  print('${hint.id} ${hint.thread}'); // open the chat at this message: its words are only there
}
```

A push carries only `s`, the scope it was hinted in, and `h`, the sealed hint. Find the chat by its scope, open the hint with that chat's push keys, and ask whether to show it, by the roster the device holds. Opening checks that the hint was sealed for this space and signed by its writer. Showing says `replyToMe` where the hint names this install, else `leaderPost` where its writer leads by your roster, else nothing: never your own, a banned writer's, or one dated more than 5 minutes ahead.

| A hint holds | What |
| --- | --- |
| `id` | The message's id: open the chat at it. |
| `from`, `name` | Who signed it, and the name they wrote under. |
| `at` | When it was written. |
| `kinds` | Why it may wake someone. |
| `to` | Whom it answers: 8 at most. |
| `replyTo`, `thread` | The message it replies to, and the post whose thread it is in. |

The calls are `openHint` and `hintShows` in TypeScript (which take the push's `h` as it comes), `push::open_hint_b64` and `push::hint_shows` in Rust, `uplink.OpenHintBase64` and `uplink.HintShows` in Go, `openHintBase64` and `hintShows` in Dart.

## In a phone app

The relay sends data-only pushes: to Firebase a data message, `{u: "1", s, h}`; to APNs a background push carrying `u: {s, h}`. The app's own code opens the hint and decides whether to show a notification, so a device the hint doesn't name drops it unseen.

**React Native.** The TypeScript library runs under Hermes. [`js/examples/react-native-push.ts`](https://github.com/UplinkMessenger/uplink-sdk/blob/main/js/examples/react-native-push.ts) in the SDK registers with `@react-native-firebase/messaging`'s token (the APNs token on iOS), registers again when it changes, shows hints with `@notifee/react-native` while the app is open, and handles them in the background from `setBackgroundMessageHandler`:

```
// index.js, before AppRegistry: a data-only push wakes the app's JS in the background.
messaging().setBackgroundMessageHandler((m) => handleBackgroundPush(m, notifee, loadState));
// Once signed in and the space's chat is open:
const stop = await startPushes(chat, messaging(), notifee, Platform.OS === 'ios' ? 'apns' : 'fcm');
```

**Flutter.** [`dart/example/push.dart`](https://github.com/UplinkMessenger/uplink-sdk/blob/main/dart/example/push.dart) does the same with `firebase_messaging` and `flutter_local_notifications`: the token from `getAPNSToken` or `getToken`, `onTokenRefresh` to register again, and `onMessage` and `onBackgroundMessage` handing the push's data to the code above.

In the background the chat isn't open, so keep what judging a hint needs where the handler can read it: this install's id, and each space's push keys and roster, by scope. Keep them again on each `roster` event, and in a members-only space on each `members` event, since its push keys change with its key.

### On iOS

A background push wakes an app only now and then. For every one to be seen, register with `ios: 'nse'`: the relay then sends an alert that says only "Uplink" and "New activity", with `mutable-content`, for the app's notification service extension to open the hint and write over, or drop. The extension does the steps of [Open a hint](https://uplinkmessenger.com/docs/sdk/push/#open) in its own code; the SDK has no Swift library.

## What the relay can and can't learn

|  | The relay sees | The relay doesn't see |
| --- | --- | --- |
| Registering | The install and device, as signed in; the scope; the APNs or FCM token; the kinds wanted; a reply bucket, 0 to 255. | The space's name, seed or key. |
| A hint | The scope; who sent it; its kinds; the buckets of whoever it answers; a sealed blob padded to a multiple of 256 bytes. | The words, the message's id, who exactly is answered. |

The scope, and the token that lets a device register or hint in it, are made from the space's key, so only someone who holds the key can register or hint there. The relay can't open a hint.

A reply names whom it answers only by **bucket**: one of 256, made from their id with a key of the space's. The relay wakes every device in those buckets that wants replies, and only the one named shows it. With *n* people registered for replies, about *n*/256 share a bucket: in a space of a few thousand that hides who was answered among a dozen or more. **In a small space a bucket is often one person, and the relay can tell who was answered.** A bucket says nothing of the same person in another space.

Apple and Google see that a device was woken, when, and a sealed blob of a fixed size.

A member can send hints that claim anything. A device believes a leader's post only of a leader by its own roster, and a reply only where it is named, and opens the chat to see the message.

## In a members-only space

In a [members-only space](https://uplinkmessenger.com/docs/sdk/members-only/) the push keys come from the newest key the members hold, not the seed. When the key changes, a registered device moves its registration to the new scope by itself. A removed member is never given the new key, so if they didn't unregister, they are left registered where nobody hints, and can open none of the hints said after: they can't tell that a leader posted, or who was answered.

In a space that isn't members-only, someone put out keeps the space's key. Unless their device unregistered, it keeps being woken and can open the hints: ids, names and times, never words. The chat unregisters by itself when its install is put out, so an honest app stops.

## Unregister

```ts
await chat.unregisterPush(); // this space
await unregisterAllPush(hub); // signing out: every space, on this device
```

```rust
chat.unregister_push().await?; // this space
push::unregister_all(&hub).await?; // signing out: every space, on this device
```

```go
chat.UnregisterPush(ctx)           // this space
uplink.UnregisterAllPush(ctx, hub) // signing out: every space, on this device
```

```dart
await chat.unregisterPush(); // this space
await unregisterAllPush(hub); // signing out: every space, on this device
```

Take a device off one space's pushes, or off every space's when the user signs out, before closing the hub (`unregisterAllPush`; `push::unregister_all` in Rust, `uplink.UnregisterAllPush` in Go). A chat unregisters by itself when its install is removed from the space.

## What the relay does

For a relay of your own, or Uplink's once it is built, `PROTOCOL.md` ("Push") says it all. In short, a relay that sends pushes says so when you connect; keeps each device's registration by scope; on a hint, wakes each device registered in the scope but the sender's own that wants it, once; sends only the scope and the sealed hint; drops tokens APNs or FCM say are gone; and logs counts, not tokens, hints or buckets. A library sends no push frame to a relay that doesn't say it sends pushes.

---

This page on the web: https://uplinkmessenger.com/docs/sdk/push/
