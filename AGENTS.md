<!-- codebase-memory-mcp:start -->
For structural codebase exploration, use the installed `codebase-memory` skill.
<!-- codebase-memory-mcp:end -->

# Uplink development

Run `make doctor` and `make bootstrap` in each worktree using the Flutter version in [.github/workflows/pr-ci.yml](.github/workflows/pr-ci.yml). Bootstrap enforces the lockfile. Do not mix dependencies or build outputs between worktrees.

Some folders are submodules, listed in [docs/development/repos.md](docs/development/repos.md) as pinned parts. Bootstrap fetches them. Change one in its own repository first, then move the pin here. `make parts` puts each folder back to its pinned commit.

From the repository root, run `make check AREA=<area>` for the relevant tests. Run `make analyze` before integration. The full `make test` also initializes the plugin examples submodule. The tests in `test/site` need the website's own repository, which `make website` clones to `website/`. Git ignores that folder here: commit changes to it in that repository.

| Area | Start in lib |
| --- | --- |
| chat | chat/, ui/chat/thread.dart |
| settings | ui/settings/settings_model.dart, ui/settings/settings.dart and the feature panes |
| inbox | inbox/inbox_network.dart for adapters, inbox/inbox.dart for registration |
| files | files/ |
| the Rust core | native/core at the repository root, from [a repository of its own](https://github.com/UplinkMessenger/core) ([how far it is](docs/development/rust-core.md)). Run `make core` after changing it, commit there, then move the pin here |
| plugins | plugins/ and the pinned SDK examples under docs/plugins/ |
| desktop | desktop/profile.dart, desktop/store.dart, desktop/remote.dart |
| memory | standalone/, pictures_away.dart, sms.dart |

Screens are in lib/ui, in a folder for each part of the app ([guide](lib/ui/README.md)). Every screen you write or touch follows [ten rules](docs/development/interface.md). A test goes in the folder of `test/` that matches the file it tests.

Use `make dev` on Linux with test accounts. It starts a separate profile and local relay for each launch. Stop only processes started by your run. Run `node --test tool/dev/desktop.test.mjs` after changing the launcher. Relay code lives in services/relay. The website and its docs are the repository UplinkMessenger/website.

Coordinate edits to shared files such as pubspec.yaml, the changelog and localization catalogs. Regenerate English strings with `dart run tool/l10n.dart` after integrating UI changes. Review translations, generated files and golden differences before including them. Keep unrelated lockfile or version changes out of the diff.
