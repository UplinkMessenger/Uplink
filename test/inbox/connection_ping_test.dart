// Each network asked whether its service still answers, saying so by itself, and begun afresh (lib/inbox/connection_check.dart).
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/connection_check.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/inbox/helper_watch.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/matrix.dart';
import 'package:ghost_messaging/inbox/office_bridge.dart';
import 'package:ghost_messaging/inbox/office_wire.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';

import 'inbox_telegram_test.dart' show FakeTd;
import 'map_helper.dart';

/// A helper that is signed in, and answers `ping` with [answer]; null where it is from before it knew how.
class _Helper with MapHelper {
  _Helper({this.connected = false});
  bool connected, closed = false;

  /// What it is asked and leaves unanswered, and what its end waits for.
  Set<String> leaves = const {};
  Completer<void>? ends;
  Map<String, Object?>? answer = {'linked': true, 'connected': true, 'answered': true, 'heard': 1798200000000, 'ms': 30};
  final asked = <Map<String, Object?>>[];
  final _out = StreamController<Map<String, Object?>>.broadcast();

  void event(Map<String, Object?> e) => _out.add(e);
  Iterable<Map<String, Object?>> get pings => asked.where((l) => l['op'] == 'ping');

  @override
  Stream<Map<String, Object?>> get heard => _out.stream;
  @override
  void say(Map<String, Object?> line) {
    asked.add(line);
    if (leaves.contains(line['op'])) return;
    final r = switch (line['op']) {
      'status' => {'linked': true, 'logged_in': true, 'connected': connected, 'number': '+15550100', 'name': 'Matt', 'handle': 'matt', 'user_id': '@matt:x'},
      'ping' => answer,
      _ => null,
    };
    scheduleMicrotask(() {
      if (_out.isClosed) return;
      _out.add(line['op'] == 'ping' && r == null ? {'id': line['id'], 'ok': false, 'error': 'the Slack helper does not know "ping"'} : {'id': line['id'], 'ok': true, 'result': r});
    });
  }

  @override
  Future<void> close() async {
    closed = true;
    await ends?.future;
  }
}

