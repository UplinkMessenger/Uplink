#!/usr/bin/env bash
# Installs the phone's APK on an emulator and opens it: still running, on the screen, with nothing thrown.
#
#     bash tool/ci/builds/open-android.sh app-release.apk [picture.png]
#
# The APK is for arm64 alone, as released (the phones it is for), and a runner that can run an emulator is x86-64: Google's
# own images of these versions carry a translator for arm64's code, so the very file is what is opened, slowly.
set -euo pipefail
apk="$1" picture="${2:-}"
IMAGE="system-images;android-34;google_apis;x86_64"
id=com.infamousvague.ghostmessaging
sdk="$ANDROID_HOME"
bin="$sdk/cmdline-tools/latest/bin"

# The emulator uses the runner's own virtualisation where this account may open it.
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm.rules > /dev/null
sudo udevadm control --reload-rules && sudo udevadm trigger --name-match=kvm
yes | "$bin/sdkmanager" --licenses > /dev/null 2>&1 || true
"$bin/sdkmanager" --install emulator platform-tools "$IMAGE" > /dev/null
echo no | "$bin/avdmanager" create avd -n phone -k "$IMAGE" -d pixel_7 --force > /dev/null
"$sdk/emulator/emulator" -avd phone -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -memory 4096 -cores 4 > "$RUNNER_TEMP/emulator.log" 2>&1 &
adb="$sdk/platform-tools/adb"
timeout 120 "$adb" wait-for-device
booted=
for _ in $(seq 100); do
  [ "$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && { booted=1; break; }
  sleep 3
done
[ -n "$booted" ] || { echo "x the emulator did not start"; tail -20 "$RUNNER_TEMP/emulator.log"; exit 1; }
echo "Android $("$adb" shell getprop ro.build.version.release | tr -d '\r'), runs $("$adb" shell getprop ro.product.cpu.abilist | tr -d '\r')"

"$adb" install -r -g "$apk"
"$adb" logcat -c
"$adb" shell monkey -p "$id" -c android.intent.category.LAUNCHER 1 > /dev/null
said() { echo "What it said:"; "$adb" logcat -d -v brief | grep -iE "flutter|AndroidRuntime|DEBUG|$id" | tail -80 || true; }
up= pid=
for _ in $(seq 24); do
  sleep 5
  pid=$("$adb" shell pidof "$id" | tr -d '\r' || true)
  if [ -n "$pid" ] && "$adb" shell dumpsys window | grep -q "mCurrentFocus.*$id"; then up=1; break; fi
done
sleep 30
[ -z "$picture" ] || "$adb" exec-out screencap -p > "$picture" || true
now=$("$adb" shell pidof "$id" | tr -d '\r' || true)
[ -n "$up" ] || { echo "x it never came to the screen: $("$adb" shell dumpsys window | grep mCurrentFocus | head -1)"; said; exit 1; }
[ "$now" = "$pid" ] || { echo "x it closed by itself"; said; exit 1; }
if "$adb" logcat -d | grep -E 'FATAL EXCEPTION|Unhandled Exception|ANR in '"$id"; then echo "x it opened with an error"; said; exit 1; fi
echo "running, on the screen"
"$adb" emu kill > /dev/null 2>&1 || true
