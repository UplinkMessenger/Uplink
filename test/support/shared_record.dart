/// The account's sync record on a relay, for tests of what its devices keep the same (lib/account/shared_choices.dart).
library;

import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/me/me.dart' show MeError;
import 'package:ghost_messaging/plugins/portable_sync.dart' show Fields;

/// Takes a write only over the copy the writer read, as the relay does.
class FakeRecord {
  Fields value = {};
  int revision = 0, writes = 0;
  bool up = true;

  /// Told between a device's read and its write, once: another device getting in first.
  void Function()? between;

  Map<String, Object?> get lines => {for (final e in ((value['items'] as Map?) ?? const {}).entries) '${e.key}': (e.value as Map)['value']};
}

class FakeRecordPort implements SharedChoicesPort {
  FakeRecordPort(this.relay);
  final FakeRecord relay;
  @override
  Future<bool> ready() async => relay.up;
  @override
  Future<({String revision, String epoch, Fields value})> read() async {
    final said = (revision: '${relay.revision}', epoch: 'e', value: (jsonDecode(jsonEncode(relay.value)) as Map).cast<String, Object?>());
    final first = relay.between;
    relay.between = null;
    first?.call();
    return said;
  }

  @override
  Future<void> write(String revision, Fields value) async {
    if (!relay.up) throw MeError('away');
    if (revision != '${relay.revision}') throw MeError('changed', code: 'conflict');
    relay.value = (jsonDecode(jsonEncode(value)) as Map).cast<String, Object?>();
    relay.revision++;
    relay.writes++;
  }
}

/// Long enough for a change to go, and for every device to look twice after it.
void passRecord(FakeAsync async, List<SharedChoices> devices) {
  async.elapse(const Duration(seconds: 5));
  for (var i = 0; i < 2; i++) {
    for (final d in devices) {
      d.soon();
      async.elapse(const Duration(seconds: 1));
    }
  }
}
