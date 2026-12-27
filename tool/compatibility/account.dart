// Each process supplies the platform's storage and restart callbacks. Account
// creation, sign-in, list changes and removal use the app and its hub connection.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/hub_link.dart' show dialHub;
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart' show CarrierState;

import 'choices.dart';
import 'friends.dart' show FriendInstall;
import 'peer.dart';

const _name = 'mayafinch';
const _password = 'only for this local test account';
const _words = ['Heading home', 'The last train 🚃'];

Future<void> _until(String what, FutureOr<bool> Function() ready) async {
  final timer = Stopwatch()..start();
  while (!await ready()) {
    if (timer.elapsed > const Duration(seconds: 70)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

class _Install implements AccountPort, AccountProfiles {
  _Install(this.p) {
    if (p.restarted) {
      final saved = jsonDecode(file.readAsStringSync()) as Map;
      keys = NetKeys.fromScalar((saved['id'] as List).cast<int>());
      store.kept.addAll((saved['choices'] as Map).cast<String, String>());
      secrets.addAll((saved['mock'] as Map).cast<String, String>());
      username = saved['user'] as String;
      (saved['settings'] as Map).cast<String, String>().forEach(app.keep);
    } else {
      keys = NetKeys.generate();
    }
  }
  final Peer p;
  final store = MemoryMeStore();
  final app = AppState();
  final secrets = <String, String>{};
  late NetKeys keys;
  String username = '';
  HubCarrier? hub;
  late final account = Account(
    relay: HubAccountRelay(hub: () => hub),
    port: this,
    store: store,
    profiles: this,
  );
  File get file => File('${p.home.path}/synthetic.json');

  void save() {
    file.writeAsStringSync(
      jsonEncode({'id': keys.scalar.toList(), 'choices': store.kept, 'mock': secrets, 'user': username, 'settings': app.withPrefix('')}),
      flush: true,
    );
  }

  Future<void> connect() async {
    HubCarrier.device = account.device;
    final carrier = hub = HubCarrier(
      url: p.url,
      signer: KeysSigner(keys),
      dial: (url) {
        if (url != p.url) throw StateError('Unexpected relay');
        return dialHub(url);
      },
    );
    await carrier.start();
    await _until('local account connection', () => carrier.state.value == CarrierState.up);
  }

  Future<void> disconnect() async {
    if (hub != null) await closeAccountHub(hub!);
    hub = null;
  }

  @override
  Future<Uint8List> identityExport() async => keys.scalar;
  @override
  Future<void> identityImport(List<int> scalar, List<int> public) async {
    keys = NetKeys.fromScalar(scalar);
    expect(keys.public, public);
  }

  @override
  Future<bool> identityForget() async => false;
  @override
  Future<String?> secretRead(String name) async => secrets[name];
  @override
  Future<void> secretKeep(String name, String value) async {
    if (value.isEmpty) {
      secrets.remove(name);
    } else {
      secrets[name] = value;
    }
  }

  @override
  Future<bool> restart() async {
    await disconnect();
    await connect();
    return true;
  }

  @override
  Future<void> wipeHere(String note) async {
    secrets.clear();
    store.kept.clear();
  }

  @override
  bool get fresh => username.isEmpty;
  @override
  String get deviceName => 'Local ${p.role}';
  @override
  AccountBackup fill(AccountBackup b) => b.copyWith(username: username, displayName: 'Maya Finch');
  @override
  Future<void> apply(AccountBackup b) async => username = b.username;
  @override
  Future<void> stopAll() async {}
  @override
  Future<void> wipe() async {}
  @override
  Future<void> forget() async => username = '';
}

Future<void> _enrol(_Install d) async {
  final p = d.p;
  final a = d.account;
  await d.connect();
  try {
    if (p.role == 'a') {
      final reply = d.hub!.handles.firstWhere((m) => m['dir'] == 'claim');
      expect(d.hub!.sayHandles({'dir': 'claim', 'name': _name}), isTrue);
      expect((await reply.timeout(const Duration(seconds: 30)))['ok'], isTrue);
      d.username = _name;
      expect(await a.create(a.draft(), _password), isFalse);
      await p.put('created', d.keys.id);
      await p.get('added');
    } else {
      final id = await p.get('created');
      final restored = await a.signInWithPassword(_name, _password);
      expect(await a.finish(restored), isTrue);
      expect(d.keys.id, id);
      await p.put('added');
    }
    final list = await a.devices();
    expect(d.username, _name);
    expect(a.signedIn, isTrue);
    expect(list, hasLength(2));
    expect(list.where((e) => e.here), hasLength(1));
    p.record('registered', [d.username, list.length, list.where((e) => e.here).length]);
    await p.barrier('account-list');
  } finally {
    await d.disconnect();
  }
}

Future<void> _history(_Install d, String phase) async {
  final p = d.p;
  final mine = Me.mineKeyOf(d.secrets['account_words']!.split(' '));
  final myId = d.account.device;
  final other = p.role == 'a' ? 'b' : 'a';
  await p.put('device-$phase-${p.role}', myId);
  final peer = await p.get('device-$phase-$other') as String;
  final phone = FriendInstall(p, name: _name, keys: d.keys, device: myId, mine: mine, devices: [myId, peer]);
  phone.addContact('sam', NetKeys.fromScalar(List.filled(32, 17)));
  if (phase == 'before') phone.choices['history_done'] = p.role == 'a' ? 'on' : 'off';
  if (p.role == 'b' && phase == 'before') await p.get('past-ready');
  await phone.start(claim: false);
  try {
    if (phase == 'before' && p.role == 'a') {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (var i = 0; i < _words.length; i++) {
        await phone.seed('@sam', _words[i], now - 5000 + i, '${i + 1}' * 16);
      }
      await p.put('past-ready');
    }
    await _until('shared history on ${p.role}', () async => (await phone.rows('@sam')).length >= _words.length);
    final rows = await phone.rows('@sam');
    final words = rows.map((r) => r['body']).toList();
    expect(words, _words);
    p.record('$phase-history', [words, rows.map((r) => r['outgoing']).toList()]);
    await p.barrier('$phase-history');
    if (phase == 'before' && p.role == 'b') await phone.read('@sam');
    final last = rows.last['date'] as int;
    await _until('shared read mark on ${p.role}', () => phone.readAt('@sam') >= last);
    p.record('$phase-read', phone.readAt('@sam') >= last);
    await p.barrier('$phase-read');
    await phone.save();
  } finally {
    await phone.stop();
  }
}

Future<void> _preferences(_Install d, String phase) async {
  final p = d.p;
  await d.connect();
  try {
    d.app.keep('acct_address', d.account.address!);
    final sync = await choices(d.hub!, d.store, d.app, d.account.device);
    try {
      await p.barrier('settings-start-$phase');
      if (phase == 'before') {
        d.app.set(p.role == 'a' ? 'theme' : 'font', p.role == 'a' ? 'system' : 'readable');
      } else {
        expect(d.app.choice('theme', ''), 'system');
        expect(d.app.choice('font', ''), 'readable');
        if (p.role == 'b') d.app.set('theme', 'dark');
      }
      final theme = phase == 'before' ? 'system' : 'dark';
      await _until('shared settings on ${p.role}', () => d.app.choice('theme', '') == theme && d.app.choice('font', '') == 'readable');
      p.record('$phase-settings', [d.app.choice('theme', ''), d.app.choice('font', '')]);
      await p.barrier('settings-end-$phase');
    } finally {
      await sync();
    }
  } finally {
    await d.disconnect();
  }
}

Future<void> account(Peer p) async {
  final d = _Install(p);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('ghost_messaging/sms'),
    (call) async => call.method == 'secretRead' ? d.secrets[(call.arguments as Map)['name']] : null,
  );
  if (!p.restarted) {
    await _enrol(d);
    await _history(d, 'before');
    await _preferences(d, 'before');
    d.save();
    await p.barrier('saved');
    if (p.toRestart) {
      await p.restart();
      return;
    }
  }
  await p.barrier('reopened');
  expect(d.account.signedIn, isTrue);
  await _history(d, 'after');
  await _preferences(d, 'after');
  await d.connect();
  try {
    final a = d.account;
    final list = await a.devices();
    expect(list, hasLength(2));
    await p.barrier('still-listed');
    if (p.role == 'a') {
      final left = await a.removeDevice(list.singleWhere((e) => !e.here).id);
      expect(left.single.here, isTrue);
      p.record('listed', left.length);
      await p.put('removed');
    } else {
      await p.get('removed');
      await a.check();
      expect(a.removedHere, isTrue);
      expect(a.signedIn, isFalse);
      p.record('removed', [a.signedIn, a.removedHere]);
    }
    await p.barrier('account-done');
  } finally {
    await d.disconnect();
  }
}
