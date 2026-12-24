# Uplink refactoring assessment

**23 December 2026 · Assessment baseline 0.16.0 (`4fab8f00c`) · PR base 0.16.1 (`0d6c30709`)**

## Implementation and measurements

The worktree now isolates desktop files, splits chat and settings code, uses the existing Rust file reader on Linux and reduces retained chat data. The original assessment below describes revision `4fab8f00c`. Its line numbers, reproduction steps and recommendations refer to that revision.

### What changed

- [Desktop profiles](../apps/uplink/lib/desktop/profile.dart) resolve data, cache and state paths once at launch. Files, folder sync, adapter storage, recordings, helpers and assistant logs use the selected profile. An inaccessible explicit profile stops startup. A pairing reset removes its own cache files while preserving unrelated media and downloads. OS keychain names still belong to the installation. Use disposable test accounts and the debug launcher for parallel work.
- [Chat reconciliation](../apps/uplink/lib/chat/pending_reconciliation.dart) and [read scheduling](../apps/uplink/lib/chat/thread_read_queue.dart) have independent tests. The [settings model](../apps/uplink/lib/ui/settings_model.dart), [appearance](../apps/uplink/lib/ui/settings_appearance.dart) and [notifications](../apps/uplink/lib/ui/settings_notifications.dart) have separate modules. The release guard reads [app_version.dart](../apps/uplink/lib/app_version.dart). Inbox adapters import the [network contract](../apps/uplink/lib/inbox/inbox_network.dart) independently of provider registration. Direct reciprocal imports across the client fell from 179 to 166. The settings catalog file fell from 2,369 to 1,663 lines. The wider dependency cycle still needs work.
- [File checksums](../apps/uplink/lib/files/file_digest.dart) use the bundled Rust updater library for Linux background reads without progress callbacks. A missing library or unavailable native result falls back to Dart. A mismatch still fails verification. Linux packaging already copies the library into the bundle. Local Flutter builds can omit it. No new Rust crate, interface or lockfile change was required.
- [Standalone history](../apps/uplink/lib/standalone/chats.dart) packs older messages of long conversations into [pages](../apps/uplink/lib/standalone/history_codec.dart) of up to 256 rows. It retains the latest 16 rows separately at load. Native builds compress pages when this saves space. The SDK decodes large records on a worker and compacts completed conversations as it reads. Large file saves reuse pages and replace the JSON file atomically. The serialized history cache is capped at 256 KiB. Existing JSON, legacy split history, unread state, sync and offline access remain covered by tests. All pages still reside in memory, and the decoder can temporarily hold a whole conversation. Direct access to the mutable row list expands it.
- [Linked desktop chats](../apps/uplink/lib/desktop/remote.dart) target 16 resident conversations. Open chats, active reads, pending refreshes and data without a confirmed disk write can temporarily exceed that target. Evicted messages reload from the encrypted cache. [Attachment caching](../apps/uplink/lib/sms.dart) normally targets 48 MiB on a linked client and 16 MiB locally, in addition to the 40-entry limit. An oversized newest item can exceed the target. A visible picture can reuse its original bytes. Older evicted attachments may require the phone to be online again.
### Adaptive RAM management

The [memory policy](../apps/uplink/lib/memory_policy.dart) runs automatically. On Linux, [PicturesAway](../apps/uplink/lib/pictures_away.dart) reads available system RAM from `/proc/meminfo` every 15 seconds while the client is visible. Two successive samples at or below 1 GiB trigger saving mode. A single sample at or below 512 MiB or a Flutter memory pressure notification on any platform triggers critical mode. The monitor pauses while hidden and discards stale readings.

| Cache or action | Normal | Saving | Critical |
| --- | ---: | ---: | ---: |
| Decoded images, ceiling | 100 MiB | 48 MiB | 24 MiB |
| Painted effects, target | 32 MiB | 16 MiB | 8 MiB |
| Linked attachments, target | 48 MiB | 16 MiB | 16 MiB |
| Local attachments, target | 16 MiB | 8 MiB | 8 MiB |
| Linked conversations in memory, target | 16 | 8 | 8 |
| Time hidden before trimming | 5 min | 1 min | 30 s |
| Decoded images retained after trimming, target | 16 MiB | 16 MiB | 8 MiB |

