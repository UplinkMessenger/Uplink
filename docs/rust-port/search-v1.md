# Search v1 pilot

This standalone Rust library ranks a complete, authorized, unfiltered Messages
snapshot. The Flutter app still uses its existing search. There is no native
loader, worker deployment or change to account storage in this pilot.

## Reproduce from the repository root

Use the repository Flutter toolchain and run `make doctor` and `make bootstrap` in
the worktree. The native crate pins Rust 1.94.1 and has no runtime dependencies.

```sh
(cd apps/uplink && flutter test --no-pub test/command_search_v1_test.dart)
(cd apps/uplink && flutter test --no-pub --reporter expanded test/support/command_palette_bench.dart)
(cd native/uplink_compute && cargo test --release --locked)
(cd native/uplink_compute && cargo run --release --locked --example search_cost -- --hits)
```

The first test drives the existing Graphite palette through the Messages tab.
Both suites check the same [fixture](../../native/uplink_compute/fixtures/search_v1.json).
The benchmark uses fake local inboxes with 31 messages per chat. The broad
index considers the newest 30. It runs eight edits, warms up once, repeats
six times, then changes one message in the first chat. The read counter counts
visits to the message builder, including work that may later be discarded.

The Flutter test measures synchronous editing callbacks with frames pumped
separately. The native example measures optimized ranking and the cost of
cloning prepared strings and building an index. Its optional `--hits` output
lists the total and ordered IDs for each size and query. These two clocks
cover different work. Use the Flutter run for behavior and source reads.
Use the Rust run to track algorithm changes. Neither measures input-to-paint
latency in the shipped app.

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

Fixtures are checked against the mounted app at the source baseline. When
the Dart ranker is extracted, verify that it also passes these cases before
connecting either implementation to the factory.

## Integration boundary

Claude owns Flutter, the injected test worker and the Dart fallback. Codex owns
the native crate, fixtures and future native adapter. Keep All, filters, scopes,
deep history, saved rules, actions and web on their existing Dart routes.

1. Allocate a fresh profile epoch on each bind. Use a unique revision across
   index instances. Advance it on edits, restoration, replacement, deletion,
   permissions and membership changes. The current palette generation alone
   misses several of these events.
2. Submit one immutable snapshot and monotonic request IDs off the UI thread.
   Another thread must be able to cancel a query. The Rust scan polls a
   per-request flag and returns no partial results. Keep that flag set until
   the worker has drained.
3. Match the reply's epoch, revision and request to the current intent before
   resolving any IDs. Retire outdated requests. On missing IDs or invalidated
   data, retry the latest authorized query on Dart as a whole. Publish rows,
   total, cursor and scroll together. Enter must never open an earlier result.
4. Keep native selection disabled by default. On timeout quarantine the
   handle, disable native dispatch and use the independent Dart path. Free
   resources only after outstanding calls complete.

## Gate before app integration

Record aggregate eligible row counts, reuse per revision and rebuild frequency
without collecting query text, message bodies, identifiers or account data.
Compare input to painted results in matched release builds with the optimized
Dart isolate, including cold setup, refresh, transfers and stale replies.
Require identical results, at least 5 ms of repeatable p95 improvement for
the qualifying workload, safe fallback and no frame, memory or startup
regression. Exercise the switch during a query. If ordinary sessions cannot
repay setup, keep Dart and investigate the cost of rebuilding the index.
