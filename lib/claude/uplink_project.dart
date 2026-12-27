import 'package:uplink_core/uplink_core.dart' as core;

/// Reference material for both assistants. Keep it out of chat messages, file
/// captions and the instructions for tasks about other projects.
abstract final class UplinkProject {
  static bool mentionedIn(String text) => core.assistantProjectMentioned(text);

  static String guide({required bool push, required bool prs}) => core.assistantProjectGuide(push, prs);

  // The circle repair prompt includes this paragraph in a compile-time constant.
  static const plugins = '''
For Uplink plugins read docs/plugin-guides/plugin-sdk.md and https://uplinkmessenger.com/docs/build-a-plugin/. Check the kit in this checkout before choosing a module.
- Prefer an installable <id>.uplinkplugin JSON file in uplink-plugin/1. Start with dart packages/uplink_plugin_kit/bin/uplink_plugin.dart init mytool mytool.json or use the typed Dart builders in packages/uplink_plugin_kit/lib/sdk.dart. See docs/plugins/examples. Use a unique lowercase alphanumeric id starting with a letter (3–24 characters), a semantic version and accurate metadata.
- For a soundboard or a Spotify queue, use init with --template=sounds or --template=music, minApp 0.14.9 and call.controls. Keep sharing under user control. Each person enables the file and a circle admin grants its exact digest.
- Pick one module. rules.tool runs typed expressions on its own local fields and state. Request ui.tool and copy only if a button copies. rules.messages needs sms.read for eligible incoming texts. Use phrase rules, computed tags and ui.card for attributed details. Respect the sign-in code and contact checks in lib/plugins/pack/format.dart. rules.form uses only write for a previewed Slack or Discord draft. The user sends it. No arbitrary native code or network access.
- Legacy ghost-plugin/1 text packs and ghost-plugin/2 forms remain supported. Use the migrate command on a copy and bump the version before review. Keep scoped typing effects on ghost-plugin/3 and the three reserved built-in declarations on ghost-plugin/4.
- Run dart packages/uplink_plugin_kit/bin/uplink_plugin.dart check <manifest.json> and use build <manifest.json> <id>.uplinkplugin for canonical bytes. Check errors, warnings, positive and negative samples and permissions. Load the file in Settings › Developer › Plugins in development and use Try it. For publication add --submission, check icon, developer and support, and explain Plugins › Submit a plugin. Leave submission to the user.
- The relay validates the portable envelope. The kit and reviewing and installing apps validate module behavior. Adding a plugin with supported capabilities needs no relay edits.
- Trusted Flutter code extends UplinkPlugin from package:uplink_plugin_sdk/uplink_plugin_sdk.dart. Declare its settings destination, scope, defaults and requirements in the constructor. Register in shippedPlugins in lib/plugins/bundled.dart and check lib/store_build.dart and reserved names in the kit. Run test/plugins/plugin_kit_lists_test.dart and test/plugins/plugin_release_test.dart. For intentional catalog changes regenerate with flutter test --dart-define=UPDATE_PLUGIN_CATALOG=true test/plugins/plugin_release_test.dart and review docs/plugin-guides/plugin-catalog.md.
''';
}
