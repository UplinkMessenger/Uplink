# Native playback builds

These three local Flutter plugins replace the bundled binaries from
`media_kit_libs_android_video` 1.3.8, `media_kit_libs_macos_video` 1.1.4 and
`media_kit_libs_windows_video` 1.0.11. They keep the upstream registration
classes and plugin names. Each plugin includes its original MIT notice.
The Dart player API and Linux system player are unchanged.

## Building

Android and macOS builds need Python 3.10 or later with venv, CMake, pkg-config,
make, tar, curl and patch. The build creates an isolated environment from
`tools.txt` and verifies each source archive in `sources.json` by SHA-256
before extraction. Build products stay under `build/native-media` and the
plugin output directories. A cold build compiles FFmpeg for each architecture.

* Gradle builds the Android libraries with NDK 28.2.13676358 and stages the
  player and JNI helper for each ABI. The script checks the Java VM entry
  point, dynamic dependencies and ELF segment alignment.
* CocoaPods runs the macOS build. Xcode combines the Intel and Apple Silicon
  libraries into a dynamic Mpv framework with a macOS 12 deployment target.
  Run `bash tool/ci/prepare_mpv.sh` to stage an ad-hoc signed test copy, then
  `UPLINK_MPV_FRAMEWORKS="$PWD/build/qa/player/Frameworks" flutter test --no-pub test/files/media_player_test.dart`.
* Windows CMake downloads the x64 LGPL build and ANGLE. It verifies SHA-256
  before extraction and checks the paths used by media_kit_video.

## Provenance and updates

The Android FFmpeg options, Android and Darwin patches and initial build
recipes are based on [libmpv-builds at 91bb513](https://github.com/labyrinth-apps/libmpv-builds/tree/91bb513f1b6f53bc0859557925318a4131da4de8).
The upstream notices are in `LICENSE` and `android/LICENSE`. Uplink builds
the default flavor with GPL and nonfree options disabled. Android uses the
upstream Android system CA and Java VM patches. Darwin uses the upstream
framework linkage and libmpv patches for builds without the standalone Swift
player. Font and XML sources are pinned independently. The Windows binary's
[build recipe](https://github.com/labyrinth-apps/libmpv-builds/tree/3fd303172fd55a874232dd9bf4ff992f21afad51/windows/packages)
records the commits of the libraries linked into it.

When changing inputs, verify the upstream versions, source commits, archive
digests and relevant distribution notices. Update the local plugin version,
the app and companion lockfiles, and `tool/ci/security/native.json` together.
Run the native tests and security scanner on the resulting commit. The
security check independently verifies the package paths and inventory inputs.
