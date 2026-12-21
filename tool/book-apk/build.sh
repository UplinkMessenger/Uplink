#!/bin/bash
# Builds Uplink: Under the Hood as an APK with the SDK's own tools (no Gradle): tool/book-apk/build.sh
# Signed with ~/.config/uplink/book-apk.jks (made on the first run, its password beside it, never printed); keep both,
# or a later APK can't update an installed one. Out: apps/website/public/downloads/uplink-under-the-hood.apk
set -euo pipefail
cd "$(dirname "$0")"; ROOT=../..; SDK=${ANDROID_HOME:-$HOME/Library/Android/sdk}
BT=$SDK/build-tools/$(ls $SDK/build-tools | sort -V | tail -1); JAR=$SDK/platforms/android-34/android.jar
KS=$HOME/.config/uplink/book-apk.jks; PW=$HOME/.config/uplink/book-apk.pass
O=$(mktemp -d); trap 'rm -rf "$O"' EXIT
mkdir -p $O/res/mipmap-xxxhdpi $O/classes res/mipmap-xxxhdpi
sips -z 192 192 $ROOT/apps/website/public/docs/under_the_hood/icon-512.png --out res/mipmap-xxxhdpi/icon.png >/dev/null
$BT/aapt2 compile --dir res -o $O/res.zip
$BT/aapt2 link -o $O/base.apk -I $JAR --manifest AndroidManifest.xml $O/res.zip --java $O/gen --auto-add-overlay
javac -source 17 -target 17 -classpath $JAR -d $O/classes $(find src $O/gen -name '*.java') 2>&1 | grep -v "warning: \[options\]" || true
$BT/d8 --min-api 26 --lib $JAR --output $O $(find $O/classes -name '*.class')
(cd $O && zip -q base.apk classes.dex)
$BT/zipalign -f 4 $O/base.apk $O/aligned.apk
if [ ! -f "$KS" ]; then mkdir -p "$(dirname "$KS")"; umask 077; openssl rand -hex 24 > "$PW"
  BOOK_PW=$(cat "$PW") keytool -genkeypair -keystore "$KS" -storetype PKCS12 -storepass:env BOOK_PW -keypass:env BOOK_PW -alias book -keyalg RSA -keysize 4096 -validity 36500 -dname "CN=Uplink Book" >/dev/null 2>&1; fi
mkdir -p $ROOT/apps/website/public/downloads
$BT/apksigner sign --ks "$KS" --ks-pass file:"$PW" --ks-key-alias book --out $ROOT/apps/website/public/downloads/uplink-under-the-hood.apk $O/aligned.apk
$BT/apksigner verify $ROOT/apps/website/public/downloads/uplink-under-the-hood.apk && ls -l $ROOT/apps/website/public/downloads/uplink-under-the-hood.apk
