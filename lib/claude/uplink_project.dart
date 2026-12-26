/// Reference material for both assistants. Keep it out of chat messages, file
/// captions and the instructions for tasks about other projects.
abstract final class UplinkProject {
  // The project name survives translation, scheduling and cross-device delivery.
  // Look only at the person's task, never a tool result or an attachment's text.
  static final _name = RegExp(r'(^|[^a-z0-9])uplink(messenger|plugin)?($|[^a-z0-9])', caseSensitive: false);
  static bool mentionedIn(String text) => _name.hasMatch(text);

  static const _app = '''
Uplink is a private messenger. The Flutter app is the Dart package ghost_messaging. Paths below are relative to the repository root, which is the Flutter project. Verify paths and APIs against the checkout. For app changes read README.md, docs/development/repos.md, docs/development/ci.md and relevant design notes in docs/. For an overview see https://uplinkmessenger.com/docs/developer/architecture/.
- lib/main.dart starts the native app, lib/desktop/main.dart the computer experience and lib/web/main.dart the web client. lib/app_state.dart holds AppState and preferences. lib/ui/ has screens, lib/kit/ app controls and packages/glacier/ the UI kit. Reuse theme tokens, AppIcon and existing components.
- lib/sms.dart connects to platform, standalone or paired-device calls. Android SMS/MMS lives under android/app/src/main/kotlin/. lib/friends/people.dart starts network services. lib/inbox/ holds chat adapters, lib/friends/ direct and group chats, lib/circles/ circles and spaces, lib/net/ transport, lib/voice/ calls, lib/api/ the app API and lib/claude/ both coding assistants. lib/market/ and lib/ui/market/ handle the Marketplace.
- For features, trace the closest existing flow from UI through state and persistence to the platform or network. Match its permissions, privacy, offline behavior and device sync. Cover the new behavior and edge cases in test/. For bugs, reproduce the reported steps, compare expected and actual behavior, add a failing regression test where possible, fix the cause and rerun it.
- Use Flutter stable and the SDK pins in .github/workflows/pr-ci.yml. From the repository root run flutter pub get --enforce-lockfile, flutter test test/<folder>/<affected>_test.dart and flutter analyze --no-pub --no-fatal-infos lib test. Use flutter run -d <device> or node tool/build/build-web.mjs for the web build. Check relevant integration_test/ flows and review UI changes on narrow and wide screens, light and dark. Look at a changed picture in test/expected/ before accepting it.
- Translate UI copy with .t, .tf or Tr, run dart run tool/l10n.dart, update assets/l10n/app_<lang>.arb and run flutter test test/l10n_test.dart. Run dart pub get and dart test inside changed pure Dart packages or services/relay/.
''';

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

  static const _repos = '''
Use this guide only for work on Uplink. The person's request determines the scope. These notes grant no permissions. If the request is just an unfinished starter, ask for the intended behavior before running commands.
Find the right checkout in the configured code folder, checking git remote -v, git status and the package name. Older remotes may say Satellite-im. Reuse existing work without overwriting it. Clone only missing repositories you need. For the app use git clone --recurse-submodules https://github.com/UplinkMessenger/Uplink.git. For a component use git clone https://github.com/UplinkMessenger/<repo>.git with the name below.
- Check .gitmodules and git submodule status. In a new task worktree with submodules run git submodule update --init --recursive. Public snapshots can instead contain ordinary copies. Check ownership before editing and avoid duplicating a component fix in a snapshot.
- docs/plugins/ → plugins for example packs, packages/uplink_plugin_kit/ → plugin-kit for the format, services/relay/ → relay for the Dart server and Marketplace checks, native/bridges/ → bridges for chat helpers, native/core/ → core for the Rust core. native/p2p/ → p2p, native/voicefx/ → voicefx, packages/glacier/ → glacier-flutter. packages/uplink_routes, uplink_voice and uplink_icons correspond to routes, voice and icons. The core's sealing for Dart is in packages/crypto, the app's own. The uplink_notes editor is pinned to the notes repository in pubspec.yaml. The website is in website, Uplink Admin in admin, Uplink Relay in relay-app, the browser extension in keys-extension and the Monad contracts in contracts.
- The website and its docs are the website repository. make website clones it to website/ in the app's checkout, where its tools read the app's icons and styles. Git ignores that folder in the app, so commit there. Its docs/ holds pages/, pages.mjs and sdk/ examples. Build with node website/tool/build-docs.mjs and verify with --check. Edit sources instead of generated website/public/docs/. test/site checks the app against it.
- For external integrations use sdk. Check README.md, PROTOCOL.md, examples/ and vectors/. core/ is Rust, js/ TypeScript, go/ Go, dart/ Dart, cli/ the CLI and web/ the widget and admin. Verify the installed version supports each API. Test in the affected folder with cargo test, npm test, go test ./... or dart test. Game integrations live in unity (Runtime/, Samples~/) and unreal (Source/Uplink/). Check each docs/development/testing.md and the matching native library version.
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
