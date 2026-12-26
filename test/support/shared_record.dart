/// What a relay keeps for an account, for tests of what the account's devices keep the same (lib/account/shared_choices.dart).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show protected;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart' show InboxNetwork;
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/plugins/portable_sync.dart' show PortableSync, PortableTopic;
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

typedef Fields = Map<String, Object?>;

/// Takes a write only over the copy the writer read, as a relay does.
class FakeRecord {
  static final key = Uint8List.fromList(List.filled(32, 7));
  final _kept = <Object, (int, String?)>{};
  final edges = <int, (int, String?)>{};
  String epoch = 'e';
  int writes = 0;
  bool up = true;

  /// Told between a device's read and its write, once: another device getting in first.
  Future<void> Function()? between;

  static List<int> _keyOf(Object thing) => thing is int ? NetCrypto.derive(key, 'uplink sync slot v1 $thing') : key;
  static String sealed(Object thing, Fields what) => base64Encode(NetCrypto.seal(_keyOf(thing), utf8.encode(jsonEncode(what))));

  Fields _open(Object thing) => switch (_kept[thing]?.$2) {
    final blob? => (jsonDecode(utf8.decode(NetCrypto.open(_keyOf(thing), base64Decode(blob))!)) as Map).cast(),
    null => {},
  };
  void _write(Object thing, Fields what) => put(thing, sealed(thing, what));

  /// Has it keep something as it is, sealed or not.
  void put(Object thing, String blob) => _kept[thing] = ((_kept[thing]?.$1 ?? 0) + 1, blob);

  /// One of the records, by its topic.
  Fields of(PortableTopic topic) => _open(topic.index);
  void keep(PortableTopic topic, Fields what) => _write(topic.index, what);
  int revision([PortableTopic topic = PortableTopic.preferences]) => _kept[topic.index]?.$1 ?? 0;

  /// The one of the preferences, which most of what is shared is in.
  Fields get value => of(PortableTopic.preferences);
  set value(Fields what) => keep(PortableTopic.preferences, what);
  Map<String, Object?> get lines => {for (final e in ((value['items'] as Map?) ?? const {}).entries) '${e.key}': (e.value as Map)['value']};

  /// What stands beside the records: the plugins switched on, the sign-ins, the person's words.
  Fields get blob => _open('blob');
  set blob(Fields what) => _write('blob', {...what, 'n': ((blob['n'] as int?) ?? 0) + 1});

  Future<core.RelayWords> answer(Fields ask) async {
    if (!up) return (said: null, code: '');
    final dir = ask['dir']! as String;
    if (dir == 'edge-read') {
      final (rev, blob) = edges[ask['index']] ?? (0, null);
      return (said: jsonEncode({'dir': dir, 'index': ask['index'], 'rid': ask['rid'], 'epoch': epoch, 'rev': '$rev', 'blob': ?blob}), code: '');
    }
    final thing = ask['slot'] ?? (dir.startsWith('curl') ? 'blob' : 'lists');
    final (rev, blob) = _kept[thing] ?? (0, null);
    final said = {'dir': dir, 'rid': ask['rid'], 'epoch': epoch, 'durable': true};
    if (ask['blob'] case final String next) {
      if (ask['base'] != '$rev') return (said: null, code: 'conflict');
      _kept[thing] = (rev + 1, next);
      writes++;
      return (said: jsonEncode({...said, 'ok': true, 'rev': '${rev + 1}'}), code: '');
    }
    if (between case final first?) {
      between = null;
      unawaited(first());
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return (said: jsonEncode({...said, 'rev': '$rev', if (ask['known'] == '$rev') 'unchanged': true else 'blob': ?blob}), code: '');
  }
}

/// A device's core, which reaches [relay] and nothing else. It goes by the time of the zone it was made in.
class RecordSeat extends AppCore {
  RecordSeat(FakeRecord relay, AppState app, {Net? network}) : this._(relay, app, Zone.current, network);
  RecordSeat._(this.relay, this.app, Zone zone, Net? network)
    : super(network: network, now: () => zone.run(clock.now), timer: (after, then) => zone.run(() => Timer(after, then))) {
    keepAccount(AppMeStore(app), of: Me.forTest());
  }
  FakeRecord relay;
  final AppState app;

  /// Whose name the device goes by at the relay.
  @protected
  String get called => 'me';

  @override
  Future<core.AccountHere> accountHere() async => (
    key: app.choice('acct_address', '').isEmpty ? null : FakeRecord.key,
    lists: app.choice('kept_key', ''),
    before: '',
    good: false,
    me: called,
    left: app.choice(Me.keptNotFor, ''),
    lent: false,
    relay: 'wss://a.test/hub',
    numbers: true,
  );

  /// What it asked the relay, the last at the end.
  final asked = <Fields>[];

  @override
  Future<core.RelayWords> relayAsk(String ask, int within) {
    final what = (jsonDecode(ask) as Map).cast<String, Object?>();
    asked.add(what);
    return relay.answer(what);
  }
}

/// A device that keeps some things the same as the account's others.
class SharingDevice {
  SharingDevice(this.relay, {String account = 'me', Map<String, String> had = const {}, List<SharedPart> Function(AppState app)? parts, this.record = PortableTopic.preferences}) {
    app.keep('acct_address', account);
    had.forEach(app.keep);
    _parts = parts;
  }
  FakeRecord relay;
  final PortableTopic record;
  final app = AppState();
  late final List<SharedPart> Function(AppState app)? _parts;
  List<SharedPart> parts() => _parts!(app);
  late SharedChoices shared;
  late RecordSeat seat;
  String of(String key) => app.choice(key, '');

  /// The app is opened: what it kept is all there is.
  void open() => shared = SharedChoices(app, {record: parts()}, seat: seat = RecordSeat(relay, app))..start();

  Future<void> close() async {
    final (was, core) = (shared, seat.running);
    await was.stop();
    await core.end();
  }

  void reopen() {
    unawaited(close());
    open();
  }

  void change(void Function() what) {
    what();
    shared.touched();
  }

  /// As the app does it: some choices tell nobody but [AppState.kept].
  void keep(String key, String value) => change(() => app.keep(key, value));
}

/// What a device of the account at [relay] carries for whoever asks for it.
PortableSync carrying(AppState app, {FakeRecord? relay, List<InboxNetwork> networks = const []}) =>
    PortableSync.forTest(networks)..start(app, seat: RecordSeat(relay ?? FakeRecord(), app));

/// Long enough for a change to go, and for every device to look twice after it.
void passRecord(FakeAsync async, List<SharingDevice> devices) {
  async.elapse(const Duration(seconds: 5));
  for (var i = 0; i < 2; i++) {
    for (final d in devices) {
      d.shared.soon();
      async.elapse(const Duration(seconds: 1));
    }
  }
}

/// A test of several devices and the relay they meet at, in a time of its own.
void recordTest(String name, void Function(FakeAsync async, FakeRecord relay) body) => test(name, () {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
  fakeAsync((async) => body(async, FakeRecord()), initialTime: DateTime(2026, 12, 25));
});
