# Incremental app updates

Each published package has a small binary map of its contents. A client with a previous package can reuse identical chunks at any offset and request only missing ranges from the ordinary package URL. A user can skip versions. The release builder needs only the new package, and the server needs no patch generation service or per-version patch chain.

Desktop keeps the previous package until the platform verifies its replacement. A manual install keeps the package named by the install command and removes older downloads. Allow space for both packages during the transfer, plus normal installation space. A clean desktop install or a cleared cache needs a full download to seed the cache. Android can also read the installed base APK and clears abandoned APK partials before retrying.

## Release and hosting

- Build the complete package first, including any signing or notarization. Generate the map from the exact bytes that will be served. The [map generator](../../tool/lib/update_chunks.mjs) describes the binary format.
- Serve `/chunks/<package-sha256>.ucm` from the release directory. Existing Caddy installations can preview the additional route with `node tool/release/deploy-release-paths.mjs --print` and apply it by omitting `--print` during deployment. Publish the map and package before the feed. Keep the existing package URL available for direct downloads and clients without incremental support.
- The optional `chunks` object belongs to the individual file in the release feed. It contains the map URL, size in bytes and SHA-256. The map is separate so existing clients can still read feeds within their 64 KiB limit.
- Serve byte ranges without transforming the package. Check that a request with `Range: bytes=0-31` and `Accept-Encoding: identity` returns HTTP 206 with a matching `Content-Range` and exactly 32 bytes. A proxy returning HTTP 200 instead must still allow full downloads.

If a range response is invalid or a reconstructed package fails verification, desktop can retry once with a plain GET, including for packages of 8 MiB or more. A missing map or a lack of reusable chunks still permits parallel downloads from servers that support ranges.

The map helps choose which bytes to fetch. It cannot authorize installation. The entire reconstructed file must match the release size and SHA-256, and the existing platform checks still apply. If the base is unavailable, the map is unusable, or reconstruction fails, the complete package remains available.

## Measuring reuse

In a local HTTP test, the Node release generator produced one map per target. The desktop Dart downloader and Android Kotlin downloader (running on the JVM) read the older package, copied matching chunks and fetched missing ranges. Each reconstructed file matched its target byte for byte. The transfer includes the map and package payloads, excluding HTTP headers, TLS and the feed.

| 0.15.12 to 0.15.13 | Full target | Incremental transfer | Saved | Package ranges |
| --- | ---: | ---: | ---: | ---: |
| Android APK | 129.31 MB | 42.39 MB | 67.2% | 17 |
| Linux Debian package | 91.15 MB | 30.00 MB | 67.1% | 23 |
| Linux tar archive | 102.01 MB | 29.71 MB | 70.9% | 12 |

The APKs are the original release files. Both Linux versions were repackaged locally from the released bundles using the [Linux packaging step](../../.github/workflows/linux.yml). This models the steady state after both versions use the new packaging. The original compressed tar archives shared no complete chunks. Stable entry order, timestamps and rsyncable compression let unchanged files produce reusable bytes even when another file changes size. The first update with a new packaging format may still need a full download. Windows and macOS need measurements with the new installer and updater ZIPs respectively.

## Binary patch benchmarks

