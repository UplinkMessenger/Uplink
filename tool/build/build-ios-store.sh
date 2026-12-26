#!/bin/sh
# Builds the App Store's iPhone and iPad app: the same app, with --dart-define=GHOST_STORE=appstore, which leaves out
# what App Review would turn down (lib/store_build.dart; docs/development/app-store.md lists each thing and the guideline).
#
#   tool/build/build-ios-store.sh            the .ipa for App Store Connect, in build/ios/ipa (signed by Xcode's automatic
#                                      signing, team F6ZAL7ANAD); uploading it is a separate step, by Transporter or
#                                      `xcrun altool --upload-app`, and nothing here sends anything anywhere
#   tool/build/build-ios-store.sh sim        a debug build for the Simulator, against Uplink's own relay
#   tool/build/build-ios-store.sh sim-local  the same, against a relay on this Mac (dart run bin/relay.dart --port 8787, from
#                                      relay/), so trying it signs nobody up on the real one
#   tool/build/build-ios-store.sh device     a release build installed on the iPhone or iPad plugged into this Mac
#
# The Simulator's .app is build/ios/iphonesimulator/Runner.app.
set -e
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
want=${1:-ipa}
# The location pin only needs foreground permission. Swift Package Manager
# reads this from the environment. CocoaPods has the same setting in ios/Podfile.
export BYPASS_PERMISSION_LOCATION_ALWAYS=1
store=--dart-define=GHOST_STORE=appstore
# Release builds use the same optional project key as the other platforms. Never echo its value.
device_id=${2:-}
# The core is built for the phone or the Simulator by native/core/dart/hook/build.dart, with the Rust it names.
case "$want" in
  ipa|device) (cd "$root/native/core" && rustup target add aarch64-apple-ios) ;;
  sim|sim-local) (cd "$root/native/core" && rustup target add aarch64-apple-ios-sim x86_64-apple-ios) ;;
esac
# The pinned native hook rejects an intentionally empty iOS runtime list.
# Keep the override private to this build. Resolve the original lockfile on exit.
case "$want" in
  ipa|device|sim|sim-local)
    flutter pub get --offline || flutter pub get
    node tool/build/ios-hook.mjs
    restore_ios_packages() {
      node tool/build/ios-hook.mjs restore
      flutter pub get --offline >/dev/null
    }
    trap restore_ios_packages EXIT
    # Flutter can skip resolution when only pubspec_overrides.yaml has changed.
    flutter pub get --offline
    grep -q 'build/ios/llamadart-ios' .dart_tool/package_config.json || {
      echo "Failed to select the iOS native hook" >&2
      exit 1
    }
    ;;
esac
case "$want" in
  ipa|device)
    build=$(sed -n 's/^version: .*+\([0-9][0-9]*\)$/\1/p' pubspec.yaml)
    # Allow another App Store upload of the same version without changing other platforms.
    build=${IOS_BUILD_NUMBER:-$build}
    case "$build" in ''|*[!0-9]*) echo "Invalid iOS build number" >&2; exit 1;; esac
    set -- "$store" "--build-number=$build" "--dart-define=GHOST_BUILD=$build"
    usage=$(node --input-type=module -e "import { posthogDefine } from './tool/build/telegram-defines.mjs'; process.stdout.write(posthogDefine()[0] || '')")
    if [ -n "$usage" ]; then set -- "$@" "$usage"; fi
    ;;
esac
case "$want" in
  ipa)
    # A release build only: the flag is a constant, so what it leaves out is not in the binary at all (2.3.1).
    flutter build ipa --release "$@" --export-method app-store
    # Apple also checks the linked SDKs for location selectors after upload.
    executable=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app/Runner
    test -s "$executable" && test -s build/ios/ipa/Uplink.ipa || exit 1
    test -s "$(dirname "$executable")/Frameworks/uplink_core.framework/uplink_core" || {
      echo "The iOS archive is without the core" >&2
      exit 1
    }
    if LC_ALL=C grep -aq 'requestAlwaysAuthorization' "$executable"; then
      echo "Unexpected background location API in iOS archive" >&2
      exit 1
    fi
    echo "✓ build/ios/ipa: the App Store build. Upload it with Transporter, or xcrun altool --upload-app."
    ;;
  sim)
    flutter build ios --simulator --debug --no-codesign "$store"
    echo "✓ build/ios/iphonesimulator/Runner.app"
    ;;
  sim-local)
    flutter build ios --simulator --debug --no-codesign "$store" --dart-define=GHOST_HUB=ws://127.0.0.1:8787/hub
    echo "✓ build/ios/iphonesimulator/Runner.app, against the relay on this Mac (port 8787)"
    ;;
  device)
    # A release build put on the iPhone or iPad plugged into this Mac (signed for development by Xcode's automatic
    # signing), against Uplink's own relay. The device's id (xcrun devicectl list devices) picks one of several.
    flutter build ios --release "$@"
    dev=${device_id:-$(xcrun devicectl list devices 2>/dev/null | grep 'available (paired)' | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1)}
    [ -n "$dev" ] || { echo "x no iPhone or iPad is plugged in and paired"; exit 1; }
    xcrun devicectl device install app --device "$dev" build/ios/iphoneos/Runner.app
    xcrun devicectl device process launch --device "$dev" com.infamousvague.ghostmessaging || echo "  (installed; open it on the device, which may be locked)"
    echo "✓ on $dev"
    ;;
  *)
    echo "x tool/build/build-ios-store.sh [ipa|sim|sim-local|device [id]]"
    exit 1
    ;;
esac
