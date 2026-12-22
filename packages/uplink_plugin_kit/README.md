# Uplink portable plugin SDK

Build installable Uplink plugins with plain Dart or JSON. One `uplink-plugin/1` file contains metadata and one module. Dart authoring code runs locally and emits bounded expressions for the host. Legacy `ghost-plugin/1` filters and `ghost-plugin/2` forms remain readable.

## Quick start

```sh
dart pub get
dart run bin/uplink_plugin.dart init standup standup.json
dart run bin/uplink_plugin.dart check standup.json
dart run bin/uplink_plugin.dart build standup.json standup.uplinkplugin
dart example/formatter.dart > labelmaker.uplinkplugin
dart test
```

Load the result from **Settings → Developer → Plugins in development** in a compatible Uplink build. Try the inputs and inspect the copy preview before enabling it. Use `migrate INPUT OUTPUT` for a previous format. The CLI refuses to overwrite an existing destination unless given `--force`. Add `--submission` to check publishing requirements and `--app-version=X.Y.Z` for a particular client. The reported SHA-256 is for canonical bytes. Change the version and obtain a new approval when updating a published file.

## Publish a call plugin

From the author kit directory, start with either of the two working examples.

```sh
dart run bin/uplink_plugin.dart init stagecues stagecues.json --template=sounds
dart run bin/uplink_plugin.dart init listeningroom listeningroom.json --template=music
```

- [Stage cues](https://github.com/UplinkMessenger/Uplink/blob/main/docs/plugins/examples/stagecues.uplinkplugin) adds a soundboard. Use `SoundPad.stock('Welcome', 'tada')` or `SoundPad.pcm('Cue', samples)`. Supply unsigned 8-bit mono samples at 16 kHz, up to ten seconds total and 16 pads. The file limit is 256 KiB. Pressing a pad sends its package hash and pad number over the call. A listener needs the exact file enabled. Local mute, deafen, speaker roles and rate limits still apply.
- [Listening room](https://github.com/UplinkMessenger/Uplink/blob/main/docs/plugins/examples/listeningroom.uplinkplugin) adds a Spotify queue. `MusicPanel.spotify()` requests `call.music`. Opt in to `call.dj` with `host: true`. Use `MusicData.title`, `artist`, `playing`, `waiting` and `live` in expressions. A `ToolAction.enqueue` button takes a Spotify track link or URI. The host displays the target, checks who may speak and controls the player. Desktop audio sharing requires an explicit confirmation on a supported computer. A plugin cannot access credentials, raw audio or the microphone, choose an arbitrary URL or start playback by itself.

Media tools use `ui.tool` with `call.controls` and optionally `space.header`. Test privately in **Try it** with local sounds and a simulated queue. To test live, have each participant enable the file. In **Circle settings → Plugins**, an administrator also approves the exact digest for that circle. Approve the new digest after an update. Soundboards can also run in standalone calls. Music requires a circle. The native Soundboard and Spotify plugins can remain off.

Use your own ID, name and version. Add `developer`, `support`, a PNG `icon` and `minApp` of `0.14.9` for these capabilities. Run `dart run bin/uplink_plugin.dart build source.json yourid.uplinkplugin --submission`, then submit the output in the app or [web marketplace](https://uplinkmessenger.com/plugins/). A reviewer checks and signs the exact package. New layouts, computations, samples and queue buttons within these capabilities need no app or relay changes. A new streaming provider or native capture mechanism requires a host implementation.

## Write a plugin

Import `package:uplink_plugin_kit/sdk.dart`. Each builder has `manifest(metadata)` for editable JSON and `check(metadata)` for validation. Check `result.ok` and inspect `result.issues` before writing `result.canonical!`. The executable [formatter](example/formatter.dart) shows the metadata.

| Builder | Inputs and results |
| --- | --- |
| `ToolBuilder` | Choose one or more `ToolSlot` locations. Declare labeled text inputs, scalar initial state and result lines. `ToolAction.set` updates one state value. `ToolAction.copy` asks the host to copy text. Permissions are inferred. |
| `MessageBuilder` | Supply message rules and their effect permissions. Read normalized `text`, `has(tag)` and `detail(tag)` for phrase tags. Computed tags can feed a section, template or detail card. The builder adds `sms.read` and, when needed, `ui.card`. |
| `SpacesBuilder` | Combine `channels` with `pins`, `notes`, `tasks` and `quiet` for local Slack and Discord collections. The host keeps the selected data private. |
| `FormBuilder` | Supply `PackField` entries and a template. Each field occurs exactly once. Uplink previews a draft, requests only `write` and leaves sending to the user. |

```dart
final total = Expr<String>.read('minutes').number;
final people = Expr<int>.read('people');
final share = (total ~/ people).asText() + Expr.literal(' min');
final calculator = ToolBuilder(
  slots: const [ToolSlot.workspace, ToolSlot.call],
  inputs: const {'minutes': 'Minutes available'},
  state: const {'people': 2},
  lines: {'Time per person': share},
  buttons: {
    'Add person': ToolAction.set('people', people + Expr.literal(1)),
    'Copy time': ToolAction.copy(share),
  },
);
```

An expression compiles to a list of at most 64 instructions. A scalar pushes its value. `["read","name"]` reads a declared input. Other instructions take operands from the stack and push a result. Each expression must leave one value. A conditional consumes a boolean followed by two results of the same type. Both branches are evaluated. The language has no side effects, calls or loops.

| Operations | Result |
| --- | --- |
| `upper lower trim concat text` | text |
| `length number add sub mul div mod` | whole number, bounded to ±90,000,000. Invalid decimal input and zero divisors yield zero |
| `contains starts eq gt lt and or not` | boolean |
| `if` | the selected result |

The [validator](lib/manifest.dart) checks permissions, type safety and bounds. [ToolSession](lib/tool.dart) exercises an isolated page in a unit test. [PluginProgram](lib/program.dart) is the same interpreter Uplink uses. The Marketplace relay accepts a stable envelope, and reviewing and installing clients check module semantics. Keep the app's [examples](https://github.com/UplinkMessenger/plugins/tree/main/examples) and the [author guide](https://uplinkmessenger.com/docs/build-a-plugin/) handy.

MIT licence.

Run `dart run bin/uplink_plugin.dart --help` for validation and packaging commands.

## MCP image providers

```dart
const builder = McpImagesBuilder(
  domain: 'example.org',
  endpoint: 'https://images.example.org/mcp',
  tool: 'generate_image',
  statusTools: ['get_task_status'],
);
final pack = builder.check(metadata, appVersion: '0.15.19', submission: true);
```

The builder emits one `rules.mcp` module and only the `mcp.images` permission. The package ID identifies the service. Use a public HTTPS endpoint under the declared domain. For OAuth include an HTTPS issuer on that domain and a registered public client ID for the host (`clientId`) or Codex (`codexClient`). A token-only connection needs neither. An optional `cover` is a base64 PNG up to 150 KB with sides from 64 to 1600 pixels.

The host controls the inputs, tool allowlist, connection, preview and draft. The package receives no credentials, messages or tool results. No commands, links, executable scripts, headers, secrets or callbacks are accepted. A reviewer must verify the domain, service ownership, tool behavior and sign-in details. Development previews cannot authorize a generation.
