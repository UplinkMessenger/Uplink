// What a paired phone hands its computer as they connect (watchDeskHandover in lib/desktop/main.dart): who the person
// is, once, and after that only friends and the account's copies, not on every reconnect. A failure can be tried again.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/own_calls.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/handover.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/switchboard.dart' show Received;
import 'package:ghost_messaging/work/work.dart';
import 'package:ghost_messaging/work/work_sync.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/sms.dart';

class _Link extends PhoneLink {
  _Link(DeskStore store) : super(store: store, name: 'Desktop');

  void connectedBy(String? via) {
    shownVia = via;
    notifyListeners();
  }
}

class _Phone extends LinkCalls {
  _Phone(super.link, super.store);

  final methods = <Map>[];
  final secrets = <String, String>{};
  final answer = <String, Object?>{};
  bool supported = true;
  bool failed = false;
  Completer<void>? delay;

  @override
  Set<String> get caps => {if (supported) 'handover'};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'secretRead') return secrets[arguments['name']] as T?;
    if (method == 'secretKeep') {
      secrets[arguments['name'] as String] = arguments['value'] as String;
      return null;
    }
    if (method != 'handover') return null;
    methods.add((arguments as Map)['what'] as Map);
    await delay?.future;
    if (failed) throw Exception('Phone busy');
    return answer as T;
  }
}

class _ConversationEvents extends Fake implements Friends {
  final events = <String>[];
  @override
  void nowOfAccount() => events.add('account');
  @override
  void catchUpAgain() => events.add('new friends');
}

class _Roster extends Fake implements Buddies {
  @override
  Map<String, int> get gone => const {};

