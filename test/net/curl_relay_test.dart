import '../inbox/map_helper.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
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

/// What an account's devices keep at a relay (Me.curlKept, CurlSync, PortableSync), against a real one over a real socket.
/// The other tests go through a relay of their own (test/support/shared_record.dart), which never touches what Me hears.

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
  for (var i = 0; i < 1000 && !done(); i++) {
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
  void notify() => notifyListeners();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A network a phone can fetch what it runs on for.
class _Fetchable extends AccountHelper {
  _Fetchable(super.service, {super.link, super.folder});
  @override
  bool get canConnect => true;
}

/// The switches of a device that has no plugins, which says only what the person does there.
class _Switches extends PluginSync {
  @override
  List<core.PluginHere> here() => const [];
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

  /// A device of the account of [keys], which keeps what it knows in [app]. [named]: one of several that are there at once,
  /// which the relay tells apart by their names; without one it takes the place of the one before, as if that came back.
  /// While [away] says so, no route of its reaches the relay.
  Future<Me> device(NetKeys keys, {String? named, AppState? app, ValueNotifier<bool>? away}) async {
    final previous = HubCarrier.device;
    HubCarrier.device = named ?? '';
    // The carrier owns the same core that reads and retries the account record.
    final me = Me.forTest();
    final hub = HubCarrier(url: 'ws://127.0.0.1:$port/hub', signer: KeysSigner(keys), now: () => me.curlNow());
    addTearDown(hub.stop);
    await hub.start();
    await _until(() => hub.state.value == CarrierState.up, reason: hub.problem);
    HubCarrier.device = previous;
    final up = away ?? ValueNotifier(false);
    await me.start(AppMeStore(app ?? AppState()), up, () => up.value ? null : hub);
    addTearDown(() => me.seat.running.end());
    if (named != null) {
      me.wake();
      await _until(() => me.syncV2);
    }
    return me;
  }

  /// The sign-ins of [networks] on the device of [me], which [app] says how they stand on.
  CurlSync signIns(Me me, AppState app, List<InboxNetwork> networks, {bool phone = false}) =>
      CurlSync.forTest(networks: () => networks, phone: phone)..begin(app, seat: me.seat);

  /// Has the account keep [token] as its sign-in to Discord, made [at].
  Future<void> keepDiscord(Me me, String token, int at) async => me.curlKeep({
    ...?await me.curlKept(strict: true),
    'v': 1,
    'entries': {
      'discord': {'cookies': {'token': token}, 'at': at, 'from': 'Laptop'},
    },
  });

  Future<Map<String, Object?>> entries(Me me) async => ((await me.curlKept(strict: true))!['entries'] as Map).cast();

  test('the list of connections, choices, drafts and a pack\'s settings cross the relay, sealed; what is edited on two devices is joined, and no session is opened', () async {
    final keys = NetKeys.generate();
    final aState = AppState()..set('acct_address', 'shared')..set('plugin_translate_to', 'it'), bState = AppState()..set('acct_address', 'shared');
    final a = await device(keys, named: 'a' * 16, app: aState), b = await device(keys, named: 'b' * 16, app: bState);
    const alpha = InboxWorkspace(network: 'slack', id: 'one', name: 'Alpha', me: 'user', icon: '/local/path');
    const beta = InboxWorkspace(network: 'slack', id: 'two', name: 'Beta', me: 'other');
    final left = _WorkspaceNetwork()..everyWorkspace = [alpha, beta]..setHidden('one', true);
    final right = _WorkspaceNetwork()..everyWorkspace = [alpha];
    final phone = PortableSync.forTest([left])..start(aState, seat: a.seat), desk = PortableSync.forTest([right])..start(bState, seat: b.seat);
    addTearDown(phone.dispose);
    addTearDown(desk.dispose);
    expect(phone.listings, isEmpty);
    // Of two devices that meet for the first time, the one that was there first says what is hidden.
    for (final sync in [phone, desk]) {
      sync.setEnabled(PortableTopic.connections, true);
      sync.setEnabled(PortableTopic.preferences, true);
      await _until(() => sync.listings.length == 2 && !sync.pending, reason: 'both workspaces on each device');
    }
    await _until(() => desk.listings.length == 2 && right.hidden('one') && bState.choice('plugin_translate_to', '') == 'it', reason: 'hidden workspace and translation preference');
    expect((phone.problem, desk.problem), (null, null));
    expect(desk.listings.map((r) => r.status), ['Ready here', 'Available on another device']);
    final one = phone.listings.first.id, two = phone.listings.last.id;
    phone.moveFirst(two);
    await _until(() => desk.listings.first.id == two, reason: 'workspace order');
    phone.rename(two, 'Work');
    desk.hide(one, true);
    desk.list(one, false);
    await _until(() => phone.listings.singleWhere((r) => r.id == one).forgotten && desk.listings.any((r) => r.label.endsWith('Work')), reason: 'concurrent rename and removal');
    expect(phone.listings.singleWhere((r) => r.id == one).hidden, isFalse);
    // A device that has it no more, and has it again, leaves it forgotten.
    right
      ..everyWorkspace = []
      ..notify()
      ..everyWorkspace = [beta, alpha]
      ..notify();
    await _until(() => desk.listings.every((r) => r.status == 'Ready here'), reason: 'both workspaces locally ready');
    expect(desk.listings.singleWhere((r) => r.id == one).forgotten, isTrue);
    expect(left.state, InboxState.ready);

    expect(await phone.saveDraft('room', 'disabled'), isNull);
    for (final sync in [phone, desk]) {
      sync.setEnabled(PortableTopic.drafts, true);
    }
    final draft = (await phone.saveDraft('room', 'phone text'))!;
    await desk.saveDraft('room', 'desk text');
    List<String> texts(PortableSync of) => [for (final d in of.draftsFor('room')) d.text]..sort();
    await _until(() => texts(phone).length == 2 && texts(desk).length == 2, reason: 'both draft copies');
    expect(texts(phone), ['desk text', 'phone text']);
    expect(desk.draftsFor('other'), isEmpty);
    expect(desk.draftsFor('room', now: DateTime.now().add(const Duration(days: 8))), isEmpty);
    // Written on here and sent there: what was written since stays.
    await phone.saveDraft('room', 'phone edited', previous: draft);
    await desk.saveDraft('room', '', previous: draft);
    await _until(() => texts(desk).contains('phone edited') && !phone.pending && !desk.pending, reason: 'edited draft');
    await desk.saveDraft('room', '', previous: desk.draftsFor('room').singleWhere((d) => d.text == 'phone edited'));
    await _until(() => texts(phone).join() == 'desk text', reason: 'deleted draft');

    // The core shares settings only for installed, reviewed packs. The registry alone
    // cannot vouch for one. Give both devices the same signed copy with no incoming rules.
    final manifest = jsonDecode(File('test/fixtures/packs/bills.uplinkplugin').readAsStringSync()) as Map<String, dynamic>;
    manifest['id'] = 'mytest';
    manifest['permissions'] = ['sort', 'copy'];
    manifest['rules'].remove('incoming');
    manifest['rules']['tags'][0]['wordsFrom'] = 'secret';
    manifest['settings'] = [
      {'type': 'toggle', 'key': 'stars', 'label': 'Stars', 'default': false},
      {'type': 'words', 'key': 'secret', 'label': 'Local'},
      {
        'type': 'choice', 'key': 'place', 'label': 'Position', 'default': 'top',
        'options': [
          {'value': 'top', 'label': 'Top'},
          {'value': 'bottom', 'label': 'Bottom'},
        ],
      },
    ];
    final bytes = canonicalBytes(manifest);
    final parsed = parsePack(bytes, appVersion: '0.16.6');
    expect(parsed.ok, isTrue, reason: parsed.issues.toString());
    final pack = parsed.pack!, reviewer = KeysSigner(NetKeys.generate());
    final approval = await signApproval(reviewer, plugin: pack.id, version: pack.version, sha256: sha256Hex(bytes));
    final plugin = PackPlugin(pack, source: PluginSource.reviewed, approval: approval);
    for (final seat in [a.seat, b.seat]) {
      await seat.running.packsBegin((
        app: '0.16.6', phone: false, store: true, drafts: false, services: true, developer: false,
        keys: [base64Encode(reviewer.publicKey)], team: const [], revoked: '', unverified: '', floor: '', paused: '',
        copies: [(id: pack.id, version: pack.version, package: bytes, approval: jsonEncode(approval.toJson()), listing: '', changed: 1)],
        sources: const [],
      ));
      final choices = await seat.running.settingsPacks('shared').first;
      expect(choices.map((c) => c.choice), unorderedEquals(['plugin_${plugin.id}_stars', 'plugin_${plugin.id}_place']));
    }
    final beforeRegistry = PluginRegistry.instance;
    addTearDown(() => PluginRegistry.instance = beforeRegistry);
    PluginRegistry.instance = PluginRegistry([plugin]);
    PluginRegistry.instance.prefsOf(plugin, AppStore(aState))
      ..set('stars', 'on')
      ..set('secret', 'local words')
      ..set('place', 'bad option');
    for (final sync in [phone, desk]) {
      sync.setEnabled(PortableTopic.packs, true);
    }
    final copy = PluginRegistry.instance.prefsOf(plugin, AppStore(bState));
    await _until(() => copy.get('stars') == 'on', reason: 'reviewed toggle');
    expect((copy.get('secret'), copy.get('place')), (null, null));
    final log = File('${dir.path}/sync.log').readAsStringSync();
    for (final words in ['phone text', 'Alpha', 'Work', 'plugin_translate_to']) {
      expect(log, isNot(contains(words)));
    }

    bState.set('acct_address', 'different');
    expect(desk.draftsFor('room'), isEmpty);
    expect(desk.enabled(PortableTopic.connections), isFalse);
    await _until(() => desk.listings.isEmpty, reason: 'account changed');
  });

  test('Same person links cross the sealed account relay with independent install keys', () async {
    final keys = NetKeys.generate();
    final a = await device(keys, named: 'a' * 16), b = await device(keys, named: 'b' * 16);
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

  test('a blob kept on the relay is read back by Me, within the wait, by another device of the same identity', () async {
    final keys = NetKeys.generate();
    // One after the other: both connect with no device name, so the relay treats the second as the first reconnecting.
    final desktop = await device(keys);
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
    final phone = await device(keys);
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

  /// A device where the helper of [service] holds [session], as it does once the person signed in there. The sign-ins are
  /// in step with the account's as this ends.
  Future<(Me, CurlSync)> signedIn(NetKeys keys, HelperService service, String file, String session, {AppState? app, String? named}) async {
    final folder = Directory('${dir.path}/signed-in-${service.id}')..createSync();
    File('${folder.path}/$file').writeAsStringSync(session);
    final n = AccountHelper(service, link: () async => _Helper(linked: true).lines, folder: folder.path);
    final state = app ?? AppState();
    n.listStore = state..set('inbox_on_${service.id}', 'on');
    await n.start(state);
    await _until(() => n.state == InboxState.ready);
    final me = await device(keys, named: named, app: state);
    final sync = signIns(me, state, [n]);
    await sync.pull().timeout(const Duration(seconds: 10));
    return (me, sync);
  }

  /// What every device keeps of the last sign-in it dealt with, in place of its cookies.
  String mark(Map<String, String> cookies) {
    final names = cookies.keys.toList()..sort();
    return sha256.convert(utf8.encode(jsonEncode([for (final name in names) [name, cookies[name]]]))).toString().substring(0, 16);
  }

  SyncedSignIn? entry(Map<String, Object?> entries, String id) => SyncedSignIn.read(entries[id]);

  const t1 = '{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}', t2 = '{"team":"T2","token":"xoxc-2","cookies":{"d":"xoxd-1"},"agent":"Browser/1"}';
  const slackOnly = '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-1"}}]';

  group('a phone, signed in to what the account\'s computer is', () {
    late NetKeys keys;
    setUp(() => keys = NetKeys.generate());

    // Keeps what a computer holds, as its own CurlSync does: read back from its helper's folder. [on]: the person switched
    // the network on there, which the account is told beside it.
    Future<Me> computer(HelperService service, String file, String session, {AppState? app, bool on = true}) async {
      final state = (app ?? AppState())..set('acct_address', 'acct-1');
      final (me, _) = await signedIn(keys, service, file, session, app: state);
      if (on) await (_Switches()..begin(state, me.seat)..switched('net${service.id}', true)).sync();
      return me;
    }

    // A phone that never had the network: nothing is started, its switch settled off by the app.
    Future<(CurlSync, AccountHelper, _Helper, AppState, Me)> phone(HelperService service, {bool isPhone = true, AppState? app}) async {
      final helper = _Helper(), state = (app ?? AppState())..set('acct_address', 'acct-1');
      final folder = Directory('${dir.path}/phone-${service.id}')..createSync();
      final n = _Fetchable(service, link: () async => helper.lines, folder: folder.path);
      n.listStore = state..set('inbox_on_${service.id}', 'off');
      final me = await device(keys, app: state);
      _Switches().begin(state, me.seat);
      return (signIns(me, state, [n], phone: isPhone), n, helper, state, me);
    }

    test('switches the network on by itself, and signs in as the browser the session was made in', () async {
      await computer(slackService, 'sessions.json', '[$t1]');
      final (sync, slack, helper, app, me) = await phone(slackService);
      expect((slack.enabled, slack.state), (false, InboxState.unavailable));
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((slack.enabled, slack.state), (true, InboxState.ready));
      expect(helper.asks, [
        {'cookies': {'d': 'xoxd-1', 'token': 'xoxc-1'}, 'agent': 'Browser/1'},
      ]);

      // The phone's own copy counts as made when the computer's was: it never takes the entry's place.
      final before = await entries(me);
      expect(app.choice('curl_mine_slack', ''), '${entry(before, 'slack')!.at}');
      File('${dir.path}/phone-slack/sessions.json').writeAsStringSync('[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-renewed"}}]');
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(await entries(me), before);

      // Signed out of on the phone, it stays so.
      await slack.signOut();
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((slack.state, helper.asks.length), (InboxState.signedOut, 1));
    });

    test('left alone where the person has it on on no device, switched it off, or this is a computer', () async {
      var me = await computer(slackService, 'sessions.json', slackOnly, on: false);
      Future<void> leaves(String why, {bool isPhone = true, AppState? app}) async {
        final (sync, slack, helper, _, _) = await phone(slackService, isPhone: isPhone, app: app);
        await sync.pull().timeout(const Duration(seconds: 15));
        expect((slack.enabled, helper.asked), (false, 0), reason: why);
      }

      await leaves('on nowhere: a browser\'s sign-in alone fetches nothing');
      me = await computer(slackService, 'sessions.json', slackOnly);
      await leaves('a computer has its own switch', isPhone: false);
      await leaves('switched off on this phone', app: AppState()..set(Inbox.offByHandKey('slack'), 'hand')..set('plugins_sync_on', 'off'));
      // It was on once, and the last the person did was to switch it off.
      final state = AppState()..set('acct_address', 'acct-1');
      me = await device(keys, app: state);
      await (_Switches()..begin(state, me.seat)..switched('netslack', false)).sync();
      await leaves('switched off');
    });

    test('switched off on this phone, it comes back once the person signs in to it on another device again; what was on before the list began brings nothing back', () async {
      final off = AppState()..set(Inbox.offByHandKey('slack'), 'hand');
      var me = await computer(slackService, 'sessions.json', slackOnly, on: false);
      for (final (back, on) in [(false, 0), (false, PluginSync.onBefore), (true, 1700000000000)]) {
        final kept = (await me.curlKept(strict: true))!;
        await me.curlKeep({...kept, 'plugins': {'v': 1, 'list': {if (on > 0) 'netslack': {'on': true, 'at': on}}}});
        final (sync, slack, helper, app, itself) = await phone(slackService, app: off);
        me = itself;
        await sync.pull().timeout(const Duration(seconds: 15));
        expect((slack.enabled, helper.asked), back ? (true, 1) : (false, 0), reason: 'on at $on');
        expect(app.choice(Inbox.offByHandKey('slack'), ''), back ? '' : 'hand');
      }
      // A computer's switch is its own.
      final (sync, slack, helper, _, _) = await phone(slackService, isPhone: false, app: AppState()..set(Inbox.offByHandKey('slack'), 'hand'));
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((slack.enabled, helper.asked), (false, 0));
    });

    test('a second network signed in to on the computer while the phone still sets up the first comes right after it', () async {
      final started = Completer<void>(), goOn = Completer<void>();
      final slackHelper = _Helper(), metaHelper = _Helper(), state = AppState()..set('acct_address', 'acct-1');
      final slack = _Fetchable(slackService, link: () async {
        started.complete();
        await goOn.future; // what it runs on is still being fetched
        return slackHelper.lines;
      }, folder: (Directory('${dir.path}/phone-slack')..createSync()).path);
      final meta = _Fetchable(instagramService, link: () async => metaHelper.lines, folder: (Directory('${dir.path}/phone-instagram')..createSync()).path);
      for (final n in [slack, meta]) {
        n.listStore = state..set('inbox_on_${n.id}', 'off');
      }
      await computer(slackService, 'sessions.json', slackOnly);
      final me = await device(keys, named: 'phone', app: state);
      _Switches().begin(state, me.seat);
      final sync = signIns(me, state, [slack, meta], phone: true);
      final first = sync.pull();
      await started.future.timeout(const Duration(seconds: 10));
      await computer(instagramService, 'session.json', '{"me":"1","cookies":{"sessionid":"s","csrftoken":"c","ds_user_id":"1","mid":"m","ig_did":"i"}}');
      final second = sync.pull(); // told of it, while the first is still under way
      expect(meta.enabled, isFalse);
      goOn.complete();
      await Future.wait([first, second]).timeout(const Duration(seconds: 15));
      expect((slack.state, meta.state, slackHelper.asked, metaHelper.asked), (InboxState.ready, InboxState.ready, 1, 1));
    });

    test('two devices signed in to different networks at one moment: the account keeps both, and what else is written then', () async {
      final (one, first) = await signedIn(keys, slackService, 'sessions.json', '[]', named: 'one');
      final (two, second) = await signedIn(keys, discordService, 'session.json', '{}', named: 'two');
      File('${dir.path}/signed-in-slack/sessions.json').writeAsStringSync(slackOnly);
      File('${dir.path}/signed-in-discord/session.json').writeAsStringSync('{"token":"disc"}');
      one.setProfile(bio: 'theirs');
      first.share('slack', const {'d': 'xoxd-1', 'token': 'xoxc-1'});
      second.share('discord', const {'token': 'disc'});
      await Future.wait([first.pull(), second.pull(), one.syncOwnWords()]).timeout(const Duration(seconds: 15));
      await first.pull();
      await second.pull();
      final kept = (await two.curlKept(strict: true))!;
      expect((kept['entries'] as Map).keys, unorderedEquals(['slack', 'discord']));
      expect('${kept['profile']}', contains('theirs'));
    });

    test('every workspace of Slack\'s comes, one added later too, and one that was removed here does not come back', () async {
      await computer(slackService, 'sessions.json', '[$t1,$t2]');
      final (sync, _, helper, _, me) = await phone(slackService);
      Iterable<Object?> tokens() => helper.signIns.map((c) => c['token']);
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(tokens(), ['xoxc-1', 'xoxc-2']);
      expect(helper.asks.last['agent'], 'Browser/1');

      final kept = (await me.curlKept(strict: true))!;
      final had = SyncedSignIn.read((kept['entries'] as Map)['slack'])!;
      final more = SyncedSignIn(had.cookies, at: had.at + 1, agent: had.agent, others: [...had.others, const SyncedSignIn({'d': 'xoxd-1', 'token': 'xoxc-3'})]);
      await me.curlKeep({...kept, 'entries': {'slack': more.toJson(from: 'Mac')}}, fromRead: true);
      // The second was removed on this phone since: only the third is new.
      await sync.pull().timeout(const Duration(seconds: 15));
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(tokens(), ['xoxc-1', 'xoxc-2', 'xoxc-3']);
    });

    test('a sign-in 0.16.3 kept, without its browser and its other workspaces, is made whole by the computer that made it, at the same time of making', () async {
      const cookies = {'d': 'xoxd-1', 'token': 'xoxc-1'};
      // As 0.16.3 left it: the cookies alone in the account, and on the computer when they were made.
      final old = await device(keys);
      await old.curlKeep({'v': 1, 'entries': {'slack': {'cookies': cookies, 'at': 1000, 'from': 'Mac'}}});
      final app = AppState()
        ..set('curl_mine_slack', '1000')
        ..set('curl_seen_slack', mark(cookies))
        ..set('curl_applied_slack', '1000');
      final me = await computer(slackService, 'sessions.json', '[$t1,$t2]', app: app);
      final whole = entry(await entries(me), 'slack')!;
      expect((whole.at, whole.agent, whole.others.map((o) => o.cookies['token'])).toString(), '(1000, Browser/1, (xoxc-2))');

      final (sync, _, helper, _, onPhone) = await phone(slackService);
      await sync.pull().timeout(const Duration(seconds: 15));
      expect([for (final a in helper.asks) (a['agent'], (a['cookies'] as Map)['token'])], [('Browser/1', 'xoxc-1'), ('Browser/1', 'xoxc-2')]);

      // And a device that holds the same sign-in knowing less of it never takes that away.
      final before = await entries(onPhone);
      final less = AppState()
        ..set('curl_mine_slack', '1000')
        ..set('curl_seen_slack', mark(cookies));
      expect(await entries(await computer(slackService, 'sessions.json', slackOnly, app: less)), before);
    });

    test('the same where the service has renewed its cookies since, but only by the computer that made it', () async {
      const renewed = '[{"team":"T1","token":"xoxc-1","cookies":{"d":"xoxd-renewed"},"agent":"Browser/1"}]';
      final old = await device(keys);
      await old.curlKeep({'v': 1, 'entries': {'slack': {'cookies': {'d': 'xoxd-1', 'token': 'xoxc-1'}, 'at': 1000, 'from': 'Mac'}}});
      // Signed in with what another device made: its own copy stays its own.
      final took = AppState()..set('curl_mine_slack', '1000')..set('curl_took_slack', '1000');
      expect(entry(await entries(await computer(slackService, 'sessions.json', renewed, app: took)), 'slack')!.agent, '');
      final me = await computer(slackService, 'sessions.json', renewed, app: AppState()..set('curl_mine_slack', '1000'));
      final whole = entry(await entries(me), 'slack')!;
      expect((whole.at, whole.agent, whole.cookies['d']), (1000, 'Browser/1', 'xoxd-renewed'));
    });

    test('a device that was signed in with it by 0.16.3, and first notes when only now, takes nothing away; a workspace signed out of with the relay away does go', () async {
      final before = await entries(await computer(slackService, 'sessions.json', '[$t1,$t2]'));
      expect(await entries(await computer(slackService, 'sessions.json', slackOnly)), before);

      final later = '${DateTime.now().millisecondsSinceEpoch + 1000}';
      final me = await computer(slackService, 'sessions.json', '[$t1]',
          app: AppState()..set('curl_mine_slack', later)..set('curl_seen_slack', mark({'d': 'xoxd-1', 'token': 'xoxc-1'}))..set('curl_due_slack', later));
      expect(entry(await entries(me), 'slack')!.others, isEmpty);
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
      final one = (await sync.entryOf('twitter'))!;
      expect(await x.signInSynced(one, passcode: '1234'), isTrue);
      sync.took('twitter', one);
      expect(helper.asks.single, {'cookies': {'auth_token': 'a', 'ct0': 'c'}, 'passcode': '1234', 'agent': 'Browser/1'});
      expect((x.state, x.waitsForPasscode), (InboxState.ready, false));
      await sync.pull().timeout(const Duration(seconds: 15));
      expect((await me.curlKept(strict: true)).toString(), isNot(contains('1234')));
      await x.signOut();
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(x.waitsForPasscode, isFalse, reason: 'signed out of here: not asked for again');
    });

    test('a paired computer without the words hands its own across the link, and the phone keeps it for the account', () async {
      final (sync, slack, helper, _, me) = await phone(slackService);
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
      File('${dir.path}/phone-slack/sessions.json').writeAsStringSync('[$t1]');
      await sync.pull().timeout(const Duration(seconds: 15));
      expect(entry(await entries(me), 'slack')!.at, 5);
    });
  });

  test('a sign-in a device already holds is kept for the account at the next pull, and another device signs in with it; a newer one kept from elsewhere is left alone', () async {
    final keys = NetKeys.generate();
    // The phone was signed in to Discord before sign-ins were shared: only its helper's session.json holds the token.
    final (phone, _) = await signedIn(keys, discordService, 'session.json', '{"me":"1","token":"phone-token"}');
    expect(entry(await entries(phone), 'discord')!.cookies, {'token': 'phone-token'});

    // The desktop, signed out, takes it at its own pull.
    final state = AppState()..set('inbox_on_discord', 'on'), helper = _Helper();
    final discord = AccountHelper(discordService, link: () async => helper.lines, folder: (Directory('${dir.path}/desk')..createSync()).path)..listStore = state;
    await discord.start(state);
    await _until(() => discord.state == InboxState.signedOut);
    final desk = await device(keys, app: state);
    await signIns(desk, state, [discord]).pull().timeout(const Duration(seconds: 15));
    expect(helper.signIns, [{'token': 'phone-token'}]);
    expect(discord.state, InboxState.ready);

    // Another device signs in afresh and keeps its newer token: this one's older sign-in does not write over it.
    final again = await device(keys);
    await again.curlKeep({
      ...?await again.curlKept(strict: true),
      'entries': {
        'discord': {'cookies': {'token': 'newer-token'}, 'at': DateTime.now().millisecondsSinceEpoch, 'from': 'Laptop'},
      },
    });
    // This device signed in to it before then (its time known): the other's later sign-in stands.
    final (older, _) = await signedIn(keys, discordService, 'session.json', '{"me":"1","token":"phone-token"}', app: AppState()..set('curl_mine_discord', '1000')..set('curl_seen_discord', ''));
    expect(entry(await entries(older), 'discord')!.cookies, {'token': 'newer-token'});
  });

  test('a service signed out of is no longer kept for the account; a device still signed in does not put it back, a new sign-in does', () async {
    final keys = NetKeys.generate();
    final first = await device(keys);
    await first.curlKeep({
      'v': 1,
      'plugins': {'kept': true},
      'entries': {
        'discord': {'cookies': {'token': 'old-token'}, 'at': 1000, 'from': 'Phone'},
        'slack': {'cookies': {'d': 'dee', 'token': 'xoxc'}, 'at': 5, 'from': 'Chrome'},
      },
    });

    // Signed out on one device: gone from the relay's copy, the rest of it as it was.
    final state = AppState(), one = await device(keys, app: state);
    one.curlNow = () => DateTime.fromMillisecondsSinceEpoch(2000);
    final out = signIns(one, state, [AccountHelper(discordService, link: () async => _Helper().lines, folder: dir.path)])..unshare('discord');
    await out.pull().timeout(const Duration(seconds: 10));
    final kept = (await one.curlKept(strict: true))!;
    expect((kept['entries'] as Map)['discord'], {'gone': 2000});
    expect((kept['entries'] as Map)['slack'], isNotNull);
    expect(kept['plugins'], {'kept': true});

    // Another, signed in since before: it stays signed in, and the account is not given it back.
    final (two, _) = await signedIn(keys, discordService, 'session.json', '{"token":"old-token"}',
        app: AppState()..set('curl_mine_discord', '1000')..set('curl_seen_discord', mark({'token': 'old-token'})));
    expect((await entries(two))['discord'], {'gone': 2000});

    // Signed in again: kept, and a removal that waited for the relay does not take it.
    final (three, again) = await signedIn(keys, discordService, 'session.json', '{"token":"new-token"}', app: AppState()..set('curl_gone', 'discord:3000'));
    again.share('discord', {'token': 'new-token'});
    await again.pull().timeout(const Duration(seconds: 10));
    expect(entry(await entries(three), 'discord')!.cookies, {'token': 'new-token'});

    // Signed out while the relay was away: done at the next pull.
    final late = AppState()..set('curl_gone', 'slack:9');
    final (four, _) = await signedIn(keys, discordService, 'session.json', '{"token":"new-token"}', app: late);
    expect((await entries(four))['slack'], {'gone': 9});
    expect(late.choice('curl_gone', ''), '');
  });

  // The second audit of the bridges, 2026-12-12: the account went on keeping the old token, and never had the new one.
  test('signed out and in again while the relay is away: the new sign-in takes the old one\'s place once it is back', () async {
    final keys = NetKeys.generate(), t0 = DateTime.now().millisecondsSinceEpoch - 60000;
    final first = await device(keys);
    await first.curlKeep({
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
      ..set('curl_seen_discord', mark({'token': 'old-token'}));
    final away = ValueNotifier(true);
    final me = await device(keys, app: app, away: away);
    final sync = signIns(me, app, [n])..unshare('discord');
    await sync.pull().timeout(const Duration(seconds: 30));
    sync.share('discord', {'token': 'new-token'});
    await sync.pull().timeout(const Duration(seconds: 30));
    expect(app.choice('curl_gone', ''), startsWith('discord:'), reason: 'the old one is still to be removed');
    away.value = false;
    await sync.pull().timeout(const Duration(seconds: 10));
    expect(entry(await entries(me), 'discord')!.cookies, {'token': 'new-token'});
    expect(app.choice('curl_gone', ''), '');
  });

  test('a phone hands its paired computer the sign-ins it holds and those the account keeps', () async {
    final keys = NetKeys.generate(), first = await device(keys);
    await first.curlKeep({
      'v': 1,
      'entries': {
        'slack': {'cookies': {'d': 'dee', 'token': 'xoxc'}, 'at': 5, 'from': 'Chrome'},
      },
    });
    final (_, sync) = await signedIn(keys, discordService, 'session.json', '{"token":"phone-token"}');
    final handed = ((await sync.forComputer(const {}))['entries'] as Map).cast<String, Object?>();
    expect(entry(handed, 'discord')!.cookies, {'token': 'phone-token'});
    expect(entry(handed, 'slack')!.cookies, {'d': 'dee', 'token': 'xoxc'});
  });

  /// A device on Discord's sign-in, and what the account keeps of it, made [at].
  Future<({Me me, CurlSync sync, AccountHelper discord, _Helper helper, AppState app})> signedOut(NetKeys keys, String token, int at, {AppState? app, bool settled = false}) async {
    final state = (app ?? AppState())..set('inbox_on_discord', 'on'), helper = _Helper();
    final me = await device(keys, app: state);
    await keepDiscord(me, token, at);
    final n = AccountHelper(discordService, link: () async => helper.lines, folder: Directory.systemTemp.createTempSync('discord').path)..listStore = state;
    addTearDown(() => Directory(n.folder!).deleteSync(recursive: true));
    await n.start(state);
    await _until(() => n.state == InboxState.signedOut);
    if (settled) state.set('inbox_on_discord', 'off');
    return (me: me, sync: signIns(me, state, [n]), discord: n, helper: helper, app: state);
  }

  test('a device signed out of a synced sign-in stays out, the same cookies are never tried twice, and a network switched off stays off', () async {
    final it = await signedOut(NetKeys.generate(), 'old-token', 0);
    await it.sync.pull();
    expect(it.helper.signIns.length, 1, reason: 'an entry kept with no time is still signed in once');
    await it.discord.signOut();
    expect(it.discord.state, InboxState.signedOut);
    await it.sync.pull();
    await it.sync.pull();
    expect(it.helper.signIns.length, 1, reason: 'signed out here: the same cookies are not signed in again');

    // A sign-in made since, elsewhere, is taken; unless the network is switched off here.
    it.app
      ..set('inbox_on_discord', 'off')
      ..set(Inbox.offByHandKey('discord'), 'hand');
    await keepDiscord(it.me, 'new-token', DateTime.now().millisecondsSinceEpoch);
    await it.sync.pull();
    expect(it.helper.signIns.length, 1, reason: 'switched off here');
    it.app
      ..set('inbox_on_discord', 'on')
      ..set(Inbox.offByHandKey('discord'), '');
    await it.sync.pull();
    expect(it.helper.signIns.last, {'token': 'new-token'});
  });

  // Matt, 2026-11-28 (GMFB-69): "I'm logged into discord on my phone and other accounts but it's not logging me in on
  // my desktop account". A device settles every network it finds no session of off at its first start, and the sync
  // took that for the person's own switch.
  test('Discord settled off by the app itself is signed in with what the account keeps; switched off by the person on another device it is not', () async {
    // As the first start leaves it (Inbox._startOne): off, and nobody pressed anything.
    final it = await signedOut(NetKeys.generate(), 'phone-token', DateTime.now().millisecondsSinceEpoch, app: AppState()..set('acct_address', 'acct-1'), settled: true);
    final switches = _Switches()..begin(it.app, it.me.seat);
    Future<void> elsewhere(bool on, int at) async {
      await it.me.curlKeep({...?await it.me.curlKept(strict: true), 'plugins': {'v': 1, 'list': {'netdiscord': {'on': on, 'at': at}}}});
      await switches.sync();
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    await elsewhere(false, now);
    await it.sync.pull();
    expect(it.helper.signIns, isEmpty, reason: 'switched off by the person on another device: left off');
    await elsewhere(true, now + 1);
    await it.sync.pull();
    expect(it.helper.signIns, [{'token': 'phone-token'}], reason: 'off only because the app settled it: signed in');
  });

  test('a sign-in that comes while a code is up to be scanned is left alone, and used once the person has left the code', () async {
    final it = await signedOut(NetKeys.generate(), 'phone-token', DateTime.now().millisecondsSinceEpoch);
    unawaited(it.discord.beginCode());
    expect(it.discord.state, InboxState.signingIn);
    await it.sync.pull();
    expect(it.helper.signIns, isEmpty);
    it.discord.endCode();
    await it.sync.pull();
    expect(it.helper.signIns, [{'token': 'phone-token'}]);
  });

  // One try was all a synced sign-in ever got on a device:
  // a failure that had nothing to do with the cookies (no connection that moment) left it at Sign in for good.
  test('a synced sign-in that fails is tried again later, a few times; one a build before this left marked as tried without signing in is tried too', () async {
    final keys = NetKeys.generate(), at = DateTime.now().millisecondsSinceEpoch;
    final it = await signedOut(keys, 'phone-token', at);
    var clock = at;
    it.me.curlNow = () => DateTime.fromMillisecondsSinceEpoch(clock);
    it.helper.refuse = 'no connection';
    await it.sync.pull();
    expect(it.helper.asked, 1, reason: 'tried once');
    expect(it.discord.state, InboxState.signedOut);
    await it.sync.pull();
    expect(it.helper.asked, 1, reason: 'not again at once');
    clock += const Duration(minutes: 6).inMilliseconds;
    await it.sync.pull();
    expect(it.helper.asked, 2, reason: 'again after a few minutes');
    // And it works this time.
    it.helper.refuse = null;
    clock += const Duration(minutes: 31).inMilliseconds;
    await it.sync.pull();
    expect(it.helper.signIns, [{'token': 'phone-token'}]);
    expect(it.discord.state, InboxState.ready);

    // Refused every time: five tries, then no more.
    await it.discord.signOut();
    await keepDiscord(it.me, 'dead-token', clock);
    it.helper.refuse = 'Discord turned that token away';
    final before = it.helper.asked;
    for (var i = 0; i < 12; i++) {
      await it.sync.pull();
      clock += const Duration(days: 1).inMilliseconds;
    }
    expect(it.helper.asked - before, 5, reason: 'five tries of one sign-in in all');

    // What a build before this left: the cookies marked tried, and never applied, because the try failed.
    final old = await signedOut(keys, 'phone-token', at, app: AppState()..set('curl_tried_discord', mark({'token': 'phone-token'})));
    await old.sync.pull();
    expect(old.helper.signIns, [{'token': 'phone-token'}], reason: 'marked tried by an older build, never signed in: tried again');
  });
}
