# Tools

Scripts that build, check, release and draw things for the app. None of it ships except the two helpers in `adapters`. Each file says at its top what it does and how to run it. Run them from the repository's root.

| Folder | What it holds |
| --- | --- |
| [build](build/) | Builds the native libraries, the network helpers, the relay and the web app, and reads the keys a build needs |
| [release](release/) | `release-*` publishes a version. `deploy-*` changes a server. The keys and passwords those need are made here too |
| [ci](ci/) | What the workflows run, and their tests. `test_status.dart` and `coverage.dart` run and measure the suites |
| [lib](lib/) | Code shared by the scripts |
| [dev](dev/) | `make doctor`, `make check` and `make dev`, and a message store to fill an emulator with |
| [vectors](vectors/) | Makes the fixed answers that tests hold cryptography to, and checks a proof without the app |
| [web](web/) | The browser app's sign-in worker, fonts and end-to-end test |
| [adapters](adapters/) | The Teams and Google Chat helpers, compiled from Dart |
| [net](net/) | Checks against the real relays, run by hand |
| [perf](perf/), [voicebench](voicebench/) | Speed comparisons, and calls between many copies of the app |
| [mms](mms/), [spotify](spotify/) | A stand-in for a carrier's picture messages, and silent checks of Spotify's sound in calls |
| [icons](icons/) | Turns icon packs into Dart, with our own icons in Phosphor's style in `own` |
| [design-studio](design-studio/), [motion](motion/) | The app's screens with sample people, to try colors on, and films of its animations |

Three files stay here because people run them by this path:

- `l10n.dart` writes the app's words after you change them.
- `ghost-api.mjs` is a client for the API in Settings › API.
- `uplink-agent-mcp.mjs` lets a coding agent into a circle's spaces. People have its path in their agent's settings.

The artwork, and the scripts that make icons, stickers, effects and sounds from it, are in [UplinkMessenger/design](https://github.com/UplinkMessenger/design).