  /// The computer's own calls, where the list is kept.
  late final DeskOwnCalls own;
  @override
  Future<int> join(String list, {Map<String, int> gone = const {}}) async {
    final both = {for (final b in [...jsonDecode(own.buddyJson) as List, ...jsonDecode(list) as List]) (b as Map)['i']: b};
    await own.invokeMethod<Object>('buddiesKeep', {'json': jsonEncode([...both.values]), 'quiet': true});
    return both.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _Link link;
  late _Phone phone;
  late AppState app;
  late SmsCalls previous;
  late Completer<void> restarted;
  VoidCallback? stop;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('uplink-test-desk-');
    final store = DeskStore(dir, keychain: false);
    link = _Link(store);
    phone = _Phone(link, store);
    previous = Sms.calls;
    Sms.calls = phone;
    app = AppState();
    restarted = Completer<void>();
    DeskHandover.state.value = (phase: 'waiting', problem: null);
  });
  tearDown(() {
    stop?.call();
    stop = null;
    link.dispose();
    Sms.calls = previous;
    dir.deleteSync(recursive: true);
  });

  void monitor([DeskOwnCalls? own]) {
    stop = watchDeskHandover(link, phone, own, dir, false, app, relaunch: () async => restarted.complete());
  }

  test('the inbox waits for local adapters and syncs once on a later reconnect', () async {
    final ready = Completer<void>();
    final seen = <String?>[];
    final first = syncDesktopInbox(link, ready.future, () async => seen.add(link.via));
    link.connectedBy('local');
    link.connectedBy(null);
    link.connectedBy('relay');
    expect(seen, isEmpty);
    ready.complete();
    await first;
    expect(seen, ['relay']);
    link.connectedBy('local');
    expect(seen, ['relay']);
    link.connectedBy(null);
    link.connectedBy('local');
    expect(seen, ['relay', 'local']);
  });

  test('a failed inbox startup or sync leaves the next connection able to retry', () async {
    var attempts = 0;
    final ready = Completer<void>();
    final first = syncDesktopInbox(link, ready.future, () async {
      if (++attempts == 1) throw StateError('offline');
    });
    ready.completeError(StateError('adapter unavailable'));
    await first;
    expect(attempts, 0);
    link.connectedBy('relay');
    await Future<void>.delayed(Duration.zero);
    expect(attempts, 1);
    link.connectedBy(null);
    link.connectedBy('local');
    await Future<void>.delayed(Duration.zero);
    expect(attempts, 2);
  });

  test('a link already online at startup starts handover without waiting for a reconnect', () async {
    link.connectedBy('local');
    monitor();
    await Future<void>.delayed(Duration.zero);
    expect(phone.methods, hasLength(1));
    expect(DeskHandover.state.value.phase, 'failed');
    expect(DeskOwnCalls.adoptedIn(dir), isFalse);
    expect(restarted.isCompleted, isFalse);
  });

  test('a capability response after connection wakes handover once, and unrelated SMS events are ignored', () async {
    phone.supported = false;
    monitor();
    link.connectedBy('relay');
    expect(DeskHandover.state.value.phase, 'old');
    expect(phone.methods, isEmpty);
    phone.supported = true;
    Sms.instance.changes.add(-1);
    await Future<void>.delayed(Duration.zero);
    Sms.instance.changes.add(44);
    await Future<void>.delayed(Duration.zero);
    expect(phone.methods, hasLength(1));
    expect(DeskHandover.state.value.phase, 'failed');
  });

  test('a failed request can be retried, and overlapping updates never duplicate a transfer', () async {
    monitor();
    DeskHandover.retry!();
    expect(DeskHandover.state.value.phase, 'waiting');
    phone.failed = true;
    link.connectedBy('relay');
    await Future<void>.delayed(Duration.zero);
    expect(DeskHandover.state.value, (phase: 'failed', problem: 'Phone busy'));
    phone.failed = false;
    phone.delay = Completer<void>();
    DeskHandover.retry!();
    DeskHandover.retry!();
    link.connectedBy('local');
    expect(DeskHandover.state.value.phase, 'asking');
    expect(phone.methods, hasLength(2));
    phone.delay!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(DeskHandover.state.value.problem, contains("didn't hand over"));
    expect(DeskOwnCalls.adoptedIn(dir), isFalse);
    expect(restarted.isCompleted, isFalse);
  });

  test('a successful initial exchange persists the account and profile before relaunch', () async {
    app.keep('me_from_phone', '{');
    phone.answer.addAll({
      'scalar': NetCrypto.hex(NetKeys.generate().scalar),
      'buddies': '[]',
      'account': {'a': 'local-fixture', 'u': 'reader'},
      'me': {'u': 'reader', 'n': 'Reader', 'b': 'Local profile'},
    });
    monitor();
    link.connectedBy('local');
    await restarted.future.timeout(const Duration(seconds: 5));
    expect(DeskOwnCalls.adoptedIn(dir), isTrue);
    expect(app.choice(Account.desktopSyncKey, ''), 'account');
    expect(jsonDecode(app.choice('me_from_phone', '')), {'me_username': 'reader', 'me_display': 'Reader', 'me_bio': 'Local profile'});
    expect(DeskHandover.state.value.phase, 'done');
  });

  test('an adopted desktop opens Work with its phone key and clears the vault on phone sign-out', () async {
    const owner = 'work-demo';
    final net = Net.instance;
    final previousId = net.id;
    net.id = 'fixture-phone';
    final own = DeskOwnCalls(phone, dir, keychain: false);
    Sms.calls = own;
    addTearDown(() async {
      await Work.leave(owner);
      net.forgetMine();
      net.id = previousId;
    });
    own.takePhoneAccount({'a': owner});
    final secret = 'ad' * 32;
    await Sms.instance.secretKeep(Me.mineSecret, secret);
    await net.rereadMine();
    final peer = (await net.mine())!;
    final desk = WorkSync.startApp(app)!;
    await desk.refresh();
    expect(WorkSync.address(app), owner);
    expect(desk.ready, isTrue);
    final copy = core.workShare(
      owner: owner, mine: core.accountMineCopy(secret)!, previous: '', incoming: '',
      kept: '[{"service":"sentry","id":"one","name":"Demo","token":"demo-only"}]',
    )!;
    await desk.received(Received(peer, Envelope(kind: WorkSync.kind, body: {'copy': copy.lines}), 'hub'));
    expect(Work.forUser(owner).accounts.single.token, 'demo-only');
    final slot = Work.vaultKey(owner);
    expect(await Sms.instance.secretRead(slot), contains('demo-only'));
    expect(phone.secrets, isEmpty);
    await WorkSync.phoneChanged(app, same: true, cleared: true, keyed: false);
    expect(WorkSync.address(app), isEmpty);
    expect(desk.ready, isFalse);
    expect(await Sms.instance.secretRead(slot) ?? '', isEmpty);
  });

  test('a matching phone can add and revoke account copies without replacing edited profile fields', () async {
    final net = Net.instance;
    final previousId = net.id;
    final events = _ConversationEvents();
    final roster = _Roster();
    Friends.instance = events;
    Buddies.instance = roster;
    const id = 'fixture-phone';
    net.id = id;
    addTearDown(() {
      net.forgetMine();
      net.id = previousId;
      Friends.instance = null;
      Buddies.instance = null;
    });
    final own = roster.own = DeskOwnCalls(phone, dir, keychain: false);
    app
      ..keep('me_display', 'Local display name')
      ..keep('me_from_phone', jsonEncode({'me_bio': 'Old bio'}));
    final accountCopy = 'ab' * 32;
    final lists = '12' * 32;
    final profile = MemoryMeStore();
    await Me.instance.start(profile, ValueNotifier(0), () => null);
    addTearDown(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
    phone.answer.addAll({
      'account': {'a': 'local-fixture', 'm': accountCopy, 'l': lists},
      'me': {'id': id, 'u': 'reader', 'n': 'Old display name', 'b': 'Old bio'},
      'buddies': jsonEncode([const Buddy(id: 'one', key: 'fixture', username: 'alex').toJson()]),
    });
    monitor(own);
    link.connectedBy('local');
    await Future<void>.delayed(Duration.zero);
    expect((app.choice('me_username', ''), app.choice('me_display', ''), app.choice('me_bio', '')), ('reader', 'Local display name', ''));
    expect(phone.secrets[Me.mineSecret], accountCopy);
    expect(profile.kept['kept_key'], lists);
    expect(net.byId(id), isNotNull);
    expect(events.events, ['account']);
    phone.answer['buddies'] = jsonEncode([const Buddy(id: 'two', key: 'fixture', username: 'blair').toJson()]);
    DeskHandover.retry!();
    await Future<void>.delayed(Duration.zero);
    expect(events.events, ['account', 'new friends']);
    expect(jsonDecode(own.buddyJson), hasLength(2));
    phone.answer['account'] = <String, Object?>{};
    DeskHandover.retry!();
    await Future<void>.delayed(Duration.zero);
    expect(phone.secrets[Me.mineSecret], isEmpty);
    expect(net.byId(id), isNull);
    expect(own.phoneAccount, isNull);
    expect(events.events, ['account', 'new friends']);
    expect(restarted.isCompleted, isFalse);
  });

  test('an adopted identity exchanges only friends, throttles reconnects and allows explicit refresh', () async {
    final own = DeskOwnCalls(phone, dir, keychain: false);
    phone.answer.addAll({
      'buddies': '[]',
      'account': {'a': 'local-fixture', 'u': 'reader'},
    });
    monitor(own);
    link.connectedBy('local');
    await Future<void>.delayed(Duration.zero);
    expect(phone.methods.single['only'], 'buddies');
    expect(own.phoneAccount?.username, 'reader');
    link.connectedBy(null);
    link.connectedBy('relay');
    await Future<void>.delayed(Duration.zero);
    expect(phone.methods, hasLength(1));
    DeskHandover.retry!();
    await Future<void>.delayed(Duration.zero);
    expect(phone.methods, hasLength(2));
    stop!();
    stop = null;
    expect(DeskHandover.retry, isNull);
    link.connectedBy('local');
    expect(phone.methods, hasLength(2));
  });
}
