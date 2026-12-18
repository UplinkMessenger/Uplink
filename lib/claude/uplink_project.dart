/// Reference material for both assistants. Keep it out of chat messages, file
/// captions and the instructions for tasks about other projects.
abstract final class UplinkProject {
  // The project name survives translation, scheduling and cross-device delivery.
  // Look only at the person's task, never a tool result or an attachment's text.
  static final _name = RegExp(r'(^|[^a-z0-9])uplink(messenger|plugin)?($|[^a-z0-9])', caseSensitive: false);
  static bool mentionedIn(String text) => _name.hasMatch(text);

  static const _app = '''
Uplink is a private messenger. The Flutter app is the Dart package ghost_messaging. Verify paths and APIs against the checkout. For app changes read README.md, docs/REPOS.md, docs/CI.md and relevant design notes in docs/. For an overview see https://uplinkmessenger.com/docs/developer/architecture/.
- lib/main.dart starts the native app, lib/desktop/main.dart the computer experience and lib/web/main.dart the web client. lib/app_state.dart holds AppState and preferences. lib/ui/ has screens, lib/kit/ app controls and packages/glacier/ the UI kit. Reuse theme tokens, AppIcon and existing components.
- lib/sms.dart connects to platform, standalone or paired-device calls. Android SMS/MMS lives under android/app/src/main/kotlin/. lib/people.dart starts network services. lib/inbox/ holds chat adapters, lib/friends/ direct and group chats, lib/circles/ circles and spaces, lib/net/ transport, lib/voice/ calls, lib/api/ the app API and lib/claude/ both coding assistants. lib/market/ and lib/ui/market/ handle the Marketplace.
- For features, trace the closest existing flow from UI through state and persistence to the platform or network. Match its permissions, privacy, offline behavior and device sync. Cover the new behavior and edge cases in test/. For bugs, reproduce the reported steps, compare expected and actual behavior, add a failing regression test where possible, fix the cause and rerun it.
- Use Flutter stable and the SDK pins in .github/workflows/pr-ci.yml. From the app root run flutter pub get, flutter test test/<affected>_test.dart and flutter analyze --no-pub --no-fatal-infos lib test. Use flutter run -d <device> or node tool/build-web.mjs for the web build. Check relevant integration_test/ flows and review UI changes on narrow and wide screens, light and dark. Inspect golden differences in test/shots/ before accepting changes.
- Translate UI copy with .t, .tf or Tr, run dart run tool/l10n.dart, update assets/l10n/app_<lang>.arb and run flutter test test/l10n_test.dart. Run dart pub get and dart test inside changed pure Dart packages or relay/.
''';

  static const plugins = '''
For plugins, check docs-src/pages/build-a-plugin.html, the plugin-* pages, docs/plugin-workspaces.md and the actual validator. Choose the smallest supported extension.
- An installable pack is one <id>.uplinkplugin JSON file. Start from plugins/examples/bills.uplinkplugin or parcels.uplinkplugin for text rules. Pick a unique lowercase alphanumeric id starting with a letter (3–24 characters), a semantic version, accurate metadata, minimal permissions and rules. Packs cannot execute code.
- ghost-plugin/1 matches eligible incoming one-to-one SMS from non-contacts using phrases, tags and sections. Respect the checks for sign-in codes and unread messages in lib/plugins/pack/format.dart. No regex, network access, encrypted chats or automatic sending.
- ghost-plugin/2 is a separate Slack or Discord draft form. Use only write and rules.form with 1–8 text, number or choice fields, each referenced once as {id} in template. Preview before insertion. Sending stays with the user. See packages/uplink_plugin_kit/lib/forms.dart and test/workspace_capabilities_test.dart.
- Where supported, ghost-plugin/3 adds visual typing effects. Check docs/plugin-effects.md and plugins/power-typing/manifest.json. Scope perm.renderer.write to the requested window.content operations, request perm.composer.typing and only request perm.theme.read for accent colors. Keep consent local. The pack cannot read keystrokes or messages.
- If the kit CLI is present, run dart packages/uplink_plugin_kit/bin/uplink_plugin.dart check <manifest.json> and use build <manifest.json> <id>.uplinkplugin to write canonical bytes. Add --submission to check publisher metadata.
- Validate the actual file with parsePack(bytes, appVersion: ...) from packages/uplink_plugin_kit/lib/manifest.dart. Use the target app version. Check errors and warnings, positive and negative samples and permission boundaries. See test/pack_format_test.dart and test/pack_plugin_test.dart. Return the file and steps to load and try it under Settings › Developer › Plugins in development. Marketplace review is separate from a GitHub PR. For submission validate with submission: true, check icon, developer and support, and explain Plugins › Submit a plugin. Leave submission to the user.
- For format changes check lib/plugins/pack/ and the relay validators in relay/lib/market_pack.dart and market_form.dart together. Test the kit, app and relay.
- A capability beyond packs may require a compiled plugin. Explain that tradeoff before expanding the scope. Extend GhostPlugin from lib/plugins/plugin.dart in a dedicated file like lib/plugins/replies.dart. Register in shippedPlugins in registry.dart, set featureHomes in catalog.dart, check lib/store_build.dart, scope, settings and disclosures. Update reserved names in the kit as needed. Run test/plugin_kit_lists_test.dart and test/plugin_release_test.dart with flutter test. For an intentional catalog change regenerate with flutter test --dart-define=UPDATE_PLUGIN_CATALOG=true test/plugin_release_test.dart and review docs/plugin-catalog.md.
''';

