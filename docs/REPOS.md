# Uplink source layout

This checkout includes the source for local dependencies. Run **make bootstrap** at the root, then **make run**. Use **make run ARGS="-d macos"** to select a device.
The native entry point is [lib/main.dart](../apps/uplink/lib/main.dart). The [browser entry point](../apps/uplink/lib/web/main.dart)
uses the same Flutter package and the host page in [web](../apps/uplink/web/).

| Location | Purpose |
| --- | --- |
| [lib](../apps/uplink/lib/) | Application logic, screens in `ui/` and shared controls in `kit/` |
| [assets](../apps/uplink/assets/) and [shaders](../apps/uplink/shaders/) | Runtime files declared in [pubspec.yaml](../apps/uplink/pubspec.yaml) |
| [packages](../packages/) | Local Dart packages including Glacier, icons, crypto, routing, plugin APIs and voice |
| [Notes](https://github.com/UplinkMessenger/notes) | Markdown editor, merge library, renderer, fonts and editor tests, pinned in the [app manifest](../apps/uplink/pubspec.yaml) |
| [native](../native/) including [bridges](../native/bridges/) | Native libraries and network helpers, built by the scripts in [tool](../tool/) |
| [services/relay](../services/relay/) | Dart relay server, also used when hosting inside the app |
| [apps/admin](../apps/admin/) and [apps/relay](../apps/relay/) | Companion apps with separate dependency manifests |
| [apps/extension](../apps/extension/) | Browser extension and the dependency pin used to build the web client's Argon2 worker |
| [contracts](../contracts/) | Stardust contracts and deployment records used in compatibility tests |
| [docs/plugins](https://github.com/UplinkMessenger/plugins) | Pinned installable examples for the [plugin SDK](plugin-sdk.md) |
| [tool/build](../tool/build/) | Native bridge, client and relay build scripts |
| [tool/release](../tool/release/) | Packaging, release and deployment entry points |
| [tool/ci](../tool/ci/) | Workspace checks, status reporting and release tests |
| [apps/uplink/tool](../apps/uplink/tool/) | Dart tools that use the Flutter package and its tests |
| [tool/generators](../tool/generators/) | Icon, animation and sound generators |
| [tool/art](../tool/art/) | Source images and animation inputs for asset generators |
| [test](../apps/uplink/test/) and [integration_test](../apps/uplink/integration_test/) | Automated checks, fixtures and golden images. See [Testing](TESTING.md) |

Build native helpers from the repository root using the scripts under **tool/build**. Use **tool/release/release-helpers.mjs** for packaging. The source tree for each individual bridge is versioned by its Git tree ID, including its upstream README.

## Updating Notes

The [app screen](../apps/uplink/lib/ui/notes_screen.dart), [document storage](../apps/uplink/lib/notes/notes_doc.dart) and chat integrations stay here. Update the editor and its test fixtures in [UplinkMessenger/notes](https://github.com/UplinkMessenger/notes). Keep its math fork in the same revision. Each application overrides Glacier and Icons with the local UI packages.

1. After Notes passes its own tests, set the Git `ref` in `apps/uplink/pubspec.yaml` to the full reviewed commit. Refresh dependencies with `flutter pub get` in `apps/uplink`, `apps/admin`, `apps/relay` and `apps/relay/headless`. Commit all four lockfiles together.
2. Run `node --test tool/ci/badges.test.mjs` to verify the four clients agree. CI runs the editor suite on macOS against the local UI packages. In `apps/uplink`, run `flutter test --no-pub test/notes_doc_test.dart test/notes_row_test.dart test/notes_screen_test.dart test/chat_text_file_test.dart`.
3. A fresh cache needs Git access once. After bootstrap, verify `flutter pub get --offline --enforce-lockfile` in each client. To roll back a pin update, revert that manifest and lockfile change together and bootstrap again.

## Flutter imports

Import libraries from their owning package. For example, use `package:uplink_routes/carrier.dart` for `Carrier`.
Declare the package directly in each consuming app's `pubspec.yaml`. Keep platform selection inside the
package by importing its public entry point. App libraries that combine several APIs or add behavior can
still re-export those APIs.

Shared controls live in [lib/ui/common/](../apps/uplink/lib/ui/common/). Screens that combine controls can import
[common.dart](../apps/uplink/lib/ui/common.dart). Inside a component, import the individual files it uses to avoid
a dependency on unrelated screens. The [icon exports](../apps/uplink/lib/art/app_icon.dart) and
[settings kit](../apps/uplink/lib/kit/settings_kit.dart) follow the same pattern.

[Files](../apps/uplink/lib/files/files.dart) owns drive and space navigation, incoming shares and cache settings. The shell supplies routing, sidebar and search callbacks through `FilesHost`. Standalone pages use their own navigator and search field. Import [individual controls](../apps/uplink/lib/files/ui/) or the [chat upload contract](../apps/uplink/lib/files/chat_uploads.dart) directly when a screen is unnecessary.

The [chat module](../apps/uplink/lib/chat/chat.dart) groups conversation state, replies, mentions, scheduling and reactions. The [appearance module](../apps/uplink/lib/appearance/appearance.dart) groups themes, colors, custom CSS and backgrounds. Import the barrel from screens that use several components. Inside either module, import the files you need directly. The [source guards](../apps/uplink/test/source_guards_test.dart) check that these modules stay independent of screens.

Other features have entry points for [emoji](../apps/uplink/lib/emoji/emoji.dart),
[chat topics](../apps/uplink/lib/topics/topics.dart) and [summaries](../apps/uplink/lib/tldr.dart).

## Plugin examples

[UplinkMessenger/plugins](https://github.com/UplinkMessenger/plugins) owns the SDK examples. Run `make examples` to check out the recorded commit under `docs/plugins`. Run `make check AREA=plugins` after bootstrap to exercise the SDK, review and submission flows. The three legacy packs in `apps/uplink/test/fixtures/packs` remain independent migration fixtures.

To update examples, merge the changes in the plugins repository first. Check out the reviewed commit in `docs/plugins` and stage that directory in Uplink. For each changed example, review its permissions and use the canonical SHA-256 reported by `dart run bin/uplink_plugin.dart check <path>` from `packages/uplink_plugin_kit` to update `tool/ci/plugin-examples.json`. The standalone verifier and Flutter tests both check that list.

Rebuild the docs with both submodules present. If the published downloads change, review and merge the generated site changes in the website repository, then stage its updated pin alongside the examples. Verify both pins with `node tool/build-docs.mjs --check`. To roll back, revert the pin update in Uplink and run `make website`.

## Website

[UplinkMessenger/website](https://github.com/UplinkMessenger/website) is pinned at **apps/website**.
Use **make website** to initialize or refresh both pinned checkouts before working on documentation, site tooling or integration tests. The app and standalone Flutter web builds work without them.

Make website changes in a branch of that repository. After merging, check out the reviewed revision in **apps/website**, run the site checks, and commit the updated submodule pointer in Uplink. Deployments use the pinned revision. Do not use a moving branch for release builds.


Edit documentation in [docs](../apps/website/docs/) and site sources in [src](../apps/website/src/).
The [public](../apps/website/public/) directory contains the files used by the deployment tools,
including link verification files, invitation pages, and images referenced by previously sent email.

Run these commands at the repository root after changing documentation or plugin examples.

```sh
node tool/build-docs.mjs
node tool/build-docs.mjs --check
node --test apps/website/test/site_*test.mjs apps/website/src/redesigns/*.test.mjs
```

The [Uplink organization](https://github.com/UplinkMessenger) also maintains standalone repositories
for components. The [team plugins](https://github.com/UplinkMessenger/team-plugins) and
[external SDK](https://github.com/UplinkMessenger/sdk) are developed separately.
