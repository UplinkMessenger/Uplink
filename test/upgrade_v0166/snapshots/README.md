# Offline upgrade profiles

These files stay outside `recording/` because the two-version replay replaces that folder. Every name and message here is invented. The linked services use the released Dart map builders and the local synchronous JSON write path, with no service or helper running. Their tests use the core's local message and persistence calls. The rollback tests open an exported snapshot, remove a chat, append a message and write the file again with the released format.

The queue profile uses the serializers and streaming writer from tag `v0.16.6`. The large replay expands its first row to 20,000 and requires a byte-for-byte match with the digest of the released writer's output. The name includes two unpaired UTF-16 code units. The profile includes only synthetic bookkeeping for forward secrecy. No device credentials, private material, transport or assistant runner are needed.

Regenerate these recordings from the repository root with the tag present locally.

```sh
dart test/upgrade_v0166/linked_release.dart
dart test/upgrade_v0166/snapshots/linked/release_services.dart
python3 test/upgrade_v0166/snapshots/release_history.py
```
