# Incremental app updates

Each published package has a small binary map of its contents. A client with a previous package can reuse identical chunks at any offset and request only missing ranges from the ordinary package URL. A user can skip versions. The release builder needs only the new package, and the server needs no patch generation service or per-version patch chain.

Desktop keeps the most recent package in the update cache. Allow space for that package and the incoming one during the transfer, plus normal installation space. A clean desktop install or a cleared cache needs a full download to seed the cache. Android can also read the installed base APK.

## Release and hosting

- Build the complete package first, including any signing or notarization. Generate the map from the exact bytes that will be served. The [map generator](../tool/lib/update_chunks.mjs) describes the binary format.
- Serve `/chunks/<package-sha256>.ucm` from the release directory. Existing Caddy installations can preview the additional route with `node tool/release/deploy-release-paths.mjs --print` and apply it by omitting `--print` during deployment. Publish the map and package before the feed. Keep the existing package URL available for direct downloads and clients without incremental support.
- The optional `chunks` object belongs to the individual file in the release feed. It contains the map URL, size in bytes and SHA-256. The map is separate so existing clients can still read feeds within their 64 KiB limit.
- Serve byte ranges without transforming the package. Check that a request with `Range: bytes=0-31` and `Accept-Encoding: identity` returns HTTP 206 with a matching `Content-Range` and exactly 32 bytes. A proxy returning HTTP 200 instead must still allow full downloads.

The map helps choose which bytes to fetch. It cannot authorize installation. The entire reconstructed file must match the release size and SHA-256, and the existing platform checks still apply. If the base is unavailable, the map is unusable, or reconstruction fails, the complete package remains available.

## Measuring reuse

In a local HTTP test, the Node release generator produced one map per target. The desktop Dart downloader and Android Kotlin downloader (running on the JVM) read the older package, copied matching chunks and fetched missing ranges. Each reconstructed file matched its target byte for byte. The transfer includes the map and package payloads, excluding HTTP headers, TLS and the feed.

| 0.15.12 to 0.15.13 | Full target | Incremental transfer | Saved | Package ranges |
| --- | ---: | ---: | ---: | ---: |
| Android APK | 129.31 MB | 42.39 MB | 67.2% | 17 |
| Linux Debian package | 91.15 MB | 30.00 MB | 67.1% | 23 |
| Linux tar archive | 102.01 MB | 29.71 MB | 70.9% | 12 |

The APKs are the original release files. Both Linux versions were repackaged locally from the released bundles using the [Linux packaging step](../.github/workflows/linux.yml). This models the steady state after both versions use the new packaging. The original compressed tar archives shared no complete chunks. Stable entry order, timestamps and rsyncable compression let unchanged files produce reusable bytes even when another file changes size. The first update with a new packaging format may still need a full download. Windows and macOS need measurements with the new installer and updater ZIPs respectively.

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

## Verification and rollout

The combined local check passed 87 tests across Flutter (65), Node.js (20) and Kotlin/JUnit (2). The suites cover matching chunk boundaries across languages, reconstruction after shifted edits, signature checks, cache retention, missing or corrupt maps, invalid HTTP ranges and full-download fallback.

```sh
node --test tool/ci/update_chunks.test.mjs tool/ci/release_*.test.mjs
cd apps/uplink
flutter test --no-pub test/desk_update*test.dart test/platform_info_test.dart test/aside_test.dart test/source_guards_test.dart
```

Android verification compiled the updater and its tests against Android API 36 and ran `UpdateChunksTest` directly with JUnit 4.13.2 on the JVM. The full Gradle test task also builds native media dependencies and was not completed. Before rollout, verify installation on native devices, measure the Windows and macOS packages, and confirm the production host serves both the maps and byte ranges.
