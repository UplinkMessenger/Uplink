# Tests

Run `make check AREA=<area>` for one part or `make test` for everything. [Testing](../docs/TESTING.md) explains the rest.

Files directly in this folder are unit and widget tests. Each is named after what it tests, and its first comment says which part of `lib/` that is. Tests that draw a screen compare it with a picture in `shots/`.

| Folder | What it holds |
| --- | --- |
| [support](support/) | Stand-ins and helpers used by many tests. Look here before writing a fake |
| [fixtures](fixtures/) | Files the tests read |
| [vectors](vectors/) | Fixed answers for cryptography and signed formats, shared with other programs |
| [shots](shots/) | The expected pictures. Update one only after looking at it |
| [browser](browser/) | Tests that need Chrome |
| [live](live/) | Tests against real relays, off unless `UPLINK_LIVE=1` |
| [perf_live](perf_live/), [perf_audit](perf_audit/) | Measurements of the running app |
| [native_compute](native_compute/) | The Rust library beside its Dart twin |
| [discord_clone](discord_clone/), [plugins](plugins/) | Tests of those two features |
| [motion](motion/), [studio](studio/) | Films and galleries made for review. They check nothing |
