import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as rust;
import 'package:uplink_crypto/stores.dart' show FsStore;
import '../app_core.dart';

enum LedgerWrongKind {
  /// It said it passed a friend's message on to this device, which was connected to it then, and the message never came.
  passed,

  /// It said it kept a friend's message for this device and never handed it over. Not put down for now (the review,
  /// D3): the relay hands what it kept to whichever of the account's devices signs in first, and nothing here can yet
  /// prove no other did. Kept for what an earlier build wrote.
  kept,

  /// It told a friend's device that this device was away when its message came, while this device was connected to it.
  away,

  /// It said a friend was gone while their device said it was connected to the same relay.
  gone,
}

/// One thing the relay got wrong: what, when (by this device's clock, in milliseconds), and with which friend.
@immutable
class LedgerWrong {
  const LedgerWrong(this.kind, this.at, this.friend);
  final LedgerWrongKind kind;
  final int at;
  final String friend;

  List<Object> toJson() => [kind.name, at, friend];

  static LedgerWrong? fromJson(Object? j) {
    if (j is! List || j.length < 3 || j[0] is! String || j[1] is! int || j[2] is! String) return null;
    final kind = LedgerWrongKind.values.asNameMap()[j[0]];
    return kind == null ? null : LedgerWrong(kind, j[1] as int, j[2] as String);
  }
}

/// The running core gives the week’s totals and the problems to show for each relay.
abstract interface class RelayRecord {
  String get url;
  int get lastChecked;
  int get devices;
  List<LedgerWrong> get wrong;
  int matched(int now);
  int madeUp(int now);
  int restarts(int now);
}

class _Shown implements RelayRecord {
  _Shown(this.record);
  final rust.RelayRecord record;

  @override
  String get url => record.url;
  @override
  int get lastChecked => record.checked;
  @override
  int get devices => record.devices;
  @override
  int matched(int now) => record.matched;
  @override
  int madeUp(int now) => record.madeUp;
  @override
  int restarts(int now) => record.restarts;
  @override
  late final List<LedgerWrong> wrong = [
    for (final w in record.wrong)
      if (LedgerWrongKind.values.asNameMap()[w.kind] case final kind?) LedgerWrong(kind, w.at, w.friend),
  ];
}

/// What a Routes page reads. The core counts the comparisons and the relay's record.
abstract class Ledger extends ChangeNotifier {
  static const indexName = 'ldg', relayName = 'ldg_relay';
  static String bookName(String account) => 'ldg.$account';
  static List<String> keptIn(String index) => rust.ledgerFiles(index);
  static Future<void> forget(FsStore store) async {
    for (final name in keptIn(await store.read(indexName) ?? '')) {
      if ((await store.read(name) ?? '').isNotEmpty) await store.write(name, '');
    }
  }

  Map<String, RelayRecord> get relays;
}

abstract class LedgerCheck extends ChangeNotifier {
  bool get canCheckNow;
  Future<int> checkNow();
}

class CoreLedger extends Ledger implements LedgerCheck {
  CoreLedger(this.host, this.store, this.device);
  final AppCore host;
  final FsStore store;
  final String device;
  rust.CorePart? _part;
  StreamSubscription<rust.LedgerNow>? _changes;
  bool _ended = false;
  bool loaded = false;
  bool _paused = false;
  bool _on = false;
  int checkedNow = 0;
  @override
  Map<String, RelayRecord> relays = const {};
  @override
  bool get canCheckNow => _on;
  @override
  Future<int> checkNow() => host.running.ledgerCheck();

  Future<void> load() async {
    host.ledgerFiles = store;
    final index = await store.read(Ledger.indexName) ?? '';
    final files = [for (final name in Ledger.keptIn(index)) (name: name, value: await store.read(name) ?? '')];
    if (_ended) return;
    if (_part case final old?) host.running.remove(old);
    var first = true;
    host.running.add(
      _part = rust.CorePart(
        begin: (core) {
          if (!first) {
            scheduleMicrotask(() => load().ignore());
            return;
          }
          first = false;
          core.ledgerBegin(device, files).ignore();
        },
      ),
    );
    _changes ??= host.running.ledgerNow().listen((v) {
      if (_ended) return;
      checkedNow = v.checked;
      _on = v.canCheck;
      relays = {for (final it in v.relays) it.url: _Shown(it)};
      notifyListeners();
    });
    await host.running.settled;
    loaded = !_ended;
  }

  Future<void> flush() async {
    if (!_ended) await host.running.netSave();
    await host.networkWrites;
  }

  Future<void> pause() async {
    _paused = true;
    await shutdown();
  }

  Future<void> shutdown() async {
    if (_ended) return;
    _ended = true;
    if (_part case final part?) host.running.remove(part);
    await _changes?.cancel();
    await host.running.ledgerEnd(_paused);
    await host.networkWrites;
    if (identical(host.ledgerFiles, store)) host.ledgerFiles = null;
  }

  Future<void> wipe() async {
    await shutdown();
    await Ledger.forget(store);
    relays = const {};
  }
}