Recovery proceeds one level at a time after three readings at or above 768 MiB to leave critical mode and 1.5 GiB to leave saving mode. The minimum hold is 45 seconds, extended to two minutes after OS pressure. Where readings are unavailable, recovery uses a cooldown instead. `UPLINK_LOW_MEMORY=true` caps recovery at saving mode. The Linux low-memory launch targets also set glibc arena and trim variables for the child process tree. Smaller caches can cause more decoding and network requests during scrolling.

The [attachment test](../apps/uplink/test/perf_audit6_memory2_test.dart) loads eight 4 MiB files on a linked client. A simulated OS warning reduces the strong references held by the normal cache from 32 MiB to 16 MiB without another read. Other owners may still retain those bytes. The [linked chat test](../apps/uplink/test/desk_link_test.dart) checks that the current chat survives pressure and evicted messages reopen offline.

### File cache on disk

Open **Settings → Storage → File cache** on a phone or desktop. The [page](../apps/uplink/lib/files/ui/settings_cache.dart) shows the total and separate figures for completed local copies and partial streams. Clear either category after confirmation. The browser has no equivalent on-disk store.

- The shared quota can be disabled or set to 256 MiB, 1 GiB, 2 GiB or 5 GiB. Expiry can be disabled or set to 7, 14, 30 or 90 days since the last write. For a stream the more recent timestamp of the index and data files counts.
- Both user limits start disabled to preserve access to existing downloads. Partial streams retain their separate 1 GiB and 14-day policy when opening a stream. Enabling or tightening a user limit prompts before removing files. Relaxing a limit only saves the policy and refreshes the count.
- The [manager](../apps/uplink/lib/files/file_cache_manager.dart) reads the profile policy after restoring queued transfers. It checks enabled limits at startup, daily and one minute after the last completed transfer or stream closes. The [sweeper](../apps/uplink/lib/files/disk_cache.dart) inventories and sorts in a worker isolate, then rechecks each entry before removal. Active transfers and players can temporarily prevent meeting the quota.
- Only recognized entries under the profile’s Files cache qualify. The cleanup leaves encrypted message history, drafts, saved exports, unfinished downloads, account state and other cache directories alone. Reopening an evicted file requires a reachable relay with a copy. Avoid sharing one live profile across processes. Dart filesystem checks cannot exclude an external process replacing a path at the instant of deletion.

### Cache verification

The cache follow-up passed static analysis and release builds for Linux and web. The main regression run passed 376 tests with one Apple-only skip. The low-memory run passed 85 tests. A final focused run passed 274 tests, including the localization catalogs, recovery when Linux memory readings fail, the maintenance schedule, disk races, and re-downloading a cleared file from a local relay. These runs overlap. All 28 bundled language catalogs matched the source files in both release builds. The translations have not had native-speaker review in every language.

### Measured memory before the adaptive policy

These earlier benchmarks cover the history refactor, reduced cache settings and allocator options. They do not measure additional process RSS savings from adaptive mode.

The screenshot showed **427 MiB** for the application. The following figures measure individual components on Linux with Flutter 3.47.6. They cannot establish how far that desktop reading would fall.

| Workload and metric | Baseline | Updated |
| --- | ---: | ---: |
| 100,000 messages in 20 threads, incremental Dart heap after opening | 30.94 MiB | 10.76 MiB |
| Same history after sending and saving one message, incremental Dart heap | 52.06 MiB | 11.32 MiB |
| 48 photos viewed, six visible, decoded pixels in the ordinary and low-memory modes | 65.6 MiB | 47.9 MiB |

The [history probe](../apps/uplink/test/support/history_memory.dart) ran three times per revision in fresh Flutter test processes. Each run wrote deterministic 153-character bodies, requested two garbage collections per sample, subtracted its own empty-store heap, and verified the row count and latest message after reopening. The table shows medians. Opening saved about **20.18 MiB** of Dart heap in this fixture. The post-save numbers varied substantially, ranging from 52.06 to 120.28 MiB before and 11.31 to 79.34 MiB after. Other builds and tests ran concurrently. Treat the save result as preliminary and repeat on an idle host before drawing latency conclusions.

