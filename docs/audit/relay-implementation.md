# Relay reliability and device sync

17 December 2026 · Local implementation of the [relay audit](relay.md) · No fleet deployment

## Using it

In **Plugins → Added → Your devices**, sign in with the same Uplink account and enable the desired
groups on each device. The four new groups start off. Each needs a relay that supports sync v2
and a persistent directory. The existing plugin switch and earlier provider setup flows are separate.

| Group | Across devices | On this device |
| --- | --- | --- |
| Connection list | Recognized provider accounts and workspaces, display labels, ordering and supported workspace visibility and sync choices | Setup, actual availability, provider sign-out, build restrictions and hiding a listing locally |
| Plugin preferences | Translation language, known languages, automatic translation, reply suggestions, quiet hours and notification choices | Model downloads, permissions, hardware and OS notification state |
| Space reminders | Stable space and message references, deadlines and cancellations | Message text, titles and alerts on the originating device |
| Filters and spam preferences | Selected category visibility and spam defaults | Identifying exceptions, learned history and classifier state |

**My connections** matches opaque, account-scoped IDs from supported adapters. It lists a workspace
only once the adapter supplies a stable identity. Temporary absence leaves a listing intact.
Set up or manage the provider from the listing, rename it, move it to the top, hide it here or
forget it across the account. Forgetting leaves the provider signed in. Show removed listings
on an attached device to add one back. “Available on another device” means the account knows the
connection, with no live presence guarantee. The new records contain no provider sessions,
credentials, API keys, local paths, private message bodies or device approvals.

A pending or review message appears in the same section. Retain local app data if the store is
unreachable, unreadable, full or has changed identity. Turning off a group stops participation on
that device. Use Forget for an account-wide listing removal.

## What changed

| Area | Behavior and limits |
| --- | --- |
| [Routing](../../relay/lib/hub.dart) | An isolated satellite rejects shared room and directory work with a retry signal. Independent relays remain usable. Restoring the home link triggers a jittered reconnect. Existing divergent stores are preserved. |
| [Retention](../../relay/lib/held_store.dart) | Memory-only admissions on a persistent hub, unreadable segments and failed flushes invalidate continuity. Confirmed writes to a disk-backed room wait for a shared checkpoint with a 20 ms batching timer. At most 2,048 receipts wait per hub. An explicitly memory-only host can acknowledge admission to memory. |
| [Replay](../../lib/net/hub_carrier.dart) | A tagged join declares its backlog count and ends with an ordered binary marker. Space history waits for processing and its local checkpoint before advancing. A missing marker, wrong count or failed checkpoint leaves the previous cursor. Older ordinary joins never advance on time alone. Older own-room joins can use their existing mark. |
| [Space outbox](../../lib/voice/hangout_outbox.dart) | On capable hubs, ordinary retained space messages persist through a missing receipt and retry with backoff, keeping their signed message IDs. Bounded local queues, server quotas and expiry still apply. Live traffic, reactions and older senders keep their existing delivery contracts. |
| [Account storage](../../relay/lib/handles.dart) | The journal in `sync.log` overlays `handles.json`. Writes check the base revision and optional store epoch, return after journal flush, and accept an identical retry. Corruption blocks sync. The store refuses quota growth instead of evicting another account. Older readers keep their wire shape and a connection-scoped base where available. |
| [Device coordination](../../lib/me/me.dart) | Request IDs, stale-connection checks, conditional reads, coalesced sibling notifications and less frequent repair polling. The app and extension preserve revision information. Profile, provider and plugin choices retain the legacy document. The [four new groups](../../lib/plugins/portable_sync.dart) use separate sealed snapshots, item revisions, deterministic conflict resolution, deletion markers and per-account local pending state. |
| [Inbox lists](../../lib/kept_lists.dart) | Explicit set keys and linked chats, three-way merges and removals, fresh reads before writes and retries. Unrelated scalar flags and structured state stay outside the set merger. |
| [Push](../../relay/lib/pushes.dart) | Indexed registration lookup, a 1,024-entry queue, eight sends in flight, per-attempt results and protection against delayed removal of a replacement token. |
| [Route timing](../../lib/net/official_relays_io.dart) | Successful HTTP samples only. Sample each relay once and refine the current route and two finalists, up to 29 requests for 20 hosts. Selection estimates both legs and bypasses the normal margin when the current route is unusable. |
| [Circle history](../../relay/lib/circle_relays.dart) | Granted rooms can receive new sealed history through the CLI, embedded and headless paths. Capacity checks, bounded retries, deduplication, grant metadata on disk and revocation checks apply. Counters report admissions, failures and retries. An admission alone cannot prove recoverability. |
| [Operations](../../relay/lib/relay.dart) | Startup and drain gates, store failure reporting, dirty retries, file metadata failure responses, aggregate health counters, a 512 MiB provisioned service limit and a container with curl for APNs. |

