# Packages

Dart packages the app is built from. The app imports them by name, and they never import the app.

| Package | What it is |
| --- | --- |
| [glacier](https://github.com/UplinkMessenger/glacier-flutter) | The UI kit: colors, type, spacing and basic controls |
| [uplink_icons](https://github.com/UplinkMessenger/icons) | The icons |
| [uplink_crypto](crypto/) | Message sealing, keys and account cryptography, over [the core](../docs/development/rust-core.md) |
| [uplink_routes](https://github.com/UplinkMessenger/routes) | The interface every route meets, and the routes that need no internet |
| [uplink_voice](https://github.com/UplinkMessenger/voice) | The engine behind calls |
| [uplink_plugin_kit](https://github.com/UplinkMessenger/plugin-kit) | The format of installable plugins, and its checks. No Flutter |
| [uplink_plugin_sdk](uplink_plugin_sdk/) | For reviewed Flutter plugins built into the app |

All but `uplink_crypto` and `uplink_plugin_sdk` are [repositories of their own](../docs/development/repos.md#parts-pinned-from-their-own-repositories), each pinned here at one commit. `make bootstrap` fetches them.

The relay server is a package too, in [services/relay](https://github.com/UplinkMessenger/relay), because the app can host one.