The [photo test](../apps/uplink/test/perf_audit6_memory2_test.dart) used the same images in both modes. It counted distinct decoded images, with no second decode for the six visible photos on resume. The photo and history results come from separate workloads and cannot be added together.

A separate process-level check used a fresh Linux release build of `4fab8f00c` and the refactored release compiled with reduced image caches. Both used the same SDK and local build procedure. With a synthetic profile of 100,000 messages in 20 threads, median **process RSS** was **602.8 MiB** at baseline, **512.7 MiB** after refactoring with the reduced caches, and **442.5 MiB** on that same updated binary with the two glibc launch settings. The combined difference was 160.3 MiB (26.6%). This comparison cannot isolate the effect of the code changes from the image cache settings.

Each configuration ran once, concurrently in a separate offline environment with a temporary home, session bus and keyring, and a headless 1280 × 800 Sway display. The harness took 45 one-second samples from `/proc/<pid>/smaps_rollup` and used the last ten. All three profiles still contained 100,000 messages after exit. All three reported an OpenGL resize timeout during startup. The local builds use the host's libmpv because patchelf was unavailable. The measurements describe a short idle session on this machine. Calls, media playback, real accounts and longer sessions may behave differently.

### Reproduce

Use the Flutter version in [CI](../.github/workflows/pr-ci.yml). The installed Flutter 3.50.0 did not match the repository lockfile. Verification used a separate 3.47.6 SDK without changing the project's pins.

```sh
make doctor
make bootstrap
make check AREA=memory
make check AREA=files
make check AREA=settings
node --test tool/dev/desktop.test.mjs
(cd apps/uplink && flutter test --no-pub --enable-vmservice test/support/history_memory.dart)
```

[AGENTS.md](../AGENTS.md) maps focused checks to features. On Linux, `make dev` starts a loopback relay on an OS-assigned port and a fresh private profile. Use `make dev LOW_MEMORY=1` for the same setup with smaller caches. The launcher prints the profile directory and child PIDs. Quit Flutter to stop the relay. The temporary directory remains for inspection. Use separate worktrees to avoid concurrent writes to Flutter build outputs. `make run-low-memory` uses the ordinary desktop profile and a release build.