## Deployment and recovery

1. Review and commit the app, `relay` and `extension` changes in their respective repositories before
   building. The fleet builder requires clean relay inputs. Save a consistent, access-controlled
   backup of the whole data directory before changing versions. Test recovery in isolation. Once
   upgraded, keep `sync.log`, `handles.json`, account files, associated keys and held segments together.
   Deleting the journal or copying a stale snapshot over it can lose accepted writes.
2. Upgrade the shared home before enabling new writers. Use a canary, verify `/livez`, `/readyz`,
   `/mesh` and the intended storage mode, then roll through the edges in small batches. The raw CLI
   defaults to memory for held messages. Configure `GHOST_HUB_KEEP_HELD=1` with a persistent data
   directory to enable disk retention. Generated and hosted configurations can differ.
   The readiness `storage` field describes held history. The account journal has its own durability
   flag. A memory-only relay can be ready.
3. Exercise a home partition, reconnect through another edge, concurrent edits, a cold restart and
   a full disk before enabling the new account groups. Check pending and refused room writes, sync
   conflicts and quota refusals, push drops, disk pressure and mesh links. Compare tail latencies,
   memory use and wake delivery against the existing build before widening deployment.
4. A failed [fleet batch](../../tool/lib/relay_rollout.mjs) attempts to restore its affected members
   and verify the mesh. Earlier successful batches remain in place. The standard deployment blocks
   automatic legacy downgrade with a populated journal or configured replica grants. For an
   incompatible store, retain the new files, stop widening the rollout and use a compatible forward
   repair. The single-host provisioner checks readiness and reports failure without fleet rollback.
5. Separately pilot circle history with `GHOST_FED_CIRCLES` on the sender and a valid
   `GHOST_FED_GRANTS` file, positive `GHOST_FED_CIRCLE_DISK` and disk retention on the CLI receiver.
   Check `circleHistorySend` and `circleHistoryReceive`. Validate replay after restart and withdrawal
   on both hosted variants before depending on it. [Fallback constraints](../CIRCLE_RELAYS.md)
   include consent before Direct and no automatic personal mailbox replication.

## Local evidence and remaining work

- The relay suite passed 1,133 tests and a 42-test follow-up including CLI health checks.
  The 397-test app run and follow-ups of 91 and 109 tests passed, with overlapping coverage.
  The hosted window passed 6 tests, the headless service 22 and the mocked
  rollout and release pipeline 10. The extension typecheck passed.
- The [local probe](relay_probe.dart) found zero split writes, rejected a stale second write,
  recovered the committed value before a directory snapshot, refused excess room retention and
  changed the continuity marker after a low-disk restart. A subsequent
  [two-relay regression](../../relay/test/room_home_test.dart) passed with the other 11 room-home
  tests. It checked that a receipt and the ordered replay end crossed the edge, only home stored the
  frame, and a sibling on home could read the same account revision.
- The [AOT benchmark](relay_push_bench.dart) used a fake sender and 50,000 registrations.
  Median time per 100 synthetic holds was 1.46 ms for a registered recipient and 1.31 ms for a
  miss. The [original ranges](relay.md#1-stop-scanning-the-phone-registry-on-every-offline-packet)
  were 216–382 ms and 261–520 ms respectively. This measures local CPU and queue work only.
- Remaining limits include timestamp-based replay with overlap instead of a durable per-frame
  resume log, in-memory peer forwarding, buffered legacy mail, bounded outboxes, whole-document
  legacy updates and retained deletion markers. Older blind writers cannot provide cross-device
  conflict guarantees. No automatic reconciliation of pre-upgrade divergent ciphertext is attempted.
- A verified independent two-hop path during a complete official outage, cold multi-host recovery,
  public fleet telemetry, physical-device provider setup, real APNs delivery and Linux load still
  need validation. The shipped grant identifies an official intermediary. There is no silent Direct
  fallback around the privacy requirement.
- Reviewed pack-specific settings, identifying spam exceptions, drafts, file shortcuts and bookmarks
  remain outside the new allowlist. They need feature-specific schemas, lifecycle and consent before
  general synchronization.

Run the probe and mock checks from the app root with resolved dependencies.

```sh
(cd relay && dart test -j 2 --timeout 4x -r expanded)
flutter test --no-pub test/relay_reliability_test.dart test/portable_sync_test.dart test/curl_relay_test.dart test/space_history_test.dart test/hangout_outbox_test.dart
node --test tool/ci/release_pipeline.test.mjs docs/audit/relay_rollout_checks.test.mjs
dart --packages=relay/.dart_tool/package_config.json docs/audit/relay_probe.dart
```
