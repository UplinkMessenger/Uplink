# Native history, file previews and chat maps

Uplink builds these operations into the [search library](search-v1.md) on
macOS, Windows and Android. There is no opt-in setting. The target list
lives in `native/uplink_compute/Cargo.toml`, `src/lib.rs` and the Dart
`useNativeCompute` platform getter. The hook builds for the target OS, even
when it differs from the host. Linux and iOS retain their existing search
library and Dart paths for these operations. Web uses the
browser exports and needs no native library.

## Adding an operation

Callers import [native_compute.dart](../../apps/uplink/lib/compute/native_compute.dart).
Keep the FFI declaration and its Dart wrapper together in the matching
[native library part](../../apps/uplink/lib/compute/native_compute_io.dart)
for history, images, transfers, text or recording. Add the same signature
to [the browser implementation](../../apps/uplink/lib/compute/native_compute_web.dart)
with the fallback result the caller expects. Keep browser calls free of
file access and native callbacks.

Exercise the native operation under [test/native_compute](../../apps/uplink/test/native_compute/)
and check the fallback in [the Chrome test](../../apps/uplink/test/browser/native_compute_test.dart).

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
- **Thumbnails.** The existing queue and cache handle local previews.
  A worker reads the source and sends one buffer to Rust. Rust decodes the
  first frame, reduces it once, applies orientation and retries PNG sizes
  using the small image. JPEG, PNG, GIF, BMP and WebP are supported. Video
  frame extraction stays on the device. The source limit is 40 MiB and
  the native raster budget is 64 MiB per decode. These limits exclude
  temporary buffers and other jobs. The platform codec handles HEIC,
  oversized scalable images and simple lossless WebP above 8,388,608
  pixels. Malformed or excessively large inputs can leave the file badge
  in place. The PNG bytes may differ between encoders.
- **Chat maps.** Dart supplies local calendar flags, bookmarks, fold spans,
  question endings and normalized word IDs from the newest 400 spoken
  messages and up to five context rows. Rust computes boundaries and
  recurring subject groups. It returns ordered section ends and stable
  group numbers. Neither message text nor native pointers persist after
  the call. Flutter retains map layout, scrolling, coloring, accessibility
  and animation. Summary inference is unchanged. A rejected packet or
  unavailable library uses the existing grouping function.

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
| 120 chat marks, cold | 1.05 ms | 0.65 ms |
| 10,000 chat marks, cold | 11.59 ms | 2.12 ms |
| 50,000 chat marks, cold | 51.80 ms | 3.29 ms |
| 50,000 chat marks, warm | 2.26 ms | 1.22 ms |
| 2048 × 2048 PNG | 50.32 ms | 23.63 ms |
| 1960 × 2600 PNG | 46.25 ms | 23.70 ms |
| 3840 × 2400 lossless WebP | 46.16 ms | 46.08 ms via device codec |

The 50,000-message notification test with eight unread messages retained
all 196 compressed pages. First preparation took 0.18 ms median and 0.21 ms
at p95 over 21 fresh threads. Skipping irrelevant pages accounts for most
of that saving. The map measurements include the faster Dart question check.
The thumbnail measurements include worker startup and copying the source.
The device codec remained faster for the large WebP sample.

## Reproduction

After `make doctor` and `make bootstrap`, use the rustup targets for the
intended builds listed in [search setup](search-v1.md#build-and-verify).
Run the benchmarks on a macOS or Windows host.

```sh
(cd native/uplink_compute && cargo test --locked --release)
cd apps/uplink
flutter test --no-pub test/compute_asset_test.dart test/native_history_test.dart test/native_topics_test.dart test/native_thumbnail_test.dart
flutter test --no-pub --reporter expanded --concurrency=1 tool/perf/history_decode_bench.dart tool/perf/topic_group_bench.dart tool/perf/thumbnail_bench.dart
flutter test --no-pub integration_test/native_compute_test.dart -d DEVICE_ID
```

The asset test calls all four exported functions directly so that Dart
recovery cannot mask missing symbols. The device suite also exercises
notification selection, map grouping and a file worker together.
