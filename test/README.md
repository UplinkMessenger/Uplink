# Tests

Run `make check AREA=<area>` for one part or `make test` for everything. [Testing](../docs/development/testing.md) explains the rest.

The folders follow [lib](../lib/): what tests `lib/files/` is in `files/`, and what tests a screen in `lib/ui/chat/` is in `ui/chat/`. Files directly in this folder test the whole app.

A test that draws a screen names its picture one of two ways, whichever folder the test is in:

- `expected/<name>.png` is in git, and every run compares the screen with it.
- `shots/<name>.png` is not in git. `flutter test --update-goldens <test file>` draws it into `build/shots/`, to look at or to use elsewhere.

Besides those:

| Folder | What it holds |
| --- | --- |
| [support](support/) | Stand-ins and helpers used by many tests. Look here before writing a fake |
| [fixtures](fixtures/) | Files the tests read |
| [vectors](vectors/) | Fixed answers for cryptography and signed formats, shared with other programs |
| [expected](expected/) | The pictures every run compares screens with, taken on a Mac. Update one only after looking at it |
| [browser](browser/) | Tests that need Chrome |
| [live](live/) | Tests against real relays, off unless `UPLINK_LIVE=1` |
| [site](site/) | What the app and the website must agree on. Skipped unless `make website` has cloned it |
| [perf_live](perf_live/), [perf_audit](perf_audit/) | Measurements of the running app |
| [core](core/) | What older versions sealed, opened by the Rust core. The core's own tests are in [its repository](https://github.com/UplinkMessenger/core) |
| [tool](tool/) | Tests of the scripts in [tool](../tool/) |
| [motion](motion/), [studio](studio/) | Films and galleries made for review. They check nothing |