The input files are the GitHub release assets for [0.15.12](https://github.com/UplinkMessenger/Uplink/releases/tag/v0.15.12) and [0.15.13](https://github.com/UplinkMessenger/Uplink/releases/tag/v0.15.13), verified against the asset SHA-256 digests. The macOS asset is a DMG, while the updater uses ZIP files, so the Mac is omitted.

One run on Linux x86-64, AMD Ryzen AI 9 HX 370, with temporary files in memory. Sizes use decimal MB. Times and peak resident memory cover only local patch application on this machine. Each result had to match the newer package byte for byte. Bandwidth savings will vary across releases.

| Package | Full MB | Method | Patch MB | Bytes saved | Apply time | Apply peak MiB |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| linux-x64.deb | 89.50 | xdelta3 | 57.60 | 35.6% | 0.107 s | 98.7 |
| linux-x64.deb | 89.50 | bsdiff | 57.81 | 35.4% | 2.738 s | 179.9 |
| windows-setup.exe | 111.06 | xdelta3 | 84.48 | 23.9% | 0.115 s | 98.4 |
| windows-setup.exe | 111.06 | bsdiff | 84.85 | 23.6% | 3.396 s | 218.3 |
| android.apk | 129.31 | xdelta3 | 36.66 | 71.6% | 0.213 s | 99.8 |
| android.apk | 129.31 | bsdiff | 36.12 | 72.1% | 1.979 s | 254.1 |
| linux-x64.tar.gz | 120.25 | xdelta3 | 111.61 | 7.2% | 0.541 s | 99.3 |
| linux-x64.tar.gz | 120.25 | bsdiff | 111.40 | 7.4% | 4.593 s | 241.2 |

To repeat with xdelta3 3.0.11 and bsdiff 4.3, set `old` and `new` to the corresponding files and use a clean temporary directory. Disable xdelta3's automatic decompression to compare the exact bytes that the client verifies.

```sh
set -e
xdelta3 -e -D -s "$old" "$new" update.xd
xdelta3 -d -D -s "$old" update.xd rebuilt.xd
cmp "$new" rebuilt.xd
bsdiff "$old" "$new" update.bs
bspatch "$old" rebuilt.bs update.bs
cmp "$new" rebuilt.bs
wc -c "$new" update.xd update.bs
```

## Rust engine and performance

[The update engine](../../native/uplink-update/src/lib.rs) generates the existing `UCMAP01` format. Node still handles release orchestration, signing and publication. Release machines need rustup and the [pinned toolchain](../../native/uplink-update/rust-toolchain.toml). The first map in a process runs a locked Cargo build. A build or generator error stops publication. The CLI streams the package once, calculates chunk boundaries and hashes, and sends the same data to a second thread for the full SHA-256 digest. The release script uses the length and digest from the map header.

Desktop loads the bundled library through Dart FFI on a worker isolate. Android calls it through JNI. Rust copies matching chunks into a fresh partial file and returns one flag per target chunk. Desktop also uses Rust for the final file digest. Android keeps its platform digest implementation. Both clients retain the portable implementations if the library is missing or fails. HTTP requests, range planning, final verification, installation checks and full-download fallback stay with the host.

### Map generation on a release machine

The old and new generators produced byte-identical maps for all eight original APK, DEB, tar and Windows installer assets from 0.15.12 and 0.15.13. These measurements use the four original 0.15.13 files. Each pair shows the former Node implementation followed by Node calling Rust.

| Package | Wall time (ms) | CPU time (ms) | Peak RSS (MiB) |
| --- | ---: | ---: | ---: |
| Android APK | 440 → 210 | 471 → 295 | 188.8 → 58.9 |
| Linux DEB | 322 → 164 | 348 → 220 | 149.8 → 58.0 |
| Linux tar.gz | 402 → 202 | 428 → 280 | 180.3 → 58.8 |
| Windows installer | 371 → 187 | 398 → 257 | 171.2 → 58.8 |

The benchmark ran on Linux x86-64, AMD Ryzen AI 9 HX 370, Node 26.14.0, Rust 1.94.1, with inputs and outputs on tmpfs. Each value is the median of five runs after one warm-up, alternating order. Each run started a fresh Node process, called `writeChunkMap` and returned the saved map for byte comparison. The old path also read and hashed the whole package as the release scripts did at `55332ec51`. The new path includes Cargo's freshness check with an already built binary. CPU time is user plus system time reported by Linux `wait4`. Peak RSS is the largest reported process high-water mark, not a sum across concurrently running processes.

This step saved about 0.16–0.23 seconds per artifact. Cold compilation, packaging, signing, notarization and upload are outside the measurement. Cold builds can cost more than the time saved on a single package.

### Linux desktop reconstruction

An AOT-compiled Dart client ran the same `downloadIncrementalUpdate` call with and without the bundled library. The test used the repackaged 0.15.12 and 0.15.13 Linux tar archives described above, a loopback HTTP server in the client process and five runs per mode in alternating order. Each reconstructed file passed a separate byte comparison against the target.

| Client | Update wall time | Process CPU | Peak RSS | HTTP payload |
| --- | ---: | ---: | ---: | ---: |
| Dart | 7,490 ms | 7,424 ms | 59.9 MiB | 29,711,265 bytes |
| Dart + Rust | 212 ms | 284 ms | 59.4 MiB | 29,711,265 bytes |

Wall time covers fetching the map, scanning, copying, fetching missing ranges and verifying the final SHA-256. CPU and memory cover the whole process including the local server and comparison. Both modes fetched the same 46,504-byte map and 12 ranges totaling 29,664,761 bytes for a 102,014,176-byte target. The improvement comes from local processing. Real network latency and throughput can dominate update time. These numbers do not predict Android, macOS or Windows performance.

## Verification and rollout

Local checks passed 3 Rust tests, 24 Node tests, 66 Flutter tests with FFI enabled and 3 Kotlin/JUnit tests with JNI enabled. The client suites also ran without the native library, skipping the native-only assertions. They cover matching chunk boundaries across languages, reconstruction after shifted edits, signature checks, cache retention, missing or corrupt maps, invalid HTTP ranges and full-download fallback.

Run from the repository root on Linux after resolving Flutter dependencies.

```sh
(cd native/uplink-update && cargo test --locked --all-features && cargo build --locked --release --lib)
node --test tool/ci/update_chunks.test.mjs tool/ci/release_*.test.mjs tool/ci/workflow_inventory.test.mjs
lib="$PWD/native/uplink-update/target/release/libuplink_update.so"
flutter test --no-pub --dart-define="UPLINK_UPDATE_TEST_LIBRARY=$lib" test/desktop/desk_update*test.dart test/platform_info_test.dart test/aside_test.dart test/source_guards_test.dart
flutter test --no-pub test/desktop/desk_update*test.dart test/platform_info_test.dart test/aside_test.dart test/source_guards_test.dart
```

Android verification compiled the updater and its tests against Android API 36 and ran `UpdateChunksTest` directly with JUnit 4.13.2 on the JVM. To require JNI in this test, build the host library with `--features android-jni`, set `java.library.path` to its release directory and pass `-Duplink.test.native=true`. The ARM64 build also passed the exported-symbol and 16 KiB load-segment alignment checks. The full Gradle test task and native Windows and macOS builds were not run for this change. Before rollout, verify installation on native devices and confirm the production host serves both the maps and byte ranges.
