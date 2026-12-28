// What a person arranged, between two devices over a real relay and a real socket, sealed as the app seals it
// (lib/account/shared_choices.dart): the other tests of it meet in a record of their own that never leaves the test.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_sync.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart' show PortableTopic;
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/relay.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart';

import '../support/hub_pair.dart';
import '../support/relay_net.dart';

class _Device {
  final app = AppState();
  final store = MemoryMeStore();
  _Device(this.seat);
  final AppCore seat;
  late final chats = UsernameChats(buddies: () => const [], seat: seat);
  late final Me me;
  late final SharedChoices shared;
  late final Work work;
  String of(String key) => app.choice(key, '');
}

Future<void> _until(bool Function() done, {String? reason}) async {
  for (var i = 0; i < 1500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: reason);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Relay relay;
  late int port;
  late Directory dir;
  final words = AccountCrypto.wordsOf(List.filled(16, 3));

  final previous = HubCarrier.device;
  tearDown(() => HubCarrier.device = previous);
  setUp(() async {
    HttpOverrides.global = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => call.method == 'secretRead' && (call.arguments as Map)['name'] == 'account_words' ? words.join(' ') : null,
    );
    dir = Directory.systemTemp.createTempSync('shared');
    relay = Relay(hub: Hub(handles: Handles(dataDir: dir, config: const HandlesConfig(publicUrl: 'http://127.0.0.1'))));
    port = await relay.start(port: 0);
  });
  tearDown(() async {
    await relay.stop();
    dir.deleteSync(recursive: true);
  });

  /// One of the account's devices, on the relay [hub] speaks to.
  Future<_Device> open(String device, HubCarrier Function() hub, {Map<String, String> had = const {}, String? workVault}) async {
    HubCarrier.device = device;
    final carrier = hub();
    addTearDown(carrier.stop);
    await carrier.start();
    await _until(() => carrier.state.value == CarrierState.up);
    // A hub link is a handle inside the core that opened it. The profile must use that same core.
    final d = _Device(carrier.core)..app.keep('acct_address', 'shared');
    had.forEach(d.app.keep);
    d.me = Me.forTest();
    d.seat.keepAccount(d.store, of: d.me);
    await d.me.start(d.store, ChangeNotifier(), () => carrier, core: d.seat);
    await d.chats.open();
    WorkSync? work;
    if (workVault != null) {
      d.work = Work(read: () async => workVault, write: (value) async => workVault = value);
      addTearDown(d.work.dispose);
      work = WorkSync(
        owner: d.of('acct_address'), work: d.work, key: d.me.mineKey, current: () => true,
        // Exercise the relay record with no help from direct messages.
        send: (_, {required keep}) async => true,
      );
      await work.start();
      expect(work.ready, isTrue);
    }
    d.shared = SharedChoices(d.app, {
      if (work != null) PortableTopic.connections: [work],
      PortableTopic.preferences: [WorkspacesPart(d.app, 'hidden', (w, id, on) => w.setHidden(id, on))],
      PortableTopic.packs: sharedLook(d.app),
    }, seat: d.seat)..start();
    work?.changed.addListener(d.shared.touched);
    addTearDown(d.shared.stop);
    d.me.onSharedChoices = d.shared.soon;
    d.me.wake();
    await _until(() => d.me.syncV2, reason: 'the relay keeps synced records');
    return d;
  }

  test('Work reconnects on a new computer through the sealed account record and forgets a disconnected token', () async {
    final keys = NetKeys.generate();
    HubCarrier here() => HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    const account = '[{"service":"vercel","id":"one","name":"Example","token":"sample-only"}]';
    final phone = await open('a' * 16, here, workVault: account);
    final desk = await open('b' * 16, here, workVault: '');
    await _until(() => desk.work.accounts.isNotEmpty, reason: 'the new computer restored the token');
    expect(desk.work.accounts.single.token, 'sample-only');
    expect(desk.store.choice('shared_connections', ''), isNot(contains('sample-only')));
    await desk.work.disconnect(desk.work.accounts.single);
    await _until(() => phone.work.accounts.isEmpty, reason: 'the phone applied the disconnect');
    final third = await open('c' * 16, here, workVault: account);
    await _until(() => third.work.accounts.isEmpty, reason: 'a stale vault did not revive the token');
  });

  test('two devices of one account: a change on either is on the other within seconds, and a third finds it all', () async {
    final keys = NetKeys.generate();
    HubCarrier here() => HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    final phone = await open('a' * 16, here, had: {'discord_workspaces_hidden': '7', 'theme': 'light'}), laptop = await open('b' * 16, here, had: {'theme': 'dark'});
    await _until(() => laptop.of('discord_workspaces_hidden') == '7', reason: 'a server hidden on the phone');
    expect(laptop.of('theme'), 'dark', reason: 'its own until one is chosen');

    // Only the relay's word that the record changed has the other look: nothing here asks it to.
    phone.app.set('theme', 'system');
    await laptop.chats.flag('pinned', await laptop.chats.threadWith('@ben'), true);
    laptop.app.set('font', 'readable');
    await _until(() => laptop.of('theme') == 'system' && phone.of('font') == 'readable' && phone.store.choice('shared_preferences', '').contains('pinned:@ben'));
    expect(phone.chats[await phone.chats.threadWith('@ben')]!.pinned, isTrue);

    final tablet = await open('c' * 16, here);
    await _until(() => tablet.of('font') == 'readable' && tablet.of('discord_workspaces_hidden') == '7' && tablet.store.choice('shared_preferences', '').contains('pinned:@ben'));

    // What the relay holds says none of it.
    final held = [for (final f in dir.listSync(recursive: true)) if (f is File) latin1.decode(f.readAsBytesSync())].join();
    for (final word in ['workspaces', 'pinned', 'readable', 'ben']) {
      expect(held, isNot(contains(word)), reason: word);
    }
    for (final d in [phone, laptop, tablet]) {
      expect(await d.shared.sync(), isNull);
    }
  });

  test('a key for the lists that opens nothing is given up for the one this device had', () async {
    final keys = NetKeys.generate();
    final phone = await open('a' * 16, () => HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys)));
    final good = '1' * 64, wrong = '2' * 64;
    phone.store.set('kept_key', good);
    await phone.me.keep({'v': 1, 'inbox': {'inbox_telegram_pinned': 'kev'}});
    // Opened again, its key not tried yet, and an older one taken from the account's record.
    final again = await open('b' * 16, () => HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys)));
    again.store.set('kept_key', good);
    await again.me.takeListsKey(wrong);
    expect((await again.me.kept(strict: true))?['inbox'], {'inbox_telegram_pinned': 'kev'});
    expect(again.store.choice('kept_key', ''), good);
    expect(again.me.goodListsKey, good);
  });

  test('a phone and a laptop on two of Uplink\'s relays, which keep accounts on one of them, meet in the same record', () async {
    final keys = NetKeys.generate(), net = RelayNet();
    const both = ['wss://sea.test/hub', 'wss://syd.test/hub'];
    final seattle = net.relay('sea.test', folder: Directory('${dir.path}/sea')..createSync(), keep: both);
    final sydney = net.relay('syd.test', folder: Directory('${dir.path}/syd')..createSync(), keep: both, roomHome: seattle.url);
    await _until(() => net.feds[sydney.url]!.roomsAway, reason: 'the two are linked');
    HubCarrier on(MemoryHub relay) => HubCarrier(url: relay.url, signer: KeysSigner(keys), dial: relay.dial);
    final phone = await open('a' * 16, () => on(sydney), had: {'discord_workspaces_hidden': '7'}), laptop = await open('b' * 16, () => on(seattle));
    await _until(() => laptop.of('discord_workspaces_hidden') == '7');
    laptop.app.set('font', 'readable');
    await _until(() => phone.of('font') == 'readable', reason: 'told across the two relays');
    phone.app.set('font', 'default');
    await _until(() => laptop.of('font') == 'default');
  });
}
