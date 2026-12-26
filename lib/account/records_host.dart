import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart';

/// Where those parts of the account's records are that the core doesn't have itself.
abstract interface class RecordParts {
  /// The account signed in to, '' for none; and the one that was signed in to after another one was here.
  String get account;
  String get after;

  List<RecordPart> read(int slot);

  /// Takes in all lines of each part in [lines]. One that is null was taken away.
  FutureOr<void> put(int slot, Map<String, Map<String, Object?>> lines);
}

/// What the core asks for the parts of the account's records.
mixin RecordsHost implements Host {
  /// What the account's devices keep the same (SharedChoices), and what they carry for whoever asks for it (PortableSync).
  RecordParts? records, carries;

  final _seen = <(int, bool), RecordHere>{};
  int _looks = 0;

  @override
  Future<RecordHere> recordHere(int slot, bool carried) async => _look(slot, carried);

  RecordHere _look(int slot, bool carried, {bool put = false}) {
    final it = (carried ? carries : records) ?? (throw const CoreRefusal('Not started'));
    return _seen[(slot, carried)] = (look: ++_looks, account: it.account, after: it.after, put: put, parts: it.read(slot));
  }

  /// Nothing is put over what the person changed since the core last looked.
  @override
  Future<RecordHere> recordPut({required int slot, required bool carried, required int look, required List<RecordLines> parts}) async {
    final was = _seen[(slot, carried)], now = _look(slot, carried);
    if (was == null || was.look != look || !_same(was, now)) return now;
    // Where it is done at once it is looked at at once, so that nothing the person does comes between.
    if ((carried ? carries : records)!.put(slot, {for (final part in parts) part.id: (jsonDecode(part.lines) as Map).cast()}) case final Future<void> rest) await rest;
    return _look(slot, carried, put: true);
  }

  static bool _same(RecordHere a, RecordHere b) =>
      a.account == b.account && a.parts.length == b.parts.length && a.parts.indexed.every((it) => it.$2.ready == b.parts[it.$1].ready && it.$2.lines == b.parts[it.$1].lines);
}
