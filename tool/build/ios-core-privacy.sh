#!/bin/sh
# Flutter recreates and signs the iOS native frameworks during assemble.
# Add the core's manifest to its embedded copy, then seal that bundle again
# before Xcode signs Runner. Leave the other frameworks and Flutter cache alone.
set -eu
framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/uplink_core.framework"
test -s "$framework/uplink_core" || { echo "error: Missing embedded uplink_core.framework" >&2; exit 1; }
cp "$SRCROOT/UplinkCore/PrivacyInfo.xcprivacy" "$framework/PrivacyInfo.xcprivacy"

# Match Flutter's ad hoc signature when building for the Simulator or without a signing identity.
identity=-
if [ "$PLATFORM_NAME" = iphoneos ] && [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ] && [ "${CODE_SIGNING_REQUIRED:-YES}" != NO ]; then
  identity=${EXPANDED_CODE_SIGN_IDENTITY:--}
fi
if [ "$CONFIGURATION" = Release ]; then
  set --
else
  set -- --timestamp=none
fi
xcrun codesign --force --sign "$identity" "$@" "$framework"
