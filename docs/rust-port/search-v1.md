# Desktop message search

The Graphite command palette can rank a complete, local Messages snapshot in a
Dart isolate or in a Rust library running on that isolate. Flutter continues to
own the editing field, actions, keyboard focus, preview, scrolling and
selection animation. Long worker result lists build rows near the viewport.
The existing inline path is the default.

## What qualifies

The pilot starts on the Messages tab after the initial incremental scan
finishes, with at least 20,000 indexed messages in one active profile.
`UPLINK_SEARCH_MIN_ROWS` overrides this provisional threshold for experiments.
The broad index reads up to 30 recent messages per linked chat. A phone
conversation may contribute only a snippet and draft. An account with 50,000
stored messages can therefore have a much smaller eligible snapshot.

All, mixed commands, filters, saved rules, scoped conversations, deep history,
partial scans and web keep the existing implementation. No search data is
persisted, sent to a server or recorded by the worker.

| Build setting | Behavior |
| --- | --- |
| `inline` | Existing palette, no worker or library |
| `dart` | Worker with bounded Dart ranking |
| `shadow` | Compare Rust and Dart answers, publish Dart only |
| `rust` | Load the packaged library with Dart fallback |

Use `UPLINK_SEARCH=rust node tool/release/release-mac.mjs` for the normal
signed Mac build. The Linux and Windows manual release workflows have a
`search` input. Only `rust` and `shadow` package the library. Return to
`inline` and rebuild to disable the worker. A native error can disable
native dispatch for the open palette without rebuilding.

### Local macOS build

Run `make doctor` and `make bootstrap` in the worktree first. From the root,
build the universal library and put it in the **local build product**. Flutter
by itself does not install this library. For small synthetic profiles use an
additional `--dart-define=UPLINK_SEARCH_MIN_ROWS=1`.

```sh
sh tool/build/build-compute.sh
(cd apps/uplink && flutter build macos --release --no-pub --dart-define=UPLINK_SEARCH=rust)
app=apps/uplink/build/macos/Build/Products/Release/Uplink.app
cp build/uplink-compute/mac/libuplink_compute.dylib "$app/Contents/Frameworks/"
codesign --force --sign - --preserve-metadata=entitlements "$app"
codesign --verify --deep --strict "$app"
```

## Correctness and lifetime

A profile bind assigns an epoch. The palette assigns a unique revision to
each snapshot and invalidates it as soon as sources change. The UI keeps
the ordered rows. Only text fields and dates travel in chunks to the worker.
It prepares strings once and reuses an in-memory index for subsequent edits.
The native interface is versioned by symbol name. A snapshot is bounded at
250,000 rows and 96 MiB of encoded input. Queries are bounded at 64 KiB.
The caller owns all transfer buffers. An invalid string or size falls back
to Dart.

The worker keeps one running request and the latest pending edit. A
thread-safe cancellation call advances the cancelled request ID. Rust checks
it every 64 candidates. The registry locks only for handle lookup and
retirement. Outstanding calls hold their own references. Closing a worker
retires its handle after the call returns.

The UI verifies epoch, revision, request ID, count, uniqueness, bounds and
row identity before applying a reply. Obsolete work is discarded. Enter
waits for the active request. A changed query or profile cancels that
action. A missing library selects Dart on the worker. A malformed reply
or three-second timeout retires the worker and retries the current request
on an independent Dart isolate. If that fails the palette uses inline Dart.

## Shared fixture

Each snapshot lists synthetic rows in encounter order. IDs are opaque numbers
within a snapshot. `copies` defaults to one and expands into consecutive IDs
starting at `id`. A repeated ID replaces the existing row in place.
The Flutter test supplies blocks of up to 30 messages per fake group, newest
first in the index. The group title is Harbor. The optional sender appears
before the group title in the detail. The empty filename leaves a trailing
space in the keyword field.

- Dart produces `foldedTitle` and `foldedSearch` with `kit/fold.dart`. The latter
  joins title, detail and keywords with a newline between fields.
- Each query has the original `typed` value, trimmed and folded text, the exact
  terms to send, expected ordered IDs and the total before limiting.
- Rust consumes the supplied strings and terms directly. Any unpaired
  surrogate stays on Dart. The `dartOnly` cases use UTF-16 code units to
  avoid silent replacement in a text codec.
- Score an exact folded title 4, prefix 3, substring 2 and presence of every
  term across the full text 1. Empty input scores 0. Exclude misses.
- Return up to 60 IDs by descending score, descending epoch milliseconds,
  ascending original title in Dart UTF-16 order, then encounter position.
  Every candidate has the same kind. Continue counting after the limit.

