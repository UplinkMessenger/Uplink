# 17. The SDK's shape: layers, keys and the hub

The Uplink SDK is one public repository holding a written protocol, four libraries that speak it, a command line, a web component with a dashboard, and files of test vectors that bind them all together.[^1] This chapter lays out those layers, then covers the two things every program built on Uplink needs before it can say anything: a key, and a signed-in connection to a relay.

## The layers

```
                 +-------------------------------------------+
   on a page     |  web component         a dashboard        |
                 |  (a space's chat in    (a static page for |
                 |   one tag)              you to host)      |
                 +-------------------------------------------+
                                       | built on
                 +----------+-----------+----------+---------+
   in a program  |  Rust    |TypeScript |   Go     |  Dart / |
                 |  core    | (browser, |          | Flutter |
                 |  (refer- |  Node...) |          |         |
                 |   ence)  |           |          |         |
                 +----------+-----------+----------+---------+
                      |  held to, byte for byte
                      v
                 +-------------------------------------------+
                 |  PROTOCOL.md and the test vectors: keys,  |
                 |  names, signatures, sign-in, a space's    |
                 |  room/token/key, sealed and signed        |
                 |  packets, rosters, feeds, cards, the      |
                 |  automod, threads, reactions, pins,       |
                 |  groups, member lists, push hints, and    |
                 |  what must be refused                     |
                 +-------------------------------------------+
   from a shell     command line (built on the Rust core)
```

| Layer | What it is | Built on |
|---|---|---|
| Rust core | The reference implementation of the protocol: identity, the relay's hub, spaces, the chat, rosters, cards, the automod, member lists, groups and push hints | The RustCrypto crates for P-256, SHA-256, HMAC and AES-GCM; Tokio for networking |
| TypeScript library | The same protocol for browsers, Node 22 and later, Deno and Bun | The audited `@noble` cryptography libraries |
| Go library | The same, for Go services | Go's standard library cryptography |
| Dart library | The same, for Dart and Flutter (the web too) | The cryptography library the app itself uses |
| Command line | Make a space, write in it, moderate it and keep it, with no code of your own | The Rust core |
| Web component and dashboard | A space's chat on any web page, and a static page for its owner to host. The dashboard Uplink itself offers is now Uplink Admin, an app of its own | The TypeScript library |
| Protocol | `PROTOCOL.md`: the rules a space's chat is read by, in words, the same for every library | Held by the vectors |
| Test vectors | Fixed inputs, the exact bytes every library must produce from them, and what every library must refuse | The core's and the pushes' are written by the Rust core; the rest by scripts beside the TypeScript library |

> **Why it's built this way.** Each language has a native library rather than a thin wrapper around the Rust core. A Go service gets a Go library with Go's own idioms and no foreign code to ship; a web page gets plain JavaScript with no WebAssembly. The price is four implementations of the same protocol, which is why the vectors exist: they turn "four libraries that agree" from a hope into a test.

> **Architecture.** The SDK talks to the same relays, the same rooms and the same wire format as the app. A message a bot writes with the Go library is opened by a phone running Uplink, and the other way round. There is no separate "developer" network.

### What it covers today

The SDK does spaces: making them, joining them from a link or, for a members-only space, from an invite to your key, and their chat (messages, replies, comments three levels deep, reactions, pinned messages, comments turned off, edits, deletions, typing, presence). It does their signed roles and moderation, the automod, cards in messages, members-only spaces whose keys turn when someone is removed, groups made of channels with a public profile, and the device's side of push notifications. It does not yet do calls, files, direct messages or a whole circle at once, and the relay's side of pushes and of members-only spaces is specified but not built; the last chapter of this part lists what is planned.[^2]

## Keys: identity for an app or a bot

### There is no account

On Uplink a key *is* an identity. There is nothing to register and no server that knows who you are. Whoever holds a key is that name, on every relay. For a platform this means its identity is something it generates and keeps, not something it is issued.

