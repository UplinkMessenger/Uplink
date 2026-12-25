# Uplink performance audit, 16 December 2026

The baseline was Uplink 0.13.73+301 at `e85b1fdd`, including relay `065e0eb0`. The first section records the changes made after that review. The original findings below it preserve the baseline measurements and refer to line numbers at the time of the audit.

## Implementation and verification

The original performance pass ran 702 checks on macOS arm64, including app, relay, voice, Android session and performance tests. The compatibility pass reran the affected suites against the files prepared for publication. Static analysis passed on the changed Dart files. The desktop reconnect test now waits for a reply before checking the phone's state. The 420-person signed-history test uses a two-minute command-line timeout on a busy host.

The web build now includes the Material and Cupertino icon families referenced by Flutter widgets. The existing custom bootstrap continues to omit service worker registration. Browser rendering, physical-device frame times, live calls and production traffic remain unmeasured.

| Scenario | Baseline | After cleanup |
|---|---|---|
| Files metadata lost after the log arrives | Retry and restart could both miss a folder | The cursor stayed at 0 through the failure. Retry recovered Photos at 1 and reopening kept it. A compatible relay returned the final log and metadata in one GET. |
| Ten notifications while a thread read was blocked | 10 outstanding reads | 1 outstanding read and 1 trailing read, both for 120 messages |
| Warm standalone address lookup with 200 friends | 67.74 ms median | 28 µs median across seven lookups |
| Ten preference changes with 10,000 messages | 13,590,690 characters | 1,359,069 characters in one combined write, 90% fewer than the baseline |
| A message for another linked chat | 419 widget rebuilds per event | 0 with a chat-specific event. Events in the open chat still averaged 478.5. |
| Open-ended 4 MiB media request | 4,194,560 sealed bytes before playback could start | 262,160 sealed bytes in the first read and 2 reads overall. Each of six responses matched the source. |
| One slow relay during a full round | 0 results visible while waiting for the last relay | 19 visible, both callers sharing the round, then all 20 visible |
| Quiet title bar refresh with a known current official relay | Up to 20 connections and 80 GETs | 1 connection and 4 GETs. These are per-refresh budgets. Map and recovery sweeps are separate. |
| Compiled offline mailbox, depth 0 / 500 / 1,000 / 1,400 | 11.44 / 32.10 / 48.49 / 53.18 µs per accepted packet, first run | 3.45 / 3.35 / 3.47 / 3.45 µs. Depth had little effect in this run. |

The initial local Flutter probes ran sequentially in debug mode. The final storage count comes from the compatibility rerun, with ten preference updates in one event-loop turn followed by a flush. The new media probe uses the player's default read-ahead. Its three mixed-batch first-byte times were 82, 24 and 30 ms. The old probe constrained read-ahead, so compare initial byte counts directly and treat the timings as illustrative. Neither experiment decoded video. At 200 friends the first native worker still needed 2.13 seconds for peer setup. Reusing its results took under a millisecond in this fixture. Cold setup now runs off the native UI thread.

