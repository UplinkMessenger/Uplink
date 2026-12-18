# Build a visual plugin

Use `ghost-plugin/3` for effects in chat composers. The [Power Typing manifest](https://github.com/UplinkMessenger/team-plugins/blob/main/power-typing/manifest.json) is a complete example. A pack is a JSON document. The app supplies the renderer, checks permissions and owns the animation clock.

## Try it locally

Run these commands from the Uplink checkout with Dart dependencies available and [team-plugins](https://github.com/UplinkMessenger/team-plugins) cloned beside Uplink.

```sh
kit=packages/uplink_plugin_kit/bin/uplink_plugin.dart
dart "$kit" check ../team-plugins/power-typing/manifest.json
dart "$kit" build ../team-plugins/power-typing/manifest.json /tmp/power-typing.uplinkplugin
```

Open **Settings → Developer → Plugins in development** on a build that supports external packs. Load the file and type in the sample field. The preview stays inside the sample. Review the permission sheet and switch the plugin on to try it in chat. You can edit the manifest, rebuild the file and reload it without restarting Uplink.

The CLI reports errors with their paths, returns a nonzero exit code for invalid input and prints the SHA-256 of the canonical bytes on success. Use `check FILE --submission` after adding the actual publisher username, support address and icon. The in-app submission form can fill publisher details. Marketplace distribution still requires a reviewer signature. A local build has no effect on the published catalog.

## Minimal example

Save this as `pulse.json`. It moves chat window content for 90 ms and requests no color access.

```json
{
  "format": "ghost-plugin/3",
  "id": "pulse",
  "version": "1.0.0",
  "name": "Pulse",
  "tagline": "A gentle nudge while typing",
  "description": "Move the content slightly as you type in chat.",
  "shelf": "messages",
  "labels": ["replies"],
  "hue": "blue",
  "permissions": [
    {"permission": "perm.composer.typing"},
    {
      "permission": "perm.renderer.write",
      "scope": {"surfaces": ["window.content"], "operations": ["shake"]}
    }
  ],
  "rules": {
    "effects": [
      {
        "on": "composer.typed",
        "surface": "window.content",
        "operation": "shake",
        "durationMs": 90,
        "amplitudeX": 2,
        "amplitudeY": 1
      }
    ]
  }
}
```

## Access and lifecycle

| Declaration | What the app allows |
| --- | --- |
| `perm.composer.typing` | React to a committed edit in a focused message field. The renderer resolves the caret after layout. The pack sees no keys, text, coordinates, chat IDs or timestamps. |
| `perm.renderer.write` | Request only the operations named in `scope.operations` on `scope.surfaces: ["window.content"]`. The app draws the overlay and moves content below the title bar. Hit testing stays in the original position. |
| `perm.theme.read` | Required only when a palette choice includes the accent. The only scope is `{"tokens":["accent"]}`. |

The app and relay reject unknown permissions, duplicate operations, unused scopes and settings of the wrong kind. This format supports one or two effect rules and no text classifiers, workspace forms, scripts, external calls or link actions. For example, `perm.current_chat.read` is unavailable. An unsupported request fails validation.

Approval of the package and local consent are separate. Adding operations or theme access requires new consent. Turning the plugin off stops the animation. Removing it also removes the local installation. A synced preference cannot install or activate an effect on another device. A development reload with broader access waits for consent.

## Rules and settings

Every rule uses `on: "composer.typed"` and `surface: "window.content"`. Paste, deletion, restoring a draft and provisional IME edits do not trigger the effect. Use integer parameters.

| Operation | Required parameters |
| --- | --- |
| `shake` | `durationMs` 60–150, `amplitudeX` and `amplitudeY` 0–3 logical pixels before intensity scaling |
| `particles` | `durationMs` 100–800, `origin: "composer.caret"`, `count` 1–12, `gravity` 0–1200 logical pixels per second squared |

Use up to twelve toggle or choice settings. Each optional binding names a setting in the same file.

- `enabledBy` references a toggle. Omitting it enables the operation whenever the plugin is active.
- `intensity` references a choice with `subtle`, `normal` and `extreme`. These scale the count or displacement by 0.5, 1 and 2. Omitting it uses normal intensity.
- `palette` on particles references a choice with `rainbow` and `accent`. Omitting it uses the built-in rainbow.

The first enabled rule per operation wins in registry order. The window keeps at most 144 live particles. A second shake waits for the current one to finish. Losing focus, disabling motion or removing the plugin clears the active effect.
