# Spaces and links

> Make a space, the kinds there are, and the link that lets people in.

A space is a place to talk: a chat, and for some kinds a call or files beside it. Everything about it travels in its link, so making one needs no server: you make it in code, and it exists once someone joins it.

## Make a space

```ts
const space = Space.create('Acme Lobby', owner);
console.log(space.link); // https://satellite.im/join/#…: save it, and share it
```

```rust
let space = Space::create("Acme Lobby", Some(&owner));
println!("{}", space.link()); // https://satellite.im/join/#…: save it, and share it
```

```go
space := uplink.CreateSpace("Acme Lobby", owner)
fmt.Println(space.Link()) // https://satellite.im/join/#…: save it, and share it
```

```dart
final space = Space.create('Acme Lobby', owner);
print(space.link); // https://satellite.im/join/#…: save it, and share it
```

Made with your key, the space is owned by it: its roster is believed only when the owner, or an admin the owner named, signed it. Save the link: it is the only way back into the space, for you as for everyone.

## Kinds

```ts
const voice = Space.create('Acme Voice', owner).withKind('voice');
const ours = Space.create('Acme Lobby', owner).onRelay('relay.acme.example');
```

```rust
let voice = Space::create("Acme Voice", Some(&owner)).with_kind(SpaceKind::Voice);
let ours = Space::create("Acme Lobby", Some(&owner)).on_relay("relay.acme.example");
```

```go
voice := uplink.CreateSpace("Acme Voice", owner).WithKind(uplink.KindVoice)
ours := uplink.CreateSpace("Acme Lobby", owner).OnRelay("relay.acme.example")
```

```dart
final voice = Space.create('Acme Voice', owner).withKind(SpaceKind.voice);
final ours = Space.create('Acme Lobby', owner).onRelay('relay.acme.example');
```

| Kind | In the app | With the SDK today |
| --- | --- | --- |
| `text` (the default) | A chat. | The chat. |
| `voice` | A call, with a chat beside it. | The chat; muting in the call through the roster. |
| `files` | Shared files, with a chat beside them. | The chat. Its roles have `uploadFiles` and `manageFiles` too. |
| `open` | A floor people walk around on, hearing who is near. | The chat. |

## A members-only space has no link

TypeScript requires the [newer source build](https://uplinkmessenger.com/docs/sdk/install/#source) for `Space.createMembersOnly`. The method is missing from npm 0.1.0.

```ts
const paid = Space.createMembersOnly('Acme Pro', owner);
try {
  console.log(paid.link);
} catch (e) {
  console.log((e as Error).message); // a members-only space has no link: …
}
```

```rust
let paid = Space::create_members_only("Acme Pro", &owner);
println!("{}", paid.link().is_empty()); // true: a members-only space has no link
```

```go
paid := uplink.CreateMembersOnlySpace("Acme Pro", owner)
fmt.Println(paid.Link() == "") // true: a members-only space has no link
```

```dart
final paid = Space.createMembersOnly('Acme Pro', owner);
try {
  print(paid.link);
} on StateError catch (e) {
  print(e.message); // a members-only space has no link: …
}
```

A members-only space is read only by the people on its signed member list, and its owner lets each one in by their public key ([Members-only spaces](https://uplinkmessenger.com/docs/sdk/members-only/)). So it has no link to share. Asking for one is told so differently in each language:

| Language | Its link |
| --- | --- |
| TypeScript | Throws an `Error`: "a members-only space has no link". |
| Dart | Throws a `StateError` with the same words. |
| Rust | An empty string. |
| Go | An empty string. |

Check `membersOnly` (`members_only` in Rust, `MembersOnly` in Go) before asking for a link where a space may be either.

## Open a space from its link

```ts
const lobby = Space.fromLink(link);
console.log(lobby.name, lobby.kind, lobby.relay, lobby.ownerId);
```

```rust
let lobby = Space::from_link(&link)?;
println!("{} {:?} {:?} {:?}", lobby.name, lobby.kind, lobby.relay, lobby.owner_id());
```

```go
lobby, err := uplink.SpaceFromLink(link)
if err != nil {
	log.Fatal(err)
}
fmt.Println(lobby.Name, lobby.Kind, lobby.Relay, lobby.OwnerID())
```

```dart
final lobby = Space.fromLink(link);
print('${lobby.name} ${lobby.kind} ${lobby.relay} ${lobby.ownerId}');
```

Any space's link works, whether it was made with the SDK or shared from the app.

## What a link holds

```
https://satellite.im/join/#<seed>.<name>.<owner>.<kind>@<relay>
```

| Part | What it is |
| --- | --- |
| `seed` | The space's secret, in hex. The room on the relay, its token and the key that seals what is said are all made from it. |
| `name` | The space's name, base64url. |
| `owner` | The owner's public key, in hex. Left out of a space nobody owns. |
| `kind` | `text`, `files` or `open`; left out of a voice space. |
| `@relay` | Only on a space on another relay than Uplink's: its host. |

Everything is after the `#`, which a browser never sends to a server: opening the link tells the website nothing about the space. In a browser, the page lets a guest into the space's call and chat with no account; Uplink joins it in the app.

## On a relay of your own

`onRelay` names your own relay in the link, so the app and the libraries go there for this space rather than to Uplink's. [Run your own relay](https://uplinkmessenger.com/docs/self-hosting/) says how to run one; [Connecting](https://uplinkmessenger.com/docs/sdk/hub/#relay) says how to follow a link to its relay.

---

This page on the web: https://uplinkmessenger.com/docs/sdk/spaces/