The corrected [held-store benchmark](https://github.com/UplinkMessenger/relay/blob/main/tool/held_store_bench.dart) accepted 16,384 deliveries and refused zero in each mode. Memory took 153 ms, disk including all flushes took 215 ms, and the hub restored all 16,384 in 1,658 ms. The baseline disk benchmark counted attempts and used a different restart path.

### What changed and what still needs measurement

- Files now publishes contiguous changes with the matching cursor, repairs gaps in cached logs and skips redundant replay and writes. A legacy relay still uses the separate metadata request. Native and browser transfers have inactivity deadlines. The Files screen builds rows lazily and caches sorted views and folder counts. A widget test covers 5,000 files and 100 folders.
- Standalone stores write the original top-level `prefs`, `buddies`, `next` and `threads` fields in one atomic record. Old clients can read new writes and newer clients see edits made after a downgrade. A build that previously saved split history is migrated back on open. The split copy stays in place until the combined record reads back correctly. Missing or malformed split history stops the migration. The app batches preference changes and caches the encoded history until a conversation changes. A single preference change still writes the combined record, including browser sealing. Large native history encodes run off the UI thread.
- Linked adapters can target updates to one chat and merge helper history in batches. WhatsApp, Signal, Matrix and helper-backed chats can read the selected row without building and sorting the whole list. Global changes can still refresh the whole view. Rooms index messages and reuse timeline and thread data. Notes handle staggered device arrivals. Call-level polling rotates through at most four peers per fast tick when native levels are missing, with periodic full quality checks.
- Desktop launch overlaps local plugin scanning with the update check. Approval and revocation checks still gate activation. Native scans run in a worker and still examine installed versions for fallback. The web shell can render while the selected emoji font loads.
- Relay status publishes partial results, reuses recent full sweeps and keeps explicit server retry waits. Phone reconnects limit the delay behind stale local candidates. Paired media can pipeline a second piece with a compatible phone and retains the sequential fallback. With 32 pieces, a new phone can complete an upload in 17 rounds with the same data volume. This is a request budget, pending testing on hardware. The public source includes the relay and voice package changes alongside the client.

## Original priorities

| Order | Work | Evidence | Expected benefit | Effort |
|---|---|---|---|---|
| 1 | Commit Files changes and their cursor together | Reproduced across a restart | A successful retry shows the right list | Medium |
| 2 | Index friends and coalesce conversation reloads | 67.7 ms for one lookup at 200 friends, ten reads outstanding for ten events | Shorter pauses when opening and receiving messages | Medium |
| 3 | Keep chat history out of preference writes | 13.6 million characters written for ten tiny changes | Less typing and sync jank, less disk work | Medium to large |
| 4 | Scope linked chat updates to the conversation | 419 rebuilds for an event in another chat | Smoother chat and lower background CPU | Medium |
| 5 | Start media with one chunk, then enlarge reads | Median time to first body bytes fell from 397 to 69 ms locally | Faster playback starts and seeks | Small to medium |
| 6 | Share relay checks and separate the title bar from the map | 19 of 20 responses yielded zero visible results | Less traffic and faster status updates | Medium |
| 7 | Move peer setup off the UI thread and shorten launch waits | Peer setup scaled with friend count, desktop launch waits for the update feed | Faster launch and reconnect | Medium |
| 8 | Maintain relay mailbox totals incrementally | 4.6–5.5× more time per accepted packet at high depth in two runs | Less relay event loop delay during offline bursts | Medium |

The ordering weighs frequency, severity and how directly the evidence supports a change. Effort is an estimate.
Desktop users with many friends may benefit from moving peer setup into the second item.
The timings above describe the local experiments. Production gains still need measurement.

## Baseline measurements and proposed fixes

### 1. A Files refresh can skip a change after a network interruption

[FilesSpace._read](../../lib/files/files_store.dart#L2241) advances `seq` as it reads each operation. The operations
stay in a temporary list until after signature checks and a separate `api.info()` request. If that request fails,
the cursor has moved and the operations have never reached `_log`. [The next successful refresh](../../lib/files/files_store.dart#L2201)
replays and saves the incomplete list.

I ran the actual relay on loopback with a writer and two independent readers. The writer created **Photos**.
One reader saw it. For the other, the test interrupted just the final metadata request.

| Reader step | What happened |
|---|---|
| Cold empty refresh | PUT space, GET log after 0, GET space |
| Unchanged refresh | GET log after 0, GET space |
| Refresh after the new folder | The log arrived, metadata failed, cursor 1, no folder |
| Retry | GET log **after 1**, GET space, no error, no folder |
| Save cache, reopen and refresh | Cursor 1, no folder, no error |

The other reader still saw Photos. This is a client consistency problem. The experiment found no deletion on the relay.

**First fix** — Stage the cursor locally through pagination. Publish a checked prefix and its cursor atomically.
Treat metadata freshness independently where possible. Keep the existing rules for an unavailable key, a reset log
and changes in roster trust. Check existing caches for a cursor that exceeds the last contiguous stored entry and
replay from a known good position. Check for gaps within the stored sequence too. Test an interrupted second page as well as the final metadata failure. Require
both readers to converge after retry and reopening, with each operation applied once.

**Then reduce work** — Each visible Files space [polls every 45 seconds](../../lib/files/files_store.dart#L649).
Return usage, limits and pending upload information with the final log page when supported. This can remove one
serial round trip on the unchanged path. Keep the existing calls for older relays. When the log, roster, trust
inputs and metadata are unchanged, skip [full replay and snapshot writes](../../lib/files/files_store.dart#L2227).
A change arriving during a refresh should trigger a trailing read if its sequence is still ahead.

### 2. A single conversation update can multiply expensive lookups

[ThreadScreen](../../lib/ui/chat/thread.dart#L400) starts [a full window reload](../../lib/ui/chat/thread.dart#L704) for every
matching or global change. With the phone deliberately held busy, ten changes to the same thread started ten outstanding
`messages(limit: 120)` calls. That measures calls at the Flutter boundary. The [paired desktop cache](../../lib/desktop/remote.dart#L217)
can absorb some reads before they reach the phone. Android [queries both SMS and MMS](../../android/app/src/main/kotlin/com/infamousvague/ghostmessaging/Store.kt#L669)
on a background worker. Dart maps the results and folds edits, tips and reactions on every completion. Each older
page grows the requested window by 300.

Each reload also [asks for the conversation's encryption state](../../lib/ui/chat/thread.dart#L490). In standalone mode,
[a single address lookup](../../lib/standalone/standalone.dart#L270) builds every friend's state, then finds one.
[states and person](../../lib/standalone/chats.dart#L144) repeatedly scan the list, and [the buddy getter](../../lib/standalone/standalone.dart#L200)
decodes the entire JSON list on each call. This makes the common case with distinct usernames quadratic.

| Distinct friends, no pictures | Median single address lookup, 7 runs | Median peer setup, 3 runs |
|---:|---:|---:|
| 10 | 0.62 ms | 122 ms |
| 50 | 5.80 ms | 422 ms |
| 100 | 19.49 ms | 1,366 ms |
| 200 | 67.74 ms | 2,164 ms |

These are separate debug-mode tests. Peer setup runs when populating the network's peers. A normal message does
not perform that entire setup.

**Change** — Decode buddies once per saved revision. Index confirmed friends by normalized username and device ID,
preserving newest-device selection and all other confirmed IDs. Answer one address directly. Invalidate on changes,
account switches and wipe. Allow one active thread read and one trailing refresh, merging the largest requested
window and any read intent. Ignore superseded results. Then add cursor paging and a changed-row path with full
reload as fallback. Verify read markers, scroll anchors, older edits, reactions, deletions and same-name devices.
A burst entirely inside one pending read should need at most two reads.

### 3. A preference write serializes the entire chat history

[StandaloneCalls._save](../../lib/standalone/standalone.dart#L158) encodes preferences, friends and
[all threads and rows](../../lib/standalone/chats.dart#L101) synchronously, then queues each complete string.
This covers standalone desktop, the browser and the iOS standalone path. The Android and legacy paired
[username overlay](../../lib/standalone/overlay.dart#L83) also re-encodes its conversations on chat saves.
[Draft changes](../../lib/standalone/chats.dart#L812) and message changes can both save.

| Synthetic messages, 80 ASCII characters each | Synchronous median per preference change | Characters passed to storage for 10 changes |
|---:|---:|---:|
| 100 | 0.43 ms | 135,690 |
| 1,000 | 2.43 ms | 1,350,690 |
| 10,000 | 20.00 ms | 13,590,690 |

The sink only counted characters. Disk, browser encryption and database costs are excluded. Ten writes at each
size reached the sink. At 10,000 messages the debug median alone exceeded a 60 Hz frame's 16.7 ms budget.

**Change** — Store preferences and the friend directory separately from per-thread history. As an interim step,
coalesce superseded snapshots **before** encoding and bound queued work. Keep durable message changes recoverable,
preserve write order and flush on lifecycle transitions, restart and tab handoff. Migrate a copy first, validate
it, and retain the old store until the new one is readable. Verify that changing a preference writes zero history
rows and that a burst of incoming messages survives a restart.

### 4. Linked chats rebuild for activity in other conversations

With a 412 × 892 viewport, a 60-message chat and a two-chat in-memory network, I counted Flutter widget builds
over ten events per case. Idle averaged **0** builds, sending to the other chat **419**, and sending to the visible chat
**477.5**. These are builds in the test window. They don't measure raster time, a production Telegram client or
a full desktop shell.

[InboxChatScreen](../../lib/ui/inbox/inbox_ui.dart#L421) listens to the entire network, searches the full chat list,
recomputes threads and reverses the timeline. [Typing updates](../../lib/inbox/account_helper.dart#L1732) also
notify the network. [WhatsApp](../../lib/inbox/whatsapp.dart#L655) and [helper-backed networks](../../lib/inbox/account_helper.dart#L1179)
can construct and sort a chat list just to find the selected chat. The fake network returned a ready-made list.

**Change** — Add per-chat revisions for messages, metadata and typing. Subscribe the timeline only to inputs it
displays. Keep keyed rows for unchanged messages and their run boundaries, following the room UI. During
[helper history loads](../../lib/inbox/account_helper.dart#L1873) merge a page once by message ID instead of
[scanning and sorting for each insertion](../../lib/inbox/account_helper.dart#L907). Preserve local send reconciliation,
reply order, late cards, merged chats and reactions. Target idle-level timeline builds for other-chat events.

### 5. The player waits for the whole first batch

[FileStream](../../lib/files/file_stream.dart#L552) waits for the first requested run to be downloaded, opened,
written and read back before sending the first body bytes. The default is 16 × 256 KiB for a large enough range.
A small explicit range already requests less.

I requested `bytes=0-` from the real loopback player using a 4 MiB synthetic payload and an in-memory sealed
source. Both settings used one chunk of read-ahead to isolate batching. I timed from the connected request to the
first nonempty response body and separately to completion. All six complete responses were byte-checked.

| Batch | First source read | First bytes, three trials | Median full response | Source reads |
|---|---:|---:|---:|---:|
| 16 chunks | 4,194,560 bytes | 397 / 813 / 339 ms | 416 ms | 1 |
| 1 chunk | 262,160 bytes | 90 / 26 / 69 ms | 470 ms | 16 |

At 10 Mbit/s the difference in initial transfer size alone is about 3.15 seconds, assuming constant throughput.
Actual playback also depends on player range selection, caching, the codec and RTT. The first-byte timer stops before
video decoding.

**Change** — Start cold reads and distant seeks with one authenticated chunk. Use large sequential batches for
the rest and cap speculative reads after a seek. Also test streaming the first verified chunk from within one
large response. Keep the end-of-file integrity check. Compare first video frame, bytes fetched after seeking,
requests, underruns and total time at 20, 80 and 200 ms RTT. The follow-up probe above covers the mixed strategy over loopback.

### 6. Status checks cost a full sweep and wait for the slowest relay

The [title bar](../../lib/ui/network/relay_pill.dart#L189) consumes the same [20-relay sweep](../../lib/net/official_relays.dart#L146)
as the map. [Native checks](../../lib/net/official_relays_io.dart#L32) make four GETs over one connection per
responding relay. When all answer, one sweep is **20 connections and 80 GETs**. The visible quiet timer alone
can therefore generate 600 connections and 2,400 GETs per hour. The open map runs six times as often.
Those are calculated budgets, excluding failures, initial refresh and other callers. Web skips these probes.

[Automatic selection](../../lib/net/auto_relay.dart#L82) requests a sweep eight seconds after startup when enabled
and eligible, even if the title bar just finished one. [Fallback](../../lib/net/circle_fallback.dart#L226) has its
own ten-second timer and can request a sweep when the official hub isn't up or while using a fallback. The
visibility check on the title bar's timer doesn't gate those explicit calls.

Holding one response back yielded **19/20 answered, zero notifications, no published status**. A concurrent
caller awaiting [refresh](../../lib/net/official_relays.dart#L239) returned immediately, so selection could use stale
answers. The native outer timeout also replaces the entire round with nulls if the 12-second deadline wins.

**Change** — Give every caller the same in-flight future. Publish the current relay early, batch map updates,
retain completed results on timeout and distinguish stale from down. Reuse fresh measurements for selection.
Measure the active relay alone for the quiet pill, with full rounds for map, selection and recovery. Keep
recovery working in the background, keep tunnel routing intact and compare equivalent latency samples.
Verify that two callers share a round and that one slow responder cannot erase 19 good results.

[Hub reconnects](../../lib/net/hub_carrier.dart#L627) also use deterministic backoff. Simulate a relay restart
with many clients. If synchronized retry peaks appear, add bounded jitter to ordinary retries while retaining
explicit server waits and immediate recovery when the device network changes.

### 7. Launch and reconnect have several independent costs

* [Peer setup](../../lib/standalone/chats.dart#L190) derives one conversation key synchronously per eligible buddy on
  each full rebuild. The table in finding 2 measures that function alone. The compiled crypto benchmark measured
  3.75 ms median thread CPU for one derivation. [Net._readPeers](../../lib/net/net.dart#L1296) then awaits contact
  names serially before [route startup](../../lib/net/net.dart#L869) can continue. Derive in a bounded worker on
  native platforms, reuse unchanged in-memory peer entries scoped to both identities, and resolve display names
  in a batch independently. Invalidate on account or key changes, removals and sign-out. Profile the browser
  separately because [runAside on web](https://github.com/UplinkMessenger/crypto/blob/c1906506139c27896db74ef2011a1af9b9f0ffc2/lib/aside_web.dart#L6) executes locally.
* [Desktop launch](../../lib/desktop/main.dart#L204) awaits [the update feed](../../lib/desktop/ui/launch_splash.dart#L68)
  before starting the phone link and loading the main shell. The feed wait has an eight-second budget, with a
  separate ten-minute download budget and a 100 ms polling interval. These are configured waits. Start independent
  local work during the check and use completion events. Keep required updates, lock state and restart coordination
  authoritative. Measure time to usable cached chat separately from time to online.
* [Mobile](../../lib/main.dart#L236) and [desktop](../../lib/desktop/main.dart#L275) await plugin loading.
  [Directory enumeration](../../lib/plugins/pack/installed.dart#L565), [package reads, hashing and parsing](../../lib/plugins/pack/installed.dart#L622)
  cover all installed copies synchronously even though approvals can run in an isolate. A timer cannot interrupt
  this synchronous work. Move file processing to a worker and check older versions only as required for fallback.
  Preserve approvals and revocations before activation.
* [Web launch](../../lib/web/app.dart#L212) waits up to one second for the selected emoji font alongside language
  loading. The default Noto asset is about 4.8 MiB locally before transport compression. Measure the cold browser
  waterfall, fetch the chosen font earlier and render a usable shell while it loads. Verify emoji-only names and
  first-message layout. The build already avoids preloading all four sets.

### 8. Offline mailbox insertion scales with the number waiting

[Hub._hold](https://github.com/UplinkMessenger/relay/blob/ce9bf9907441d5103c94cbe69fac9b8275662db0/lib/hub.dart#L2523) sums the mailbox lengths and scans it again for sender and place counts
on ordinary offline delivery. The compiled [benchmark](../../tool/perf/mailbox_bench.dart) measured the next 100
accepted packets for each of 16 mailboxes, 256 bytes per packet, without disk storage. Each number is the
median of seven rounds in microseconds per packet. The run order alternated.

| Depth before each group | Run 1 | Run 2 |
|---|---:|---:|
| 0 | 11.44 | 13.33 |
| 500 | 32.10 | 42.85 |
| 1,000 | 48.49 | 77.73 |
| 1,400 | 53.18 | 73.82 |

Wall time varied under host load. The queue-depth effect repeated. Online delivery bypasses this work.
Maintain per-mailbox totals and per-sender and per-place usage with the existing accounting. Update them on
restore, admission, expiry, drain, requeue and removal. Check totals against a reference scan after randomized
sequences. Compare CPU, memory and online delivery p95 while other recipients accumulate queued messages.

**Benchmark caveat** — I also ran the existing [disk benchmark](https://github.com/UplinkMessenger/relay/blob/ce9bf9907441d5103c94cbe69fac9b8275662db0/tool/held_store_bench.dart#L19).
It labeled 800,000 attempts as held, yet reloaded 250,000 records. It divides by attempts even when admission
fails. It also times just the final flush against the entire store size, although [earlier flushes](https://github.com/UplinkMessenger/relay/blob/ce9bf9907441d5103c94cbe69fac9b8275662db0/lib/held_store.dart#L412)
already wrote most bytes. Its full load took 37.5 s at best, but [the real hub](https://github.com/UplinkMessenger/relay/blob/ce9bf9907441d5103c94cbe69fac9b8275662db0/lib/hub.dart#L1453)
uses a different metadata-only restore path. Exclude these timings from capacity planning. Measure accepted and
refused deliveries separately, time all flushes and exercise a real hub restart.

## Additional baseline observations

These follow from source inspection. Their relative benefit needs device or traffic measurements.

| Path | Cost and next experiment |
|---|---|
| [Files list](../../lib/files/ui/files_screen.dart#L347) | Progress [can notify every 120 ms](../../lib/files/files_store.dart#L604). The page also listens to Voice and its room, filters and sorts, and [creates every list row configuration](../../lib/files/ui/files_screen.dart#L581). [Folder counts](../../lib/files/ui/files_screen.dart#L234) scan files and folders per folder. Use lazy list creation as in the grid, cached descendant counts and progress-only listeners. Test a transfer with 5,000 files and 100 folders. |
| [Upload queue](../../lib/files/files_store.dart#L1048) | One upload runs at a time. [Native HTTP](../../lib/files/files_http_io.dart#L10) sets a connect timeout, while headers and body progress have no explicit application deadline. [Browser fetch](../../lib/files/files_http_web.dart#L20) also waits. Test stalled headers and a stalled mid-body stream. Abort the specific request on inactivity, reconcile the relay offset before resuming, and let unrelated queued work proceed. |
| [Paired phone media](../../lib/desktop/remote.dart#L1115) | A 12 MiB handoff uses 32 sequential 384 KiB requests and about 16 MiB of base64 before framing. At 80 ms RTT that adds 2.56 s of serial waits. Test a small negotiated window or cumulative acknowledgments with ordered writes, backpressure and legacy fallback. [Reads](../../lib/desktop/remote.dart#L1050) also wait per piece. |
| [Reconnecting to a phone](../../lib/desktop/link/link.dart#L326) | The relay socket can already be joined while local candidates are tried sequentially, with 1.5 s per TCP connect and separate handshake waits. Bound the local preference window, prioritize recent successes and allow only one session to advance pairing state. Test stale addresses after moving networks. |
| [Rooms](../../lib/voice/hangout.dart#L1871) | Adding one message builds ID and sender sets, copies and sorts up to 5,000 retained messages. [The UI](../../lib/ui/calls/hangout_screen.dart#L1293) remakes thread counts, rows and positions. Index IDs, maintain thread summaries and append in order with a merge path for late arrivals. Check equal timestamps, deletes, edits and scrolling at the retention limit. |
| [Calls](https://github.com/UplinkMessenger/voice/blob/f5ad3332794d59f2757c5662837f0dd0b9b83752/lib/rtc.dart#L445) | Without native audio levels, visible calls can request full stats serially per peer every 150 ms. Eight peers imply up to about 53 requests/s. There is already an overlap guard. Profile CPU and audio glitches during uploads, extend native level support and keep link quality on its slower cadence. |
| [Notes](../../lib/notes/notes_doc.dart#L188) | A successful request starts a 30 s cooldown shared by later requests. A new device hello shortly afterwards can wait most of that interval. Check this with two staggered starts. Consider deduplication by newly seen device and document version while preserving a global traffic limit. |
| [Settings](../../lib/kit/settings_kit.dart#L221), [transitions](../../lib/ui/common/common.dart#L996) and [painters](../../lib/ui/calls/recording_mixer.dart#L265) | Some sites from the previous audit still create curved animations or text painters without explicit disposal. Prefer owned animations or simple curve tweens where equivalent, and dispose temporary painters. Repeat open/close cycles with allocation tracking before claiming retained memory. |

The earlier [November](performance-audit.md) and [December](performance-audit-2.md) fixes for lazy chat rows,
scoped room notifications, stopped idle call animations, image decode bounds and relay socket cleanup have
regression coverage. Keep those paths intact. Avoid applying the raw crypto throughput numbers to every transfer.
Native Files already [pipelines upload work](../../lib/files/files_store.dart#L1234), [parallelizes downloads](../../lib/files/files_store.dart#L1596)
and [offloads large request hashes](../../lib/files/files_api.dart#L58).

## Scope and reproduction

I followed user-facing paths through the Flutter messenger, its web and desktop entry points, Android messaging,
the linked network adapters, the voice and crypto packages and the relay. The review sampled shared hot paths.
It did not exercise every platform, bridge binary, plugin, separate operator app or external network. There was
no production traffic, signed-in account, physical device, live call or release frame trace in these measurements.

On macOS arm64 with Dart 3.13.5, 391 existing tests passed in three runs (25, 231, 135) at the baseline.
The follow-up [notification and storage probes](../../test/perf_audit/notification_probe.dart), [Files retry test](../../test/perf_audit/files_refresh_test.dart) and [media probe](../../test/perf_audit/first_byte_probe.dart) all passed. They assert outcomes and work counts without timing thresholds. Files retry now runs in the ordinary suite. The timing probes are opt-in.

Flutter probe timings use the debug test runner and include host contention. The Flutter samples in the tables come
from the final sequential run. Build counts include initial builds and rebuilds during each observation, after
the screen settled. The crypto benchmark measures compiled thread CPU time. The mailbox benchmark measures
wall time in a compiled executable. The timings are useful for ranking and repeat comparisons on the same host.

Run from the repository root with dependencies already resolved.

```sh
flutter test --no-pub -r expanded --concurrency=1 \
  test/perf_audit/files_refresh_test.dart \
  test/perf_audit/notification_probe.dart \
  test/perf_audit/first_byte_probe.dart
dart analyze test/perf_audit tool/perf/mailbox_bench.dart
dart compile exe tool/perf/mailbox_bench.dart -o /tmp/uplink-mailbox
/tmp/uplink-mailbox
dart compile exe tool/perf/crypto_bench.dart -o /tmp/uplink-crypto
/tmp/uplink-crypto
```

The main follow-up test groups used the following commands. The app suite allows extra time for the 420-person signed-history fixture on a busy host.

```sh
flutter test --no-pub --concurrency=2 --timeout 2m \
  test/{standalone,web_start,web_build,files_io_cut,files_space_screen,files_space,files_stream,files_web,files_space_signed}_test.dart \
  test/{desk_link,desk_texts,desk_own,desk_updates,overlay,pack_installed,net,official_relays,official_relays_io,hub_alive,auto_relay,circle_fallback}_test.dart \
  test/{inbox_account_helper,inbox_screens,inbox_matrix,inbox_whatsapp,inbox_signal,inbox_telegram,inbox_thread_ui,inbox_threads,inbox_reactions}_test.dart \
  test/{perf_lists,perf_rooms,perf_rebuilds,perf_verify,notes_doc,hangout,hangout_early_delete,hangout_outbox,space_history,big_rooms,voice,voice_channels,aside}_test.dart
(cd services/relay && dart test --concurrency=3 test/{mailbox_totals,held_overhead,held_store,hub_before,hub_socket,hub_v2,audit_fix_A,wire_budget,files,files_hardening,files_limits}_test.dart)
(cd packages/uplink_voice && flutter test --no-pub)
```

The baseline checks ran in these groups using shell brace expansion.

```sh
flutter test --no-pub test/{perf_lists,perf_rebuilds,perf_rooms,perf_verify}_test.dart
flutter test --no-pub --concurrency=3 \
  test/{official_relays,official_relays_io,net,hub_alive,files_stream,files_io_cut,files_web}_test.dart \
  test/{desk_updates,standalone,desk_texts,jump_to_latest,kept_writer,picture_decode}_test.dart \
  test/{space_history,inbox_threads,chat_rows,forward_secrecy}_test.dart
flutter test --no-pub --concurrency=2 \
  test/{desk_link,notes_doc,auto_relay,circle_fallback,files_space,files_body_sha,stream_view_key,chat_rows_sync}_test.dart
```

### Verification before shipping changes

1. Repeat standalone upgrade, downgrade and browser tab handoff on devices with representative data.
   The automated round trip exercised native files and a sealed in-memory browser store. Verify mixed
   client, relay and paired phone versions on devices.
2. Use the [app driver](../../integration_test/perf_app_test.dart) in profile mode against a local relay with separate
   test data. Capture cold and warm launch, chat switch, typing under incoming traffic, a 5,000-message room,
   scrolling during file transfer and a group call. Record p50/p95 build and raster time separately, frames over
   the device refresh interval, CPU and peak memory. Include a midrange Android phone and a desktop.
3. Repeat network scenarios with fixed RTT, throughput and interruptions. Record time from send to remote display,
   first playable frame, bytes and connections per idle hour, and reconnect time. Compare the same data and
   machine before and after each change. Check the browser independently for long main-thread tasks and first paint.