Future<void> _until(bool Function() done, {String? reason}) async {
  for (var i = 0; i < 1500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: reason);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late HelperStore store;
  late ConnectionCheck before;
  late List<_Helper> made;
  late bool connected;
  ConnectionCheck checks() => ConnectionCheck.instance;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    dir = Directory.systemTemp.createTempSync('connection_ping');
    store = HelperStore.instance;
    HelperStore.instance = HelperStore(root: Directory('${dir.path}/helpers'));
    before = ConnectionCheck.instance;
    ConnectionCheck.instance = ConnectionCheck(online: () async => true);
    HelperWatch.wait = (_) => const Duration(milliseconds: 5);
    made = [];
    connected = false;
  });
  tearDown(() {
    checks().dispose();
    ConnectionCheck.instance = before;
    HelperStore.instance = store;
    HelperWatch.wait = HelperWatch.defaultWait;
    dir.deleteSync(recursive: true);
  });

  Future<_Helper> link() async {
    final h = _Helper(connected: connected);
    made.add(h);
    return h;
  }

  final networks = <String, InboxNetwork Function()>{
    'Discord': () => AccountHelper(discordService, link: () async => (await link()).lines, folder: dir.path),
    'Signal': () => Signal(link: () async => (await link()).lines, folder: dir.path),
    'WhatsApp': () => WhatsApp(link: () async => (await link()).lines, folder: dir.path),
    'Matrix': () => Matrix(link: () async => (await link()).lines, folder: dir.path),
  };
  for (final MapEntry(key: name, value: make) in networks.entries) {
    group(name, () {
      Future<InboxNetwork> started() async {
        final n = make();
        addTearDown(n.dispose);
        await n.start(AppState()..set('inbox_on_${n.id}', 'on'));
        await _until(() => n.state == InboxState.ready);
        // What it asks as it is found signed in, answered.
        await pumpEventQueue();
        return n;
      }

      test('its helper is asked, and what it says is taken', () async {
        final n = await started();
        expect(n.canPing, isTrue);
        final a = (await n.ping(now: true))!;
        expect([a.connected, a.answered, a.took], [true, true, const Duration(milliseconds: 30)]);
        expect(made.single.pings.single['now'], isTrue);
        made.single.answer = {'linked': true, 'connected': false, 'answered': false};
        expect((await n.ping())!.connected, isFalse);
        expect(made.single.pings.last.containsKey('now'), isFalse);
      });

      test('a helper from before it knew how says whether it is connected', () async {
        final n = await started();
        made.single
          ..answer = null
          ..connected = true;
        expect((await n.ping())!.connected, isTrue);
        made.single.connected = false;
        expect((await n.ping())!.connected, isFalse);
      });

      test('it says by itself as its connection comes and goes', () async {
        final n = await started();
        expect(checks().stateOf(n), LinkState.connecting);
        made.single.event({'ev': 'connected'});
        await _until(() => checks().stateOf(n) == LinkState.up);
        made.single.event({'ev': 'disconnected'});
        await _until(() => checks().stateOf(n) == LinkState.lost);
      });

      test('connected before anyone listened', () async {
        connected = true;
        expect(checks().stateOf(await started()), LinkState.up);
      });

      test('begun afresh, its helper is ended and another started, the network signed in all the while', () async {
        connected = true;
        final n = await started();
        final seen = <InboxState>{};
        n.addListener(() => seen.add(n.state));
        expect(await n.reconnect(), isTrue);
        expect(made.single.closed, isTrue);
        expect(checks().stateOf(n), LinkState.lost);
        await _until(() => made.length == 2);
        await _until(() => checks().stateOf(n) == LinkState.up);
        expect(seen, {InboxState.ready});
      });

      test('not begun afresh with a message on its way, which would be lost', () async {
        final n = await started();
        made.single.leaves = {'send', 'ping'};
        final sent = n.send('c1', 'hello');
        await _until(() => made.single.asked.any((l) => l['op'] == 'send'));
        expect(await n.reconnect(), isFalse);
        expect(made.single.closed, isFalse);
        made.single.event({'id': made.single.asked.firstWhere((l) => l['op'] == 'send')['id'], 'ok': true, 'result': {'id': 'm1'}});
        await sent;
        // A question that only looks is nothing to wait for.
        final asked = n.ping().then<Object?>((a) => a, onError: (Object e) => e);
        await _until(() => made.single.pings.isNotEmpty);
        await pumpEventQueue();
        expect(await n.reconnect(), isTrue);
        expect(await asked, isNull);
      });

      test('the next helper waits for the one before to have ended', () async {
        final n = await started();
        final ends = made.single.ends = Completer<void>();
        final begun = n.reconnect();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(made, hasLength(1));
        ends.complete();
        await begun;
        await _until(() => made.length == 2);
      });
    });
  }

  test('Discord is not begun afresh under a voice call', () async {
    final n = networks['Discord']!() as AccountHelper;
    addTearDown(n.dispose);
    await n.start(AppState()..set('inbox_on_${n.id}', 'on'));
    await _until(() => n.state == InboxState.ready);
    await pumpEventQueue();
    final call = n.voiceEvents.listen((_) {});
    expect(await n.reconnect(), isFalse);
    expect(made.single.closed, isFalse);
    await call.cancel();
    await n.reconnect();
    expect(made.single.closed, isTrue);
  });

  test('Telegram: TDLib\'s own word on its connection, a timed question, and every connection opened anew', () async {
    final td = FakeTd();
    final tg = Telegram(apiId: 1, apiHash: 'test', link: () async => td.lines);
    addTearDown(tg.dispose);
    td.answer = (r) => r['@type'] == 'pingProxy' ? {'@type': 'seconds', 'seconds': 0.042} : {'@type': 'ok'};
    void connection(String s) => td.say({'@type': 'updateConnectionState', 'state': {'@type': s}});
    await tg.start(AppState());
    await tg.begin();
    // Said before TDLib says that it is signed in, and taken once it is.
    connection('connectionStateReady');
    td.auth('authorizationStateReady');
    await _until(() => tg.state == InboxState.ready);
    expect(checks().stateOf(tg), LinkState.up);
    connection('connectionStateConnecting');
    await _until(() => checks().stateOf(tg) == LinkState.lost);
    connection('connectionStateUpdating');
    await _until(() => checks().stateOf(tg) == LinkState.up);
    final a = (await tg.ping())!;
    expect([a.connected, a.answered, a.took], [true, true, const Duration(milliseconds: 42)]);
    expect(a.heard, isNotNull);
    td.answer = (r) => {'@type': 'error', 'code': 400, 'message': 'Timeout'};
    final none = (await tg.ping())!;
    expect([none.connected, none.answered, none.took], [true, false, null]);
    await tg.afterSleep();
    expect(td.sent.last, allOf(containsPair('@type', 'setNetworkType'), containsPair('type', {'@type': 'networkTypeOther'})));
    await tg.signOut();
    expect(checks().stateOf(tg), LinkState.none);
  });

  group('Teams', () {
    /// An adapter in its place: signed in with one chat, and it ends when asked for a chat named "end". Each start is
    /// written down.
    Future<(TeamsBridge, AppState, int Function())> adapter() async {
      final starts = File('${dir.path}/starts')..writeAsStringSync('');
      final script = File('${dir.path}/adapter.sh')
        ..writeAsStringSync('''#!/bin/sh
echo start >> '${starts.path}'
while read -r line; do
  id=\$(printf '%s' "\$line" | sed 's/.*"id":\\([0-9]*\\).*/\\1/')
  case "\$line" in
    *'"op":"start"'*) echo '{"state":"ready","step":"none","account":"Matt","identity":"me","error":null,"chats":[]}'; echo "{\\"reply\\":\$id,\\"result\\":${OfficeWire.version}}" ;;
    *'"chat":"end"'*) exit 1 ;;
    *'"chat":"fail"'*) echo "{\\"reply\\":\$id,\\"failed\\":true}" ;;
    *'"chat":"hang"'*) while read -r line; do :; done ;;
    *'"chat":"bad"'*) echo '{"state":"ready","step":"none","account":"Matt","identity":"me","error":"Teams took too long"}'; echo "{\\"reply\\":\$id,\\"result\\":null}" ;;
    *) echo "{\\"reply\\":\$id,\\"result\\":null}" ;;
  esac
done
''');
      final bytes = script.readAsBytesSync();
      HelperStore.instance = HelperStore(
        root: Directory('${dir.path}/adapters'),
        platform: 'test',
        pins: {'test/teams': HelperPin(file: 'teams-sidecar', version: 'test', bytes: bytes.length, sha256: '${sha256.convert(bytes)}')},
        fetch: (url, path, {most, required got, required stop}) async {
          await File(path).parent.create(recursive: true);
          await script.copy('$path.part');
        },
      );
      final n = TeamsBridge(clientId: 'local-test');
      addTearDown(n.dispose);
      final app = AppState()
        ..set('inbox_on_teams', 'on')
        ..set('teams_session', 'kept');
      await HelperStore.instance.ensure('teams');
      await n.start(app);
      expect(n.state, InboxState.ready, reason: n.error);
      return (n, app, () => starts.readAsLinesSync().length);
    }

    test('an adapter that stops is started again, where it is on and was signed in to', () async {
      final (n, app, starts) = await adapter();
      expect(starts(), 1);
      await n.load('end');
      await _until(() => starts() == 2);
      await _until(() => n.state == InboxState.ready);
      expect(n.error, isNull);
      // Switched off as it ends: left ended.
      app.set('inbox_on_teams', 'off');
      await n.load('end');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(starts(), 2);
      expect(n.state, InboxState.unavailable);
    });

    test('let go of while it waits to start again, it is not', () async {
      final (n, _, starts) = await adapter();
      HelperWatch.wait = (_) => const Duration(milliseconds: 100);
      await n.load('end');
      await _until(() => n.state == InboxState.unavailable);
      n.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(starts(), 1);
    });

    test('one question that fails is not the service failing, and is over with the next', () async {
      final (n, _, _) = await adapter();
      await n.load('fail');
      expect(n.error, contains('Could not complete'));
      expect((await n.ping())!.answered, isTrue);
      expect(n.error, isNull);
      // What the adapter says of the service itself stays until it says otherwise.
      await n.load('bad');
      await n.load('fail');
      await n.ping();
      expect(n.error, 'Teams took too long');
    });

    test('one that no longer hears is ended, and started again', () async {
      final (n, _, starts) = await adapter();
      OfficeBridge.hangs = const Duration(milliseconds: 200);
      addTearDown(() => OfficeBridge.hangs = const Duration(seconds: 20));
      unawaited(n.load('hang'));
      await expectLater(n.ping(), throwsStateError);
      expect(n.state, InboxState.unavailable);
      OfficeBridge.hangs = const Duration(seconds: 20);
      await _until(() => starts() == 2);
      await _until(() => n.state == InboxState.ready);
      expect((await n.ping())!.answered, isTrue);
    });

    test('asked to start twice at once it starts once, and let go of meanwhile not at all', () async {
      final (n, app, starts) = await adapter();
      n.disconnect();
      await Future.wait([n.start(app), n.start(app)]);
      expect(starts(), 2);
      n.disconnect();
      final late = n.start(app);
      n.disconnect();
      await late;
      expect(n.state, InboxState.unavailable);
      // And asked for again straight away, it is there.
      final before = n.start(app);
      n.disconnect();
      await n.start(app);
      await before;
      expect(n.state, InboxState.ready);
    });

    test('what its last question came to is its answer', () async {
      final (n, _, _) = await adapter();
      expect([(await n.ping())!.connected, (await n.ping())!.answered], [true, true]);
      await n.load('bad');
      expect([(await n.ping())!.connected, (await n.ping())!.answered], [true, false]);
      n.disconnect();
      await expectLater(n.ping(), throwsStateError);
    });
  }, skip: Platform.isWindows);
}
