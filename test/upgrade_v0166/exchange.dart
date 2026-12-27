// Used unchanged in both checkouts. Only the test entry points differ.
// The relay goes down between devices. All that crosses the version boundary
// is its on-disk journal and the synthetic account made by v0.16.6.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/synced_sign_in.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/relay.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart';

const recorded = 'test/upgrade_v0166/recording';
const reply = 'build/upgrade_v0166/exchange';
const first = {
  'v': 1,
  'items': ['Maya’s map', '雪'],
};
const second = {
  'v': 1,
  'items': ['Maya’s map', '雪', 'Return trip'],
};
const desktop = SyncedSignIn(
  {'d': 'test-cookie', 'token': 'test-one'},
  at: 1234567,
  agent: 'Browser/1',
  others: [
    SyncedSignIn({'d': 'test-cookie', 'token': 'test-two'}, agent: 'Browser/1'),
  ],
);
const mobile = SyncedSignIn({'token': 'test-mobile'}, at: 2345678, agent: 'Browser/2');

Future<void> _until(bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 10)) fail('Local relay did not become ready');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> connect(Directory dir, String id, Future<void> Function(Me) visit) async {
  final account = jsonDecode(File('$recorded/identity/maya.json').readAsStringSync()) as Map;
  final keys = NetKeys.fromScalar((account['scalar'] as List).cast<int>());
  final words = (account['words'] as List).cast<String>();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('ghost_messaging/sms'),
    (call) async => call.method == 'secretRead' && (call.arguments as Map)['name'] == 'account_words' ? words.join(' ') : null,
  );
  final handles = Handles(
    dataDir: dir,
    config: const HandlesConfig(publicUrl: 'http://127.0.0.1'),
  );
  final relay = Relay(hub: Hub(handles: handles));
  final port = await relay.start(host: '127.0.0.1', port: 0);
  final previous = HubCarrier.device;
  HubCarrier.device = id;
  final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
  final routes = ChangeNotifier();
  try {
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up);
    final me = Me.forTest();
    final store = MemoryMeStore()..set('kept_key', 'ab' * 32);
    await me.start(store, routes, () => hub);
    me.wake();
    await _until(() => me.syncV2);
    await visit(me);
  } finally {
    await hub.stop();
    HubCarrier.device = previous;
    routes.dispose();
    await relay.stop();
  }
}

Future<void> readAccount(Me me, {required bool replied}) async {
  expect(await me.kept(strict: true), replied ? second : first);
  final synced = await me.curlKept(strict: true);
  final entries = synced!['entries'] as Map;
  expect(SyncedSignIn.read(entries['slack'])!.toJson(), desktop.toJson());
  expect(entries['slack']['from'], 'Maya desktop');
  if (replied) {
    expect(SyncedSignIn.read(entries['discord'])!.toJson(), mobile.toJson());
    expect(entries['discord']['from'], 'Maya phone');
  } else {
    expect(entries.containsKey('discord'), isFalse);
  }
}
