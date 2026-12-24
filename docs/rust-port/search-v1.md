# Native command and inbox search

On macOS, Windows, Linux, Android and iOS, Rust selects and orders results
for both command palettes and the conversation list. Web uses the Dart
implementations selected at compile time. Flutter still owns the available
data, access checks, operator parsing, case and quote normalization, local
dates, cursor, previews, highlighting, actions and animation.

| Request | Matching and result handling |
| --- | --- |
| Messages and scoped or extended history | Reuse a compact native index for the active message set. |
| All, files, people, spaces, plugins and actions | Rank changing rows by relevance, kind, time, title and encounter order. Merge up to 60 message winners with the other kinds and carry forward the full match count. |
| Classic commands | Match every term. Sort by band, worst term tier and original position. Glacier renders groups and keyword context. |
| Facets and collections | Union alternatives within a field, intersect fields starting with the smallest set and count values excluding the current field. Preserve the first four examples. |
| Saved rules | Use all eligible matches in encounter order, including matches beyond the display limit. Flutter applies actions to current references. |
| Conversation list | Match snippets, drafts, names, linked aliases, spaces and phone digits after the existing visibility checks. |

The stateless Rust operation borrows UTF-16 fields for one call. The Dart
adapter batches dynamic rows at 1,024 entries or 65,536 code units and
keeps the previous winners ahead of new candidates to preserve stable ties.
A classic menu sorts its complete command list. Uncapped rule scans append
matches in source order. No native pointer outlives its call.

If a compact index fails, a string cannot round-trip through UTF-8, a reply
is invalid or the three-second timeout expires, the palette retires that
index and retries with the stateless Rust operation. Unpaired surrogates
survive as their original code units. If Rust itself is unavailable, the
preview displays a retry message, classic and inbox lists return no matches
and failed saved searches stay due. There is no native Dart fallback.

## Setup and memory

- Index the same local candidates the palette already has permission to
  show. Recent search reads up to 30 messages per linked chat or space.
  Extended or scoped search can read up to 200 per linked chat or 300 per
  space. Phone conversations may contribute only a snippet and draft.
  No index is built at application launch or persisted to disk.
- Keep Flutter row references in encounter order. Create commands and
  action closures as results need them. Finish the incremental source scan
  before ranking and build long result lists near the viewport.
- Up to 96 rows and 16,384 UTF-16 code units use a direct Rust call.
  Larger snapshots run in an isolate. It requests one batch at a time,
  stopping at 1,024 rows or after reaching 128 Ki code units. A single
  large row can exceed that target. Only strings and dates cross over.
- Transfer short-lived packets with a 128 KiB target and a 4 MiB hard
  limit. Dart folds non-ASCII titles, metadata and queries. Rust folds
  ASCII titles in place. The folded title is the prefix of the combined
  search text. Only differing originals need extra bytes for sorting.
  Each row uses offsets into one UTF-8 buffer. No per-row strings survive
  in Rust. The ABI caps the snapshot at 250,000 rows and 96 MiB of text
  and caps each query packet at 64 KiB. These limits exclude allocator
  capacity, row offsets and the Flutter app's own memory.
- A handle accepts ordered batches and rejects queries until every row
  has arrived. Reuse the index for edits within one revision. Retire it
  on a source or scope change, account switch or close. The worker keeps
  one active request and the latest edit. Cancellation is checked every
  64 candidates. Calls hold their own references after handle lookup.
- Flutter validates profile epoch, revision, query ID, count, unique
  in-range slots and row identity before publishing. Enter waits for the
  active reply. A changed query or profile discards the pending action.

## Build and verify

Install Rust through rustup. The crate pins the toolchain. Flutter invokes
`hook/build.dart` and bundles the resulting library as a native
asset for each requested ABI. No manual library copy or feature flag is
needed. Web builds skip the hook's native work.

For cross-builds run `rustup target add` from `native/uplink_compute` for
the requested targets. The release scripts prepare the corresponding
targets. For local Flutter commands the common ones are

| Build | Rust targets |
| --- | --- |
| Universal Mac | `aarch64-apple-darwin`, `x86_64-apple-darwin` |
| Android | `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android` as selected |
| iPhone or iPad | `aarch64-apple-ios` |
| iOS Simulator | `aarch64-apple-ios-sim` or `x86_64-apple-ios` |

Run from the repository root with the pinned Flutter SDK.

```sh
make doctor
make bootstrap
(cd native/uplink_compute && cargo test --release --locked)
flutter test --no-pub test/ui/command_palette/command_search_v1_test.dart test/ui/command_palette/command_worker_test.dart test/compute/message_worker_test.dart test/ui/command_palette/command_palette_sources_test.dart test/compute/palette_engine_test.dart
```

The Flutter tests load the packaged library, force both execution paths
and exercise profile changes, rapid edits, stale replies, malformed input,
timeouts, mobile layout, scope changes and extended history. The parity
suite explicitly imports the browser matcher as a test oracle. It compares
mixed ordering, counts, classic command tiers, Unicode, malformed input,
phone digits and uncapped results across batches.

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
- The compact index takes UTF-8. The fixture's historical `dartOnly`
  cases also exercise the stateless native UTF-16 path in the parity suite.
