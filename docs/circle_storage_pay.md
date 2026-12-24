# Paying circle relays for storage (GMFB-158)

The card (2026-12-10): "Pay people who give their drive to a circle (circle relay grants) per GB-month in Stardust, as
relay uptime is paid today." Matt asked for it to be started on 2026-12-12.

Status: **Matt chose A on 2026-12-12 ("A: Uplink's pool"); built (section 7), not deployed.** Turning it on needs a
relay deploy to uplink-main and `GHOST_STORAGE_PAY=1` in its env, each on Matt's word, and the app side ships with a
release. No contract change.

## 1. What is already there

- **Where files live.** A circle's Files spaces are on the box (uplink-main): the app reaches them there from any
  official relay (`FilesStore.baseOn`, `sharedHubHere`). The box is also the relay that keeps Stardust and mints it
  (`services/relay/lib/stardust_v2.dart`). So the relay that knows what is stored is the one that pays: no relay has to report to
  another.
- **What it knows of each chunk.** When a circle has relays, the box places each finished file's chunks on them
  (`Files._place`, `services/relay/lib/files.dart`), two copies where there are two, and keeps the index itself: for every placed
  file its chunks in order, each chunk's SHA-256 and the relays holding it (`_Blob.chunks`, `_Chunk.relays`). It then
  deletes its own copy. That index is the box's own record, not something a circle relay says, so it is what storage is
  measured by.
- **Who uploaded it.** Each file (`_Blob.by`) names the Uplink id of the device that wrote it.
- **Checking a chunk is there.** `chunk-get {room, hash}` over the circle relay's link brings the chunk back, and the box
  checks it against the hash it keeps (`Files._fetchChunk`). Since the box keeps no copy, a relay that answers has the
  chunk.
- **Who the host is.** The host's offer (`relay-offer`) carries `by`, their hub id, signed by their hub key. The grant
  (owner or admin) does not name the host, and the link names the relay only by its federation key.
- **How uptime is paid.** `services/relay/lib/rewards.dart`: a day's pay per relay, weighed, a daily **pool** shared by weight
  (5,000 a day where the buckets are on), the keeper an established person (`personOf`: username a month, number
  verified a month), a keeper's relays counted 1, ½, ¼… (`keeperShare`), at most 200 a day, at least 3 people carried.
  It pays through `handles.earn(…, hold: 30 days, ref)`, which, with Stardust v2, becomes a mint voucher held 30 days
  (`StardustV2` `_Mint.notBefore`) claimed by the payer key, so a faked day can be cancelled before it reaches the
  chain. The bridge's daily mint cap is 500,000.

## 2. Who pays: the options

### A. Uplink's Stardust (minted from a daily pool), as uptime is

The box mints each day's storage pay to the hosts' wallets, out of a pool of its own (say 2,000 a day), shared by
weight like the relay pool.

- **For:** no contract change and no new audit: the pay goes out by the path uptime rewards use today (`earn`, held 30
  days, minted by the payer). It works for every circle, free ones included, and nobody gets a bill. The pool is a hard
  ceiling on what it can cost, however many relays join or however much is faked. Members change nothing.
