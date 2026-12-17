# Members-only spaces

> Paid spaces with no link: a signed member list, keys that change when anyone is removed, what newcomers can read, and running it from your server.

> **TypeScript compatibility.** Members-only spaces require a [newer source build](https://uplinkmessenger.com/docs/sdk/install/#source) than npm 0.1.0.

A members-only space is read only by the people on its signed member list: a paid group, a course, a desk your customers subscribe to. It has no link. Its owner lets each member in by their public key, and whoever is removed can read nothing said after they leave.

> **New, and in the SDK only.** The Uplink app doesn't open members-only spaces yet: today they open in the four libraries. The relay's part, which keeps a removed member out of the room, is written down but not yet built in Uplink's relay ([What the relay must do](https://uplinkmessenger.com/docs/sdk/members-only/#relay)). What is said stays sealed from removed members without it.

## How it works

- **The member list** names everyone who may read. It is signed by the owner, or by an admin the owner named in it, and every library checks the signature before believing it.
- **Keys that change.** What people say is sealed with a key that only members hold, each given it sealed to their own public key. Each key starts an **epoch**. Removing anyone starts a new epoch, and its key goes to everyone left.
- **A history policy** says which earlier epochs a newcomer is given: all of them, none from before they joined, or those of the last few days.
- **Invites by key.** Adding a member sends them an invite to their name on the hub, sealed to their key: the space, the list, and the keys they are owed. Nothing anyone can forward opens the space.

Spaces that aren't members-only, a global chat among them, work exactly as before.

## Make one

```ts
const space = Space.createMembersOnly('Acme Pro', owner);
// No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
writeFileSync('acme-pro.json', JSON.stringify({ space: space.toInviteJson() }));
const chat = await SpaceChat.open(hub, space, 'Acme');
chat.setHistoryPolicy('fromJoin'); // the first change signs the first list and makes the first key
```

```rust
let space = Space::create_members_only("Acme Pro", &owner);
// No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
let _ = std::fs::write("acme-pro.json", json!({"space": space.to_invite_json()}).to_string());
let hub = Hub::connect("wss://satellite.im/hub", owner, "acme-server").await?;
let chat = SpaceChat::open(&hub, space.clone(), "Acme").await?;
// The first change signs the first list and makes the first key.
chat.set_history_policy(HistoryPolicy::FromJoin)?;
```

```go
space := uplink.CreateMembersOnlySpace("Acme Pro", owner)
// No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
os.WriteFile("acme-pro.json", uplink.JSON(uplink.Obj{{Key: "space", Value: space.InviteJSON()}}), 0o600)
chat, err := uplink.OpenChat(ctx, hub, space, "Acme")
if err != nil {
	log.Fatal(err)
}
// The first change signs the first list and makes the first key.
chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "fromJoin"})
```

```dart
final space = Space.createMembersOnly('Acme Pro', owner);
// No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
File('acme-pro.json').writeAsStringSync(jsonEncode({'space': space.toInviteJson()}));
final chat = await SpaceChat.open(hub, space, 'Acme');
chat.setHistoryPolicy(HistoryPolicy.fromJoin); // the first change signs the first list and makes the first key
```

The space is owned by the key that made it, and is a text space. Since it has no link ([Spaces and links](https://uplinkmessenger.com/docs/sdk/spaces/#members-only)), keep the space itself: the invite form of it (`toInviteJson`, `to_invite_json` in Rust, `InviteJSON` in Go) holds its name, owner and secret seed, and `fromInviteJson` reads it back. Keep it as safe as your key.

Nothing can be said in the space until it has a list and a key. The first change to the list makes both: setting the history policy, or adding the first members.

## Let people in by their key

```ts
chat.addMember(alice); // signed, and an invite goes to her on the hub
chat.addMembers([alice, bob]); // many in one signed update; whoever is already a member is passed over
```

```rust
chat.add_member(&alice)?; // signed, and an invite goes to her on the hub
// Many in one signed update; whoever is already a member is passed over.
chat.add_members(&[alice.clone(), bob.clone()])?;
```

```go
chat.AddMember(alice)                 // signed, and an invite goes to her on the hub
chat.AddMembers([]string{alice, bob}) // many in one signed update; whoever is already a member is passed over
```

```dart
chat.addMember(alice); // signed, and an invite goes to her on the hub
chat.addMembers([alice, bob]); // many in one signed update; whoever is already a member is passed over
```

A member is named by their public key, 66 hex digits (`keys.publicHex`, [Keys](https://uplinkmessenger.com/docs/sdk/keys/)): your platform learns it from the member's app when they subscribe. Adding signs a new list and sends each newcomer an invite to their name on the hub, which the hub holds while they are away. Adding many at once is one signed update. A list holds 20,000 members at most.

The owner and the admins named in the list add and remove members. The owner names those admins: the roster's admins ([Give a role](https://uplinkmessenger.com/docs/sdk/moderation/#give)) who are members, written into the list the next time the owner changes it.

## Take an invite

```ts
const me = Keys.fromHex(process.env.MEMBER_KEY ?? '');
console.log(me.publicHex); // what the owner adds
const memberHub = await Hub.connect('wss://satellite.im/hub', me, 'acme-app');
const invite = await new Promise<Invite>((resolve) => {
  const off = SpaceChat.onInvite(memberHub, (i) => {
    off();
    resolve(i);
  });
});
const pro = await SpaceChat.open(memberHub, invite.space, 'Ada', { members: invite.members });
// Keep invite.space and pro.membersState the same way, to open it again.
```

```rust
let me = Keys::from_hex(&std::env::var("MEMBER_KEY").unwrap_or_default())?;
println!("{}", me.public_hex()); // what the owner adds
let member_hub = Hub::connect("wss://satellite.im/hub", me, "acme-app").await?;
let (tx, mut invites) = tokio::sync::mpsc::unbounded_channel();
let listening = SpaceChat::on_invite(&member_hub, move |i| {
    let _ = tx.send(i);
});
if let Some(invite) = invites.recv().await {
    listening.abort();
    let pro =
        SpaceChat::open_with(&member_hub, invite.space, "Ada", None, Some(invite.members)).await?;
    // Keep the space and pro.members_state() the same way, to open it again.
    pro.close();
}
```

```go
me, err := uplink.KeysFromHex(os.Getenv("MEMBER_KEY"))
if err != nil {
	log.Fatal(err)
}
fmt.Println(me.PublicHex()) // what the owner adds
memberHub, err := uplink.Connect(ctx, "wss://satellite.im/hub", me, "acme-app")
if err != nil {
	log.Fatal(err)
}
invites := make(chan *uplink.Invite, 1)
off := uplink.OnInvite(memberHub, func(i *uplink.Invite) {
	select {
	case invites <- i:
	default:
	}
})
invite := <-invites
off()
pro, err := uplink.OpenChat(ctx, memberHub, invite.Space, "Ada", uplink.WithMembers(invite.Members))
if err != nil {
	log.Fatal(err)
}
// Keep invite.Space and pro.MembersState() the same way, to open it again.
```

```dart
final me = Keys.fromHex(Platform.environment['MEMBER_KEY'] ?? '');
print(me.publicHex); // what the owner adds
final memberHub = await Hub.connect('wss://satellite.im/hub', me, 'acme-app');
final invite = await invitesFrom(memberHub).first;
final pro = await SpaceChat.open(memberHub, invite.space, 'Ada', members: invite.members);
// Keep invite.space and pro.membersState the same way, to open it again.
```

On the member's side, an invite comes as a packet on the hub. The library opens it, checks that its list is signed for its space by whoever sent it, and answers the space and what the member holds of it. Open the chat with both. The listener is `SpaceChat.onInvite` in TypeScript, `SpaceChat::on_invite` in Rust, `uplink.OnInvite` in Go, and the stream `invitesFrom(hub)` in Dart.

## The member list

```ts
const list = chat.memberList; // null until one has come
console.log(list?.version, list?.epoch, list?.count, list?.policy);
for (const m of chat.members ?? []) console.log(m.id, m.key, new Date(m.joinedAt)); // null until every page is here
```

```rust
if let Some(l) = chat.member_list() {
    println!("{} {} {} {:?}", l.version, l.epoch, l.count, l.policy);
}
for m in chat.members().unwrap_or_default() {
    println!("{} {} {}", m.id, m.key, m.joined_at); // None until every page is here
}
```

```go
if l := chat.MemberList(); l != nil { // nil until one has come
	fmt.Println(l.Version, l.Epoch, l.Count, l.Policy)
}
for _, m := range chat.Members() { // nil until every page is here
	fmt.Println(m.ID, m.Key, time.UnixMilli(int64(m.JoinedAt)))
}
```

```dart
final list = chat.memberList; // null until one has come
print('${list?.version} ${list?.epoch} ${list?.count} ${list?.policy.kind}');
for (final m in chat.members ?? <Member>[]) {
  print('${m.id} ${m.key} ${DateTime.fromMillisecondsSinceEpoch(m.joinedAt)}'); // null until every page is here
}
```

| Field | What |
| --- | --- |
| `version` | Greater with every change. A list replaces the one held only where it is newer and signed by someone who may. |
| `epoch`, `epochAt` | The current key's epoch, and when it began. |
| `policy` | The history policy ([below](https://uplinkmessenger.com/docs/sdk/members-only/#history)). |
| `count` | How many members. |
| `out` | Who this update removed: 1,000 at most. |
| `admins` | Who besides the owner may sign the list, each with the owner's signature over them. |

The members themselves come in pages of 400, checked against the list. `members` is none until every page is here; each member has an id, a public key, the epoch they joined in, and when. The owner is always a member.

## What newcomers can read

```ts
chat.setHistoryPolicy('all'); // every key there has been
chat.setHistoryPolicy('fromJoin'); // nothing said before they joined
chat.setHistoryPolicy({ lastDays: 30 }); // and what was said in the 30 days before
```

```rust
chat.set_history_policy(HistoryPolicy::All)?; // every key there has been
chat.set_history_policy(HistoryPolicy::FromJoin)?; // nothing said before they joined
chat.set_history_policy(HistoryPolicy::LastDays(30))?; // and what was said in the 30 days before
```

```go
chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "all"})                // every key there has been
chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "fromJoin"})           // nothing said before they joined
chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "lastDays", Days: 30}) // and what was said in the 30 days before
```

```dart
chat.setHistoryPolicy(HistoryPolicy.all); // every key there has been
chat.setHistoryPolicy(HistoryPolicy.fromJoin); // nothing said before they joined
chat.setHistoryPolicy(HistoryPolicy.lastDays(30)); // and what was said in the 30 days before
```

| Policy | A newcomer is given |
| --- | --- |
| `all` (the default) | Every key there has been: they read everything that is still held. |
| `fromJoin` | Nothing from before they joined. Adding anyone starts a new epoch, so they can't read what was said earlier in the one they join. |
| `lastDays` | Also the epochs that ended less than that many days before they joined: 1 to 36,500. |

A changed policy holds for whoever joins next; it gives no one back what they weren't given. Under `lastDays` the window is as fine as the epochs are short, so run [`tick`](https://uplinkmessenger.com/docs/sdk/members-only/#tick) hourly and a new key starts once a day. The owner and the list's admins hold every key, to hand them on.

The policy is `'all'`, `'fromJoin'` or `{ lastDays: 30 }` in TypeScript; `HistoryPolicy::All`, `FromJoin` or `LastDays(30)` in Rust; `uplink.HistoryPolicy{Kind: "lastDays", Days: 30}` in Go; `HistoryPolicy.all`, `fromJoin` or `HistoryPolicy.lastDays(30)` in Dart.

## Remove someone

```ts
chat.removeMember(bobId); // a new key, given to everyone but Bob
chat.removeMembers([bobId]); // many in one update: 1,000 at most
```

```rust
chat.remove_member(&bob_id)?; // a new key, given to everyone but Bob
chat.remove_members(&[bob_id.clone()])?; // many in one update: 1,000 at most
```

```go
chat.RemoveMember(bobID)            // a new key, given to everyone but Bob
chat.RemoveMembers([]string{bobID}) // many in one update: 1,000 at most
```

```dart
chat.removeMember(bobId); // a new key, given to everyone but Bob
chat.removeMembers([bobId]); // many in one update: 1,000 at most
```

Removing takes ids, as everywhere else in the SDK, where adding takes public keys. It signs a new list that names who went in `out`, and starts a new epoch whose key goes to everyone left. Up to 1,000 go in one update. The owner can't be removed.

Whoever was removed reads nothing said from then on: not messages, comments, replies or reactions, and not the [push hints](https://uplinkmessenger.com/docs/sdk/push/) for them. Their app, on taking the list, says `removed` and closes the chat. They keep whatever they could read before.

## What happens

```ts
const stop = chat.on((e) => {
  if (e.type === 'members') console.log('the list is now version', e.list.version);
  if (e.type === 'removed') console.log('this install was put out of the space'); // and the chat closes
});
console.log(chat.relayChecksMembers); // whether the relay keeps whoever isn't on the list out of the room
```

```rust
let mut events = chat.events();
tokio::spawn(async move {
    while let Ok(e) = events.recv().await {
        match e {
            ChatEvent::Members(l) => println!("the list is now version {}", l.version),
            ChatEvent::Removed { .. } => println!("this install was put out of the space"), // and the chat closes
            _ => {}
        }
    }
});
// Whether the relay keeps whoever isn't on the list out of the room.
println!("{}", chat.relay_checks_members());
```

```go
stop := chat.On(func(e uplink.ChatEvent) {
	switch e := e.(type) {
	case uplink.MembersEvent:
		fmt.Println("the list is now version", e.List.Version)
	case uplink.RemovedEvent:
		fmt.Println("this install was put out of the space") // and the chat closes
	}
})
fmt.Println(chat.RelayChecksMembers()) // whether the relay keeps whoever isn't on the list out of the room
```

```dart
final listening = chat.events.listen((e) {
  switch (e) {
    case MembersEvent(:final list):
      print('the list is now version ${list.version}');
    case RemovedEvent():
      print('this install was put out of the space'); // and the chat closes
    default:
  }
});
print(chat.relayChecksMembers); // whether the relay keeps whoever isn't on the list out of the room
```

| Event | When |
| --- | --- |
| `members` | A newer list was taken, from this install or anyone who may sign it. `MembersEvent` in Go and Dart, `ChatEvent::Members` in Rust. |
| `removed` | This install is out: a list it believes names it in `out` or leaves it off, or the hub said it was put out of the room. |

A member who missed a key asks for it, and the owner or an admin who is in the space answers. Until the key of the newest epoch has come, this install says nothing: sending fails with "not allowed: this install holds no key of the space's newest epoch yet", since an older key is one a removed member still holds.

> **A new event.** Rust code that matches every `ChatEvent`, and Dart code that switches on every chat event, needs a case for the members event, or a catch-all.

## Keep what you hold

```ts
writeFileSync('acme-pro.json', JSON.stringify({ space: space.toInviteJson(), members: chat.membersState?.toJson() }));
// The next run:
const kept = JSON.parse(readFileSync('acme-pro.json', 'utf8'));
const again = await SpaceChat.open(hub, Space.fromInviteJson(kept.space)!, 'Acme', { members: kept.members });
```

```rust
let kept = json!({"space": space.to_invite_json(), "members": chat.members_state()});
let _ = std::fs::write("acme-pro.json", kept.to_string());
// The next run:
let kept: Value = serde_json::from_str(&std::fs::read_to_string("acme-pro.json").unwrap_or_default())
    .unwrap_or_default();
let space = Space::from_invite_json(&kept["space"]).ok_or(uplink_core::Error::Other("no space kept".into()))?;
let members = MembersState::from_json(&kept["members"], &space.owner, &space.chat_room());
let again = SpaceChat::open_with(&hub, space, "Acme", None, Some(members)).await?;
```

```go
kept := uplink.Obj{{Key: "space", Value: space.InviteJSON()}, {Key: "members", Value: chat.MembersState()}}
os.WriteFile("acme-pro.json", uplink.JSON(kept), 0o600)
// The next run:
data, _ := os.ReadFile("acme-pro.json")
read, _ := uplink.ParseJSON(data)
o, _ := read.(uplink.Obj)
again, ok := uplink.SpaceFromInviteJSON(o.Get("space"))
if !ok {
	log.Fatal("no space kept")
}
members := uplink.MembersStateFromJSON(o.Get("members"), again.Owner, again.ChatRoom())
againChat, err := uplink.OpenChat(ctx, hub, again, "Acme", uplink.WithMembers(members))
if err != nil {
	log.Fatal(err)
}
```

```dart
File('acme-pro.json').writeAsStringSync(jsonEncode({'space': space.toInviteJson(), 'members': chat.membersState}));
// The next run:
final kept = jsonDecode(File('acme-pro.json').readAsStringSync()) as Map<String, Object?>;
final again = Space.fromInviteJson(kept['space'])!;
final againChat = await SpaceChat.open(
  hub,
  again,
  'Acme',
  members: MembersState.fromJson(kept['members'], again.owner, again.chatRoom),
);
```

`membersState` is the list and every key this install holds: an object whose `toJson()` you keep in TypeScript, and JSON already in Dart, Rust (`members_state()`) and Go (`MembersState()`). Keep it after every change, and pass it back when you open the chat again: `members` in TypeScript and Dart, `SpaceChat::open_with` in Rust, `uplink.WithMembers` in Go. Without it, an install has to wait for an admin who is there to hand the keys over. It holds the space's keys: keep it as safe as the install's own key.

## From your server

A platform decides who has paid, so the list is best run from its own server, signed in as the space's owner (or an admin the owner named). In TypeScript that is `MembersAdmin`, which runs in Node 22 and later with no browser, and anywhere else the library does. In Rust, Go and Dart, the same calls are on the chat.

```ts
const admin = await MembersAdmin.open({ url: 'wss://satellite.im/hub', keys, space, state: kept.members });
const save = () => writeFileSync('acme-pro.json', JSON.stringify({ space: kept.space, members: admin.state() }));
```

```rust
let hub = Hub::connect("wss://satellite.im/hub", keys, "backend").await?;
let members = MembersState::from_json(&kept["members"], &space.owner, &space.chat_room());
let chat = SpaceChat::open_with(&hub, space, "Admin", None, Some(members)).await?;
```

```go
hub, err := uplink.Connect(ctx, "wss://satellite.im/hub", keys, "backend")
if err != nil {
	log.Fatal(err)
}
members := uplink.MembersStateFromJSON(kept.Get("members"), space.Owner, space.ChatRoom())
chat, err := uplink.OpenChat(ctx, hub, space, "Admin", uplink.WithMembers(members))
if err != nil {
	log.Fatal(err)
}
save := func() { // after every change: it holds the space's keys
	state := uplink.Obj{{Key: "space", Value: kept.Get("space")}, {Key: "members", Value: chat.MembersState()}}
	os.WriteFile("acme-pro.json", uplink.JSON(state), 0o600)
}
```

```dart
final hub = await Hub.connect('wss://satellite.im/hub', keys, 'backend');
final chat = await SpaceChat.open(
  hub,
  space,
  'Admin',
  members: MembersState.fromJson(kept['members'], space.owner, space.chatRoom),
);
// After every change: it holds the space's keys.
void save() =>
    File('acme-pro.json').writeAsStringSync(jsonEncode({'space': kept['space'], 'members': chat.membersState}));
```

| `MembersAdmin` | What it does |
| --- | --- |
| `MembersAdmin.open({ url, keys, space, state })` | Signs in and opens the space, from the state kept last time. Or pass `hub`, one already signed in. Its device is `backend` unless you name another. |
| `addMember(key)`, `addMembers(keys)` | Lets them in, as one signed update, and sends each an invite. |
| `removeMember(id)`, `removeMembers(ids)` | Puts them out, as one update and one new epoch. |
| `members()` | The members, or none until the whole list is here. |
| `setHistoryPolicy(policy)` | What newcomers are given from now on. |
| `rotate()` | Starts a new epoch now. |
| `tick()` | Starts one where the policy is `lastDays` and the current one is a day old. Answers whether it did. |
| `state()` | What to keep and pass back as `state`. |
| `close()` | Closes the chat and the connection. |

## Renewals in bulk

```ts
if (subscribed.length) admin.addMembers(subscribed); // one signed update; each gets an invite
const out = (admin.members() ?? []).filter((m) => lapsed.has(m.key)).map((m) => m.id);
for (let i = 0; i < out.length; i += 1000) admin.removeMembers(out.slice(i, i + 1000)); // 1,000 an update
save(); // after every change: it holds the space's keys
```

```rust
if !subscribed.is_empty() {
    chat.add_members(&subscribed)?; // one signed update; each gets an invite
}
let out: Vec<String> = chat
    .members()
    .unwrap_or_default()
    .into_iter()
    .filter(|m| lapsed.contains(&m.key))
    .map(|m| m.id)
    .collect();
for lot in out.chunks(1000) {
    chat.remove_members(lot)?; // 1,000 an update
}
save(&kept, &chat);
```

```go
if len(subscribed) > 0 {
	chat.AddMembers(subscribed) // one signed update; each gets an invite
}
var out []string
for _, m := range chat.Members() {
	if lapsed[m.Key] {
		out = append(out, m.ID)
	}
}
for i := 0; i < len(out); i += 1000 {
	chat.RemoveMembers(out[i:min(i+1000, len(out))]) // 1,000 an update
}
save()
```

```dart
if (subscribed.isNotEmpty) chat.addMembers(subscribed); // one signed update; each gets an invite
final out = [
  for (final m in chat.members ?? <Member>[])
    if (lapsed.contains(m.key)) m.id,
];
for (var i = 0; i < out.length; i += 1000) {
  chat.removeMembers(out.sublist(i, i + 1000 < out.length ? i + 1000 : out.length)); // 1,000 an update
}
save();
```

Run it when your billing does: everyone who subscribed in one update, and everyone who lapsed in another. Look up ids by key in `members`. A key already on the list is passed over, as is an id that isn't. Removals go 1,000 to an update, each one a new epoch. Keep the state after.

## A new key each day

```ts
admin.setHistoryPolicy({ lastDays: 30 });
setInterval(() => admin.tick() && save(), 60 * 60 * 1000); // under lastDays, a new key once a day
```

```rust
chat.set_history_policy(HistoryPolicy::LastDays(30))?;
let mut hourly = tokio::time::interval(Duration::from_secs(60 * 60));
loop {
    hourly.tick().await;
    if chat.tick(now_ms(), None)? {
        save(&kept, &chat); // under LastDays, a new key once a day
    }
}
```

```go
chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "lastDays", Days: 30})
for range time.Tick(time.Hour) {
	if rotated, _ := chat.Tick(uint64(time.Now().UnixMilli()), uplink.DayMs); rotated {
		save() // under lastDays, a new key once a day
	}
}
```

```dart
chat.setHistoryPolicy(HistoryPolicy.lastDays(30));
Timer.periodic(const Duration(hours: 1), (_) {
  if (chat.tick(DateTime.now().millisecondsSinceEpoch)) save(); // under lastDays, a new key once a day
});
```

Under `lastDays`, call `tick` every hour or so: it starts a new epoch once the current one is a day old, so a newcomer's window is at most a day wider than the policy says. It does nothing under the other policies. In Rust, Go and Dart it takes the time now, and how old an epoch may get (a day where Rust's is `None` and Dart's is left out; Go's is `uplink.DayMs`).

## What the relay must do

The libraries keep what is said sealed from anyone not on the list. Keeping a removed member out of the room itself is the relay's work, and `PROTOCOL.md` in the SDK says what it must do. It is not yet built in Uplink's relay (`uplink-relay`):

1. **The room.** A members-only space's room on the hub is made from its seed and its owner's key, so nobody else can open it first. A join says so, and the hub checks it, and from then on treats the room as members-only.
2. **The list.** The hub takes a newer list, and its pages, by the same rules every library holds to, and keeps the newest.
3. **Admission.** It lets into the room only the owner and those on the list, and answers anyone else "not a member".
4. **Putting out.** On taking a list, it puts out every connection in the room that isn't on it, and takes no packet into the room from them.
5. **Saying so.** It answers a members-only join with `mo: true`.

`relayChecksMembers` (`relay_checks_members()` in Rust, `RelayChecksMembers()` in Go) says whether the relay answered so. Each rule it needs is a plain function in every library, the Dart one among them, which the relay can call.

## What holds without it

Until the relay checks the list, a removed member can stay in the room and be handed what is said there, but can open nothing sealed after their removal: no message, reply, reaction or push hint. What they still can do: read the list (who is on it by key, and when each joined), since the list is sealed only with the seed they were given, and say packets that nobody's app takes.

## Push notifications

In a members-only space a chat's push keys come from the newest epoch's key, not the seed. When the key changes, a device registered for pushes moves its registration to the new scope by itself, and a removed device can't open a hint said after ([Push notifications](https://uplinkmessenger.com/docs/sdk/push/#members-only)).

## What it doesn't do

- Whoever was removed keeps what they could read before, and so does the relay where it keeps packets, sealed.
- Nothing stops a member from handing on a key, or the words.
- A list holds 20,000 members at most.
- The Uplink app can't open one yet.

---

This page on the web: https://uplinkmessenger.com/docs/sdk/members-only/
