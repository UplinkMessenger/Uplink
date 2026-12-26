# Relay reliability and device sync

17 December 2026 · Implementation and recovery guide for the [relay audit](relay.md)

## Using it

In **Plugins → Added → Your devices**, sign in with the same Uplink account and enable the desired
groups on each device. All six optional groups start off. Each needs a relay that supports sync v2
and a persistent directory. The existing plugin switch and earlier provider setup flows are separate.

| Group | Across devices | On this device |
| --- | --- | --- |
| Connection list | Recognized provider accounts and workspaces, display labels, ordering and supported workspace visibility and sync choices | Setup, actual availability, provider sign-out, build restrictions and hiding a listing locally |
| Plugin preferences | Translation language, known languages, automatic translation, reply suggestions, quiet hours and notification choices | Model downloads, permissions, hardware and OS notification state |
| Space reminders | Stable space and message references, deadlines and cancellations | Message text, titles and alerts on the originating device |
| Unsent drafts | Uplink friend, group, space and thread text with a seven-day expiry and separate concurrent copies | SMS, edits, attachments, replies, mentions and sending |
| Reviewed plugin settings | Declared switches and menu values for exactly the same reviewed package | Free text, plugins with incoming rules, unreviewed versions, installation, permissions and device paths |
| Filters and spam preferences | Selected category visibility and spam defaults | Identifying exceptions, learned history and classifier state |

**My connections** matches opaque, account-scoped IDs from supported adapters. It lists a workspace
only once the adapter supplies a stable identity. Temporary absence leaves a listing intact.
Set up or manage the provider from the listing, rename it, move it to the top, hide it here or
forget it across the account. Forgetting leaves the provider signed in. Show removed listings
on an attached device to add one back. “Available on another device” means the account knows the
connection, with no live presence guarantee. Connection records exclude provider sessions,
credentials, API keys, local paths, private message bodies and device approvals.

A pending or review message appears in the same section. Retain local app data if the store is
unreachable, unreadable, full or has changed identity. Turning off a group stops participation on
that device. Use Forget for an account-wide listing removal.

### Drafts

Enable **Sync unsent drafts** separately on each device. Type an unsent message, then choose
**Resume a synced draft** in the empty composer on a second device. Choose the desired copy
or discard one you no longer want. Selecting a draft does not send a message. Sending or clearing
a draft retires the loaded revision. A newer edit on another device survives. Drafts use the
account's sealed relay slot and the device's local preferences for pending state. Text over
8 KiB stays local. Expired copies disappear from selection and are pruned on the next exchange.
This expiry does not guarantee physical erasure of old journal segments or backups.

### Reconciling a previous relay

Use the affected account and reconnect through the original satellite once home is available.
In **Your devices**, choose **Recover synced data** and confirm the merge. Repeat for each
satellite with missing data. The satellite only returns the authenticated identity's own
encrypted records. The device opens them locally, reads the current home revision and combines
eligible values. Home keeps its provider records and unrelated fields. Inbox sets honor observed
removals, linked chats keep their timestamped entries, and newer versions win for profile text,
plugin choices and enabled groups. The same action reconciles a changed store identity with the
local copy. A failed group remains available for retry. Source records are never deleted.

Reopening an ordinary space through its original satellite requests surviving history under the
same replay fence as the home backlog. A successful home join and matching satellite room token
are required. The app authenticates and deduplicates messages and retains the combined history
locally. There is no bulk upload of old frames to home. Restricted rooms and circle replica frames
remain under their existing grant and membership checks.

### Outage routing

With two active, distinct Direct grants in one circle, the app asks before revealing its address to
the first host. That host resolves the destination from its own live circle grants and opens the
second leg. The client verifies the destination's relay signature and node. The saved destination
contains no Direct node, so losing the hop cannot silently connect straight to the destination.
The first host can see the client's address and hub traffic. Neither endpoint needs a working
official hub, but both Direct paths still need connectivity. A bridge shuts down on grant withdrawal,
expiry or host shutdown. Normal routing resumes when an official relay responds.

