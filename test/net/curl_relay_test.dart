import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/curl_sync.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/chat/kept_lists.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/synced_sign_in.dart';
import 'package:ghost_messaging/inbox/workspaces.dart';
import 'package:ghost_messaging/plugins/portable_sync.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/relay.dart';
import '../inbox/map_helper.dart';

/// Me.curlKeep / Me.curlKept against a real relay over a real socket: the relay's `curl-keep` / `curl-kept` answers
/// have to reach the one waiting for them. They didn't (Me._heard had no case for either), so every read timed out,
/// CurlSync.pull swallowed it, and no device ever picked up what the browser extension synced. The other tests of the
/// blob (plugin_sync_test) go through a FakeRelay that never touches Me._heard, so this one goes through the real one.

/// A helper that says it is signed in or not, and takes a sign-in.
class _Helper with MapHelper {
  _Helper({this.linked = false});
  bool linked;
  final signIns = <Map<String, Object?>>[];

  /// Each sign-in as it was asked for, whole.
  final asks = <Map<String, Object?>>[];

  /// While set, a sign-in is answered with this error; [asked] counts every sign-in asked for, refused or not.
  String? refuse;
  int asked = 0;
  final _out = StreamController<Map<String, Object?>>.broadcast();
  @override
  Stream<Map<String, Object?>> get heard => _out.stream;
  @override
  void say(Map<String, Object?> line) {
    Object? r;
    if (line['op'] == 'unlink') linked = false;
    if (line['op'] == 'status') r = {'linked': linked, 'connected': linked, 'me': 'me-1', 'name': 'Matt', 'handle': 'matt'};
    if (line['op'] == 'sign_in') asked++;
    if (line['op'] == 'sign_in' && refuse != null) {
      final why = refuse;
      scheduleMicrotask(() => _out.add({'id': line['id'], 'ok': false, 'error': why}));
      return;
    }
    if (line['op'] == 'sign_in') {
      signIns.add((line['cookies'] as Map).cast<String, Object?>());
      asks.add({...line}..remove('id')..remove('op'));
      linked = true;
      r = {'linked': true, 'connected': true, 'me': 'me-1', 'name': 'Matt', 'handle': 'matt'};
    }
    scheduleMicrotask(() => _out.add({'id': line['id'], 'ok': true, 'result': r}));
  }

  @override
  Future<void> close() async {}
}

Future<void> _until(bool Function() done, {String? reason}) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: reason);
}

// A workspace provider with no sign-in implementation. Discovering a listing
// must not invoke anything except the workspace metadata and visibility API.
class _WorkspaceNetwork extends InboxNetwork implements InboxWorkspaces {
  @override
  String get id => 'slack';
  @override
  String get name => 'Slack';
  @override
  InboxState state = InboxState.ready;
  @override
  List<InboxWorkspace> everyWorkspace = [];
  final hiddenHere = <String>{};
  final disabled = <String>{};
  @override
  bool offers(WorkspaceFeature f) => f == WorkspaceFeature.chooseSynced;
  @override
  bool hidden(String workspace) => hiddenHere.contains(workspace);
  @override
  bool synced(String workspace) => !disabled.contains(workspace);
  @override
  void setSynced(String workspace, bool on) => on ? disabled.remove(workspace) : disabled.add(workspace);
  @override
  void setHidden(String workspace, bool hide) => hide ? hiddenHere.add(workspace) : hiddenHere.remove(workspace);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The account's record, with [between] done once between reading it and writing it.
class _Between implements Me {
  _Between(this._me, this.between);
  final Me _me;
  final Future<void> Function() between;
  int writes = 0;
  @override
  Future<Map<String, Object?>?> curlKept({bool strict = false}) => _me.curlKept(strict: strict);
  @override
  Future<void> curlKeep(Map<String, Object?> what, {bool fromRead = false}) async {
    if (writes++ == 0) await between();
    await _me.curlKeep(what, fromRead: fromRead);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A network a phone can fetch what it runs on for.
class _Fetchable extends AccountHelper {
  _Fetchable(super.service, {super.link, super.folder});
  @override
  bool get canConnect => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Relay relay;
  late int port;
  late Directory dir;
  final words = AccountCrypto.wordsOf(List.filled(16, 3));

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => call.method == 'secretRead' && (call.arguments as Map)['name'] == 'account_words' ? words.join(' ') : null,
    );
    dir = Directory.systemTemp.createTempSync('curl');
    relay = Relay(hub: Hub(handles: Handles(dataDir: dir, config: const HandlesConfig(publicUrl: 'http://127.0.0.1'))));
    port = await relay.start(port: 0);
  });
  tearDown(() async {
    await relay.stop();
    dir.deleteSync(recursive: true);
  });

