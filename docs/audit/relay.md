# Uplink relay audit

> This is the pre-change audit. See the [implementation and rollout notes](relay-implementation.md)
> for the changes, current checks and remaining limits. The trial patches apply to the original
> revision only. The client and rollout reproductions now assert the corrected behavior.

17 December 2026 · App 0.14.1+303 at `7a72bbcd` with local changes · Relay `8839960` · [Reproduce the checks](#verification)

**Fix acknowledgements and conflicting writes before syncing more account data.** A device can receive success for a change that other devices never see. An unrelated plugin update can erase newer profile data. During a low-disk restart, the relay can lose a held message while continuing to report the old history start. These are repeatable local results. Production incidence is unknown.

**The first speed change I would ship is an index for push registrations.** Today every eligible offline packet searches every registered device. An [isolated prototype](relay-push-index-trial.patch) removed that scaling cost in two workloads. The first connection feature I would ship is a private list of accounts and workspaces, with a clear next step on each device. It would let a laptop show both Slack workspaces chosen on a phone even when only one is ready on the laptop.

| Order | Work | What users should be able to rely on | Evidence |
| --- | --- | --- | --- |
| P0 | Keep one authoritative store during outages | Offline edits stay visibly pending until the right server accepts them | Two-relay partition test |
| P0 | Make acceptance, persistence and replay explicit | A green check survives a restart within its stated guarantee. Rejoin resumes after the last locally saved packet | Disk, capacity and interrupted history tests |
| P0 | Prevent one writer from replacing another writer’s work | A plugin change, profile edit and new phone pin all survive simultaneous edits | Server and client interleavings |
| P1 | Correct circle recovery claims and connect the missing pieces | The app can demonstrate where a second copy was stored and recover from it | Startup trace and isolated receiver test |
| P1 | Index push registrations, improve relay selection, reduce polling | No fleet-wide scan per offline packet. A broken route loses to a working one | Local benchmarks and simulated paths |
| P1 | Gate deploys on readiness, persistence and mesh recovery | A failed batch has a known recovery state | Mock rollout tests |
| P2 | Add connection metadata and portable settings in stages | The same choices appear everywhere, with sign-in and permission state specific to each device | [Coverage and proposed contract](#what-to-sync) |

## What was examined

I traced the Dart relay, federation, storage, client transport, mobile and desktop sync, extension writer, hosted and headless relays, and deployment tools. I checked the SDK join path for compatibility. This is a working-tree audit with synthetic traffic, no customer records, live provider sign-ins, production probes or deployments. At the time of this audit the app, relay and configuration were unchanged. The trial diffs apply to separate copies of the relay. Latencies describe one arm64 Mac. Fleet versions, host resources, actual traffic, Linux disk latency and real region-to-region timing remain unmeasured.

### Where data travels

| Operation | Normal path | Consequence |
| --- | --- | --- |
| Rooms, presence, most directory and account work | Client WebSocket → selected edge → configured room home, when linked. Named federation lookups and home records have their own handling. [Routing](../../relay/lib/hub.dart#L237) | Several regional entry points still depend on one shared store. Changing edges does not move the data. |
| Direct messages | Local devices, federation forwarding or a held mailbox. The account’s own room also distributes selected copies. [Hub](../../relay/lib/hub.dart#L2375) · [Own room](../../lib/net/own_room.dart#L496) | An edge can deliver some messages while failing shared-state operations. One overall online indicator hides this distinction. |
| Files and other shared HTTP services | Native clients map official endpoints to the shared host. Browser same-origin and custom relay paths can differ. [Endpoint selection](../../lib/net/official_relays.dart#L104) | Moving the WebSocket may do little for an upload. Measure each service separately. |
| Recovery and continuous sync | Account backup, two sealed directory records, the account’s own room, circle-specific state and paired-phone transport all have different scopes. [Account](../../lib/account/account.dart#L1570) · [Me](../../lib/me/me.dart#L653) | A successful account restore is insufficient evidence that all device preferences or connections converged. |

## Reliability findings

### 1. An isolated edge can accept writes into a different store

**Reproduced.** The [server probe](relay_probe.dart) started a regional relay with the home link down. A client joined a room, received `ok=true` for a sync write and could read `version-A` locally. The edge held one room frame. Restoring the link caused a `4012` reconnect. The same client then read `null` and replayed zero frames. The edge still held one frame and home held zero. This proves divergence and invisibility after reconnection. The test did not erase the original edge copy.

[Hub._goesHome](../../relay/lib/hub.dart#L250) decides routing when the client signs in. [checkRoomHome](../../relay/lib/hub.dart#L284) switches connections when the link changes, with a [30-second check](../../relay/lib/hub.dart#L1640) as backup. A reconnect changes the destination without reconciling the isolated store. [OwnRoom._put](../../lib/net/own_room.dart#L423) already refuses certain kept sends while apart. General directory writes and ordinary room history lack the same protection. [Me tracks the URL](../../lib/me/me.dart#L783) when deciding whether an empty sync record indicates loss. One edge URL can represent two different stores, and two edge URLs can front the same store.

**Change.** Advertise a stable store ID, generation and per-service readiness. For a configured satellite, return a retryable unavailable result for authoritative reads and writes while home is unreachable. Never interpret that as an empty account. Keep local delivery and explicit standalone hosting available. Persist pending changes on the device before attempting them, reuse the same operation ID after reconnect, and clear the pending indicator only on an authoritative receipt. Back off with jitter and wake the outbox on a healthy route. For any pre-existing divergent data, preserve both copies and reconcile on an authorized client. Never blindly copy a stale encrypted snapshot over a newer one.

**Release test.** Disconnect before hello, between read and write, and after commit before reply. Reconnect through another edge and through the original edge. A new device must see each committed change once. No false empty read or silent local success is allowed. Test an independent self-host alongside the satellite.

### 2. A successful hold can be lost without resetting continuity

**Reproduced.** With `keepHeld=true` and a simulated [low drive-space signal](../../relay/lib/traffic.dart#L245), one offline packet was held in memory, then zero were restored after a graceful stop and restart two minutes later. The relay reported the same `started` value. With ordinary space, the same test restored one packet and preserved the start. This case exercises the managed disk guard, without filling a real drive.

[Hub._hold](../../relay/lib/hub.dart#L2568) can admit a RAM-only frame when the disk path is unavailable. [Both stop paths](../../relay/lib/hub.dart#L1662) derive clean continuity from the federation waiting count. That check misses memory-only admissions. [HeldStore](../../relay/lib/held_store.dart#L400) buffers records, normally for up to 200 ms or 4 MiB, and [close](../../relay/lib/held_store.dart#L540) can ignore flush errors. A returned sequence alone does not prove stable storage. A failed disk read can also look like an absent frame. Distinguish transient read failures from expired or removed records.

**Change.** Track accepted and durably flushed generations, memory-only entries, failed reads and incomplete recovery. Invalidate continuity before fallback or partial recovery. Preserve it only after all relevant stores and queues confirm a clean flush. Return distinct outcomes for forwarded, temporarily queued, durably held, refused and delivered to a device. Keep retryable work on the sender until the promised receipt is obtained. Batch durable commits with a bounded delay and measure latency. Limit outstanding bytes and signal backpressure when the queue fills.

[The peer queue](../../relay/lib/federation.dart#L2199) also lives in RAM. Test a process kill with a disconnected peer, quota exhaustion and a slow recipient. Add jitter to [peer retries](../../relay/lib/federation.dart#L542) and expedite on restored connectivity. Preserve the client’s existing [message retries](../../lib/friends/friends.dart#L221) and deduplication. A packet missing at the relay does not establish permanent loss in the recipient’s conversation.

### 3. Room retention and replay need explicit receipts

**Capacity.** The server probe limited the hub to one retained room, filled it and submitted a second [keepCopy](../../relay/lib/hub.dart#L2595). The call returned true while the second room retained zero frames. [The lower-level keep operation](../../relay/lib/hub.dart#L1277) can decline without reporting why. A regular own-room writer relies on a subsequent [liveness reply](../../lib/net/own_room.dart#L423). A responsive server can still have refused retention.

**Replay.** [HubCarrier](../../lib/net/hub_carrier.dart#L1054) advances an ordinary room cursor after a 30-second settling timer with overlap. [The server](../../relay/lib/hub.dart#L2749) replies to the join before the backlog finishes. A [client test](relay_client_checks_test.dart) let the reply through, withheld a binary frame and shortened the timer to 50 ms. Rejoining returned nothing. Clearing the cursor recovered byte 42. This models an interrupted backlog, not arbitrary packet loss on a functioning TCP stream. Even an ideal 1 MiB/s transfer takes 32 seconds to drain the [32 MiB room limit](../../relay/lib/hub.dart#L1233), before decoding or storing the frames. The other per-room limits are 5,000 frames and 30 days. Global pressure can shorten that window.

**Change.** Return an admission result per operation, including quota, expiry and persistence mode. Negotiate a room generation and ordered sequence. Send a replay-complete marker in the same ordered stream as the backlog, since [text replies can bypass queued binary data](../../relay/lib/hub.dart#L2901). Save the highest contiguous sequence only after local application and storage. Resume with overlap and deduplication, and explicitly report history truncated by retention. Use the [own-room mark path](../../lib/net/hub_carrier.dart#L1112) as a starting point. Keep older clients on the legacy path, including SDK clients that omit `after`. Test concurrent live messages, overlapping joins, duplicate frames, large histories, interruptions and a store failure before cursor commit.


### 4. Three kinds of account changes share one overwriteable record

**Reproduced twice.** In [Handles](../../relay/lib/handles.dart#L1548), two readers saw the same base. Both replacement writes returned success. Only B remained. A newly opened reader before a forced save still saw the original. After save it saw B. This establishes a window between acceptance and disk visibility, without killing a process. In the [Flutter reproduction](relay_client_checks_test.dart), real [PluginSync](../../lib/plugins/plugin_sync.dart#L359) read the profile at time 100, awaited a plugin switch and then wrote a merged plugin list. A profile edit to time 101 during the await reverted to 100. The test injects a second writer through a fake device and store.

- Plugin choices, profile text and selected provider sign-ins share `curl-keep`. [The encrypted counter](../../lib/me/me.dart#L813) helps detect rollback. Two clients can still advance from the same counter, and the relay accepts a replacement without checking its base. A strict read protects against some missing or unreadable records. It cannot protect the interval after the read.
- [Me’s request table](../../lib/me/me.dart#L635) normally keys by response kind and network. A second same-key request removes the first waiter. An earlier timeout can remove the next waiter. Overlapping reads are sometimes coalesced. The [profile writer](../../lib/me/me.dart#L1196), [plugin sync](../../lib/plugins/plugin_sync.dart#L359), [sign-in sync](../../lib/inbox/curl_sync.dart#L203) and [the extension](../../extension/src/ghost/account.ts#L209) still have independent read/modify/write cycles.
- [Per-record limits](../../relay/lib/handles.dart#L114) are 128 KiB for `curl-keep` and 256 KiB for `keep`, measured on encoded strings. [Combined limits](../../relay/lib/handles.dart#L983) are 64 MiB with 8 MiB daily growth per tracked place. At global pressure, unnamed disconnected identities can lose records in insertion order. At full 128 KiB per record, 512 records alone fill 64 MiB. That is a capacity illustration, not an estimate of current usage. A vanished record can then halt strict writers via [curlLost](../../lib/me/me.dart#L795).

**Near-term fix.** Coordinate reads and mutations per account and store, apply network or Marketplace side effects outside the write cycle, and validate account, store and connection generation after awaits. Give requests a unique echoed ID, bind timeout removal to the exact waiter and complete outstanding work on disconnect. Serialize same-kind work against older relays. Keep a persistent pending queue and surface rejected size, quota and stale-generation errors.

**Cross-device fix.** A client queue cannot serialize another phone, browser extension or laptop. Implement the [versioned contract below](#proposed-sync-contract). Protect confirmed data from opportunistic eviction, with explicit quotas and a recovery path. Never treat unreadable state as a new empty account.

### 5. Kept lists can create invalid values and undo edits from a second device

[KeptLists](../../lib/kept_lists.dart#L44) walks the phone’s `inbox_` prefix and merges incoming strings as separator-delimited sets. The prefix covers real lists, [scalar switches](../../lib/inbox/inbox.dart#L1250) and [structured data](../../lib/inbox/inbox.dart#L784). The [desktop](../../lib/desktop/main.dart#L320) limits its own contribution to chat links, but sends an old cached copy of other fields back with them.

**Reproduced.** Pulling `inbox_on_slack=on` over `off` produced `off\u001fon`, a third invalid value. A desktop that had read one pin, followed by a phone adding another and the desktop linking a chat, replaced the two pins with the old single pin. Union alone can also resurrect removed items. [Me.kept](../../lib/me/me.dart#L684) and the cached `_pulled` flag need distinct cases for genuinely empty, unreadable and unavailable data.

**Change.** Replace prefix capture with an explicit schema. Use a single typed register for a switch, keyed add/remove records for pins and mutes, existing link timestamps for linked chats, and a validated schema for structured rules. A desktop should submit only its changed link. Preserve unknown keys, record removals until stale devices must refresh, and clear caches and deferred jobs on account change. Migrate malformed values with a review or a safe local fallback. Avoid interpreting them as a request to sign in or out.

### 6. Circle backup and fallback are incomplete in the shipping paths

The [circle relay design](../CIRCLE_RELAYS.md#L142) describes history copies, offline DMs and automatic fallback. The code has useful components for each. I traced the shipping startup paths and tested the receiver separately. With space available and the same grant, [the probe](relay_probe.dart) got `full` for both history and held mail with the CLI’s callback configuration and retained zero of each. Supplying the two callbacks produced `ok` and retained one of each. This isolates the receiver behavior. A running multi-host failover still needs to be demonstrated.

| Layer | What is connected | Gap to close |
| --- | --- | --- |
| Sender | [CLI](../../relay/bin/relay.dart#L130) makes a link available to Files. [Hub](../../relay/lib/hub.dart#L1308) has optional history and DM hooks. | Its [Hub constructor](../../relay/bin/relay.dart#L210) omits `CircleCopies`. The [unit fixture](../../relay/test/circle_relays_test.dart#L49) supplies collaborators directly. |
| Room membership | [CircleCopies](../../relay/lib/circle_relays.dart#L488) can associate a child room with a joined circle. | [App joins](../../lib/net/hub_carrier.dart#L1028) omit the circle claim this code expects. Check both initial join and rejoin. Restrict association to eligible active grants. |
| Receiver | [CLI](../../relay/bin/relay.dart#L179), [embedded](../../lib/relay_host/relay_host_io.dart#L667) and [headless](../../apps/relay/headless/lib/headless_relay.dart#L207) create a `CircleStore`. | No `keepCopy` or `holdCopy` callback there. [The receiver](../../relay/lib/circle_relays.dart#L429) returns `full` in their absence. Unsupported functionality looks like exhausted space. |
| Failover | [The map](../../lib/net/circle_relay_places.dart#L48) reads live grants. [Startup](../../lib/people.dart#L59) starts the fallback monitor and the UI offers direct-route confirmation. | [The planner](../../lib/net/circle_fallback.dart#L130) still defaults to an empty relay list and a null hop handler. I found no production assignment. Showing a relay on the map does not prove it can take over. |

**Change.** Advertise independent capabilities for chunks, history, mailbox and routing. Correct the UI and documentation until each path works. Start with history for one opted-in circle. Wire sender, receiver, disk accounting, receipt handling, expiry and revocation together. The [sender](../../relay/lib/circle_relays.dart#L523) currently discards the result of each request. Track those results and retry missing copies with bounded, idempotent operations. Require a successful read after restart before reporting redundancy. Connect the grant list and hop transport to the planner, preserve call and privacy guards, and require consent for a direct connection. Do not automatically expand personal DM storage to hosts merely because two people share a circle. That needs an explicit policy and user choice.

**Release test.** Start the real CLI and one actual hosted variant through production constructors. Create a grant, write a child-room frame, verify the copy, stop the primary, recover on a second device, revoke the grant, return to the primary and reconcile exactly once. Include a full disk, an unsupported older peer, an expired grant, two possible hops and a declined direct route.

### 7. Deployment and persistence checks can report success too early

- **Reproduced with mocked hosts.** [Rollout](../../tool/lib/relay_rollout.mjs#L118) stages artifacts before activation, checks hashes, skips unchanged hosts and rolls back a canary on mesh regression. A later global health failure exited with the canary and both batch members still active. When one batch member failed, only it rolled back. The next batch correctly stayed untouched. [Two offline cases](relay_rollout_checks.test.mjs) exercise the actual coordinator with fake execution. Record every activated host, halt, drain and roll back the affected batch when compatible, then verify the whole mesh. When a data migration prevents safe reversal, explicitly report the remaining versions and require a forward recovery plan.
- **Readiness.** [The listener](../../relay/lib/relay.dart#L170) starts before asynchronous services finish loading and closes after shutdown work begins. [The default HTTP response](../../relay/lib/relay.dart#L352) is a banner. Deployment checks [the process and banner](../../tool/lib/relay_rollout.mjs#L53) and [mesh links](../../tool/deploy-relays.mjs#L34). Add dedicated liveness, readiness and drain state. Readiness should cover required stores, room-home reachability, pending recovery, feature flags and disk headroom. Reject new work before draining, flush bounded queues, then close. Keep the old banner for older clients.
- **Different defaults.** The [CLI](../../relay/bin/relay.dart#L192) requires `GHOST_HUB_KEEP_HELD=1`. The [example](../../relay/deploy/relay.env.example#L48) comments it out, the [generated settings](../../relay/lib/settings_file.dart#L95) enable it, and [embedded](../../lib/relay_host/relay_host_io.dart#L645) and [headless](../../apps/relay/headless/lib/headless_relay.dart#L191) depend on limits and a data path. The [provisioner](../../tool/deploy-relay.mjs#L285) specifies 300M, versus 512M in the [unit](../../relay/deploy/ghost-relay.service#L32) and [compose template](../../relay/deploy/compose.yaml#L24). Report effective durability and resource limits at startup and verify each deployment profile under pressure. Byte quotas on disk are separate from process memory limits.
- **Other stores.** [KeptLog](../../relay/lib/kept_log.dart#L103) already exposes failure state, pending counts and generations. Reuse those concepts for [whole-file writes](../../relay/lib/kept_whole.dart#L40), [push registrations](../../relay/lib/pushes.dart#L80) and [Files metadata](../../relay/lib/files.dart#L254). Logging a failure without retaining dirty work is insufficient. Files uses paged operations in places, yet some [space creation](../../relay/lib/files.dart#L701) and [blob updates](../../relay/lib/files.dart#L821) still call a synchronous metadata save that catches errors. Add bounded retries, a maximum coalescing delay, recoverable previous generations, and explicit responses when required metadata cannot commit.


## Speed and load

### 1. Stop scanning the phone registry on every offline packet

[Pushes.held](../../relay/lib/pushes.dart#L131) collects every matching key before checking its one-minute cooldown. A recipient with no token pays the same scan. [Registration](../../relay/lib/pushes.dart#L108) scans again for duplicates and limits. There can be 200,000 registrations and normally at most eight devices per install. The [CLI](../../relay/bin/relay.dart#L116) constructs this component even when sending is disabled.

**Measured.** [Local AOT benchmark](relay_push_bench.dart) of `Hub.deliver` with a fake push sender, no network or provider latency. Each case holds 600 synthetic 1 KiB packets for one offline recipient. The first 100 warm the path. Each cell is the range of the two run medians, each from five batches of 100. Run order was original, indexed, indexed, original. Tests had finished and both binaries ran outside the filesystem sandbox. All runs retained 600 packets and fired one wake when registered, zero when absent.

| Registrations | Current, registered | Indexed, registered | Current, absent | Indexed, absent |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 5.36–8.91 ms | 0.96–1.14 ms | 5.64–8.74 ms | 0.94–1.12 ms |
| 10,000 | 44.30–79.13 ms | 0.91–1.12 ms | 45.18–73.70 ms | 0.90–1.17 ms |
| 50,000 | 216.46–381.75 ms | 0.98–1.38 ms | 261.44–519.74 ms | 1.03–1.29 ms |

The [cooldown-only trial](relay-push-trial.patch) reduced repeated registered deliveries at 50,000 to 0.86 ms in a separate run. An absent recipient still took 552 ms. The [preferred index trial](relay-push-index-trial.patch) groups keys by install, updates them on load, replacement, eviction and removal, checks cooldown first and keeps the disk format. These patches are alternatives. The indexed version includes the cooldown change.

Peak RSS for the **whole benchmark process** was about 142 MiB original and 107–108 MiB indexed. Those numbers include JSON fixture construction, allocation churn and garbage collection. The index requires extra resident entries. Measure idle heap after load, registration churn, many distinct recipients and 200,000 registrations in the Linux container before rollout. The table measures local CPU and queuing work. It cannot predict delivery times to phones or fleet-wide savings.

**Further work.** Bound concurrent [APNs sends](../../relay/lib/pushes.dart#L146), return an outcome for each attempt instead of shared `lastGone` state, and remove a stale registration only if it still matches the attempted version. Verify the [runtime image](../../relay/Dockerfile) includes the HTTP/2-capable executable [the sender expects](../../relay/lib/pushes.dart#L246). Add a configuration check and counters for unavailable, throttled and failed sends. Schedule expiry of cooldown records incrementally under many distinct wakes.

### 2. Choose a working route first and then minimize service latency

[AutoRelay](../../lib/net/auto_relay.dart#L24) filters candidates on their home link but applies the 25 ms or 25% minimum improvement to the current first hop even if its link home is down. Two [deterministic examples](relay_client_checks_test.dart) show the impact.

- A 15 ms edge with no home link stayed selected over a working 95 ms home.
- A healthy 95 ms home lost to an edge 20 ms away with a 155 ms onward link. The rough path sum is 175 ms. This is a ranking example, not a measured transaction time.

Evaluate freshness, home reachability and required capabilities on **both** sides first. Bypass the speed margin only when the current path is unusable. For healthy routes, use a smoothed successful room transaction or a weighted estimate of both legs, with a separate score for direct delivery. Validate against real acknowledgements. Keep hysteresis, minimum dwell time and manual selection. Reevaluate on link changes and reconnect, with a short randomized delay for planned `4012` handoffs. Preserve browser, call, privacy tunnel and direct-route restrictions. Keep the [existing reconnect backoff](../../lib/net/hub_carrier.dart#L621) for general outages.

The [catalog](../../lib/net/official_relays.dart#L59) has 20 entries. A full native [direct round](../../lib/net/official_relays_io.dart#L84) can open 20 connections and make four sequential HTTP requests per relay on each connection. At the [visible map cadence](../../lib/net/official_relays.dart#L143) that is up to 80 GETs per round or 240 per minute. The quiet current-relay poll is normally every two minutes and hidden windows skip regular ticks. The current minimum can include a non-200 sample even when the body came from another request. Start with one successful sample per host, resample the current route and two finalists up to three more times, reuse the result for selection and discard unsuccessful timings. That is up to 29 requests instead of 80 in a full round, with the same initial connection count. Stagger background work and test on a metered connection.

### 3. Reduce repeated account reads and large rewrites

[PluginSync](../../lib/plugins/plugin_sync.dart#L269) and [CurlSync](../../lib/inbox/curl_sync.dart#L56) schedule their own two-minute checks in addition to hello and lifecycle events. Concurrent reads can coalesce. One continuously active timer has 720 opportunities per day. At the full 128 KiB encoded cap, a full read every time would transfer 90 MiB per day for one stream before framing. Actual record sizes, suspended time, cache hits and overlap determine the real cost.

Send a small opaque revision hint to sibling devices over the existing account room. Coalesce hints, conditionally read only changed records on wake or reconnect and keep a sparse randomized repair poll for lost hints. Never keep a stream of redundant hints in the room’s limited message history. Fetch common state once, then schedule slow adapter work independently with bounded concurrency. Unsupported plugins should wait for a capability change. Distinguish temporary failures from revocations. [Current pack application](../../lib/plugins/plugin_sync.dart#L448) can wake each minute while [a failed artifact](../../lib/plugins/plugin_sync.dart#L555) is excluded for the rest of the app run. A [switch mark](../../lib/plugins/plugin_sync.dart#L68) also omits version. Track desired version separately from local installation, review and permission state.

[Handles.save](../../relay/lib/handles.dart#L1377) rewrites the full JSON file. The [server probe](relay_probe.dart) changed one byte at constant record size, using synthetic 64 KiB rows, one warm-up and seven timed synchronous saves.

| Stored rows | Approximate file | Min / median / max save | One load |
| ---: | ---: | ---: | ---: |
| 16 | 1 MiB | 3.87 / 3.92 / 4.14 ms | 0.93 ms |
| 128 | 8 MiB | 27.64 / 28.13 / 28.91 ms | 6.88 ms |
| 512 | 32 MiB | 108.80 / 109.27 / 110.28 ms | 29.24 ms |

Ordinary sync edits already use a two-second timer and [background encoding](../../relay/lib/kept_whole.dart#L41). The table times the forced synchronous path used during shutdown and certain immediate writes. It shows rewrite cost, not per-edit latency. Separate high-churn account records from unrelated metadata with an append journal, bounded group commit and background checkpoints. Measure event-loop delay, queued generations, actual bytes written per changed byte and recovery time. Fault-test compaction and a crash between commit and response.

**Rejected optimization.** A [UTC timestamp experiment](relay-utc-trial.patch) looked dramatically faster under a restricted filesystem. The [shipped restart benchmark](../../relay/tool/held_store_bench.dart) outside the sandbox restored all 16,384 packets in five trials per build. Current median was 71 ms (69–72), UTC was 68 ms (66–75). The ranges overlap, and the candidate changes `DateTime.isUtc`. Leave the decoder alone absent evidence from the deployed platform.


## What to sync

### Current coverage

The key distinction for the UI is **enabled**, **known to this account** and **ready on this device**. The [plugin sync row](../../lib/ui/plugins_page/plugin_sync_row.dart#L28) says sign-ins stay on each device. That describes the switch writer in isolation. [CurlSync](../../lib/inbox/curl_sync.dart#L85) separately handles some provider sign-ins and can consult a paired phone. Turning off plugin choice sync alone does not control that second mechanism. Explain the two settings independently and show the actual behavior for the current build and provider.

| Data | Current path | Remaining gap or boundary |
| --- | --- | --- |
| Built-in switches and reviewed Marketplace packs | [PluginSync](../../lib/plugins/plugin_sync.dart#L5) merges per-plugin choices with timestamps and optional pack versions. A missing reviewed pack can be fetched. A switched-off network already signed in here is protected. | General [plugin preferences](../../lib/plugins/registry.dart#L112) have no portable schema. An installed older pack may remain installed. Development copies should stay local. Never transfer an approval for expanded permissions. |
| Telegram, Signal, WhatsApp, Matrix, Microsoft Teams, Google Chat | [Six network plugins](../../lib/plugins/networks.dart#L87) expose enablement and local setup. They are outside the five account-helper adapters. | Sync a description of each intended account and a provider-supported setup step. Do not assume enabling a switch means authentication succeeded. |
| Messenger, Instagram, Discord, X and Slack | The [five helpers](../../lib/inbox/inbox.dart#L1173) have a separate shared sign-in path in supported builds. X can require additional local interaction. The [App Store guard](../../lib/inbox/curl_sync.dart#L85) skips this flow. [Google Messages assistance](../../lib/gm/google_signin_flow.dart#L21) is separate from Google Chat. | [One service slot](../../lib/inbox/account_helper.dart#L447) represents only the first entry when there are several. Slack signs in per workspace. Workspace [enabled and hidden preferences](../../lib/inbox/account_helper.dart#L1503) use their own keys. Give each connection and workspace a separate private record. |
| Account bootstrap and profile | [Backup](../../lib/account/account.dart#L1570) contains username, display name, bio, friends, circles and the kept-list key. [Eligible refresh](../../lib/account/account.dart#L651) normally runs at most daily. [Profile parts](../../lib/friends/buddies.dart#L1340) also travel to sibling devices. | Keep a recovery snapshot and a continuously updated latest revision. Let devices repair missing parts after a long absence. |
| Messages, read state and personal content | [DM and read synchronization](../../lib/friends/friends.dart), [own-device delivery](../../lib/friends/buddies.dart#L1361), [Notes deltas and full repair](../../lib/notes/notes_doc.dart#L7), [rail folders and order](../../lib/ui/rail_sync.dart#L1) already exist. | Keep the notes repair model. Rail order is a whole-snapshot winner. Preserve missing workspace positions and merge independent folder changes by item. Open folders stay local. |
| Inbox organization and linked chats | [KeptLists](../../lib/kept_lists.dart#L44) shares phone lists and hidden text state. [Chat links](../../lib/inbox/chat_links.dart) have special merge logic and desktop support. | Fix typed merging first. Use stable cross-device IDs for pins, archive, mute, links and removals. A phone-local SMS row number is insufficient. |
| Circle plugins, assistants and shared media | [Circle choices](../../lib/circles/circle.dart#L637) live in the signed circle manifest. [Claude and Codex](../../lib/circles/claude.dart#L5) rely on answering devices. [Soundboard](../../lib/plugins/soundboard.dart#L59) has shared assets. [Notion](../../lib/plugins/notion.dart#L6) has a separate circle audience. | Show host availability and last successful response without exporting local host authority. Never put personal connections in a circle record. Review the existing Notion sharing disclosure separately before expanding it. |
| Files, calls and presence | [Folder sync](../../lib/files/folder_sync.dart#L9) handles file changes. [Spotify](../../lib/plugins/spotify.dart#L1), [watch together](../../lib/plugins/watch_together.dart#L1) and presence have live session behavior. | Share favorite space IDs or playback bookmarks if requested. Local paths, folder grants, current playback, typing and call activity should not become durable account preferences. |

### First release for plugin connections

A phone has two Slack workspaces, a Discord account with several servers and a manually linked pair of chats. On a new laptop, show each connection once. The user can see **Ready here**, **Sign in here**, **Available on another device**, **Unavailable in this build** or **Needs review**. Restore chosen workspace visibility and the link only after its two endpoints resolve. Keep unresolved links so a temporary provider outage cannot delete them.

1. **Private connection list.** Start with an opt-in, account-sealed record for each provider account and workspace. Use stable opaque connection IDs, a parent account ID, an optional user-chosen label, desired visibility, enabled state and revision. Keep provider identifiers inside the sealed payload. Give users a way to match existing local accounts before creating duplicates. Device readiness is derived locally. A sibling can advertise a short-lived availability hint.
2. **Explicit actions.** Separate “Set up here”, “Hide on this device”, “Sign out here” and “Forget from my account”. Removing a listing everywhere creates a deletion record. Explain whether a provider session remains active. Never treat a remote switch, missing listing or transient outage as permission to sign out another device.
3. **Local setup.** Use the provider’s supported authorization, pairing or device-approval step where required. Preserve existing build restrictions and show unavailable entries without retry loops. Do not expand transfer of provider session material. Exclude credentials, API keys, passcodes, device keys, payment authority, push tokens, local permissions, filesystem paths and device-specific automation approvals from the new schema.
4. **Acceptance test.** Two workspaces of one provider, a second account, one unsupported device, one offline device, a rename, a reordering and removal, plus an old extension. After reconnect, every supported device shows the same intended list, keeps its own actual sign-in status and issues no duplicate prompts. Switching Uplink accounts mid-apply must discard stale completions.

### Next useful additions

| Priority | Sync selectively | Keep local or require an explicit decision |
| --- | --- | --- |
| Next | [Translation](../../lib/plugins/translate.dart#L215) target, known languages, automatic translation preference and [reply suggestions](../../lib/plugins/replies.dart#L172) | Installed models, download policy, Wi-Fi limits and hardware availability |
| Next | Per-account workspace visibility, notification defaults and [quiet hours](../../lib/plugins/quiet.dart#L63) with local overrides | OS permissions, device volume, focus state and the decision to present a notification |
| Next | [Snoozes](../../lib/snooze.dart#L28) and follow-up reminders using stable chat/message IDs, due time, completed and cancelled state | No copied message text or phone-only IDs. Decide which device alerts and suppress duplicates. |
| Later | Explicitly chosen filters, muted categories and reviewed [spam exceptions](../../lib/plugins/spam.dart#L372) | Private learned sender history and classifier caches. Require opt-in for identifying rules. |
| Later | Safe preferences declared by reviewed packs, keyed by publisher, pack, setting and schema version | Binary files, local paths, opaque plugin storage, automation triggers, permissions and device resources |
| Later | Saved file-space shortcuts, drafts or bookmarks where the underlying content is already available everywhere | Draft content should be separately opt-in with expiry, conflict copies and deletion after send. Validate existing per-feature support first. |

### Proposed sync contract

- **Separate records.** Negotiate versioned account storage in the hello exchange. Use opaque record IDs with separately sealed values for profile, plugin switches, connection descriptions, preferences, inbox items and deletes. For conflict handling and quotas the relay needs revision and size information. Keep provider names, labels and identifiers inside the sealed values. Store one compact snapshot for bootstrap and a bounded change log for catch-up.
- **Write safely.** Persist the local operation first. Send an operation ID and expected base revision tied to the authoritative store generation. The server returns committed revision, duplicate, conflict, over quota or temporarily unavailable. On conflict, refetch, merge by item and retry within a bound. A stale removal must not erase a later intentional re-add. Use logical ordering and a deterministic device tie-break for concurrent changes. Preserve the existing client-side rollback checks.
- **Converge.** Apply changes and persist a cursor atomically. Retain deletion records until active devices acknowledge them or a bounded retention horizon passes. Force a full refresh for clients older than that horizon. Preserve unknown fields and block writes on unsupported schemas or unreadable state. Keep background notifications content-free.
- **Migrate gradually.** Read legacy data once, compare a shadow copy, require round-trip equality and preserve the old format during the compatibility window. Give new domains their own namespace so a legacy whole-record write cannot erase them. Upgrade every writer, including the extension, before transferring ownership of any existing field. Avoid uncoordinated dual writes. Roll back by disabling new writes and preserving the new records for repair.


## Rollout and measurement plan

1. **Make the guarantees observable.** Publish effective storage mode, readiness and drain state. Record aggregate counters by region, build and operation type. Measure p50/p95/p99 for connect-to-hello, room acknowledgement, first and last replay frame, durable commit, end-to-end sibling convergence and route recovery. Track oldest pending item, memory-only admissions, persistence failures, cursor gaps, replication receipts, conflicts, retries, quota refusals and RSS. Exclude account labels, message content, provider data and high-cardinality IDs.
2. **Land low-risk changes independently.** Start with the push index behind a canary and the unhealthy-route fix. Compare the same workload and regions on the previous binary. Roll back on missing or duplicate wakes, increased memory pressure, loss of mesh health, or worse tail latency. Test registration replacement, device removal, old-format load and eviction at the eight-device cap.
3. **Repair the durability contract.** Add authority and capability negotiation, explicit admission and replay receipts, per-request correlation and client outboxes. Require zero silently lost committed operations in fault tests. Add post-canary rollback tests and a cold restart before widening deployment.
4. **Migrate sync records and pilot the connection list.** Run phone, desktop and older-client interleavings under packet delay, duplicate replies, clock skew, deletion and account switching. A durable revision must converge on both online devices without an unrelated field reverting. Measure bytes per unchanged sync, conflict recovery and time until the new connection is visible.
5. **Enable circle recovery only after end-to-end proof.** Test both hosted variants, loss of the main relay, restart, quota pressure, revocation and return to the official mesh. Separately validate cold backups and restore time for the shared home. A second copy needs a tested route for retrieval.

## Verification

| Run | Outcome |
| --- | --- |
| Unmodified relay, Dart 3.11.6 | 1,122 passed |
| Selected app suites, Flutter 3.47.6 | 273 passed in the first group and 260 in the second, including the six new client checks. 527 existing app cases in total. |
| Relay window and headless service in a temporary app tree | 6 and 22 passed respectively. The headless suite required Flutter’s bundled Dart 3.13.5. The locked `qr 4.0.1` rejected the standalone Dart 3.11.6 even though [the package](../../apps/relay/headless/pubspec.yaml#L6) declares a 3.11 floor. Align the declared minimum and CI toolchain. |
| Deployment tests | 6 existing release-pipeline checks and 2 new mock-fleet cases passed |
| Indexed prototype in a temporary relay copy | 1,119 passed with 3 parent-repository fixture skips. After linking the parent tool fixtures, all 46 tests across the four relevant files passed. The delivered patch reproduced the tested source byte for byte. |
| Audit tools | Dart analysis clean. All three optional patches pass `git apply --check` against the original relay. |

The original Flutter and Node checks characterized the failures. They have since become regression tests, and the probe now checks the repaired outcomes. The server probe uses temporary local data and fake transports. Some relay tests intentionally exercise I/O errors.

Run from the app root with dependencies already resolved.

```sh
(cd relay && dart test -j 2 --timeout 4x -r expanded)
flutter test --no-pub docs/audit/relay_client_checks_test.dart
node --test tool/ci/release_pipeline.test.mjs docs/audit/relay_rollout_checks.test.mjs
dart analyze docs/audit/relay*.dart
dart --packages=relay/.dart_tool/package_config.json docs/audit/relay_probe.dart
```

To reproduce the historical AOT comparisons, start from the original revision in an isolated copy. The following commands leave the relay checkout untouched. Run both binaries on the same idle host, then reverse the order. Record build, machine load and the full range of observed results.

```sh
work=$(mktemp -d)
project=$PWD
mkdir -p "$work/candidate/.dart_tool"
cp -R relay/lib relay/pubspec.yaml relay/pubspec.lock "$work/candidate/"
cp relay/.dart_tool/package_config.json "$work/candidate/.dart_tool/"
git -C "$work/candidate" apply "$project/docs/audit/relay-push-index-trial.patch"
dart compile exe --packages=relay/.dart_tool/package_config.json \
  docs/audit/relay_push_bench.dart -o "$work/original"
dart compile exe --packages="$work/candidate/.dart_tool/package_config.json" \
  docs/audit/relay_push_bench.dart -o "$work/indexed"
dart compile exe --packages=relay/.dart_tool/package_config.json \
  docs/audit/relay_probe.dart -o "$work/storage"
"$work/storage"
"$work/original"
"$work/indexed"
"$work/indexed"
"$work/original"
```

The audit used [server and storage probes](relay_probe.dart), [the push benchmark](relay_push_bench.dart), [client interleavings](relay_client_checks_test.dart) and [mock rollout checks](relay_rollout_checks.test.mjs). The extension was at `5bb4ece` and the adjacent `uplink-sdk` at `11a37c6`. SDK and extension compatibility were reviewed in source. No live cross-region, real APNs, TURN media, Linux load, Unity or Unreal runtime test was performed.
