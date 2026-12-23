# Native history reads and notifications

Uplink builds these operations into the [search library](search-v1.md) on
macOS, Windows and Android. There is no opt-in setting. The target list
lives in `native/uplink_compute/Cargo.toml`, `src/lib.rs` and the Dart
`useNativeCompute` platform getter. The hook builds for the target OS, even
when it differs from the host. Linux and iOS retain their existing search
library and Dart paths for these operations. Web uses the
browser exports and needs no native library.

## Implementation

- **History.** Read marks and page summaries rule out already read pages.
  Once all eight preview slots are filled, count completely unread pages
  from their incoming message counts. Check every remaining page for late
  arrivals. Rust reads raw or compressed pages, applies the read marker and
  returns the newest requested rows together with the total. Tail batches
  contain at most 4,096 timestamp and flag pairs. A notification keeps
  older pages compressed. Calls and outgoing messages do not count.
  The stored JSON format, account boundaries and write path stay unchanged.
  Pages above 512 rows or 8 MiB and rejected packets use the previous reader.

## Local measurements

These are Flutter test VM timings on an Apple silicon Mac with Flutter
3.47.6 and optimized Rust. They measure individual operations. Input
construction, model inference, widget painting and OS notification delivery
are outside the timers. Do a device run before extrapolating to a phone or
Windows machine.

| Operation | Previous median | New median |
| --- | ---: | ---: |
| 256-row compressed page, newest 120 rows | 113 µs | 66 µs |
| 256-row compressed page, all rows | 111 µs | 79 µs |

The 50,000-message notification test with eight unread messages retained
all 196 compressed pages. First preparation took 0.18 ms median and 0.21 ms
at p95 over 21 fresh threads. Skipping irrelevant pages accounts for most
of that saving.

## Reproduction

After `make doctor` and `make bootstrap`, use the rustup targets for the
intended builds listed in [search setup](search-v1.md#build-and-verify).
Run the benchmarks on a macOS or Windows host.

```sh
(cd native/uplink_compute && cargo test --locked --release)
cd apps/uplink
flutter test --no-pub test/compute_asset_test.dart test/native_history_test.dart
flutter test --no-pub --reporter expanded --concurrency=1 tool/perf/history_decode_bench.dart
flutter test --no-pub integration_test/native_compute_test.dart -d DEVICE_ID
```

The asset test calls the exported functions directly so that Dart
recovery cannot mask missing symbols. The device suite also exercises
notification selection on the installed app.
