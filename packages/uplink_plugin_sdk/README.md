# Uplink Flutter plugin SDK

Use this package for reviewed Flutter code built into an Uplink distribution. The [DraftSize example](example/draft_size.dart) implements a composer action with only the SDK import. For installable files use the [portable author kit](https://github.com/UplinkMessenger/plugin-kit) instead.

1. Depend on `uplink_plugin_sdk` by path in the Uplink checkout. Import `package:uplink_plugin_sdk/uplink_plugin_sdk.dart`.
2. Extend `UplinkPlugin`. Set a stable lowercase ID and name and implement `description`. The default is opt-in, device scope, and a home in Plugins. The constructor also accepts `home`, `settingsOrder`, `requirements`, `onByDefault`, `shelf` and `scopes`.
3. Override the hooks you need. `Slots` lists the 18 action and widget slots and their typed contexts. The host also runs classifiers, list sections, incoming rules, text renderers and settings. Keep hook construction cheap and put user effects inside callbacks. Check `PluginSession.deviceActive` after asynchronous work in a device action.
4. Import the entry point in [bundled.dart](../../lib/plugins/bundled.dart) and add its instance to `shippedPlugins`. Earlier classifiers have priority. Check store eligibility, reserved names, platform requirements and consent. Run `flutter test test/plugins/plugin_kit_lists_test.dart test/plugins/plugin_release_test.dart` and review intentional inventory changes.

The package exposes the app's trusted plugin interface. Treat implementations as application code during review. Downloaded files cannot instantiate their own Flutter classes. See the [architecture and migration guide](../../docs/plugin-guides/plugin-sdk.md).

## Username marketplace

Use the [typed interface](lib/username_marketplace.dart) with a host injected into the [example](example/username_marketplace.dart). You can exercise the flow with a fake implementation. Live requests require a reviewed host integration. See [Building a username marketplace](../../docs/plugin-guides/username-marketplace.md) for the host requirements and the portable search handoff.

## Bulk premium registration

Inject a separately granted [UsernameRegistrations](lib/username_marketplace.dart) into [RegistrationExample](example/username_marketplace.dart) to prepare up to 32 names, open one native review and track each mint. A lookup grant does not include registration. [The integration guide](../../docs/plugin-guides/username-marketplace.md#bulk-registration) also covers local TypeScript automation.

## Batch checkout and listings

Reviewed Flutter integrations can request two more optional services. Use `UsernameBatches` for one explicitly approved transaction at a time and `UsernameMarketFeed` for active listings, finalized activity and sale splits. The [directory adapter](../../lib/plugins/username_market_directory.dart) connects to the official relay index and checks the finalized checkpoint with two Monad providers. An optional `UsernameTokenFeed` grant exposes activity by public key, including names whose holders have kept the spelling private. The host controls permissions, publication and native checkout. Registration stays disabled until the companion is deployed and verified. The [offline example](example/username_marketplace_demo.dart) shows a gift, a skipped name, a refund and a second quote. From an Uplink checkout with dependencies installed, run

```sh
dart --packages=.dart_tool/package_config.json packages/uplink_plugin_sdk/example/username_marketplace_demo.dart
```