- Score an exact folded title 4, prefix 3, substring 2 and presence of every
  term across the full text 1. Empty input scores 0. Exclude misses.
- Return up to 60 IDs by descending score, descending epoch milliseconds,
  ascending original title in Dart UTF-16 order, then encounter position.
  Every candidate has the same kind. Continue counting after the limit.

## Release benchmarks

Use the Dart SDK bundled with the pinned Flutter version. From the repository root
run the following on a Mac. The palette target is a standalone benchmark
that exits after printing its result. Rebuild the normal entry point
before launching the app again.

```sh
dart build cli --target=tool/perf/message_worker_bench.dart --output=build/search-pilot/worker
build/search-pilot/worker/bundle/bin/message_worker_bench
flutter build macos --release --no-pub -t tool/perf/message_palette_bench.dart
build/macos/Build/Products/Release/Uplink.app/Contents/MacOS/Uplink
flutter build macos --release --no-pub -t lib/main.dart
```

The first program measures the worker from creation through first reply,
then warm edits. Input rows already exist. It excludes Flutter. The palette
entry point exercises loading, ranking and rendering in the actual widget.
It fails if Rust does not answer, a frame is missing or refreshing the
changed message produces the wrong result.

The `PALETTE` JSON reports microseconds and peak process RSS in bytes.
Each sample lists edit number, start time, synchronous callback duration,
response duration, end-of-frame duration, frame number, total matches
and ordered synthetic result positions. The end-to-end metric pairs the
result frame with Flutter's raster-finish timestamp. It excludes physical
display scanout and OS keyboard delivery.

### Messages benchmark before extending the matcher

These measurements are for the Messages implementation at `027185fdb`
before the remaining palette and inbox paths moved to Rust. They do not
measure mixed search or filters. The synthetic runs used Apple M5, macOS 27, Flutter 3.47.6 release
AOT, Impeller and a 1240 × 850 window. A minimal local macOS host loaded
the Flutter app frameworks without production plugins. The workload has
1,667 chats with 30 recent English messages each. Eight warm-up edits are
followed by 48 measured edits per run. A source replacement includes the
palette's 300 ms refresh timer. The inline baseline has no completion signal
for startup or refresh. The historical comparison builds come from
`ba1762af6`. The inline comparison includes the change to viewport-based
list building. The native comparison uses the same list design.

Each cell is the median of three interleaved launches per implementation.
Every run returned the same ordered results across all 56 edits. All
three worker implementations also agreed on totals, the opening result
and the refresh.

| Metric | Original inline | Dart worker | Earlier Rust | Compact Rust |
| --- | ---: | ---: | ---: | ---: |
| Open Messages to complete rendered results | — | 232.61 ms | 263.70 ms | 227.10 ms |
| Peak process RSS | 295.06 MiB | 313.41 MiB | 333.88 MiB | 277.56 MiB |
| Refresh after one edit to a message | — | 536.36 ms | 584.09 ms | 516.26 ms |
| Warm edit to result raster finish p95 | 43.30 ms | 45.14 ms | 30.25 ms | 30.11 ms |
| Synchronous input callback p95 | 36.03 ms | 0.17 ms | 0.29 ms | 0.30 ms |
| Result frame build p95 | 9.50 ms | 2.93 ms | 6.88 ms | 6.73 ms |
| Result frame raster p95 | 0.96 ms | 1.01 ms | 2.50 ms | 2.36 ms |

Compared with the earlier Rust build, peak process memory fell by 56.32 MiB
(17%) and opening fell by 36.60 ms (14%). The warm Rust p95 ranges overlap
(29.28–30.77 ms before, 29.19–30.84 ms now). The improvement here is in
setup, refresh and memory. Compared with inline search, compact Rust
shortened warm p95 by 13.19 ms (30%) and lowered the process peak by
17.50 MiB. Inline startup and refresh were unmeasured.

### Worker costs without Flutter

Three fresh release CLI processes ran the sizes in ascending order.
Numbers below are the median of the three first replies and the median
warm p95 at each size. The 30-row case includes resolving the library for
the first time. Larger cases reuse that process. The 120-row case is the
first one here that creates an isolate.

| Messages | First reply | Warm p95 |
| ---: | ---: | ---: |
| 30 | 0.487 ms | 0.005 ms |
| 90 | 0.106 ms | 0.012 ms |
| 120 | 0.262 ms | 0.023 ms |
| 1,020 | 1.373 ms | 0.123 ms |
| 10,020 | 13.261 ms | 1.151 ms |
| 50,010 | 65.217 ms | 5.808 ms |

Measure typical and multilingual profiles, mobile memory pressure and
frame timing on target devices before drawing broader conclusions. A
single Mac stress test cannot predict the experience on every display or
phone. These benchmarks use generated rows and collect no account data.