A key is an ECDSA key pair on the NIST P-256 curve, the same as the app's. Three things come from it:

| What | Size | Where it shows |
|---|---|---|
| The secret (the scalar) | 32 bytes, written as 64 hex digits | Nowhere. It is all there is to the key: save it and the same identity loads anywhere |
| The public key | 33 bytes compressed, 66 hex digits | In a space's link, naming the space's owner, and in a member list, naming each member |
| The id | The first 16 bytes of the SHA-256 of the public key, 32 hex digits | Everywhere others see you: who wrote a message, who is here, who holds which role, who is banned |

Signatures are ECDSA over SHA-256, written as 64 raw bytes (r then s), and deterministic as RFC 6979 makes them, which is what lets the test vectors pin exact signature bytes.[^3] A key signs more than its way in to a relay: a library signs every message, edit, deletion, kick, reaction, pin list and comment switch with it, and every roster, automod rule, member list, channel list, group profile and push hint. Keys are read strictly, and the same way in every library: a secret is exactly 64 hex digits and a number on the curve, and a public key is 33 bytes starting `02` or `03`.

> **Key idea.** The id is a hash of the public key, so anyone can check that a public key belongs to an id without asking anyone. This is what lets every reader verify a roster on its own: the space's link carries the owner's public key, and a roster's signer carries theirs.

### Which key for what

A platform normally holds more than one key, each with a different job and a different home.

| Key | Lives | Does |
|---|---|---|
| The owner's | Offline, or in a secret store few people can reach | Owns the space. Signs rosters and is the only key that can name admins |
| A bot's or a server's | On the server that runs it | Speaks in the space. Made an admin by the owner when it needs to moderate |
| A person's | Their own device or browser | Who they are. Made by the app, or by the web component in their browser. Never on your server |

> **Tip.** Generate the owner's key once, on your own computer, and never put it on a server. `uplink new "Acme Lobby" --key-file acme.key` writes it to a file only you can read, instead of printing it. Give each bot a key of its own and have the owner make that key an admin. If the bot's key leaks, the owner takes its admin away with one signed roster; if the owner's key leaked, there would be no one above it to undo the damage.

> **Careful.** A lost key is gone. No relay ever sees a secret, so nobody, Uplink included, can reset or recover one. Lose the owner's key and nobody can name admins in its spaces again; leak it and someone else can.

## The hub: one connection for everything

A relay exposes a single WebSocket endpoint called the hub. A program opens one connection, signs in once with its key, and carries every space it uses over that connection. Part Three covers the relay protocol in full; here is what an SDK program sees of it.

### Signing in

```
  program                                   relay's hub
     |  ---- open WebSocket ------------------->  |
     |  <--- hello: a fresh random number,        |
     |       and what the hub supports  --------  |
     |                                            |
     |  sign( "ghost-hub v2 " + length of host    |   bound to
     |        + host + number )                   |   the host
     |                                            |
     |  ---- id, public key, signature, device -> |
     |  <--- ok, the hub's clock, how many        |
     |       packets were held for this id -----  |
```

1. The hub speaks first, with a random challenge made for this connection.
2. The program signs it, together with the host name it connected to (lower case, with the port only when it is not the scheme's default), so a signature made for one relay is no use at another. The number must be at least 16 bytes.
3. The program sends its id, its public key, the signature and a device name.
4. The hub checks that the public key hashes to the id and that the signature verifies, and answers. The secret never leaves the program.

This is the second form of the sign-in, v2. The first, `ghost-hub v1` and the number, names no host. A library refuses a hub that offers only v1, and refuses `ws://` to any machine but its own, unless the program asks for either by name: `{ allowV1: true }` and `{ allowInsecure: true }` in TypeScript, and the same two options in each other library and on the command line.

The device name is a label of the program's choosing, up to 64 characters (`lobby-bot`, a server's name). One id may be signed in from up to eight devices at once, so a bot can run in more than one place.[^4]

