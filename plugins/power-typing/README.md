# Power Typing

Load [power-typing.uplinkplugin](power-typing.uplinkplugin) in **Settings → Developer → Plugins in development** on a build that supports visual packs. Try the sample field, review the access list and enable the plugin. Open any chat and type. Switch off either effect in Plugins or remove the pack to stop both.

The pack reacts to a typing signal. Uplink locates the caret and draws up to nine particles at normal intensity, with a 90 ms shake of the content below the title bar. The optional accent palette uses the current theme color. The pack cannot read text, inspect conversations, receive raw keyboard events, send messages or contact a server. Reduce Motion takes precedence.

The readable [manifest](manifest.json) and the canonical package describe the same plugin. The package is unsigned for local development. Marketplace submission supplies the publisher account and requires a separate review and approval.
