// What a person arranged, between two devices over a real relay and a real socket, sealed as the app seals it
// (lib/account/shared_choices.dart): the other tests of it meet in a record of their own that never leaves the test.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart' show Fields, PortableTopic;
import 'package:ghost_messaging/standalone/chat_marks.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/relay.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_routes/carrier.dart';

import '../support/hub_pair.dart';
import '../support/relay_net.dart';

/// As the app reaches the record, for one of several devices in one process.
class _Port implements SharedChoicesPort {
  _Port(this.me, this.slot);
  final Me me;
  final int slot;
  @override
  Future<bool> ready() async => me.syncV2 && await me.curlReady();
  @override
  Future<({String revision, String epoch, Fields value})> read() => me.portableRead(slot);
  @override
  Future<void> write(String revision, Fields value) => me.portableWrite(slot, revision, value);
}

class _Device {
  final app = AppState();
  final store = MemoryMeStore();
  final chats = UsernameChats(save: () {}, buddies: () => const []);
  late final Me me;
  late final List<SharedChoices> shared;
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
  Future<_Device> open(String device, HubCarrier Function() hub, {Map<String, String> had = const {}}) async {
    HubCarrier.device = device;
    final carrier = hub();
    addTearDown(carrier.stop);
    await carrier.start();
    await _until(() => carrier.state.value == CarrierState.up);
    final d = _Device()..app.keep('acct_address', 'shared');
    had.forEach(d.app.keep);
    d.me = Me.forTest();
    await d.me.start(d.store, ChangeNotifier(), () => carrier);
    d.shared = [
      SharedChoices(d.app, [
        ChatMarksPart(() => d.chats),
        WorkspacesPart(d.app, 'hidden', (w, id, on) => w.setHidden(id, on)),
      ], port: _Port(d.me, PortableTopic.preferences.index), device: device.substring(0, 4)),
      SharedChoices(d.app, sharedLook(d.app), port: _Port(d.me, PortableTopic.packs.index), device: device.substring(0, 4)),
    ];
    d.chats.marks
      ..start(d.app)
      ..onSaid = d.shared.first.touched;
    d.me.onSharedChoices = () {
      for (final s in d.shared) {
        s.soon();
      }
    };
    for (final s in d.shared) {
      s.start();
      addTearDown(s.dispose);
    }
    d.me.wake();
    await _until(() => d.me.syncV2, reason: 'the relay keeps synced records');
    return d;
  }

  test('two devices of one account: a change on either is on the other within seconds, and a third finds it all', () async {
    final keys = NetKeys.generate();
    HubCarrier here() => HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    final phone = await open('a' * 16, here, had: {'discord_workspaces_hidden': '7', 'theme': 'light'}), laptop = await open('b' * 16, here, had: {'theme': 'dark'});
    await _until(() => laptop.of('discord_workspaces_hidden') == '7', reason: 'a server hidden on the phone');
    expect(laptop.of('theme'), 'dark', reason: 'its own until one is chosen');

    // Only the relay's word that the record changed has the other look: nothing here asks it to.
    phone.app.set('theme', 'system');
    laptop.chats.flag('pinned', laptop.chats.threadWith('@ben').id, true);
    laptop.app.set('font', 'readable');
    await _until(() => laptop.of('theme') == 'system' && phone.of('font') == 'readable' && (phone.chats.marks.of(ChatMark.pinned, '@ben') ?? 0) > 0);
    expect(phone.chats.threadWith('@ben').pinned, isTrue);

    final tablet = await open('c' * 16, here);
    await _until(() => tablet.of('font') == 'readable' && tablet.of('discord_workspaces_hidden') == '7' && tablet.chats.marks.of(ChatMark.pinned, '@ben') != null);

    // What the relay holds says none of it.
    final held = [for (final f in dir.listSync(recursive: true)) if (f is File) latin1.decode(f.readAsBytesSync())].join();
    for (final word in ['workspaces', 'pinned', 'readable', 'ben']) {
      expect(held, isNot(contains(word)), reason: word);
    }
    for (final d in [phone, laptop, tablet]) {
      expect([for (final s in d.shared) s.problem], [null, null]);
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
    expect(again.me.takeListsKey(wrong), isTrue);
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