### What travels over it

Everything after sign-in is either a small JSON control frame (join a room, leave it, watch who comes and goes, look up a username, and, where the relay takes them, hand it a member list or register for pushes) or a binary frame whose first byte says what it is.

| Frame | Carries |
|---|---|
| To one person | A sealed packet for every device of an id; held while they are away |
| To a room | A sealed packet for everyone else in a room |
| To a room, kept | The same, and the relay also keeps it for whoever joins later |
| A reaction | A small packet (512 bytes at most) in a room |
| To one in a room | A packet for one id's devices alone, where the hub supports it |

A packet is at most 64 KB on the relay. The SDK keeps one message, as written, under 48,000 bytes so that it fits sealed in one packet with room to spare.[^5]

> **Architecture.** The relay never decides anything about a space's chat. It routes packets to rooms, keeps the newest kept packets, and says who came and went. Who may write, who is banned, what a message says: all of that is sealed and decided on each reader's own machine. The next chapter shows how.

### Staying connected

A connection can drop when a network changes or a relay restarts. When it does, the libraries report the close and its code, and the program connects again and reopens its spaces; it is handed what was said meanwhile. The SDK's own long-running tools wait a little longer after each failure (doubling up to a minute in the command line's keeper, up to 30 seconds with jitter in the web component).

One close code matters: **4409** means a newer connection took this one's place, because the same id connected again under the same device name or from a ninth device. Reconnecting would just push the other one out in turn, so the right response is to stop, or to connect under another device name. The web component treats 4409 as "opened somewhere else" and does not retry.

> **Tip.** Give each running copy of a bot its own device name. Two copies under one name will keep knocking each other off the hub with 4409.

### Which relay

Uplink's own relays are reached at `wss://satellite.im/hub` and act as one: a space on one is the same space on all. A space whose link names another relay lives there, and the libraries and the command line follow the link to that relay's hub. For testing, a relay runs on a developer's own computer and is reached at a local address; the SDK's live tests run that way.[^6] A relay offers the v2 sign-in once it has been told its own names, in the setting `GHOST_HUB_NAMES`; until then a library will not sign in to it without `allowV1`.

## In short

- The SDK is a Rust reference core, native TypeScript, Go and Dart libraries, a command line, and a web component, all speaking the app's own protocol on the app's own relays.
- Every library is held to one written protocol, byte for byte, by shared test vectors.
- A key is an identity: a P-256 pair whose id is a hash of its public key. There is no account, and no way to recover a lost key.
- Keep the owner's key offline; give each bot its own key and make it an admin.
- A program signs in to a relay's hub by signing a challenge bound to the host's name, then carries every space over that one connection. Close code 4409 means "replaced": stop, don't retry.

[^1]: github.com/UplinkMessenger/uplink-sdk, under the MIT licence. The guide and reference, with every example in each language, are in the developer docs under "Uplink SDK" (satellite.im/docs/sdk). The repository calls itself early work, built in the open.
[^2]: The packages are named `uplink-core` (Rust), `@uplinkmessenger/uplink-sdk` and `@uplinkmessenger/uplink-chat` (TypeScript and the web component), `github.com/UplinkMessenger/uplink-sdk/go` and `uplink_sdk` (Dart), with the command line as `uplink-cli`. Since 12 December 2026 the Rust packages are on crates.io, the Dart one on pub.dev, and the Go module is tagged. The two TypeScript packages aren't on npm yet and are built from the repository.
[^3]: A library need only make signatures that verify and verify the vectors' signatures; deterministic signing is what makes exact bytes reproducible, and the Rust core and the app both sign that way.
[^4]: A connection may also ask to be told when up to 500 ids come and go.
[^5]: A message's words are cut to 4,000 characters, as the app cuts them.
[^6]: The relay is its own public repository, uplink-relay. Part Four covers running one.