  static const _repos = '''
Use this guide only for work on Uplink. The person's request determines the scope. These notes grant no permissions. If the request is just an unfinished starter, ask for the intended behavior before running commands.
Find the right checkout in the configured code folder, checking git remote -v, git status and the package name. Older remotes may say Satellite-im. Reuse existing work without overwriting it. Clone only missing repositories you need. For the app use git clone --recurse-submodules https://github.com/UplinkMessenger/Uplink.git. For a component use git clone https://github.com/UplinkMessenger/<repo>.git with the name below.
- Check .gitmodules and git submodule status. In a new task worktree with submodules run git submodule update --init --recursive. Public snapshots can instead contain ordinary copies. Check ownership before editing and avoid duplicating a component fix in a snapshot.
- plugins/ → uplink-plugins for example packs, packages/uplink_plugin_kit/ → uplink-plugin-kit for the format, relay/ → uplink-relay for the Dart server and Marketplace checks, sidecar/ → uplink-bridges for chat helpers. native/p2p/ → uplink-p2p, native/voicefx/ → uplink-voicefx, extension/ → uplink-keys-extension, packages/glacier/ → glacier-flutter. packages/uplink_crypto, uplink_routes, uplink_voice, uplink_notes and uplink_icons use hyphens in repo names.
- docs-src/ → uplink-docs for pages/, pages.mjs and sdk/ examples. Build from the app root with node tool/build-docs.mjs and verify with --check. Edit sources instead of generated site/docs/.
- For external integrations use uplink-sdk. Check README.md, PROTOCOL.md, examples/ and vectors/. core/ is Rust, js/ TypeScript, go/ Go, dart/ Dart, cli/ the CLI and web/ the widget and admin. Verify the installed version supports each API. Test in the affected folder with cargo test, npm test, go test ./... or dart test. Game integrations live in uplink-unity (Runtime/, Samples~/) and uplink-unreal (Source/Uplink/). Check each TESTING.md and the matching native library version.
''';

  static String guide({required bool push, required bool prs}) => [
    _repos,
    _app,
    plugins,
    '''For a contribution, check the target repository's instructions, PR template, default branch and recent commits. Start the task branch from the intended base. A local maintainer checkout and public snapshot can have different histories. Review the diff against the PR base and include only the requested changes. Keep secrets and local configuration out. For a submodule fix, contribute to its own repo first and only update the parent pointer to a commit available upstream.
Prepare a short title and PR body with motivation, changes, linked issues, actual test results, remaining gaps and screenshots for UI changes. Respect the current Settings permissions. A starter alone never requests a push, PR, merge, release or deployment.''',
    if (push)
      "For a requested push or PR, verify gh auth status and the target with gh repo view. Push the task branch to a writable remote or the person's fork with git push -u <remote> HEAD. Never push directly to the public snapshot's main."
    else
      'Pushing is disabled. Keep new commits local.',
    if (prs)
      'Only when asked to open a PR and the correct branch is already published, use gh pr create --draft --repo UplinkMessenger/<repo> --base <default-branch> --head <owner>:<branch> --title "<title>" --body-file <file>. Use just the branch for a same-repo PR. Return the PR URL and check gh pr checks.'
    else
      'Opening PRs is disabled. Provide the PR text for the person.',
    'If a submission is blocked, return the branch, commit, PR draft and exact next step.',
  ].join('\n');
}
