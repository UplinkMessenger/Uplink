<div align="center">
<a href="https://uplinkmessenger.com/tests/">
  <picture>
    <source media="(max-width: 650px)" srcset="https://raw.githubusercontent.com/UplinkMessenger/Uplink/readme-status/uplink-mobile.svg">
    <img width="100%" src="https://raw.githubusercontent.com/UplinkMessenger/Uplink/readme-status/uplink.svg" alt="Uplink — Talk freely with the people you love. Open the latest end-to-end test results by suite.">
  </picture>
</a>

## CI status

[![Uplink](https://uplinkmessenger.com/ci-badges/uplink.svg)](https://github.com/UplinkMessenger/Uplink/actions/workflows/pr-ci.yml?query=branch%3Amain) &nbsp; [![Live relays](https://uplinkmessenger.com/ci-badges/live-relays.svg)](https://github.com/UplinkMessenger/Uplink/actions/workflows/live-relays.yml?query=branch%3Amain)

<details>
<summary>19 more workflows and test details</summary>

[CI guide](docs/development/ci.md) · [All E2E cases](tool/ci/live_cases.json) · [Live results](https://uplinkmessenger.com/tests/)

[![Docs](https://uplinkmessenger.com/ci-badges/docs.svg)](https://github.com/UplinkMessenger/docs/actions/workflows/ci.yml?query=branch%3Amain) [![Keys extension](https://uplinkmessenger.com/ci-badges/keys-extension.svg)](https://github.com/UplinkMessenger/keys-extension/actions/workflows/check.yml?query=branch%3Amain)

[![SDK](https://uplinkmessenger.com/ci-badges/sdk.svg)](https://github.com/UplinkMessenger/sdk/actions/workflows/test.yml?query=branch%3Amain) [![Unity](https://uplinkmessenger.com/ci-badges/unity.svg)](https://github.com/UplinkMessenger/unity/actions/workflows/ci.yml?query=branch%3Amain) [![Unreal](https://uplinkmessenger.com/ci-badges/unreal.svg)](https://github.com/UplinkMessenger/unreal/actions/workflows/ci.yml?query=branch%3Amain)

[![Core](https://uplinkmessenger.com/ci-badges/core.svg)](https://github.com/UplinkMessenger/core/actions/workflows/test.yml?query=branch%3Amain) [![Relay](https://uplinkmessenger.com/ci-badges/relay.svg)](https://github.com/UplinkMessenger/relay/actions/workflows/tests.yml?query=branch%3Amain) [![P2P](https://uplinkmessenger.com/ci-badges/p2p.svg)](https://github.com/UplinkMessenger/p2p/actions/workflows/test.yml?query=branch%3Amain) [![Routes](https://uplinkmessenger.com/ci-badges/routes.svg)](https://github.com/UplinkMessenger/routes/actions/workflows/test.yml?query=branch%3Amain) [![Crypto](https://uplinkmessenger.com/ci-badges/crypto.svg)](https://github.com/UplinkMessenger/crypto/actions/workflows/test.yml?query=branch%3Amain) [![Bridges](https://uplinkmessenger.com/ci-badges/bridges.svg)](https://github.com/UplinkMessenger/bridges/actions/workflows/check.yml?query=branch%3Amain)

[![Glacier](https://uplinkmessenger.com/ci-badges/glacier-flutter.svg)](https://github.com/UplinkMessenger/glacier-flutter/actions/workflows/test.yml?query=branch%3Amain) [![Icons](https://uplinkmessenger.com/ci-badges/icons.svg)](https://github.com/UplinkMessenger/icons/actions/workflows/test.yml?query=branch%3Amain) [![Notes](https://uplinkmessenger.com/ci-badges/notes.svg)](https://github.com/UplinkMessenger/notes/actions/workflows/test.yml?query=branch%3Amain) [![Voice](https://uplinkmessenger.com/ci-badges/voice.svg)](https://github.com/UplinkMessenger/voice/actions/workflows/test.yml?query=branch%3Amain) [![Voice FX](https://uplinkmessenger.com/ci-badges/voicefx.svg)](https://github.com/UplinkMessenger/voicefx/actions/workflows/test.yml?query=branch%3Amain)

[![Plugin kit](https://uplinkmessenger.com/ci-badges/plugin-kit.svg)](https://github.com/UplinkMessenger/plugin-kit/actions/workflows/test.yml?query=branch%3Amain) [![Plugin examples](https://uplinkmessenger.com/ci-badges/plugins.svg)](https://github.com/UplinkMessenger/plugins/actions/workflows/ci.yml?query=branch%3Amain) [![Team plugins](https://uplinkmessenger.com/ci-badges/team-plugins.svg)](https://github.com/UplinkMessenger/team-plugins/actions/workflows/check.yml?query=branch%3Amain)

</details>
</div>

<p align="center">
  <strong>Uplink is an open-source messenger for private chats, group calls and shared files.</strong><br>
  <a href="https://uplinkmessenger.com/download/"><b>Download</b></a> &nbsp; · &nbsp;
  <a href="https://satellite.im/app/"><b>Open in browser</b></a> &nbsp; · &nbsp;
  <a href="https://uplinkmessenger.com/docs/"><b>Docs</b></a>
</p>

## Get Uplink

Try the alpha on Android, macOS, Windows, Linux or the web. [Pick a username](https://uplinkmessenger.com/docs/first-run/) and go to **Contacts → Add a friend**. [Create a Circle](https://uplinkmessenger.com/docs/circles/) to give your group a place to talk and share files.

You can also [connect your existing chats](https://uplinkmessenger.com/docs/networks/) on supported devices. Uplink encrypts its own chats and calls end to end. Linked apps and carrier texts follow [their own privacy rules](https://uplinkmessenger.com/docs/privacy/).

## Uplink in Orbit

<p align="center">
  <a href=".github/readme/orbit-circle.webp"><img align="top" width="75%" src=".github/readme/orbit-circle.webp" alt="Friends planning a cabin weekend in the After Hours Circle, sharing an illustrated invitation and reacting in Uplink on desktop"></a><a href=".github/readme/orbit-voice.webp"><img align="top" width="24%" src=".github/readme/orbit-voice.webp" alt="Five friends in the Fireside voice room on mobile"></a>
  <br><sub>The Orbit theme on desktop and mobile with sample conversations. Open either screenshot for a closer look.</sub>
</p>

## Build it

The repository root is the Flutter project. Run these targets there or use Flutter directly.

Use the [Flutter version pinned by CI](.github/workflows/pr-ci.yml). Connect a device or start an emulator, then run these commands from the project root.

```sh
make doctor
make bootstrap
make run
```

After bootstrap, use `make check AREA=chat` for a focused test run. Other areas are `settings`, `files`, `plugins`, `inbox`, `desktop` and `memory`. These targets work without the website. The plugin checks fetch the pinned examples on first use.

On Linux, `make dev` starts a loopback relay and a fresh desktop profile in a private temporary directory. The console prints the profile, relay URL and process IDs. Quit Flutter with `q` to stop both. The temporary profile and relay data remain available for inspection. Use test accounts, since other integrations can still reach external services. Use separate worktrees for simultaneous Flutter builds.

To try smaller image caches and process-local glibc allocator settings, run `make dev LOW_MEMORY=1`. For a **release build using the regular desktop profile**, quit any existing instance and use `make run-low-memory`. The next normal launch uses the usual settings.

Bootstrap fetches the parts of the app that have [repositories of their own](docs/development/repos.md#parts-pinned-from-their-own-repositories). **make test** also fetches the [plugin examples](https://github.com/UplinkMessenger/plugins). The [website and its docs](https://github.com/UplinkMessenger/website) are a separate repository. To work on them, or to run the tests in `test/site`, clone it here with **make website**.

[Source layout](docs/development/repos.md) · [Run the tests](docs/development/testing.md) · [Build an installable plugin](https://uplinkmessenger.com/docs/build-a-plugin/)

<p align="center"><a href="https://uplinkmessenger.com/docs/"><img align="top" src=".github/readme/docs.webp" width="100%" alt="Explore the Uplink docs"></a><a href="https://uplinkmessenger.com/docs/developer/build/"><img align="top" src=".github/readme/build.webp" width="25%" alt="Build guide"></a><a href="docs/plugin-guides/plugin-sdk.md"><img align="top" src=".github/readme/plugins.webp" width="25%" alt="Plugins"></a><a href="https://uplinkmessenger.com/docs/sdk/"><img align="top" src=".github/readme/sdk.webp" width="25%" alt="Chat SDK"></a><a href="docs/network/self-hosting.md"><img align="top" src=".github/readme/relay.webp" width="25%" alt="Host a relay"></a></p>

Uplink and the Matrix helper use the [MIT License](LICENSE). Most [chat helpers](https://github.com/UplinkMessenger/bridges), including [WhatsApp](https://github.com/UplinkMessenger/bridges/blob/main/whatsapp/LICENSE), use AGPL-3.0. Third-party components retain their own licenses.
