# Opening a 0.16.6 profile

Everything in `recording/` belongs to one invented account, Maya. Its
test-only identity, recovery words, wallet and session data are public
fixtures. Never use them outside a test. The profile was written by tag
`v0.16.6` at `b8ed1e53659e009e377bf40643738fb05b76699b`. The tests
open private copies. They never need an installed Uplink profile.

Run `flutter test --no-pub -j 2 test/upgrade_v0166` after bootstrap to
check the recorded files with today's app and core. For both directions,
run `tool/upgrade_v0166/replay.sh` with the tag available locally, Go,
Flutter and the app's build tools. It creates two disposable clones from
the current commit and the release, prints their location and keeps the
new recording there. Bootstrap needs access to the pinned submodules and
package dependencies. The tests use local storage and loopback only.

The Dart files with an `.in` suffix under `tool/upgrade_v0166` are tests
for the old checkout. They load the released libraries unchanged. The
released Dart helper launcher passes a generated test key to the released
Go session writer. Fake device ports replace the OS keychain, hardware,
phone, wallet peer and network services. The group files contain exactly
what the released app handed to the phone port.

The standalone profile in `messages/maya` combines the conversations,
contacts, outbox, settings and secrets. The writer records a digest of
each preference and saved secret for comparison after migration. The
other folders retain the inputs to individual stores so they can be
tested independently, including the desktop overlays and encrypted files.

The interruption tests reopen copies at persistence boundaries. Short
writes and storage refusals exercise the failure paths without filling
the host disk. Damaged copies test both automatic recovery where another
copy exists and preservation for repair where the only copy is unreadable.
The mixed-version test uses distinct device IDs and restarts a loopback
relay between them. The journal and the old-format message history go
back to the released reader for the final check.

## Android

Run `./gradlew :app:testDebugUnitTest --tests '*Android0166Test'` from
`android/` with the Gradle wrapper installed, or run
`tool/upgrade_v0166/android/replay.sh` from a checkout with the tag available
to write the files again and read them in a second clone. The latter uses
the Flutter SDK's wrapper and needs an Android SDK and Maven access.

Robolectric provides an isolated Android filesystem. The released Kotlin
stores write eight preference files and the notification bridge database
under `recording/android/`. The account inputs come from the same Maya
profile as the Dart tests. The wrapping keys are public test constants,
supplied by a JVM-only provider. No installed app, device or hardware keys
are involved. The tests cover this app's copies of texts and notifications.
Android's own SMS provider remains outside the recording.

## Full volume and process interruptions

On macOS, run `python3 tool/upgrade_v0166/full_disk.py` from a bootstrapped
checkout with the core's test dependencies installed. The driver creates
a temporary 256 MiB HFS+ disk image. It checks the mounted device and
size before filling it through a directory descriptor. It requires both
an out-of-space error and zero free blocks before each interruption.

Each case starts from a new copy. The drill runs out of space at database
open, during the fallback history write without a hard link, and during
the header write. In separate cases it kills a Rust or Flutter test
worker at each persistence boundary, including partial writes. A fresh
Flutter test opens each copy twice, compares the conversations, settings,
secrets, contacts, groups and scheduled messages, and checks the database
and fallback history. The driver compares the other recorded files byte
for byte, then detaches and deletes the image.