The launcher test ran two real relays with a stand-in for the graphical client. A separate Flutter test checked the configured hub. The profile tests covered independent writes, restart and deletion. The Linux and web release builds and static analysis passed. The broad regression run passed 549 tests with two macOS-only skips. A separate run passed 390 tests with the Rust library, and 61 passed with the low-memory flag. The runs overlap. On 0.16.0, [the progress bar test](../apps/uplink/test/perf_audit6_pics2_test.dart#L505) counted 3,206 paints against a limit of 3,125 on both the original and modified code. After rebasing onto 0.16.1, the upstream test waits for the day heading to settle and passes at 3,125 paints with the same threshold. The full cross-platform CI matrix was not run.

---

## Original assessment at 4fab8f00c

### Recommendation

**Isolate desktop profiles first.** Two Linux test processes selected the same file cache, task directory, and folder sync configuration despite using different values of `GHOST_DESK_DIR`. Until those paths follow the active profile, agents running separate checkouts can interfere with each other's local state.

Three teams or agents can work independently while the profile fix is underway. One can improve checkout and test tooling, another can extract pending-message reconciliation from the chat screen, and a third can split the settings catalog into feature-owned sections.

Keep Flutter and Dart as the application foundation. **The first Rust experiment should reuse the updater's existing file checksum implementation.** On this Linux host, the median time to hash a cached 64 MiB file fell from 278.61 ms to 32.93 ms. Measure the effect on the time users wait for a download to become available before expanding the rollout.

## 1. Desktop profile isolation

### What the test reproduced

Two Linux test processes ran sequentially with the same temporary home directory. Each received a different `GHOST_DESK_DIR`. The two profile directories and the default directory each contained a distinct folder sync configuration. The test exercised the profile selection used at startup and the production constructors for the affected modules.

| Resource | Profile A | Profile B |
|---|---|---|
| Directory selected by `DeskStore.forLaunch` | `profile-a` | `profile-b` |
| Path returned by `FilesStore.cachedPath` | Default file cache | Same default file cache |
| Directory selected by `ClaudeTaskFiles` | Default `claude-tasks` | Same default directory |
| Configuration read by `FolderSync.load` | `fixture-default` | `fixture-default` |
| Expected sync configuration | `fixture-a` | `fixture-b` |

The test confirmed that the processes selected shared paths. It did not start a sync, run concurrent writes, or observe data corruption. Reproducing the path selection requires no accounts, app windows, or additional checkouts.

### Why it happens

[Desktop startup](../apps/uplink/lib/desktop/main.dart#L165) passes the override to [DeskStore.forLaunch](../apps/uplink/lib/desktop/store.dart#L45). Other modules independently call `DeskStore.defaultDir()`, which derives a path from the operating system and home directory. Examples include [FilesStore](../apps/uplink/lib/files/files_store.dart#L354), [FolderSync](../apps/uplink/lib/files/folder_sync.dart#L1022), and [ClaudeTaskFiles](../apps/uplink/lib/claude/claude_runner.dart#L145).

The [Linux](../apps/uplink/linux/runner/my_application.cc#L232) and [Windows](../apps/uplink/windows/runner/main.cpp#L27) runners allow multiple instances when the override is present. The shared paths therefore matter for local development even when every agent has its own Git worktree.

### Proposed first change

Resolve the profile's data, cache, and state directories once at startup. Pass them to the existing factories, including those that create per-space stores. Preserve the current locations for installations without an override and retain FolderSync's protected-directory exclusions.

If an explicit profile path is inaccessible, stop startup for that profile and explain the error. Falling back to the installed profile could expose unrelated data. Check keychain identities, helper directories, and recording locations separately before claiming complete isolation.

**Acceptance criteria**

- Run two processes concurrently under the same temporary home. Verify that each reads and writes only its own profile, including cached files, task logs, and sync settings.
- Restart both processes, wipe profile A, and verify that profile B and a sentinel file in the default profile remain intact.
- Exercise startup without an override and retain the existing [profile-scoped wipe regression test](../apps/uplink/test/account_flow_test.dart#L1219).

## 2. Maintainability and change frequency

The client library contains **1,052 Dart files and 368,111 physical lines**, including comments and generated sources. Of those files, 78 have at least 1,000 lines and 17 have at least 2,000.

The history sample covers 83 non-merge commits in `534beafb6..4fab8f00c`, starting immediately after the client moved into `apps/uplink`. Sixty commits changed at least one file under `apps/uplink/lib`.

| File under `apps/uplink/lib` | Lines | Direct internal imports | Files importing it | Commits touching it |
|---|---:|---:|---:|---:|
| [ui/thread.dart](../apps/uplink/lib/ui/thread.dart#L859) | 4,216 | 123 | 10 | 17 |
| [ui/inbox_ui.dart](../apps/uplink/lib/ui/inbox_ui.dart#L1584) | 3,869 | 113 | 23 | 17 |
| [ui/settings_panes.dart](../apps/uplink/lib/ui/settings_panes.dart#L114) | 2,369 | 80 | 20 | 17 |
| [ui/hangout_screen.dart](../apps/uplink/lib/ui/hangout_screen.dart) | 4,339 | 121 | 17 | 13 |
| [ui/shell.dart](../apps/uplink/lib/ui/shell.dart) | 3,041 | 94 | 60 | 9 |
| [voice/hangout.dart](../apps/uplink/lib/voice/hangout.dart#L65) | 4,365 | 36 | 50 | 6 |
| [sms.dart](../apps/uplink/lib/sms.dart#L862) | 2,186 | 9 | 229 | 7 |
| [app_state.dart](../apps/uplink/lib/app_state.dart#L12) | 260 | 3 | 184 | 2 |

The Dart parser identified **179 pairs of files that import each other**. The largest strongly connected group contains 608 files. Within that group, every file can reach every other file by following imports. The analysis counted the primary URI of each internal import and excluded exports and alternative conditional branches. These figures describe static dependencies. They cannot establish which code runs together or how expensive it is.

**Twelve of the 17 commits that changed Thread also changed Inbox UI.** Nine of those changed Hangout Screen as well. Assign a change spanning all three chat screens to one owner when possible. The sample includes releases and broad visual updates, so the counts alone cannot predict Git conflicts or justify merging the three chat models.

### Chat — extract pending-message reconciliation

[ThreadScreen](../apps/uplink/lib/ui/thread.dart#L885) coordinates edits, tips, reactions, outgoing confirmations, read state, and visual effects during a single refresh. Start with the [pending-send matching rules](../apps/uplink/lib/ui/thread.dart#L954).

Move those rules into a pure Dart function under `chat/`. Give it the previously known messages, the latest messages, pending sends, and the current time. Return the remaining sends, the mapping from confirmed message keys to pending row keys, and the previews ready for release. Keep scrolling, widget lifecycle, animation, and actual resource disposal in the UI.

The [existing tests](../apps/uplink/test/thread_pending_test.dart#L163) describe the behavior to preserve. An existing message cannot confirm a new send. Identical sends match oldest first and retain their row identities. Unconfirmed text expires after two minutes and messages with attachments after five.

Once those rules have direct tests, isolate the logic that combines overlapping read requests and test it under concurrent refreshes. [ConversationFeed](../apps/uplink/lib/chat/conversation_feed.dart#L25) provides a useful example of moving read coordination out of a screen while preserving the conversation list's own rules.

### Inbox — separate the network interface from registration

[InboxNetwork](../apps/uplink/lib/inbox/inbox.dart#L226) lives in the same file that [constructs Telegram and other networks](../apps/uplink/lib/inbox/inbox.dart#L826). [Telegram](../apps/uplink/lib/inbox/telegram.dart#L11) imports that file to extend the base class.

Extract the interface, required types, and shared behavior. Keep the existing exports so callers can migrate gradually. Move Telegram first and keep web and App Store restrictions where the app selects available networks. Verify sign-in, send confirmation, failures, and sign-out using the [Telegram tests](../apps/uplink/test/inbox_telegram_test.dart#L104).

Separately, move provider-specific sign-in screens out of the file that contains the [Inbox composer](../apps/uplink/lib/ui/inbox_ui.dart#L2690). A Telegram sign-in change should leave the message list and composer untouched.

### Settings — keep changes within each feature

[settings.dart](../apps/uplink/lib/ui/settings.dart#L42) and [settings_panes.dart](../apps/uplink/lib/ui/settings_panes.dart#L77) import each other. Extract the shared types and model used by the panels. Keep ordering and composition in the catalog. Move section definitions and builders into their respective features, starting with appearance and notifications.

Preserve `SettingsSources`, section IDs, deep links, search, and device filters. The [catalog tests](../apps/uplink/test/settings_test.dart#L151) cover these behaviors. A new appearance option should require changes only to the appearance module and its tests.

### Changes to defer

A wholesale replacement of `Sms` or `AppState` would affect many callers. Several consumers import `sms.dart` for message types. Separate those models from native channels incrementally, preserve exports, and retain `SmsCalls` and the distinction between `AppState.set` and `AppState.keep`.

For Hangout, follow the existing [HangoutOutbox extraction](../apps/uplink/lib/voice/hangout.dart#L125) when a specific behavior needs to change. Keep repository-wide formatting out of these changes so reviewers and parallel agents can see the functional differences.

## 3. Where Rust can help

Uplink already uses Rust for [P2P networking](../native/p2p/Cargo.toml), [updates](../native/uplink-update/Cargo.toml), and [audio filtering](../native/voicefx/deepfilter/Cargo.toml). The best first candidate for reuse is the updater's [file_hash](../native/uplink-update/src/lib.rs#L236). Dart already exposes it through [nativeUpdateDigest](../apps/uplink/lib/desktop/update_native_io.dart#L52), and the [helper store](../apps/uplink/lib/inbox/helper_store.dart#L217) already uses it.

### Local file checksum benchmark

| Synthetic file size | Dart file reader | Rust through FFI | Dart time ÷ Rust time |
|---|---:|---:|---:|
| 4 KiB | 0.156 ms | 0.115 ms | 1.35× |
| 256 KiB + 1 byte | 3.076 ms | 0.382 ms | 8.06× |
| 4 MiB | 30.51 ms | 3.21 ms | 9.50× |
| 64 MiB | 278.61 ms | 32.93 ms | 8.46× |

The benchmark ran on Linux x86-64 with an AMD Ryzen AI 9 HX 370, Dart 3.14.0 compiled ahead of time, and a release build of the Rust library. It used the file reader extracted from the client source and the existing Dart FFI wrapper. Each implementation ran once to warm the cache, then ten times in alternating order. The table shows medians and ratios calculated before rounding. Timings include isolate startup and exclude progress callbacks.

Both implementations produced identical digests for every sample, including an empty file. Small-file timings varied considerably. The experiment measured local hashing with a warm cache. Cold storage, full transfers, battery use, and other platforms still need measurement.

### Two changes that can be reviewed and rolled back separately

1. **Extract checksum handling in Dart.** [FileStream](../apps/uplink/lib/files/file_stream.dart#L15) imports `FilesStore` solely for `shaOfFile`, while [FilesStore](../apps/uplink/lib/files/files_store.dart#L37) imports `FileStream`. Move the reader, isolate handling, and progress reporting into a dedicated module that [FolderSync](../apps/uplink/lib/files/folder_sync.dart#L515) can also use. Preserve existing behavior and caller compatibility. This removes one direct import cycle before any language change.
2. **Try the Rust implementation on Linux for verification without progress reporting.** Start with completed downloads and assembled streams. Pass a file path across the existing native interface and keep disk I/O off the UI isolate. Give callers a general-purpose checksum function and preserve the existing library lookup beside the executable.

The native wrapper returns `null` both when the library is unavailable and when a read fails. The Dart reader throws `FileSystemException` for a missing file. On `null`, retry with the Dart reader and propagate any error it raises. If a computed digest differs from the expected value, reject the file.

Keep the existing upload path for progress reporting, CommonCrypto on Apple platforms, and chunked processing on the web. Measure Windows separately. Android's JNI support for the updater does not establish that the same Dart FFI path is available on Android. Preserve the [web and FFI checks](../apps/uplink/test/source_guards_test.dart#L153).

**Rollout decision.** Cover missing files, denied access, Unicode paths, an absent native library, empty input, mismatched digests, and progress reporting. Compare median and p95 time from the last received chunk to file availability. Track memory use and package size. If users see negligible improvement, retain the Dart extraction alone.

### Other migration candidates

| Area | Recommendation |
|---|---|
| Large folder trees | Profile directory traversal and metadata reads first. If they dominate, evaluate returning batches of file metadata from Rust. Keep watches, conflict handling, removal approval, and writes in Dart. |
| P2P transport | Extend the [existing native interface](../apps/uplink/lib/net/p2p/node_ffi_io.dart#L17) when a transport requirement calls for it. |
| Audio processing | Evaluate additional processing within the existing native audio module when profiling identifies a bottleneck. |
| Navigation, preferences, sign-in, chat coordination, relay | Keep these in Dart. Additional native interfaces and web-specific implementations would add maintenance costs without a demonstrated benefit. |

## 4. Coding agents and multiple worktrees

The following Make targets are proposals. The [current Makefile](../Makefile) already provides bootstrap, website, run, analyze, test, and web targets.

| Proposed command | Expected behavior |
|---|---|
| `make doctor` | Compare SDK versions with the [CI pins](../.github/workflows/pr-ci.yml#L41), check lockfile compatibility, and list the tools required for the selected work. |
| `make dev` | Launch an isolated desktop profile and local relay. Record the assigned port, profile path, and processes owned by the invocation. |
| `make check AREA=chat` | Run the relevant local suites from `apps/uplink` after bootstrap, without fetching unrelated website fixtures. |

### Make a fresh checkout predictable

Keep build outputs, `.dart_tool`, and Cargo target directories local to each worktree. Share dependency download caches where practical. The [P2P build script](../tool/build/build-p2p.sh#L55) expects crate-local target paths.

The current [test target](../Makefile#L15) initializes the website submodule if a fixture is missing, even when the caller selects a single test. Give agents a fast local path for focused suites. Keep web, native, website integration, and live tests explicit. Retain the full CI matrix and add targeted import checks for newly extracted modules following the [existing source guards](../apps/uplink/test/source_guards_test.dart#L21).

### Isolate each development run

Derive a worktree identifier from its absolute path and add an instance identifier for multiple runs in the same checkout. Create private profile storage outside the source tree. Start the [local relay](../services/relay/bin/relay.dart#L107) on loopback with a dedicated `--data` directory and an OS-assigned port. Read the [actual listening port](../services/relay/bin/relay.dart#L575), set `GHOST_DESK_DIR`, and pass `--dart-define=GHOST_HUB=ws://127.0.0.1:<port>/hub` to Flutter.

Verify which relay the client actually selects. Use disposable profiles and test accounts. Stop only processes started by the current invocation and make profile deletion an explicit operation.

### Keep agent instructions and shared files current

Add a short root `AGENTS.md` that maps features to directories, working commands, relevant tests, and generated files. Correct the [embedded assistant guide](../apps/uplink/lib/claude/uplink_project.dart#L32), which still mentions `relay/` and `apps/webapps/website/public/docs/`. The [repository layout guide](REPOS.md) identifies `services/relay/` and `apps/website/docs/` as the current source locations. Check those paths automatically to catch future moves.

Assign one owner to each shared file during a batch of parallel work. In the history sample, the English localization catalog changed in 18 commits, the changelog in 15, and the app manifest in 14. Regenerate the English catalog from integrated code using [l10n.dart](../apps/uplink/tool/l10n.dart#L122), then check translations. Keep incidental version and lockfile changes out of feature work. Include consistent lockfiles when dependencies actually change.

## 5. Delivery plan

The first four worktrees can proceed in parallel. Merge the profile change before starting the checksum extraction because both touch Files and FolderSync.

| Worktree | Scope | Completion check |
|---|---|---|
| A · Desktop profiles | Profile selection, Files, FolderSync, and task storage | Concurrent profiles remain isolated across restart and wipe. |
| B · Developer tooling | Agent guidance, SDK checks, and focused test commands | A fresh checkout runs targeted tests without website setup or unexpected tracked changes. |
| C · Chat | Thread and pending-message reconciliation | Pure Dart tests and the existing widget suite agree on ordering, expiry, and row identity. |
| D · Settings | Catalog, shared types, and feature panels | Search, deep links, ordering, and device filters remain intact. |
| E · After A | Extract checksum handling, then trial Rust in a separate PR | The import cycle is gone, digests agree, and end-to-end timings inform rollout. |
| F · After A where files overlap | Extract the Inbox interface, then migrate adapters and provider sign-in screens | Telegram no longer imports the network registry. Sign-in and messaging tests pass. |

Coordinate edits to shared source guards. After one development cycle, review how often the three chat screens still change together, how many new reciprocal imports appeared, and how long a fresh worktree takes to reach its first passing test.

## 6. Verification and limitations

- **Rust** — Three library tests passed with `cargo test --release --offline --locked --lib` in [native/uplink-update](../native/uplink-update/).
- **Flutter setup** — The local Flutter 3.50.0 SDK could not satisfy the committed lockfile offline. CI pins Flutter 3.47.6. In a temporary copy only, offline dependency resolution added `listen 1.0.1` and updated `test_api` from 0.7.12 to 0.7.14. The worktree lockfile stayed unchanged.
- **Flutter tests** — With the Rust test library explicitly supplied, 74 tests passed across six suites. Two macOS TDLib cases were skipped on Linux. The suites covered [file checksums](../apps/uplink/test/files_sha_test.dart), [streaming](../apps/uplink/test/files_stream_test.dart), [incremental updates](../apps/uplink/test/desk_update_chunks_test.dart), [pending sends](../apps/uplink/test/thread_pending_test.dart), [settings](../apps/uplink/test/settings_test.dart), and [Telegram](../apps/uplink/test/inbox_telegram_test.dart).
- **Platform coverage** — The Flutter compiler warned about possible Windows compilation issues in [ion_name.frag](../apps/uplink/shaders/ion_name.frag). This assessment did not run Windows, macOS, mobile, or browser builds. The Linux results do not establish parity with the pinned CI environment.

The companion archive contains the import analysis, profile probe, checksum benchmark, and raw logs. Run the Bash scripts from the repository root at the reviewed revision. The import analysis and checksum benchmark require cached dependencies. The benchmark extracts source by line range. The profile probe requires Linux and a bootstrapped Flutter client. Temporary paths in the logs identify the original test runs.
