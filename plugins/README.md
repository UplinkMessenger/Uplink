# Uplink's plugins

External plugins for [Uplink](https://uplinkmessenger.com) ship as JSON files with the `.uplinkplugin` extension. Uplink checks their rules, settings and declared permissions at load time.

| Folder | What it is |
| --- | --- |
| [Power Typing](power-typing/) | Visual effects pack for chat composers in the `ghost-plugin/3` format |
| `examples/` | Two complete packs to load in Developer mode, try, and make your own from (`examples/README.md`) |

Where the rest is:

- The format itself, in plain Dart: [uplink-plugin-kit](https://github.com/UplinkMessenger/uplink-plugin-kit).
- The other networks (Telegram, Signal, WhatsApp and the rest), which are plugins that run on helper programs:
  [uplink-bridges](https://github.com/UplinkMessenger/uplink-bridges).
- The plugins built into the app (the Marketplace's own shelves) are Dart compiled into it, in
  [Uplink](https://github.com/UplinkMessenger/Uplink)'s `lib/plugins`.
- The guide: Build a plugin, in Uplink's docs.

See the [visual plugin guide](../docs/plugin-effects.md) for the validator and packaging commands.

## Licence

The MIT License (`LICENSE`), as Uplink is.
