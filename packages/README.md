# Packages

Dart packages the app is built from. The app imports them by name, and they never import the app.

| Package | What it is |
| --- | --- |
| [glacier](glacier/) | The UI kit: colors, type, spacing and basic controls |
| [uplink_icons](uplink_icons/) | The icons |
| [uplink_crypto](uplink_crypto/) | Message sealing, keys and account cryptography. No Flutter |
| [uplink_routes](uplink_routes/) | The interface every route meets, and the routes that need no internet |
| [uplink_voice](uplink_voice/) | The engine behind calls |
| [uplink_plugin_kit](uplink_plugin_kit/) | The format of installable plugins, and its checks. No Flutter |
| [uplink_plugin_sdk](uplink_plugin_sdk/) | For reviewed Flutter plugins built into the app |

The relay server is a package too, in [services/relay](../services/relay/), because the app can host one.