  test('portable connection list matches workspaces, merges edits and never opens a session', () async {
    final keys = NetKeys.generate();
    final previous = HubCarrier.device;
    addTearDown(() => HubCarrier.device = previous);
    Future<Me> connect(String device) async {
      HubCarrier.device = device;
      final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
      addTearDown(hub.stop);
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up);
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
      me.wake();
      await _until(() => me.syncV2);
      return me;
    }
    final a = await connect('a' * 16), b = await connect('b' * 16);
    const alpha = InboxWorkspace(network:'slack',id:'one',name:'Alpha',me:'user',icon:'/local/path');
    const beta = InboxWorkspace(network:'slack',id:'two',name:'Beta',me:'other');
    final left = _WorkspaceNetwork()..everyWorkspace = [alpha,beta]..setHidden('one',true);
    final right = _WorkspaceNetwork()..everyWorkspace = [alpha];
    final aState = AppState()..set('acct_address','shared')..set('plugin_translate_to','it');
    final bState = AppState()..set('acct_address','shared');
    final phone = PortableSync.forTest(a,[left])..start(aState);
    final desk = PortableSync.forTest(b,[right])..start(bState);
    addTearDown(phone.dispose);
    addTearDown(desk.dispose);
    expect(phone.listings,isEmpty);
    for (final sync in [phone,desk]) {
      sync.setEnabled(PortableTopic.connections,true);
      sync.setEnabled(PortableTopic.preferences,true);
      await sync.exchange();
      expect(sync.problem,isNull);
    }
    expect(desk.listings.map((r) => r.status), ['Ready here','Available on another device']);
    expect(bState.choice('plugin_translate_to',''),'it');
    expect(right.hidden('one'),isTrue);
    final one = phone.listings.first.id, two = phone.listings.last.id;
    phone.moveFirst(two);
    await phone.exchange();
    await desk.exchange();
    expect(desk.listings.first.id, two);
    phone.rename(two,'Work');
    desk.hide(one,true);
    desk.list(one,false);
    await Future.wait([phone.exchange(),desk.exchange()]);
    await Future.wait([phone.exchange(),desk.exchange()]);
    expect(phone.listings.singleWhere((r) => r.id == one).forgotten,isTrue);
    expect(phone.listings.singleWhere((r) => r.id == one).hidden,isFalse);
    expect(desk.listings.any((r) => r.label.endsWith('Work')),isTrue);
    right.everyWorkspace = [];
    await desk.exchange();
    right.everyWorkspace = [beta,alpha];
    await desk.exchange();
    expect(desk.listings.singleWhere((r) => r.id == one).forgotten,isTrue);
    expect(left.state,InboxState.ready);
    final raw = (await a.portableRead(0)).value.toString();
    expect(raw,isNot(contains('/local/path')));
    expect(raw,isNot(contains('user')));
    expect(phone.saveDraft('room', 'disabled'), isNull);
    for (final sync in [phone, desk]) {
      sync.setEnabled(PortableTopic.drafts, true);
    }
    final draft = phone.saveDraft('room', 'phone text')!;
    desk.saveDraft('room', 'desk text');
    await phone.exchange();
    await desk.exchange();
    await phone.exchange();
    expect(phone.draftsFor('room').map((d) => d.text), unorderedEquals(['phone text','desk text']));
    expect(desk.draftsFor('other'), isEmpty);
    expect(desk.draftsFor('room', now: DateTime.now().add(const Duration(days: 8))), isEmpty);
    phone.saveDraft('room', 'phone edited', previous: draft);
    desk.saveDraft('room', '', previous: draft);
    await phone.exchange();
    await desk.exchange();
    expect(desk.draftsFor('room').any((d) => d.text == 'phone edited'), isTrue);
    final current = desk.draftsFor('room').singleWhere((d) => d.text == 'phone edited');
    desk.saveDraft('room', '', previous: current);
    await desk.exchange();
    await phone.exchange();
    expect(phone.draftsFor('room').single.text, 'desk text');

    const pack = PluginPack(id: 'mytest', version: '1.0.0', name: 'Test', tagline: '', description: '',
        hue: 'blue', shelf: 'tools', labels: [], settings: [
          PackSetting(type: 'toggle', key: 'stars', label: 'Stars'),
          PackSetting(type: 'words', key: 'secret', label: 'Local'),
          PackSetting(type: 'choice', key: 'place', label: 'Position', options: [SettingOption('top','Top')], choice: 'top'),
        ]);
    final approval = PackApproval(plugin: pack.id, version: pack.version, sha256: 'a' * 64, key: '', sig: '', at: 1);
    final plugin = PackPlugin(pack, source: PluginSource.reviewed, approval: approval);
    final beforeRegistry = PluginRegistry.instance;
    addTearDown(() => PluginRegistry.instance = beforeRegistry);
    PluginRegistry.instance = PluginRegistry([plugin]);
    final prefs = PluginRegistry.instance.prefsOf(plugin, AppStore(aState));
    prefs.set('stars', 'on');
    prefs.set('secret', 'local words');
    prefs.set('place', 'bad option');
    phone.setEnabled(PortableTopic.packs, true);
    await phone.exchange();
    desk.setEnabled(PortableTopic.packs, true);
    await desk.exchange();
    final copy = PluginRegistry.instance.prefsOf(plugin, AppStore(bState));
    expect(copy.get('stars'), 'on');
    expect(copy.get('secret'), isNull);
    expect(copy.get('place'), isNull);
    expect((await a.portableRead(5)).value.toString(), isNot(contains('local words')));

    // Simulate a replaced store. Normal sync refuses it until explicit recovery.
    phone.setEnabled(PortableTopic.packs, false);
    final state = aState.choice('portable_shared_5_state', '');
    final saved = PortableDocument.restore(state)..accepted = 'previous';
    aState.keep('portable_shared_5_state', saved.local());
    phone.setEnabled(PortableTopic.packs, true);
    await phone.exchange();
    expect(phone.problem, contains('review'));
    await phone.reconcile();
    await phone.exchange();
    expect(phone.problem, isNull);
    expect(phone.recoveryStatus, contains('Reconciled'));

    bState.set('acct_address','different');
    expect(desk.draftsFor('room'), isEmpty);
    expect(desk.enabled(PortableTopic.connections),isFalse);
    expect(desk.listings,isEmpty);
  });

  test('Same person links cross the sealed account relay with independent install keys', () async {
    final keys = NetKeys.generate();
    final previous = HubCarrier.device;
    addTearDown(() => HubCarrier.device = previous);
    Future<Me> connect(String device) async {
      HubCarrier.device = device;
      final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
      addTearDown(hub.stop);
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up);
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
      me.wake();
      await _until(() => me.syncV2);
      return me;
    }
    final a = await connect('a' * 16), b = await connect('b' * 16);
    addTearDown(() => ChatLinks.reset());
    final desktop = AppState(), phone = AppState();
    Future<void> exchange(Me me, AppState state) => KeptLists.exchangeLinks(state, () => true,
        () => me.curlKept(strict: true), (doc) => me.curlKeep(doc, fromRead: true));
    ChatLinks.reset(desktop);
    final person = ChatLinks.instance.link('telegram:one', 'discord:two');
    await exchange(a, desktop);
    ChatLinks.reset(phone);
    await exchange(b, phone);
    expect(ChatLinks.instance.membersOf(person), ['telegram:one', 'discord:two']);
    ChatLinks.instance.link('telegram:one', 'text:friend');
    await exchange(b, phone);
    ChatLinks.reset(desktop);
    await exchange(a, desktop);
    expect(ChatLinks.instance.membersOf(person), ['telegram:one', 'discord:two', 'text:friend']);
    ChatLinks.instance.separate(person);
    await exchange(a, desktop);
    ChatLinks.reset(phone);
    await exchange(b, phone);
    expect(ChatLinks.instance.people, isEmpty);
  });

  test('sealed slots reject stale writes, signal a sibling, and survive a legacy edit', () async {
    final keys = NetKeys.generate();
    final previous = HubCarrier.device;
    addTearDown(() => HubCarrier.device = previous);
    Future<Me> connect(String device) async {
      HubCarrier.device = device;
      final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
      addTearDown(hub.stop);
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up);
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
      me.wake();
      await _until(() => me.syncV2);
      return me;
    }
    final a = await connect('a' * 16), b = await connect('b' * 16);
    var hints = 0;
    b.onPortableSync = () => hints++;
    final before = await b.portableRead(0);
    expect(before.revision, '0');
    const entry = {'v': 1, 'items': {'test': 'my private workspace'}};
    await a.portableWrite(0, '0', entry);
    await _until(() => hints > 0);
    await expectLater(b.portableWrite(0, before.revision, {'v':1}),
        throwsA(isA<MeError>().having((e) => e.code, 'code', 'conflict')));
    expect((await b.portableRead(0)).value, entry);
    await a.curlKeep({'v':1,'entries': const <String,Object?>{}});
    expect((await b.portableRead(0)).value, entry);
    expect((await b.portableRead(1)).value, isEmpty);
    expect(File('${dir.path}/sync.log').readAsStringSync(), isNot(contains('my private workspace')));
  });

  test('a blob kept on the relay is read back by Me, within the wait, by another device of the same identity', () async {
    final keys = NetKeys.generate();
    Future<Me> device() async {
      final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
      return me;
    }

    // One after the other: both connect with no device name, so the relay treats the second as the first reconnecting.
    final desktop = await device();
    expect(await desktop.curlKept().timeout(const Duration(seconds: 5)), isNull);
    final blob = {
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'x' * 40}, 'at': 1, 'from': 'Chrome'},
      },
    };
    await desktop.curlKeep(blob, fromRead: true).timeout(const Duration(seconds: 5));
    // A second writer on the same device still has the original empty base.
    await desktop.curlKept(strict: true);
    await expectLater(desktop.curlKeep({'v': 1}, fromRead: true),
        throwsA(isA<MeError>().having((e) => e.code, 'code', 'conflict')));
    final phone = await device();
    // As it was written, and the counter Me put in it (test/net/curl_counter_test.dart).
    final counted = {...blob, 'n': 1};
    expect(await phone.curlKept(strict: true).timeout(const Duration(seconds: 5)), counted);
    // Two readings at one moment both have the answer (GMFB-69): the second took the first's place and the first,
    // the sign-ins' sync, waited out its 25 seconds for nothing.
    final both = await Future.wait([phone.curlKept(), phone.curlKept(strict: true)]).timeout(const Duration(seconds: 5));
    expect(both, [counted, counted]);
  });

  test('a callsign and what the profile wears, chosen on one device, is found by another that comes later, through the relay; the sign-ins kept there stay', () async {
    final keys = NetKeys.generate();
    // Each with a way back on: both connect with no device name, so the relay takes the second for the first come back
    // and lets the first go.
    Future<(Me, Future<void> Function())> device() async {
      late HubCarrier hub;
      Future<void> connect() async {
        hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
        await hub.start();
        await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
      }

      await connect();
      final routes = ValueNotifier(0);
      final me = Me.forTest();
      await me.start(MemoryMeStore()..set('acct_address', 'ACCOUNT-one'), routes, () => hub);
      return (me, () async {
        await connect();
        routes.value++;
        await _until(() => me.reachable);
      });
    }

    final galaxy = CosmeticCatalog.find(CosmeticKind.nameplate, 'galaxy')!;
    final (mac, macBack) = await device();
    final signIns = {
      'discord': {'cookies': {'token': 'x' * 40}, 'at': 1, 'from': 'Chrome'},
    };
    await mac.curlKeep({'v': 1, 'entries': signIns}).timeout(const Duration(seconds: 5));
    mac.setCosmetics(const Cosmetics(nameplate: 'galaxy-5-moonfae-filigree', frame: 'space-station'));
    mac.setCallsignKey(mac.callsignOwner, 'orbit-372');
    mac.setChoicesFor(galaxy, ['moonfae', 'filigree']);
    await mac.syncOwnWords().timeout(const Duration(seconds: 10));

    // The phone, signed in after and with nothing worn, finds it with no other device on.
    final (phone, phoneBack) = await device();
    expect(phone.cosmetics.isEmpty, isTrue);
    await phone.syncOwnWords().timeout(const Duration(seconds: 10));
    expect((phone.cosmetics.nameplate, phone.cosmetics.frame), ('galaxy-5-moonfae-filigree', 'space-station'));
    expect(phone.callsignKey(phone.callsignOwner), 'orbit-372');
    expect(phone.choicesFor(galaxy), ['moonfae', 'filigree']);
    final kept = await phone.curlKept(strict: true).timeout(const Duration(seconds: 5));
    expect(kept!['entries'], signIns, reason: 'the sign-ins kept beside it are as they were');

    // A change on the phone after goes back the other way; the Mac's older words don't undo it.
    await Future<void>.delayed(const Duration(milliseconds: 2));
    // Independent offline edits merge in both directions.
    mac.setCallsignKey(mac.callsignOwner, 'orbit-914');
    phone.setCosmetics(const Cosmetics(nameplate: 'brackets'));
    await phone.syncOwnWords().timeout(const Duration(seconds: 10));
    await macBack();
    await mac.syncOwnWords().timeout(const Duration(seconds: 10));
    expect(mac.cosmetics.nameplate, 'brackets');
    expect(mac.cosmetics.frame, isEmpty);
    await phoneBack();
    await phone.syncOwnWords().timeout(const Duration(seconds: 10));
    expect(phone.cosmetics.nameplate, 'brackets');
    expect(phone.callsignKey(phone.callsignOwner), 'orbit-914');
    phone.setCallsignKey(phone.callsignOwner, phone.callsignOwner);
    await phone.syncOwnWords().timeout(const Duration(seconds: 10));
    await macBack();
    await mac.syncOwnWords().timeout(const Duration(seconds: 10));
    expect(mac.callsignKey(mac.callsignOwner), mac.callsignOwner);
  });

  group('a phone, signed in to what the account\'s computer is', () {
    late NetKeys keys;
    setUp(() => keys = NetKeys.generate());

    // [named]: one of several that are there at once, which the relay tells apart by their names.
    Future<Me> device([String? named]) async {
      if (named != null) {
        final previous = HubCarrier.device;
        addTearDown(() => HubCarrier.device = previous);
        HubCarrier.device = named;
      }
      final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
      addTearDown(hub.stop);
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
      return me;
    }

    // Keeps what a computer holds, as its own CurlSync does: read back from its helper's folder.
    Future<Me> computer(HelperService service, String file, String session, {AppState? app}) async {
      final folder = Directory('${dir.path}/computer-${service.id}')..createSync();
      File('${folder.path}/$file').writeAsStringSync(session);
      final n = AccountHelper(service, link: () async => _Helper(linked: true).lines, folder: folder.path);
      final state = app ?? AppState();
      n.listStore = state..set('inbox_on_${service.id}', 'on');
      await n.start(state);
      await _until(() => n.state == InboxState.ready);
      final me = await device();
      final sync = CurlSync.forTest(networks: () => [n], me: () => me)..app = state;
      await sync.pull().timeout(const Duration(seconds: 10));
      return me;
    }

    // A phone that never had the network: nothing is started, its switch settled off by the app.
    Future<(CurlSync, AccountHelper, _Helper, AppState, Me)> phone(HelperService service, {bool isPhone = true, bool on = true, bool off = false, String choice = 'off'}) async {
      final helper = _Helper(), state = AppState();
      final folder = Directory('${dir.path}/phone-${service.id}')..createSync();
      final n = _Fetchable(service, link: () async => helper.lines, folder: folder.path);
      n.listStore = state..set('inbox_on_${service.id}', choice);
      final me = await device();
      final sync = CurlSync.forTest(networks: () => [n], me: () => me, phone: isPhone, saidOn: (id, _) => on && id == 'net${service.id}', saidOff: (_) => off)..app = state;
      return (sync, n, helper, state, me);
    }

    test('switches the network on by itself, and signs in as the browser the session was made in', () async {
      await computer(slackService, 'sessions.json', '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}]');
      final (sync, slack, helper, app, me) = await phone(slackService);
      expect((slack.enabled, slack.state), (false, InboxState.unavailable));
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((slack.enabled, slack.state), (true, InboxState.ready));
      expect(helper.asks, [
        {'cookies': {'d': 'xoxd-1', 'token': 'xoxc-1'}, 'agent': 'Browser/1'},
      ]);

      // The phone's own copy counts as made when the computer's was: it never takes the entry's place.
      final before = (await me.curlKept(strict: true)).toString();
      expect(app.choice('curl_mine_slack', ''), '${(((await me.curlKept(strict: true))!['entries'] as Map)['slack'] as Map)['at']}');
      File('${dir.path}/phone-slack/sessions.json').writeAsStringSync('[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-renewed"}}]');
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((await me.curlKept(strict: true)).toString(), before);

      // Signed out of on the phone, it stays so.
      await slack.signOut();
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((slack.state, helper.asks.length), (InboxState.signedOut, 1));
    });

    test('left alone where the person has it on on no device, switched it off, or this is a computer', () async {
      await computer(slackService, 'sessions.json', '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"}}]');
      for (final (isPhone, on, off, why) in [
        (true, false, false, 'on nowhere: a browser\'s sign-in alone fetches nothing'),
        (true, true, true, 'switched off'),
        (false, true, false, 'a computer has its own switch'),
      ]) {
        final (sync, slack, helper, _, _) = await phone(slackService, isPhone: isPhone, on: on, off: off);
        await sync.pull().timeout(const Duration(seconds: 15));
        expect((slack.enabled, helper.asked), (false, 0), reason: why);
      }
      final (sync, slack, helper, app, _) = await phone(slackService);
      app.set(Inbox.offByHandKey('slack'), 'hand');
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((slack.enabled, helper.asked), (false, 0), reason: 'switched off on this phone');
    });

    test('switched off on this phone, it comes back once the person signs in to it on another device again; what was on before the list began brings nothing back', () async {
      await computer(slackService, 'sessions.json', '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"}}]');
      for (final (on, back) in [(0, false), (PluginSyncList.seedOn, false), (1700000000000, true)]) {
        // The switch here says off, by hand, and so does this phone's own list where it hasn't read the account's yet.
        final (_, slack, helper, app, me) = await phone(slackService);
        app.set(Inbox.offByHandKey('slack'), 'hand');
        final sync = CurlSync.forTest(networks: () => [slack], me: () => me, phone: true, saidOnAt: (_, _) => on, saidOff: (_) => true)..app = app;
        await sync.pull().timeout(const Duration(seconds: 15));
        expect((slack.enabled, helper.asked), back ? (true, 1) : (false, 0), reason: 'on at $on');
        expect(app.choice(Inbox.offByHandKey('slack'), ''), back ? '' : 'hand');
      }
      // A computer's switch is its own.
      final (_, slack, helper, app, me) = await phone(slackService);
      app.set(Inbox.offByHandKey('slack'), 'hand');
      final sync = CurlSync.forTest(networks: () => [slack], me: () => me, saidOnAt: (_, _) => 1700000000000)..app = app;
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((slack.enabled, helper.asked), (false, 0));
    });

    test('a second network signed in to on the computer while the phone still sets up the first comes right after it', () async {
      final started = Completer<void>(), goOn = Completer<void>();
      final slackHelper = _Helper(), metaHelper = _Helper(), state = AppState();
      final slack = _Fetchable(slackService, link: () async {
        started.complete();
        await goOn.future; // what it runs on is still being fetched
        return slackHelper.lines;
      }, folder: (Directory('${dir.path}/phone-slack')..createSync()).path);
      final meta = _Fetchable(instagramService, link: () async => metaHelper.lines, folder: (Directory('${dir.path}/phone-instagram')..createSync()).path);
      for (final n in [slack, meta]) {
        n.listStore = state..set('inbox_on_${n.id}', 'off');
      }
      final me = await device('phone');
      HubCarrier.device = 'computer';
      final sync = CurlSync.forTest(networks: () => [slack, meta], me: () => me, phone: true, saidOn: (_, _) => true)..app = state;
      await computer(slackService, 'sessions.json', '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"}}]');
      final first = sync.pull();
      await started.future.timeout(const Duration(seconds: 10));
      await computer(instagramService, 'session.json', '{"me":"1","cookies":{"sessionid":"s","csrftoken":"c","ds_user_id":"1","mid":"m","ig_did":"i"}}');
      await sync.pull(); // told of it, and one is running
      expect(meta.enabled, isFalse);
      goOn.complete();
      await first.timeout(const Duration(seconds: 15));
      await _until(() => meta.state == InboxState.ready);
      expect((slack.state, metaHelper.asked), (InboxState.ready, 1));
    });

    test('a sign-in shared as something else is written to the account\'s record is kept at once, and the other thing with it', () async {
      final folder = Directory('${dir.path}/computer-slack')..createSync();
      File('${folder.path}/sessions.json').writeAsStringSync('[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"}}]');
      final n = AccountHelper(slackService, link: () async => _Helper(linked: true).lines, folder: folder.path);
      final state = AppState();
      n.listStore = state..set('inbox_on_slack', 'on');
      await n.start(state);
      await _until(() => n.state == InboxState.ready);
      final other = await device('other'), mine = _Between(await device('computer'), () async {
        await other.curlKeep({...?await other.curlKept(strict: true), 'v': 1, 'words': 'theirs'}, fromRead: true);
      });
      final sync = CurlSync.forTest(networks: () => [n], me: () => mine)..app = state;
      await sync.share('slack', const {'d': 'xoxd-1', 'token': 'xoxc-1'}).timeout(const Duration(seconds: 15));
      final kept = (await other.curlKept(strict: true))!;
      expect((mine.writes, kept['words'], (kept['entries'] as Map).keys.join(',')), (2, 'theirs', 'slack'));
      expect(state.choice('curl_due_slack', ''), '');
    });

    test('every workspace of Slack\'s comes, one added later too, and one that was removed here does not come back', () async {
      const one = '{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}', two = '{"team":"T2","token":"xoxc-2","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}';
      final app = AppState();
      await computer(slackService, 'sessions.json', '[$one,$two]', app: app);
      final (sync, _, helper, _, me) = await phone(slackService);
      Iterable<Object?> tokens() => helper.signIns.map((c) => c['token']);
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(tokens(), ['xoxc-1', 'xoxc-2']);
      expect(helper.asks.last['agent'], 'Browser/1');

      final kept = await me.curlKept(strict: true);
      final entry = SyncedSignIn.read((kept!['entries'] as Map)['slack'])!;
      final more = SyncedSignIn(entry.cookies, at: entry.at + 1, agent: entry.agent, others: [...entry.others, const SyncedSignIn({'d': 'xoxd-1', 'token': 'xoxc-3'})]);
      await me.curlKeep({...kept, 'entries': {'slack': more.toJson(from: 'Mac')}}, fromRead: true);
      // The second was removed on this phone since: only the third is new.
      await sync.pull().timeout(const Duration(seconds: 15));
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(tokens(), ['xoxc-1', 'xoxc-2', 'xoxc-3']);
    });

    test('a sign-in 0.16.3 kept, without its browser and its other workspaces, is made whole by the computer that made it, at the same time of making', () async {
      const one = '{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}', two = '{"team":"T2","token":"xoxc-2","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}';
      const cookies = {'d': 'xoxd-1', 'token': 'xoxc-1'};
      // As 0.16.3 left it: the cookies alone in the account, and on the computer when they were made.
      final old = await device();
      await old.curlKeep({'v': 1, 'entries': {'slack': {'cookies': cookies, 'at': 1000, 'from': 'Mac'}}});
      final app = AppState()
        ..set('curl_mine_slack', '1000')
        ..set('curl_seen_slack', CurlSync.hashForTest(cookies))
        ..set('curl_applied_slack', '1000');
      final me = await computer(slackService, 'sessions.json', '[$one,$two]', app: app);
      final entry = SyncedSignIn.read(((await me.curlKept(strict: true))!['entries'] as Map)['slack'])!;
      expect((entry.at, entry.agent, entry.others.map((o) => o.cookies['token'])).toString(), '(1000, Browser/1, (xoxc-2))');

      final (sync, _, helper, _, onPhone) = await phone(slackService);
      await sync.pull().timeout(const Duration(seconds: 15));
      expect([for (final a in helper.asks) (a['agent'], (a['cookies'] as Map)['token'])], [('Browser/1', 'xoxc-1'), ('Browser/1', 'xoxc-2')]);

      // And a device that holds the same sign-in knowing less of it never takes that away.
      final before = (await onPhone.curlKept(strict: true)).toString();
      final less = AppState()
        ..set('curl_mine_slack', '1000')
        ..set('curl_seen_slack', CurlSync.hashForTest(cookies));
      final after = await computer(slackService, 'sessions.json', '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"}}]', app: less);
      expect((await after.curlKept(strict: true)).toString(), before);
    });

    test('the same where the service has renewed its cookies since, but only by the computer that made it', () async {
      const kept = {'v': 1, 'entries': {'slack': {'cookies': {'d': 'xoxd-1', 'token': 'xoxc-1'}, 'at': 1000, 'from': 'Mac'}}};
      const renewed = '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-renewed"},"agent":"Browser/1"}]';
      final old = await device();
      await old.curlKeep(kept);
      // Signed in with what another device made: its own copy stays its own.
      final took = AppState()..set('curl_mine_slack', '1000')..set('curl_took_slack', '1000');
      var me = await computer(slackService, 'sessions.json', renewed, app: took);
      expect(SyncedSignIn.read(((await me.curlKept(strict: true))!['entries'] as Map)['slack'])!.agent, '');
      me = await computer(slackService, 'sessions.json', renewed, app: AppState()..set('curl_mine_slack', '1000'));
      final entry = SyncedSignIn.read(((await me.curlKept(strict: true))!['entries'] as Map)['slack'])!;
      expect((entry.at, entry.agent, entry.cookies['d']), (1000, 'Browser/1', 'xoxd-renewed'));
    });

    test('a device that was signed in with it by 0.16.3, and first notes when only now, takes nothing away; a workspace signed out of with the relay away does go', () async {
      const one = '{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}', two = '{"team":"T2","token":"xoxc-2","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}';
      var me = await computer(slackService, 'sessions.json', '[$one,$two]');
      final before = (await me.curlKept(strict: true)).toString();
      me = await computer(slackService, 'sessions.json', '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"}}]');
      expect((await me.curlKept(strict: true)).toString(), before);

      final later = '${DateTime.now().millisecondsSinceEpoch + 1000}';
      me = await computer(slackService, 'sessions.json', '[$one]',
          app: AppState()..set('curl_mine_slack', later)..set('curl_seen_slack', CurlSync.hashForTest({'d': 'xoxd-1', 'token': 'xoxc-1'}))..set('curl_due_slack', later));
      expect(SyncedSignIn.read(((await me.curlKept(strict: true))!['entries'] as Map)['slack'])!.others, isEmpty);
    });

    test('a Discord session made with a code stays on the computer that made it', () async {
      final me = await computer(discordService, 'session.json', '{"me":"1","token":"by-code","own":true}');
      expect((await me.curlKept(strict: true)).toString(), isNot(contains('by-code')));
      final (sync, discord, helper, _, _) = await phone(discordService);
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((discord.enabled, helper.asked), (false, 0));
    });

    test('X is made ready, and waits for the passcode it is never handed', () async {
      await computer(xService, 'session.json', '{"me":"1","cookies":{"auth_token":"a","ct0":"c"},"agent":"Browser/1"}');
      final (sync, x, helper, _, me) = await phone(xService);
      await sync.pull().timeout(const Duration(seconds: 15));
      await _until(() => x.state == InboxState.signedOut);
      expect((x.enabled, x.waitsForPasscode, helper.asked), (true, true, 0));
      final one = SyncedSignIn.read(((await me.curlKept(strict: true))!['entries'] as Map)['twitter'])!;
      expect(await x.signInSynced(one, passcode: '1234'), isTrue);
      sync.took('twitter', one);
      expect(helper.asks.single, {'cookies': {'auth_token': 'a', 'ct0': 'c'}, 'passcode': '1234', 'agent': 'Browser/1'});
      expect((x.state, x.waitsForPasscode), (InboxState.ready, false));
      expect((await me.curlKept(strict: true)).toString(), isNot(contains('1234')));
      await x.signOut();
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(x.waitsForPasscode, isFalse, reason: 'signed out of here: not asked for again');
    });

    test('a paired computer without the words hands its own across the link, and the phone keeps it for the account', () async {
      final (sync, slack, helper, _, me) = await phone(slackService, on: false);
      final answer = await sync.forComputer({
        'what': {
          'held': {
            'slack': {'cookies': {'d': 'xoxd-1', 'token': 'xoxc-1'}, 'at': 5, 'agent': 'Browser/1'},
            'broken': 'nothing',
          },
        },
      });
      expect(answer['entries'], isEmpty);
      await _until(() => slack.state == InboxState.ready);
      expect(helper.asks.single['agent'], 'Browser/1');
      File('${dir.path}/phone-slack/sessions.json').writeAsStringSync('[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}]');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((((await me.curlKept(strict: true))!['entries'] as Map)['slack'] as Map)['at'], 5);
    });
  });

  test('a sign-in a device already holds is kept for the account at the next pull, and another device signs in with it; a newer one kept from elsewhere is left alone', () async {
    final keys = NetKeys.generate();
    Future<Me> device() async {
      final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
      return me;
    }

    Future<(CurlSync, AccountHelper, _Helper)> on(Me me, Directory folder, {bool linked = false, AppState? app}) async {
      final helper = _Helper(linked: linked);
      final n = AccountHelper(discordService, link: () async => helper.lines, folder: folder.path);
      final state = app ?? AppState();
      n.listStore = state..set('inbox_on_discord', 'on');
      await n.start(state);
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final sync = CurlSync.forTest(networks: () => [n], me: () => me)..app = state;
      addTearDown(() => sync.app = null);
      return (sync, n, helper);
    }

    // The phone was signed in to Discord before sign-ins were shared: only its helper's session.json holds the token.
    final phoneDir = Directory('${dir.path}/phone')..createSync();
    File('${phoneDir.path}/session.json').writeAsStringSync('{"me":"1","token":"phone-token"}');
    final phone = await device();
    final (phoneSync, phoneDiscord, _) = await on(phone, phoneDir, linked: true);
    expect(phoneDiscord.state, InboxState.ready);
    await phoneSync.pull().timeout(const Duration(seconds: 10));
    final kept = await phone.curlKept(strict: true);
    expect(((kept!['entries'] as Map)['discord'] as Map)['cookies'], {'token': 'phone-token'});

    // The desktop, signed out, takes it at its own pull.
    final desk = await device();
    final (deskSync, deskDiscord, deskHelper) = await on(desk, Directory('${dir.path}/desk')..createSync());
    expect(deskDiscord.state, InboxState.signedOut);
    await deskSync.pull().timeout(const Duration(seconds: 15));
    expect(deskHelper.signIns, [
      {'token': 'phone-token'},
    ]);
    expect(deskDiscord.state, InboxState.ready);

    // Another device signs in afresh and keeps its newer token: this one's older sign-in does not write over it.
    final newer = {
      ...kept,
      'entries': {
        'discord': {'cookies': {'token': 'newer-token'}, 'at': DateTime.now().millisecondsSinceEpoch, 'from': 'Laptop'},
      },
    };
    final again = await device();
    await again.curlKeep(newer);
    // This device signed in to it before then (its time known): the other's later sign-in stands.
    final (againSync, _, _) = await on(again, phoneDir, linked: true, app: AppState()..set('curl_mine_discord', '1000')..set('curl_seen_discord', ''));
    await againSync.pull().timeout(const Duration(seconds: 10));
    expect((((await again.curlKept(strict: true))!['entries'] as Map)['discord'] as Map)['cookies'], {'token': 'newer-token'});
  });

  test('a service signed out of is no longer kept for the account; a device still signed in does not put it back, a new sign-in does', () async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
    await me.curlKeep({
      'v': 1,
      'plugins': {'kept': true},
      'entries': {
        'discord': {'cookies': {'token': 'old-token'}, 'at': 1000, 'from': 'Phone'},
        'slack': {'cookies': {'d': 'dee', 'token': 'xoxc'}, 'at': 5, 'from': 'Chrome'},
      },
    });
    Future<Map> entries() async => (await me.curlKept(strict: true))!['entries'] as Map;
    Future<CurlSync> on(String name, AppState app, {required String token}) async {
      final folder = Directory('${dir.path}/$name')..createSync();
      File('${folder.path}/session.json').writeAsStringSync('{"token":"$token"}');
      final n = AccountHelper(discordService, link: () async => _Helper(linked: true).lines, folder: folder.path);
      await n.start(AppState());
      await _until(() => n.state == InboxState.ready);
      final sync = CurlSync.forTest(networks: () => [n], me: () => me)..app = app;
      addTearDown(() => sync.app = null);
      return sync;
    }

    // Signed out on one device: gone from the relay's copy, the rest of it as it was.
    final one = await on('gone-one', AppState(), token: 'old-token')..now = () => 2000;
    await one.unshare('discord').timeout(const Duration(seconds: 10));
    expect((await entries())['discord'], {'gone': 2000});
    expect((await entries())['slack'], isNotNull);
    expect((await me.curlKept())!['plugins'], {'kept': true});

    // Another, signed in since before: it stays signed in, and the account is not given it back.
    final two = await on('gone-two', AppState()..set('curl_mine_discord', '1000')..set('curl_seen_discord', CurlSync.hashForTest({'token': 'old-token'})), token: 'old-token');
    await two.pull().timeout(const Duration(seconds: 10));
    expect((await entries())['discord'], {'gone': 2000});

    // Signed in again: kept, and a removal that waited for the relay does not take it.
    final app = AppState()..set('curl_gone', 'discord:3000');
    final three = await on('gone-three', app, token: 'new-token');
    await three.share('discord', {'token': 'new-token'}).timeout(const Duration(seconds: 10));
    await three.pull().timeout(const Duration(seconds: 10));
    expect((await entries())['discord']['cookies'], {'token': 'new-token'});

    // Signed out while the relay was away: done at the next pull.
    final late = AppState()..set('curl_gone', 'slack:9');
    final four = await on('gone-four', late, token: 'new-token');
    await four.pull().timeout(const Duration(seconds: 10));
    expect((await entries())['slack'], {'gone': 9});
    expect(late.choice('curl_gone', ''), '');
  });

  // The second audit of the bridges, 2026-12-12: the account went on keeping the old token, and never had the new one.
  test('signed out and in again while the relay is away: the new sign-in takes the old one\'s place once it is back', () async {
    final keys = NetKeys.generate();
    Future<Me> device() async {
      final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
      return me;
    }

    final me = await device();
    final t0 = DateTime.now().millisecondsSinceEpoch - 60000;
    await me.curlKeep({
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'old-token'}, 'at': t0, 'from': 'Phone'},
      },
    });
    final folder = Directory('${dir.path}/away')..createSync();
    File('${folder.path}/session.json').writeAsStringSync('{"token":"new-token"}');
    final n = AccountHelper(discordService, link: () async => _Helper(linked: true).lines, folder: folder.path);
    await n.start(AppState());
    await _until(() => n.state == InboxState.ready);
    final app = AppState()
      ..set('curl_mine_discord', '$t0')
      ..set('curl_seen_discord', CurlSync.hashForTest({'token': 'old-token'}));
    // A Me with no way to the relay: every question of it fails.
    var away = true;
    final nowhere = Me.forTest();
    final sync = CurlSync.forTest(networks: () => [n], me: () => away ? nowhere : me)..app = app;
    addTearDown(() => sync.app = null);
    await sync.unshare('discord').timeout(const Duration(seconds: 30));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await sync.share('discord', {'token': 'new-token'}).timeout(const Duration(seconds: 30));
    expect(app.choice('curl_gone', ''), startsWith('discord:'), reason: 'the old one is still to be removed');
    away = false;
    await sync.pull().timeout(const Duration(seconds: 10));
    final kept = ((await me.curlKept(strict: true))!['entries'] as Map)['discord'] as Map;
    expect(kept['cookies'], {'token': 'new-token'});
    expect(app.choice('curl_gone', ''), '');
  });

  test('a phone hands its paired computer the sign-ins it holds and those the account keeps', () async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    final phone = Me.forTest();
    await phone.start(MemoryMeStore(), ChangeNotifier(), () => hub);
    await phone.curlKeep({
      'v': 1,
      'entries': {
        'slack': {'cookies': {'d': 'dee', 'token': 'xoxc'}, 'at': 5, 'from': 'Chrome'},
      },
    });
    final folder = Directory('${dir.path}/held')..createSync();
    File('${folder.path}/session.json').writeAsStringSync('{"token":"phone-token"}');
    final n = AccountHelper(discordService, link: () async => _Helper(linked: true).lines, folder: folder.path);
    await n.start(AppState());
    await _until(() => n.state == InboxState.ready);
    final sync = CurlSync.forTest(networks: () => [n], me: () => phone)..app = AppState();
    addTearDown(() => sync.app = null);
    final answer = await sync.forComputer(const {});
    final entries = (answer['entries'] as Map).cast<String, Object?>();
    expect((entries['discord'] as Map)['cookies'], {'token': 'phone-token'});
    expect((entries['slack'] as Map)['cookies'], {'d': 'dee', 'token': 'xoxc'});
  });

  test('a device signed out of a synced sign-in stays out, the same cookies are never tried twice, and a network switched off stays off', () async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
    await me.curlKeep({
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'old-token'}, 'at': 0, 'from': 'Phone'},
      },
    });
    final helper = _Helper();
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: (Directory('${dir.path}/d')..createSync()).path);
    final app = AppState();
    n.listStore = app..set('inbox_on_discord', 'on');
    await n.start(app);
    await _until(() => n.state == InboxState.signedOut);
    final sync = CurlSync.forTest(networks: () => [n], me: () => me)..app = app;
    addTearDown(() => sync.app = null);

    await sync.pull();
    expect(helper.signIns.length, 1, reason: 'an entry kept with no time is still signed in once');
    await n.signOut();
    expect(n.state, InboxState.signedOut);
    await sync.pull();
    await sync.pull();
    expect(helper.signIns.length, 1, reason: 'signed out here: the same cookies are not signed in again');

    // A sign-in made since, elsewhere, is taken; unless the network is switched off here.
    final fresh = {
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'new-token'}, 'at': DateTime.now().millisecondsSinceEpoch, 'from': 'Laptop'},
      },
    };
    app.set('inbox_on_discord', 'off');
    app.set(Inbox.offByHandKey('discord'), 'hand');
    await me.curlKeep(fresh);
    await sync.pull();
    expect(helper.signIns.length, 1, reason: 'switched off here');
    app.set('inbox_on_discord', 'on');
    app.set(Inbox.offByHandKey('discord'), '');
    await sync.pull();
    expect(helper.signIns.last, {'token': 'new-token'});
  });

  // Matt, 2026-11-28 (GMFB-69): "I'm logged into discord on my phone and other accounts but it's not logging me in on
  // my desktop account". A device settles every network it finds no session of off at its first start, and the sync
  // took that for the person's own switch.
  test('Discord settled off by the app itself is signed in with what the account keeps; switched off by the person on another device it is not', () async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
    await me.curlKeep({
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'phone-token'}, 'at': DateTime.now().millisecondsSinceEpoch, 'from': 'Phone'},
      },
    });
    final helper = _Helper();
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: (Directory('${dir.path}/settled')..createSync()).path);
    final app = AppState();
    n.listStore = app..set('inbox_on_discord', 'on');
    await n.start(app);
    await _until(() => n.state == InboxState.signedOut);
    // As the first start leaves it (Inbox._startOne): off, and nobody pressed anything.
    app.set('inbox_on_discord', 'off');
    var elsewhere = true;
    final sync = CurlSync.forTest(networks: () => [n], me: () => me, saidOff: (id) => elsewhere && id == 'netdiscord')..app = app;
    addTearDown(() => sync.app = null);

    await sync.pull();
    expect(helper.signIns, isEmpty, reason: 'switched off by the person on another device: left off');
    elsewhere = false;
    await sync.pull();
    expect(helper.signIns, [{'token': 'phone-token'}], reason: 'off only because the app settled it: signed in');
  });

  test('a sign-in that comes while a code is up to be scanned is left alone, and used once the person has left the code', () async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
    await me.curlKeep({
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'phone-token'}, 'at': DateTime.now().millisecondsSinceEpoch, 'from': 'Phone'},
      },
    });
    final helper = _Helper();
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: (Directory('${dir.path}/code')..createSync()).path);
    final app = AppState();
    n.listStore = app..set('inbox_on_discord', 'on');
    await n.start(app);
    await _until(() => n.state == InboxState.signedOut);
    final sync = CurlSync.forTest(networks: () => [n], me: () => me)..app = app;
    addTearDown(() => sync.app = null);

    unawaited(n.beginCode());
    expect(n.state, InboxState.signingIn);
    await sync.pull();
    expect(helper.signIns, isEmpty);
    n.endCode();
    await sync.pull();
    expect(helper.signIns, [{'token': 'phone-token'}]);
  });

  // One try was all a synced sign-in ever got on a device:
  // a failure that had nothing to do with the cookies (no connection that moment) left it at Sign in for good.
  test('a synced sign-in that fails is tried again later, a few times; one a build before this left marked as tried without signing in is tried too', () async {
    final keys = NetKeys.generate();
    final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys));
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ChangeNotifier(), () => hub);
    final at = DateTime.now().millisecondsSinceEpoch;
    await me.curlKeep({
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'phone-token'}, 'at': at, 'from': 'Phone'},
      },
    });
    final helper = _Helper()..refuse = 'no connection';
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: (Directory('${dir.path}/again')..createSync()).path);
    final app = AppState();
    n.listStore = app..set('inbox_on_discord', 'on');
    await n.start(app);
    await _until(() => n.state == InboxState.signedOut);
    var clock = at;
    final sync = CurlSync.forTest(networks: () => [n], me: () => me)..app = app..now = () => clock;
    addTearDown(() => sync.app = null);

    await sync.pull();
    expect(helper.asked, 1, reason: 'tried once');
    expect(n.state, InboxState.signedOut);
    await sync.pull();
    expect(helper.asked, 1, reason: 'not again at once');
    clock += const Duration(minutes: 6).inMilliseconds;
    await sync.pull();
    expect(helper.asked, 2, reason: 'again after a few minutes');
    // And it works this time.
    helper.refuse = null;
    clock += const Duration(minutes: 31).inMilliseconds;
    await sync.pull();
    expect(helper.signIns, [{'token': 'phone-token'}]);
    expect(n.state, InboxState.ready);

    // Refused every time: five tries, then no more.
    await n.signOut();
    await me.curlKeep({
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'dead-token'}, 'at': clock, 'from': 'Phone'},
      },
    });
    helper.refuse = 'Discord turned that token away';
    final before = helper.asked;
    for (var i = 0; i < 12; i++) {
      await sync.pull();
      clock += const Duration(days: 1).inMilliseconds;
    }
    expect(helper.asked - before, 5, reason: 'five tries of one sign-in in all');

    // What a build before this left: the cookies marked tried, and never applied, because the try failed.
    final old = AppState();
    final helper2 = _Helper();
    final n2 = AccountHelper(discordService, link: () async => helper2.lines, folder: (Directory('${dir.path}/old')..createSync()).path);
    n2.listStore = old..set('inbox_on_discord', 'on');
    await n2.start(old);
    await _until(() => n2.state == InboxState.signedOut);
    await me.curlKeep({
      'v': 1,
      'entries': {
        'discord': {'cookies': {'token': 'phone-token'}, 'at': at, 'from': 'Phone'},
      },
    });
    final sync2 = CurlSync.forTest(networks: () => [n2], me: () => me)..app = old;
    addTearDown(() => sync2.app = null);
    old.set('curl_tried_discord', CurlSync.hashForTest({'token': 'phone-token'}));
    await sync2.pull();
    expect(helper2.signIns, [{'token': 'phone-token'}], reason: 'marked tried by an older build, never signed in: tried again');
  });
}