- **Against:** it is new Stardust (inflation, inside the bridge's cap), and the budget is Uplink's, so the rules
  against farming (section 4) carry all the weight: a host is paid for files someone else wrote, and only so much of
  each person's. Uplink pays for storage the circle may not have needed.

### B. The circle (its owner funds it)

The owner (or a paid circle's earnings) puts Stardust aside for the circle's hosts; each day's pay is drawn from it.

- **For:** whoever gains pays. It fits paid circles: a CirclePass owner's earnings can keep their own hosts paid. No
  new Stardust.
- **Against:** needs somewhere to keep the circle's money between days. Either a new escrow contract (a contract
  change: audit, a security review by another session, testnet deploy, Matt's word) or the owner signing a transfer each
  month, which stops the day they forget. What happens when it runs dry (stop paying? move the files back?) needs
  deciding. Most circles are free and would never fund it, so few hosts would be paid at all. No Stardust on the iPhone,
  so an iPhone owner can't fund one.

### C. The members whose files use it

Each member is billed for the GB-months their own files take on the circle's relays.

- **For:** the fairest per byte, and no new Stardust.
- **Against:** a bill per member per month (a signed `Transfer` each, gas on the payer for each), and something must
  happen to an unpaid member's files: refuse new ones, or move them back to the box. "Files just work" is lost in
  circles with relays, which is the reason to offer a relay at all. iPhone members can't pay. A member pays more because
  a host joined, which reads as a penalty.

### Recommended: A now, B as an optional top-up later

Start with A: it is the card's own "as relay uptime is paid today", it needs no contract, and the pool bounds the cost.
Later, once the contracts move (`uplink-contracts-audit`) is done and audited, an owner may add to their own circle's
hosts' pay (B) on top of the pool, through CirclePass's treasury or a small escrow. C is not recommended.

## 3. How it would work (option A)

### Measuring

- **Bytes held, by the box's index.** Every hour the box adds up, for each circle relay and each circle (room hash), the
  bytes of chunks its index says that relay holds. A chunk counts once for each relay that holds it (two copies on two
  hosts pay both). It is the index, never the relay's `chunk-room` answer, that is counted.
- **GB-days.** A day's figure is the mean of its 24 hourly counts, in GB: a file kept the whole day counts in full, one
  kept an hour a twenty-fourth. Files written and deleted inside the hour count nothing.
- **Only what others wrote.** A chunk's bytes count only where its file was written by an established person
  (`personOf`) who is not the host, and only the first 25 GB of each such person's files on one host (by person, not
  by id, so one person's devices share it). A host who fills their own relay with their own uploads is paid nothing for
  them.
- **At least 3 people.** A host's day pays only where the counted bytes come from at least 3 established people, as
  uptime needs 3 people carried.

### Checking it is really there

- **Spot checks.** Every hour the box asks each circle relay holding chunks for one at random (`chunk-get`) and checks
  its hash. Since the box no longer has the chunk, only a relay that kept it can answer.
- **A miss** (wrong bytes, `gone`, or no answer in 30 seconds while the link is up) makes that relay's day unpaid. A
  relay not linked at the hour counts nothing for that hour (it can't be checked and nobody could have downloaded from
  it), which also handles a host who turns the computer off.
- **Three missed days in a row** and its chunks are moved off it by the rebalance that already exists, where other
  copies or room allow.

### Who is paid

- **The host says so.** The circle relay's link hello adds a keeper card,
  `{"t":"relay-keeper","v":1,"relay":"<relay name>","by":"<host hub id>","key":"<host P-256 key hex>","at":…,"sig":…}`,
  signed by the host's hub key as an offer is (canonical JSON, docs/CIRCLE_RELAYS.md "Contracts between the stages").
  The box takes it where `idOf(key) == by`, `relay` is the name the link was authenticated by, and `at` is within 90
  days. The host's app writes it into the relay's `grants.json` as `keeper` (made again once a month old), and a paired
  headless relay gets it in the `set-grants` manage request's body. It is the host's choice: Settings › Host Relay's
  dashboard has "Earn Stardust for the storage you give", off unless turned on (kept in limits.json as
  `"storagePay":true`), since the card tells Uplink's relays whose the relay is. No card, no pay.
- **An established person.** The keeper must be one (`personOf`) on the day paid. A person's relays count together:
  1, ½, ¼, ⅛, 1/16 of each one's weight, best first, as `keeperShare`.
- **Not the project's own** relays, by the same `unpaid` list.

### Paying

- **Rate and pool.** Each host's day is weighed at 1 Stardust per counted GB-day, at most 200 a day per person. The day's
  pool (`GHOST_STARDUST_STORAGE_POOL`, 2,000 by default) is shared by weight, nobody getting more than their weight:
  while few hosts store little, each is paid the rate; once the weights pass the pool, shares shrink.
- **Held 30 days** under `storage:<relay>:<day>`, minted by the payer once the hold is over (the path relay rewards
  take). A relay found faking within the month has its held days cancelled (`StardustV2.cancelHeld`), never anything
  taken back on the chain.
- **Inside the bridge's cap.** 2,000 a day beside the relay pool's 5,000 is well under the 500,000 a day.
- **Rounding.** Whole Stardust; a day under 1 pays nothing and is not carried over.

### Shown

- `GET /rewards/storage` on the box: the day's rules and, for the relay that asks over its own link, its day so far
  (GB-days counted, checks passed, paid so far). Never per member.
- **Settings › Host Relay**, dashboard: the switch above, in the Circles section. Not built yet: a line with today's
  GB-days counted, the checks and what has been paid, read from `GET /rewards/storage?relay=`. Host Relay isn't on the
  iPhone, so nothing there changes.

## 4. Ways to game it, and what stops each

| Trick | Stopped by |
| --- | --- |
| Fill your own relay with your own uploads | Only bytes others wrote count; the host's own count nothing. |
| A few friends (or bots) fill it with junk | 25 GB counted per person per host, 3 people needed, people must be a month old with a verified number; the pool bounds the total. |
| Say you have room you don't, or claim bytes | Pay counts the box's own index, never a relay's word. |
| Throw the chunks away and keep the pay | Hourly spot checks against the hashes; one miss loses the day, held pay is cancelled. |
| Many relays, one person | A person's relays are weighed 1, ½, ¼…, and capped at 200 a day together. |
| Upload, get counted, delete | Counted by the hour: a file kept an hour is a twenty-fourth of its day. |
| Two copies of one chunk on two of your relays | A chunk counts once per person, whichever of their relays hold it. |
| Name someone else as keeper | The keeper card is signed by the keeper's own key; naming someone else only pays them. |

What it can't stop: established people who really store real files on a friend's relay. That is the point of it.

## 5. What changes where (option A)

- **services/relay/lib/storage_pay.dart** (new): the hourly count from the files index, the spot checks, the day's weights, the
  pool, and the pay through `earn`. Its state in `storage_pay.json`.
- **services/relay/lib/files.dart**: a read of the index for the count (bytes per relay, per circle, per writer) and one random
  chunk per relay for the check. No change to what is stored or how.
- **services/relay/lib/federation.dart**, **services/relay/lib/circle_link.dart**: the keeper card in the circle relay's hello and its
  check, `keeper.json` on the circle relay (`GHOST_FED_KEEPER`).
- **services/relay/bin/relay.dart**: `GHOST_STORAGE_PAY=1` (off by default) and the pool's setting.
- **App:** `lib/relay_host/` writes `keeper.json` and sends `set-keeper` to a paired relay; the dashboard's line; new
  phrases in all 28 languages.
- **No contract change.**
- **Tests:** relay unit tests for the count (others only, per-person cap, hourly mean), the checks (a relay that dropped
  a chunk loses its day), the pool and the per-person halves, the keeper card's check; an app test for the dashboard
  line and the keeper file.

## 6. Settings for Matt to change

The figures above are proposals: the pool (2,000 a day), the rate (1 a GB-day), the cap (200 a day a person), 25 GB
per writer per host, 3 people, 30 days held, three missed days before the chunks move.

## 7. As built (2026-12-12)

- **Relay** (`relay/` submodule, branch `storage-pay`, not pushed): `services/relay/lib/storage_pay.dart` (`StoragePay`, `KeeperCard`,
  `PlacedChunk`); `Files.eachPlacedChunk` and `Files.avoidPlacing` (a relay that missed a check three days running is
  given no new file; what it holds stays); the keeper card in `CircleGrantsFile`, in the circle relay's hello and its
  `grants` frames, and `Federation.onKeeper` on the official side (only for a link that stands as a circle relay's);
  `GET /rewards/storage?relay=<name>`; `GHOST_STORAGE_PAY=1` and `GHOST_STARDUST_STORAGE_POOL` in `bin/relay.dart` and
  the sample env. Only with `GHOST_FED_CIRCLES=on`. Tests: `services/relay/test/storage_pay_test.dart` and one in
  `test/circles/circle_relays_test.dart`.
- **App:** `HostLimits.storagePay`; `RelayOffers.keeperCard` and the card passed with the grants
  (`ManagedRelay.setGrants(…, keeper:)`, the relay folder's `grants.json`, the `set-grants` request); the dashboard
  switch, in all 28 languages. Tests in `test/circles/circle_relays_test.dart` and `test/relay_host/relay_host_limits_test.dart`.
- **Not done:** moving chunks off a relay that keeps failing (only new files avoid it), and the dashboard's day-so-far
  line.

## 8. Security review (2026-12-13), and what was changed

- **H1, identical chunks.** A circle relay keeps a chunk once by its room and hash, so a file of zeros or the same file
  put up many times used about a megabyte while counting in full. Now each `(room, hash)` counts once for each keeper,
  whatever file, writer or relay of theirs it is in. Tested with a repeated chunk.
- **M1, a keeper card switched before midnight.** A new card for a relay now starts its day from nothing, and at the
  day's close the keeper's own files are left out again, whoever was keeper when they were counted.
- **M2, answering a check from the other copy.** The check now has 15 seconds (was 30), and the box notes every chunk it
  fetches from a circle relay (as it starts and as it ends). A check answered while that chunk was being fetched
  through the box is not counted: the hour doesn't count for that relay, though it is no miss either. **What remains:**
  two hosts who agree to hand each other chunks directly, outside Uplink, can still each keep only half; the box can't
  see that. A host who keeps everything really does keep it.
- **L1, the day told to anyone with the name.** `GET /rewards/storage?relay=` now gives a relay's day only to a request
  signed by its keeper's hub key (the Files signature, each signature once); anyone else gets the rules alone.
- **L2, pay without the buckets.** Storage pay now refuses to start without the Stardust buckets, so every day's pay is
  held 30 days under its ref, and the day is written down as closed before anything is paid: a stop in between loses a
  day rather than paying it twice.