## Verification

```sh
(cd native/uplink_compute && cargo test --release --locked && cargo build --release --locked --lib)
cd apps/uplink
flutter test --no-pub test/command_search_v1_test.dart test/command_worker_test.dart test/message_worker_test.dart
flutter test --no-pub --dart-define="UPLINK_SEARCH_TEST_LIBRARY=$PWD/../../build/uplink-compute/mac/libuplink_compute.dylib" test/message_worker_test.dart
flutter test --no-pub --reporter expanded test/support/command_palette_bench.dart
```

The test library override is ignored in product builds. The PR workflow
also exercises the Linux shared library. The synthetic widget workload
counts source visits and isolates synchronous edits from virtual frame
pumps. The Rust example `search_cost` and Dart AOT program
`tool/perf/message_worker_bench.dart` isolate ranking and worker costs
respectively. Put the library in the executable's sibling `../Frameworks`
directory on macOS, `lib` on Linux or beside the executable on Windows.
Run the program with `dart` or `rust`. Add `--hits` to inspect synthetic
IDs. A requested Rust run fails on fallback.

## Release measurement

Build a **separate benchmark app** from `apps/uplink` with
`flutter build macos --release --no-pub -t tool/perf/message_palette_bench.dart`.
Copy and sign the library and local app as above. Run the executable
`"$app/Contents/MacOS/Uplink"` once per `UPLINK_BENCH=inline`,
`UPLINK_BENCH=dart` and `UPLINK_BENCH=rust` environment setting, alternating
their order. Keep the window size and display fixed. Rebuild the ordinary
app before using it outside the benchmark.

The benchmark mounts AppShell with synthetic message and phone sources.
It exercises the real Messages tab, editing callbacks, search and rendering
with 1,667 chats and 50,010 messages. The two worker modes use identical UI
and input with a factory that records completion and checks the backend.
The inline control runs the existing palette. The first eight edits warm
the app. Each run then measures 48 edits, including dense hits, multi-term
queries and misses. It waits 70 ms after each result frame. The worker
runs also replace one message and measure the refresh including the 300 ms
debounce. The inline scanner has no completion signal for these two phases.

The `PALETTE` JSON reports microseconds and process peak RSS in bytes.
Each sample lists edit number, start time, synchronous callback duration,
response duration, end-of-frame duration, frame number, total matches
(−1 for inline) and ordered synthetic result positions. The end-to-end
metric pairs the result frame with Flutter's raster-finish timestamp. It
excludes physical display scanout and OS keyboard delivery.

### Results on one Mac

Apple M5, macOS 27.0, Flutter 3.47.6 release AOT, Impeller, 1240 × 850
logical pixels. A local Flutter host ran the benchmark entry point without
production plugins. Each column is the median of three independent runs.
All 56 edits in each run produced the same ordered rows across all three
paths. Both workers also agreed on totals and the refresh. The Rust runs
checked that Rust served each query.

| Metric | Current inline | Dart worker | Rust worker |
| --- | ---: | ---: | ---: |
| Warm synchronous edit p95 | 35.24 ms | 0.17 ms | 0.33 ms |
| Warm edit to result raster finish p95 | 42.03 ms | 60.11 ms | 29.82 ms |
| Warm result frame build p95 | 9.49 ms | 3.02 ms | 7.04 ms |
| Warm result frame raster p95 | 0.99 ms | 1.03 ms | 2.40 ms |
| Tab open to complete results | — | 246 ms | 272 ms |
| One message replaced to refreshed results | — | 552 ms | 584 ms |
| Peak process RSS | 296 MiB | 305 MiB | 335 MiB |

The three warm p95 results were 42.03, 41.89 and 43.55 ms inline,
60.65, 60.11 and 44.38 ms on the Dart worker, and 29.82, 29.71 and
30.60 ms on Rust. An earlier three-run worker comparison measured
43.98 ms for Dart and 29.90 ms for Rust. Frame scheduling affects these
numbers. The worker comparison uses the same bounded top-60 policy,
snapshot transfer, folding and viewport-based list. The comparison to
inline includes both the ranking and list changes.

Keep the experiment opt-in. The warm gain clears the 5 ms threshold
on this stress test. Native setup, refresh and memory cost more here.
Before enabling by default, measure reuse and row counts on typical
profiles without collecting content, confirm memory and frame budgets,
and repeat on other supported devices. No conclusion about small inboxes,
high-refresh smoothness or other operating systems follows from these runs.
