# Install the Uplink chat SDK

> Choose the right package for your language, check which examples match its version and run a chat against a local relay.

To add a ready-made chat room to a website, use the [HTML widget](https://uplinkmessenger.com/docs/sdk/web/) with its pinned script. No npm install is needed. The [TypeScript library on npm](https://www.npmjs.com/package/@uplinkmessenger/uplink-sdk) is for a custom UI, bot or service.

Also available on [crates.io](https://crates.io/crates/uplink-core), [pub.dev](https://pub.dev/packages/uplink_sdk) and [pkg.go.dev](https://pkg.go.dev/github.com/UplinkMessenger/uplink-sdk/go).

## The library

```sh
npm install @uplinkmessenger/uplink-sdk@0.1.0
```

```rust
# Cargo.toml, or: cargo add uplink-core
[dependencies]
uplink-core = "0.1.1"
tokio = { version = "1", features = ["full"] }
```

```sh
go get github.com/UplinkMessenger/uplink-sdk/go@latest
```

```dart
# pubspec.yaml, or: dart pub add uplink_sdk (flutter pub add in a Flutter app)
dependencies:
  uplink_sdk: ^0.1.0
```

| Language | Needs | Then |
| --- | --- | --- |
| TypeScript | Node 22 or later (for its WebSocket), or a browser, Deno or Bun | `import { Keys, Space, Hub, SpaceChat } from '@uplinkmessenger/uplink-sdk'`. On an older Node, pass a WebSocket in: `Hub.connect(url, keys, device, { WebSocket })` with the `ws` package's. |
| Rust | A Tokio runtime | `use uplink_core::{Keys, Space, Hub, SpaceChat};` |
| Go | Go 1.26 | `import uplink "github.com/UplinkMessenger/uplink-sdk/go"` |
| Dart | Dart 3.5, or Flutter | `import 'package:uplink_sdk/uplink_sdk.dart';` |

## Which TypeScript version do I need?

The [first program](https://uplinkmessenger.com/docs/sdk/#hello) works with npm 0.1.0. That version lacks nested thread trees, comment controls, `chat.react`, `chat.pin`, `Space.createMembersOnly` and `chat.registerPush`. For the newer TypeScript examples, build this [SDK revision](https://github.com/UplinkMessenger/uplink-sdk/commit/27b49e1097b901e09adcc57489e8236d2aa3b76d) from your project directory.

```sh
git clone https://github.com/UplinkMessenger/uplink-sdk.git
git -C uplink-sdk checkout 27b49e1097b901e09adcc57489e8236d2aa3b76d
(cd uplink-sdk/js && npm ci && npm run build)
npm install ./uplink-sdk/js
```

Check [push delivery](https://uplinkmessenger.com/docs/sdk/push/) and [members-only access](https://uplinkmessenger.com/docs/sdk/members-only/) against your relay before deployment. The client library alone cannot enable those relay features.

## The command line

```sh
cargo install uplink-cli
```

That puts `uplink` on your path. [The command line](https://uplinkmessenger.com/docs/sdk/cli/) says what it does.

## A relay to try it against

Everything works against Uplink's own relays, `wss://satellite.im/hub`, with no account and nothing to sign up for: your key is your account. To test without touching them, run a relay on your own computer from [uplink-relay](https://github.com/UplinkMessenger/uplink-relay):

```sh
git clone https://github.com/UplinkMessenger/uplink-relay
cd uplink-relay && dart pub get
GHOST_HUB_NAMES=127.0.0.1:8787 dart bin/relay.dart --host 127.0.0.1 --port 8787
```

On macOS or Linux the command above enables host-bound sign-in. Connect to `ws://127.0.0.1:8787/hub` from the SDK or add `hub="ws://127.0.0.1:8787/hub"` to the widget on localhost. Match the exact host and port. For production, use HTTPS and a secure WebSocket. [Run your own relay](https://uplinkmessenger.com/docs/self-hosting/) covers running one for real.

## The examples on these pages

The multilingual examples live in [uplink-docs/sdk](https://github.com/UplinkMessenger/uplink-docs/tree/main/sdk). Run this command in the docs checkout to check them against SDK source.

```sh
node sdk/check.mjs ../uplink-sdk
```

---

This page on the web: https://uplinkmessenger.com/docs/sdk/install/
