# Uplink plugin SDK and migration

Use a **portable plugin** for an installable feature that fits an existing host capability. Use the **Flutter SDK** for trusted code that needs custom widgets, platform services or a new integration. Both become entries in the same local registry. The Marketplace handles distribution of portable files.

[Team plugins](https://github.com/UplinkMessenger/team-plugins) is the source for Vault, Drop, Share Location, Power Typing and Personal Spaces. Its build verifies the manifests and packages independently. Uplink tests the host contracts with synthetic inputs.

## Username marketplace

The [username marketplace guide](username-marketplace.md) covers the portable `usernames.open` template and the typed Flutter interface for a reviewed marketplace. A portable tool can open Uplink's own username page after a user action. The Flutter interface requires a separately configured host for quotes, consent and settlement.

## Image generation over MCP

Starting with 0.15.19, a portable package can request only `mcp.images` and supply a single [image service profile](https://github.com/UplinkMessenger/plugin-kit/blob/main/README.md#mcp-image-providers). The manifest owns the provider identity, HTTPS endpoint, sign-in metadata, tool selection, PNG icon and optional PNG cover. Reviewers need a compatible client. Verify the exact hosts, authorization issuer, ownership, public client IDs, cost, logo rights and image tool behavior before signing.

Only a reviewed, enabled installation can connect. A development preview or unapproved download cannot start a session. The host discovers tools and permits one explicit image generation per request with optional status checks. It never forwards a chat or credentials to the plugin. Separate device grants are bound to the account, publisher and connection details. Changing endpoints requires reconnecting. Dismissing a preview never sends the image.

## What used to require changes

The original registry already had typed action and widget slots, classifiers, list sections, text replacements, settings and incoming rules. Built-ins could use those hooks and call app services directly. A builder needed app imports, a registry edit and a separate placement and scope table. The store build and several native services also have explicit policy checks.

An external builder could write a `ghost-plugin/1` text filter or a `ghost-plugin/2` draft form. Neither gave a builder a general way to implement calculations, local interactive state or a new page. A new filter using the existing grammar already worked without a relay release. Extending the grammar or permission list could require edits in the validator, the app and the relay. The form grammar was copied into the relay.

The standalone Personal Spaces pack also used `ghost-plugin/3`. The CLI identifies it by its strict `rules.spaces` shape and migrates it to `uplink-plugin/1`. Submit the migrated file for marketplace review.

Visual packs (`ghost-plugin/3`) already supported scoped typing effects. The fixed `ghost-plugin/4` declarations for Vault, Drop and Share Location select native features. Both paths now use the same SDK adapter while retaining their validation, permission checks, original bytes and signatures. The CLI preserves both during migration.

The new model moves the Flutter contract into [uplink_plugin_sdk](../../packages/uplink_plugin_sdk), puts placement and scope on each plugin and makes [bundled.dart](../../lib/plugins/bundled.dart) the distribution's ordered list of trusted entry points. The host still owns navigation, grants, message eligibility, storage and revocation. The [author kit](https://github.com/UplinkMessenger/plugin-kit) compiles and checks the portable instruction set. A single [adapter](../../lib/plugins/pack/pack_plugin.dart) maps checked modules to SDK hooks.

| Change | Builder | App | Marketplace relay |
| --- | --- | --- | --- |
| Publish a calculator, soundboard, Spotify queue, text card, filter or draft using supported capabilities | Build a file and request review | Load it after consent | Existing SDK envelope |
| Add a module, instruction or capability inside that envelope | Extend the kit and tests | Implement validation, host policy, preview and UI | Existing SDK envelope |
| Add a trusted Flutter plugin | Implement `UplinkPlugin` | Register once, check policy and rebuild | No plugin registration |
| Add a network protocol, backend service or new envelope field | Define the integration | Ship its client support | Service or envelope work where needed |

## Make and run one

From an app checkout with dependencies resolved, use the same Dart version as Flutter.

```sh
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart init standup standup.json
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart check standup.json
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart build standup.json standup.uplinkplugin
```

In a development build, tap **Settings → About → Version** twelve times. Open **Settings → Developer → Plugins in development**, load the file or paste the JSON, then choose **Try it**. Enter 39 minutes and add one person. The result is 13 minutes. The copy button previews the value there. Enable it after reviewing the disclosures to use it in the text composer, workspace menu or call controls. Closing the page clears its inputs and state.

To write Dart instead of hand-editing JSON, see the runnable [label formatter](https://github.com/UplinkMessenger/plugin-kit/blob/main/example/formatter.dart). Import `package:uplink_plugin_kit/sdk.dart` and use `ToolBuilder`, `MessageBuilder` or `FormBuilder`. The Dart generator runs on the builder's machine. Distribute the checked JSON only.

```sh
dart packages/uplink_plugin_kit/example/formatter.dart > labelmaker.uplinkplugin
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart migrate old.uplinkplugin migrated.json
```

`migrate` preserves IDs, settings and version. For publication, pick a unique ID for a fork, increment the version of an existing listing and include real developer, icon and support details. Set `minApp` to a release that contains the required host features. Check with `--submission --app-version=X.Y.Z` using the actual target version. `build` writes canonical JSON and reports the SHA-256 of those bytes. Use **Plugins → Submit a plugin** for a fresh review. A changed file needs its own approval.

## Portable API v1

A `.uplinkplugin` is one JSON object with `format: "uplink-plugin/1"`, normal listing metadata, an exact permission list and **one** module inside `rules`. The installer and reviewer reject unknown modules, unsupported capabilities, mismatched permissions, unknown inputs and invalid programs. Each module gets a distinct set of inputs.

| Module | Behavior and authority | Examples |
| --- | --- | --- |
| `tool` | `ui.tool` opens an app-rendered page in any of `list.header`, `conversation.composer`, `workspace.menu`, `workspace.chat.header` and `call.controls`. Local tools read their own inputs and page state. A button changes state or requests `copy`. Call tools can request media grants as described below. A username tool requests only `ui.tool` and `usernames.open` for a handoff from `list.header`. | [Meeting timer](https://github.com/UplinkMessenger/plugins/blob/main/examples/roundtable.uplinkplugin) |
| `spaces` | `ui.spaces` creates device-local Slack and Discord collections. Require `channels` and optionally include `pins`, `notes`, `tasks` and `quiet`. A pack receives no provider data. | [Personal Spaces](https://github.com/UplinkMessenger/team-plugins/blob/main/personal-spaces/personalspaces.uplinkplugin) |
| `messages` | `sms.read` enables existing phrase rules, settings, tabs, actions and incoming rules. Up to eight computed tags can read normalized `text`, `tag.name` and `has.name` for phrase tags. `ui.card` displays a named detail below the original message with attribution. Other effects retain their own permissions. | [Bills](https://github.com/UplinkMessenger/plugins/blob/main/examples/bills.uplinkplugin), [Parcels](https://github.com/UplinkMessenger/plugins/blob/main/examples/parcels.uplinkplugin), [My Turn](https://github.com/UplinkMessenger/plugins/blob/main/examples/myturn.uplinkplugin) |
| `form` | `write` only. One to eight typed fields in a template. The selected Slack or Discord destination and combined draft are previewed before insertion. The user sends it. | [Example note](https://github.com/UplinkMessenger/plugins/blob/main/examples/draftdemo.uplinkplugin) |

A program is a list of literals and instructions in evaluation order. For example, `[["read","minutes"],["number"],["read","people"],["div"],["text"]," min",["concat"]]` computes the time per speaker. The [interpreter](https://github.com/UplinkMessenger/plugin-kit/blob/main/lib/program.dart) checks every operand and requires one result. It supports strings, integers, booleans, comparisons and conditional selection. There are no calls, loops, jumps, network, filesystem, platform channels or dynamic code loading. A tool receives no composer contents, conversation IDs, account handles or chat history.

- Each expression has 1–64 steps. Text values are limited to 2,000 UTF-16 units, numbers to ±90,000,000. Invalid integer input and division by zero produce zero.
- Tools allow up to six each of inputs, state values, result lines and buttons. Copy is user-initiated, limited to 200 UTF-16 units and ten requests per plugin per minute. Preview never writes the clipboard.
- Message processing is limited to eligible incoming one-to-one SMS outside contacts. Computation, cards and sorting also exclude sign-in codes and conversations with a waiting code. A true result adds a tag, false omits it, and nonempty text or a number produces a detail. Computations cannot read one another. A pack cannot replace the original bubble or sender.
- Local consent comes from the checked module, including where its buttons appear. Developer reloads with broader disclosures need new consent. Disabling, removing or replacing a tool invalidates outstanding actions. Portable installs and activation require local review on each device. Existing signed packs retain their old wire bytes and approval checks.

## Publish a call plugin

From the author kit directory, start with either of the two working examples.

```sh
dart run bin/uplink_plugin.dart init stagecues stagecues.json --template=sounds
dart run bin/uplink_plugin.dart init listeningroom listeningroom.json --template=music
```

- [Stage cues](https://github.com/UplinkMessenger/plugins/blob/main/examples/stagecues.uplinkplugin) adds a soundboard. Use `SoundPad.stock('Welcome', 'tada')` or `SoundPad.pcm('Cue', samples)`. Supply unsigned 8-bit mono samples at 16 kHz, up to ten seconds total and 16 pads. The file limit is 256 KiB. Pressing a pad sends its package hash and pad number over the call. A listener needs the exact file enabled. Local mute, deafen, speaker roles and rate limits still apply.
- [Listening room](https://github.com/UplinkMessenger/plugins/blob/main/examples/listeningroom.uplinkplugin) adds a Spotify queue. `MusicPanel.spotify()` requests `call.music`. Opt in to `call.dj` with `host: true`. Use `MusicData.title`, `artist`, `playing`, `waiting` and `live` in expressions. A `ToolAction.enqueue` button takes a Spotify track link or URI. The host displays the target, checks who may speak and controls the player. Desktop audio sharing requires an explicit confirmation on a supported computer. A plugin cannot access credentials, raw audio or the microphone, choose an arbitrary URL or start playback by itself.

Media tools use `ui.tool` with `call.controls` and optionally `space.header`. Test privately in **Try it** with local sounds and a simulated queue. To test live, have each participant enable the file. In **Circle settings → Plugins**, an administrator also approves the exact digest for that circle. Approve the new digest after an update. Soundboards can also run in standalone calls. Music requires a circle. The native Soundboard and Spotify plugins can remain off.

Use your own ID, name and version. Add `developer`, `support`, a PNG `icon` and `minApp` of `0.14.9` for these capabilities. Run `dart run bin/uplink_plugin.dart build source.json yourid.uplinkplugin --submission`, then submit the output in the app or [web marketplace](https://uplinkmessenger.com/plugins/). A reviewer checks and signs the exact package. New layouts, computations, samples and queue buttons within these capabilities need no app or relay changes. A new streaming provider or native capture mechanism requires a host implementation.

## Shipped plugin audit

All 38 entries now declare SDK v1 metadata in their constructors. The [generated inventory](plugin-catalog.md) records every ID, settings destination, scope, default and store filter. Seventeen entries live in settings, ten in Plugins and eleven in Connections. IDs, stored choices, classifier order, per-circle choices and connection switches are preserved. These features keep their existing trusted service implementations.

| IDs | Existing behavior carried over |
| --- | --- |
| `codes`, `kinds`, `spam` | Classify messages in precedence order, file conversations and offer row actions |
| `embeds`, `actions`, `replies`, `translate` | Link cards, message actions, suggested replies and translation |
| `quiet`, `strangers`, `humancheck`, `cleaner` | Notification schedules, unknown sender handling, challenges and user-confirmed cleanup |
| `recordcall`, `scribe`, `captions` | Recording, transcripts and live captions with existing call and circle checks |
| `watch`, `soundboard`, `autoleveler`, `voicechanger` | Shared playback, sound effects and native audio processing |
| `gameactivity`, `musicactivity`, `performance` | Opt-in presence sources and device diagnostics |
| `notion`, `claude`, `codex`, `spotify` | Account integrations and circle or device controls |
| `wallet`, `discordcloner` | Wallet UI and Discord import flow |
| `nettelegram`, `netsignal`, `netwhatsapp`, `netmatrix`, `netteams`, `netgooglechat` | The shared network plugin delegates authentication, availability and connection state to existing adapters |
| `netmessenger`, `netinstagram`, `netdiscord`, `nettwitter`, `netslack` | The same SDK entry type with each provider's own bridge |

The Flutter SDK is a trusted API, with the same privileges as the application. A compiled extension can supply its own Dart logic and widgets. Start with [DraftSize](../../packages/uplink_plugin_sdk/example/draft_size.dart). Existing low-level `GhostPlugin` subclasses remain compatible, including display-only listing placeholders. [SmsFacts](../../lib/plugins/plugin.dart) keeps platform lookups in the host. Native integrations still need their platform dependencies and explicit review. Server-scoped SDK entries are unsupported.

## Deployment and verification

1. Ship the updated Marketplace relay once. Its Marketplace info response advertises `formats` alongside the legacy `format`. The relay checks size, depth, canonical bytes, listing metadata, capability syntax and a single named module object. It does not interpret the portable program. Legacy validators remain in place.
2. Ship reviewing and installing clients with the kit and host adapter. Review the exact signed content. Older clients reject unsupported formats. Existing `ghost-plugin/1` and `ghost-plugin/2` files keep loading through the same adapter. Experimental `ghost-plugin/3` variants are outside this checkout.
3. Publish newly reviewed versions only after compatible clients are available. Keep legacy packages and signatures available for older installations. Developer mode and store build exclusions remain in force.

Run `dart test` in the author kit, `dart test test/market*_test.dart` in the relay, and `flutter test test/plugins/plugin_sdk_test.dart test/plugins/plugin_release_test.dart test/plugins/pack_examples_test.dart test/plugins/pack_installed_test.dart test/ui/workspace/workspace_capabilities_test.dart` in the app. The migration tests compare the original signed-format fixtures with current examples and exercise the new results. The generated guide and downloads are checked by `node website/tool/build-docs.mjs --check`, after `make website`.
