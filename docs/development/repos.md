# Uplink source layout

Run **make bootstrap** at the root, then **make run**. Bootstrap fetches the [parts pinned from their own repositories](#parts-pinned-from-their-own-repositories). Use **make run ARGS="-d macos"** to select a device.
The native entry point is [lib/main.dart](../../lib/main.dart). The [browser entry point](../../lib/web/main.dart)
uses the same Flutter package and the host page in [web](../../web/).

The folders `lib`, `test`, `tool`, `native`, `packages` and `assets` each have a README with a line for every folder inside.

| Location | Purpose |
| --- | --- |
| [lib](../../lib/) | Application logic, screens in `ui/` and shared controls in `kit/` |
| [assets](../../assets/) and [shaders](../../shaders/) | Runtime files declared in [pubspec.yaml](../../pubspec.yaml) |
| [packages](../../packages/) | Local Dart packages including Glacier, icons, crypto, routing, plugin APIs and voice |
| [Notes](https://github.com/UplinkMessenger/notes) | Markdown editor, merge library, renderer, fonts and editor tests, pinned in the [app manifest](../../pubspec.yaml) |
| [apple](../../apple/) | Swift that the Mac's app and the iPhone's share, in both Xcode projects |
| [native](../../native/) including [bridges](https://github.com/UplinkMessenger/bridges) | Native libraries and network helpers, built by the scripts in [tool](../../tool/) |
| [sidecar/whatsapp](../../sidecar/whatsapp/) | One page, at the source address that installed copies of the WhatsApp helper give. Keep it |
| [services/relay](https://github.com/UplinkMessenger/relay) | Dart relay server, also used when hosting inside the app |
| [docs/plugins](https://github.com/UplinkMessenger/plugins) | Pinned installable examples for the [plugin SDK](../plugin-guides/plugin-sdk.md) |
| [tool](../../tool/) | Dart tools that use the Flutter package and its tests |
| [tool/build](../../tool/build/) | Native bridge, client and relay build scripts |
| [tool/release](../../tool/release/) | Packaging, release and deployment entry points |
| [tool/ci](../../tool/ci/) | Workspace checks, status reporting and release tests |
| [tool/icons](../../tool/icons/) | Scripts that turn icon packs into Dart |
| [test](../../test/) and [integration_test](../../integration_test/) | Automated checks, fixtures and golden images. See [Testing](testing.md) |

Build native helpers from the repository root using the scripts under **tool/build**. Use **tool/release/release-helpers.mjs** for packaging. The source tree for each individual bridge is versioned by its Git tree ID, including its upstream README.

## Updating Notes

The [app screen](../../lib/ui/chat/notes_screen.dart), [document storage](../../lib/notes/notes_doc.dart) and chat integrations stay here. Update the editor and its test fixtures in [UplinkMessenger/notes](https://github.com/UplinkMessenger/notes). Keep its math fork in the same revision. Each application overrides Glacier and Icons with the local UI packages.

1. After Notes passes its own tests, set the Git `ref` in `pubspec.yaml` to the full reviewed commit. Refresh dependencies with `flutter pub get` and commit the lockfile with it.
2. Run `node --test tool/ci/badges.test.mjs` to verify the manifest and lockfile agree. CI runs the editor suite on macOS against the local UI packages. Run `flutter test --no-pub test/notes/notes_doc_test.dart test/notes/notes_row_test.dart test/ui/chat/notes_screen_test.dart test/ui/chat/chat_text_file_test.dart`.
3. A fresh cache needs Git access once. After bootstrap, verify `flutter pub get --offline --enforce-lockfile`. To roll back a pin update, revert that manifest and lockfile change together and bootstrap again.

## Flutter imports

Import libraries from their owning package. For example, use `package:uplink_routes/carrier.dart` for `Carrier`.
Declare the package directly in each consuming app's `pubspec.yaml`. Keep platform selection inside the
package by importing its public entry point. App libraries that combine several APIs or add behavior can
still re-export those APIs.

Shared controls live in [lib/ui/common/](../../lib/ui/common/). Screens that combine controls can import
[common.dart](../../lib/ui/common/common.dart). Inside a component, import the individual files it uses to avoid
a dependency on unrelated screens. The [icon exports](../../lib/art/app_icon.dart) and
[settings kit](../../lib/kit/settings_kit.dart) follow the same pattern.

[Files](../../lib/files/files.dart) owns drive and space navigation, incoming shares and cache settings. The shell supplies routing, sidebar and search callbacks through `FilesHost`. Standalone pages use their own navigator and search field. Import [individual controls](../../lib/files/ui/) or the [chat upload contract](../../lib/files/chat_uploads.dart) directly when a screen is unnecessary.

The [chat module](../../lib/chat/chat.dart) groups conversation state, replies, mentions, scheduling and reactions. The [appearance module](../../lib/appearance/appearance.dart) groups themes, colors, custom CSS and backgrounds. Import the barrel from screens that use several components. Inside either module, import the files you need directly. The [source guards](../../test/source_guards_test.dart) check that these modules stay independent of screens.

Other features have entry points for [emoji](../../lib/emoji/emoji.dart),
[chat topics](../../lib/topics/topics.dart) and [summaries](../../lib/tldr/dashboard.dart).

## Parts pinned from their own repositories

These folders are submodules. Uplink builds with the commit it pins, and the code, its history and its tests live in the part's repository.

| Folder | Repository | Contents |
| --- | --- | --- |
| native/core | [core](https://github.com/UplinkMessenger/core) | [The Rust core](rust-core.md): everything the app does that isn't drawing, on its way out of Dart |
| native/bridges | [bridges](https://github.com/UplinkMessenger/bridges) | The network helpers |
| native/p2p | [p2p](https://github.com/UplinkMessenger/p2p) | Direct connections, Tor and post-quantum keys |
| native/voicefx | [voicefx](https://github.com/UplinkMessenger/voicefx) | Noise removal and voice effects for calls |
| packages/glacier | [glacier-flutter](https://github.com/UplinkMessenger/glacier-flutter) | The UI kit |
| packages/uplink_icons | [icons](https://github.com/UplinkMessenger/icons) | The icons |
| packages/uplink_plugin_kit | [plugin-kit](https://github.com/UplinkMessenger/plugin-kit) | The format of installable plugins |
| packages/uplink_routes | [routes](https://github.com/UplinkMessenger/routes) | The local network and LoRa |
| packages/uplink_voice | [voice](https://github.com/UplinkMessenger/voice) | The engine behind calls |
| services/relay | [relay](https://github.com/UplinkMessenger/relay) | The relay server, which the app can also run |

**make bootstrap** fetches them. So does `git clone --recurse-submodules`. After pulling a change that moves a pin, run **make parts**.

To change a part:

1. Work in its folder here, on a branch of the part's own repository. Uplink builds with what the folder holds, so you can try the change in the app before it is merged.
2. Open a pull request in the part's repository and merge it once its checks pass.
3. In the folder, check out the merged commit. In Uplink, stage the folder and open a pull request that moves the pin. Uplink's checks then run with the new commit.

**make parts** puts each folder back to its pinned commit, so commit your work in a part first.

Some files are the same in two parts, and tests here hold them so. For example, `lib/market_core.dart` in the relay is `lib/core_feature.dart` in the plugin kit. Change both, then move both pins together.

A relay pin that reaches main runs the [relay workflow](../../.github/workflows/relay.yml), which publishes a new version when the relay's `pubspec.yaml` names one. It doesn't change the running relays. `tool/release/deploy-relays.mjs` does that.

A helper's version is the Git tree of its folder. Uplink accepts only a published helper of the same version, so moving the bridges pin to a commit that changes a helper means publishing that helper too. The bridges branch `next-helpers` collects small changes for the next time.

## Repositories of their own

These use Uplink's code or are used by it, and are released on their own.

| Repository | Contents |
| --- | --- |
| [admin](https://github.com/UplinkMessenger/admin) | Uplink Admin for the browser and computers. It holds this repository as a submodule and imports the app's package from it |
| [relay-app](https://github.com/UplinkMessenger/relay-app) | Uplink Relay, in the menu bar or with no window on a server. It holds this repository as a submodule too |
| [keys-extension](https://github.com/UplinkMessenger/keys-extension) | The browser extension |
| [design](https://github.com/UplinkMessenger/design) | The artwork, and the scripts that make the app's icons, stickers, effects, sounds and cosmetics from it. It holds this repository as a submodule and writes into it |
| [website](https://github.com/UplinkMessenger/website) | The website and the docs, and the tools that build them. [More below](#website) |
| [contracts](https://github.com/UplinkMessenger/contracts) | The Monad contracts, their tests and deployment scripts |
| [crypto](https://github.com/UplinkMessenger/crypto) | The app's sealing and keys in Dart alone, for programs without the core. The app's own is [packages/crypto](../../packages/crypto/), over [the core](rust-core.md), and seals the same bytes |

Admin and Relay pin one commit of Uplink. A change here reaches them when their pin moves. Each also runs nightly against the newest main here, so a change that breaks them shows the next day.

## Plugin examples

[UplinkMessenger/plugins](https://github.com/UplinkMessenger/plugins) owns the SDK examples. Run `make examples` to check out the recorded commit under `docs/plugins`. Run `make check AREA=plugins` after bootstrap to exercise the SDK, review and submission flows. The three legacy packs in `test/fixtures/packs` remain independent migration fixtures.

To update examples, merge the changes in the plugins repository first. Check out the reviewed commit in `docs/plugins` and stage that directory in Uplink. For each changed example, review its permissions and use the canonical SHA-256 reported by `dart run bin/uplink_plugin.dart check <path>` from `packages/uplink_plugin_kit` to update `tool/ci/plugin-examples.json`. The standalone verifier and Flutter tests both check that list.

The docs offer the examples as downloads. After moving the pin, run `make website`, rebuild the docs with `node website/tool/build-docs.mjs`, and commit what changed in the website's repository.

## Website

[UplinkMessenger/website](https://github.com/UplinkMessenger/website) is a repository of its own, with the pages, the docs and the tools that build them. Uplink neither holds nor pins it, and the app builds without it.

The site's tools read the app's icons, styles and pictures, so work on it in a checkout inside this one. **make website** clones it to `website/`, which git leaves out here. Commit and push from that folder to the website's own `main`.

`test/site` holds the app and the site to each other: the docs have every page the app opens, the API reference is the app's, and the join page and the file viewer read the app's links. Those tests are skipped without `website/`. The [Website workflow](../../.github/workflows/website.yml) runs them against the website's newest `main` on each pull request.

`tool/release/deploy-site.mjs` ships the site from `website/`. It stops if that checkout is behind the website's `main`.

The [team plugins](https://github.com/UplinkMessenger/team-plugins) and
[external SDK](https://github.com/UplinkMessenger/sdk) are developed separately, also under the [Uplink organization](https://github.com/UplinkMessenger).