## What changed

| Area | Behavior and limits |
| --- | --- |
| [Routing](https://github.com/UplinkMessenger/relay/blob/main/lib/hub.dart) | An isolated satellite rejects shared room and directory work with a retry signal. Independent relays remain usable. Restoring the home link triggers a jittered reconnect. Existing divergent stores are preserved. |
| [Peer forwarding](https://github.com/UplinkMessenger/relay/blob/main/lib/federation.dart) | With a data directory, waiting receipts follow a batched journal flush. Pending packets survive a restart until expiry. The journal binds to the relay identity. Failed reads block forwarding and readiness. A crash after delivery but before cleanup can produce a duplicate. |
| [Retention](https://github.com/UplinkMessenger/relay/blob/main/lib/held_store.dart) | Memory-only admissions on a persistent hub, unreadable segments and failed flushes invalidate continuity. Confirmed writes to a disk-backed room wait for a shared checkpoint with a 20 ms batching timer. At most 2,048 receipts wait per hub. An explicitly memory-only host can acknowledge admission to memory. |
| [Replay](../../../lib/net/hub_carrier.dart) | A tagged join declares its backlog count and ends with an ordered binary marker. Space history waits for processing and its local checkpoint before advancing. A missing marker, wrong count or failed checkpoint leaves the previous cursor. Older ordinary joins never advance on time alone. Older own-room joins can use their existing mark. |
| [Space outbox](https://github.com/UplinkMessenger/core/blob/main/src/spaces/room/say.rs) | On capable hubs, ordinary retained space messages persist through a missing receipt and retry with backoff, keeping their signed message IDs. Bounded local queues, server quotas and expiry still apply. Live traffic, reactions and older senders keep their existing delivery contracts. |
| [Account storage](https://github.com/UplinkMessenger/relay/blob/main/lib/handles.dart) | The journal in `sync.log` overlays `handles.json`. Writes check the base revision and optional store epoch, return after journal flush, and accept an identical retry. Corruption blocks sync. The store refuses quota growth instead of evicting another account. Older readers keep their wire shape and a connection-scoped base where available. |
| [Device coordination](../../../lib/me/me.dart) | Request IDs, stale-connection checks, conditional reads, coalesced sibling notifications and less frequent repair polling. The app and extension preserve revision information. Profile, provider and plugin choices retain the legacy document. The [six optional groups](../../../lib/plugins/portable_sync.dart) use separate sealed snapshots, item revisions, deterministic conflict resolution, deletion markers and per-account local pending state. |
| [Inbox lists](../../../lib/chat/kept_lists.dart) | Explicit set keys and linked chats, three-way merges and removals, fresh reads before writes and retries. Unrelated scalar flags and structured state stay outside the set merger. |
| [Push](https://github.com/UplinkMessenger/relay/blob/main/lib/pushes.dart) | Indexed registration lookup, a 1,024-entry queue, eight sends in flight, per-attempt results and protection against delayed removal of a replacement token. |
| [Route timing](../../../lib/net/official_relays_io.dart) | Successful HTTP samples only. Sample each relay once and refine the current route and two finalists, up to 29 requests for 20 hosts. Selection estimates both legs and bypasses the normal margin when the current route is unusable. |
| [Circle history](https://github.com/UplinkMessenger/relay/blob/main/lib/circle_relays.dart) | Granted rooms can receive new sealed history through the CLI, embedded and headless paths. Capacity checks, bounded retries, deduplication, grant metadata on disk and revocation checks apply. Counters report admissions, failures and retries. An admission alone cannot prove recoverability. |
| [Operations](https://github.com/UplinkMessenger/relay/blob/main/lib/relay.dart) | Startup and drain gates, store failure reporting, dirty retries, file metadata failure responses, aggregate health counters, a 512 MiB provisioned service limit and a container with curl for APNs. |

## Deployment and recovery

1. Review and commit the app, `relay` and `extension` changes in their respective repositories before
   building. The fleet builder requires clean relay inputs. Save a consistent, access-controlled
   backup of the whole data directory before changing versions. Test recovery in isolation. Once
   upgraded, keep `forward.log`, `sync.log`, `handles.json`, account files, associated keys and held segments together.
   Deleting the journal or copying a stale snapshot over it can lose accepted writes.
2. Upgrade the shared home before enabling new writers. Use a canary, verify `/livez`, `/readyz`,
   `/mesh` and the intended storage mode, then roll through the edges in small batches. The raw CLI
   defaults to memory for held messages. Configure `GHOST_HUB_KEEP_HELD=1` with a persistent data
   directory to enable disk retention. Generated and hosted configurations can differ.
   The readiness `storage` field describes held history. The account journal has its own durability
   flag. The managed rollout also requires `forwardDurable`, `peerJournal` and six sync slots.
3. Exercise a home partition, reconnect through another edge, concurrent edits, a cold restart and
   a full disk before enabling the new account groups. Check pending and refused room writes, sync
   conflicts and quota refusals, push drops, disk pressure and mesh links. Compare tail latencies,
   memory use and wake delivery against the existing build before widening deployment.
4. A failed [fleet batch](../../../tool/lib/relay_rollout.mjs) attempts to restore its affected members
   and verify the mesh. Earlier successful batches remain in place. The standard deployment blocks
   automatic legacy downgrade with a populated journal or configured replica grants. For an
   incompatible store, retain the new files, stop widening the rollout and use a compatible forward
   repair. The single-host provisioner checks readiness and reports failure without fleet rollback.
5. Separately pilot circle history with `GHOST_FED_CIRCLES` on the sender and a valid
   `GHOST_FED_GRANTS` file, positive `GHOST_FED_CIRCLE_DISK` and disk retention on the CLI receiver.
   Check `circleHistorySend` and `circleHistoryReceive`. Validate replay after restart and withdrawal
   on both hosted variants before depending on it. [Fallback constraints](../../network/circle-relays.md)
   include consent before Direct and no automatic personal mailbox replication.

## Local evidence and remaining work

- The follow-up suite passed 1,138 relay tests, 498 app tests and 10 rollout and release checks.
  A separate 64-test relay run includes journal compaction and identity checks. The simulated
  Direct network verified a two-leg signed connection and message delivery. Two account clients
  exercised draft conflicts, package settings, deletion and replacement-store recovery.
- The original relay suite passed 1,133 tests and a 42-test follow-up including CLI health checks.
  The 397-test app run and follow-ups of 91 and 109 tests passed, with overlapping coverage.
  The hosted window passed 6 tests, the headless service 22 and the mocked
  rollout and release pipeline 10. The extension typecheck passed.
- The [local probe](../../../tool/perf/relay_probe.dart) found zero split writes, rejected a stale second write,
  recovered the committed value before a directory snapshot, refused excess room retention and
  changed the continuity marker after a low-disk restart. A subsequent
  [two-relay regression](https://github.com/UplinkMessenger/relay/blob/main/test/room_home_test.dart) passed with the other 11 room-home
  tests. It checked that a receipt and the ordered replay end crossed the edge, only home stored the
  frame, and a sibling on home could read the same account revision.
- The [AOT benchmark](../../../tool/perf/relay_push_bench.dart) used a fake sender and 50,000 registrations.
  Median time per 100 synthetic holds was 1.46 ms for a registered recipient and 1.31 ms for a
  miss. The [original ranges](relay.md#1-stop-scanning-the-phone-registry-on-every-offline-packet)
  were 216–382 ms and 261–520 ms respectively. This measures local CPU and queue work only.
- Remaining limits include timestamp-based replay with overlap, buffered legacy mail,
  bounded outboxes, whole-document legacy updates and retained deletion markers. Older blind
  writers cannot provide cross-device conflict guarantees. Recovery needs the original
  satellite and readable records. Client reconciliation cannot recover erased data.
- A physical multi-host outage, physical-device provider setup, real APNs delivery and sustained
  Linux load still need validation. Identifying spam exceptions, file shortcuts and bookmarks
  remain outside the new allowlist.
