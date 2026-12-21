# Uplink source layout

This checkout includes the source for local dependencies. Run `flutter pub get` at the root.
The native entry point is [lib/main.dart](../lib/main.dart). The [browser entry point](../lib/web/main.dart)
uses the same Flutter package and the host page in [web](../web/).

| Location | Purpose |
| --- | --- |
| [lib](../lib/) | Application logic, screens in `ui/` and shared controls in `kit/` |
| [assets](../assets/) and [shaders](../shaders/) | Runtime files declared in [pubspec.yaml](../pubspec.yaml) |
| [packages](../packages/) | Local Dart packages including Glacier, icons, notes, crypto, routing, plugin APIs and voice |
| [native](../native/) and [sidecar](../sidecar/) | Native libraries and network helpers, built by the scripts in [tool](../tool/) |
| [relay](../relay/) | Dart relay server, also used when hosting inside the app |
| [apps/admin](../apps/admin/) and [apps/relay](../apps/relay/) | Companion apps with separate dependency manifests |
| [apps/extension](../apps/extension/) | Browser extension and the dependency pin used to build the web client's Argon2 worker |
| [contracts](../contracts/) | Stardust contracts and deployment records used in compatibility tests |
| [docs/plugins](plugins/) | Installable examples for the [plugin SDK](plugin-sdk.md) |
| [tool/art](../tool/art/) | Source images and animation inputs for asset generators |
| [test](../test/) and [integration_test](../integration_test/) | Automated checks, fixtures and golden images. See [Testing](TESTING.md) |

## Flutter imports

Shared controls live in [lib/ui/common/](../lib/ui/common/). Screens that combine controls can import
[common.dart](../lib/ui/common.dart). Inside a component, import the individual files it uses to avoid
a dependency on unrelated screens. The [icon exports](../lib/art/app_icon.dart) and
[settings kit](../lib/kit/settings_kit.dart) follow the same pattern.

Related features have their own entry points for [emoji](../lib/emoji/emoji.dart),
[chat topics](../lib/topics/topics.dart) and [summaries](../lib/tldr.dart).

## Website

The [website](../apps/website/) is separate from the Flutter browser client.
Edit documentation in [docs](../apps/website/docs/) and site sources in [src](../apps/website/src/).
The [public](../apps/website/public/) directory contains the files used by the deployment tools,
including link verification files, invitation pages, and images referenced by previously sent email.

Run these commands at the repository root after changing documentation or plugin examples.

```sh
node tool/build-docs.mjs
node tool/build-docs.mjs --check
node --test test/site_*test.mjs apps/website/src/redesigns/*.test.mjs
```

The [Uplink organization](https://github.com/UplinkMessenger) also maintains standalone repositories
for components. The [team plugins](https://github.com/UplinkMessenger/team-plugins) and
[external SDK](https://github.com/UplinkMessenger/sdk) are developed separately.
