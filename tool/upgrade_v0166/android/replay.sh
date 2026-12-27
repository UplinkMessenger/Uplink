#!/usr/bin/env bash
# Two disposable checkouts. Only the tag's own classes write the Android files.
set -euo pipefail
umask 077
export UPLINK_LIVE=0
repo=$(cd "$(dirname "$0")/../../.." && pwd)
release=b8ed1e53659e009e377bf40643738fb05b76699b
[[ $(git -C "$repo" rev-parse 'v0.16.6^{commit}') == "$release" ]]
work=$(mktemp -d "${TMPDIR:-/tmp}/uplink-android-0166.XXXXXXXX")
echo "Keeping the synthetic recording under $work"
export GHOSTMESSAGING_SIGNING="$work/no-signing.properties"
git clone -q --no-recurse-submodules --branch v0.16.6 "$repo" "$work/old"
git clone -q --no-recurse-submodules "$repo" "$work/current"
[[ $(git -C "$work/old" rev-parse HEAD) == "$release" ]]
for version in old current; do
  (
    cd "$work/$version"
    make bootstrap
    make doctor
    cd android
    flutter_sdk=$(sed -n 's/^flutter.sdk=//p' local.properties)
    wrapper="$flutter_sdk/bin/cache/artifacts/gradle_wrapper"
    cp "$wrapper/gradlew" .
    cp "$wrapper/gradle/wrapper/gradle-wrapper.jar" gradle/wrapper/
  )
done
pkg=android/app/src/test/kotlin/com/infamousvague/ghostmessaging
fixture=test/upgrade_v0166/recording
cd "$work/old"
# The tag's unrelated update test uses the desktop-only JDK HttpServer.
# Keep it outside Android's test source set when compiling just the recorder.
mv "$pkg/UpdateChunksTest.kt" "$work/UpdateChunksTest-0166.kt"
mkdir -p "$fixture"
cp -R "$work/current/$fixture/identity" "$fixture/"
cp "$work/current/$pkg/UpgradeKeys.kt" "$pkg/"
cp "$work/current/tool/upgrade_v0166/android/RecordAndroid0166Test.kt.in" "$pkg/RecordAndroid0166Test.kt"
cat >> android/app/build.gradle.kts <<'GRADLE'

dependencies {
    testImplementation("org.robolectric:robolectric:4.14.1")
}
tasks.withType<Test>().configureEach {
    systemProperty("robolectric.dependency.repo.url", "https://repo.maven.apache.org/maven2")
}
GRADLE
run_tests() {
  (cd android && bash gradlew :app:testDebugUnitTest -Ptarget-platform=android-arm64 --max-workers=2 --tests "$1")
}
run_tests '*RecordAndroid0166Test'
git diff --exit-code -- android/app/src/main
cd "$work/current"
mv "$fixture/android" "$work/reference"
cp -R "$work/old/$fixture/android" "$fixture/"
run_tests '*Android0166Test'
echo "Recorded and replayed $work/old/$fixture/android"
