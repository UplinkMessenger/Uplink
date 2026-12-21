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
import 'package:ghost_messaging/friends/handover.dart';
import 'package:ghost_messaging/net/crypto.dart';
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
  final answer = <String, Object?>{};
  bool supported = true;
  bool failed = false;
  Completer<void>? delay;

  @override
  Set<String> get caps => {if (supported) 'handover'};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'handover') return null;
    methods.add((arguments as Map)['what'] as Map);
    await delay?.future;
    if (failed) throw Exception('Phone busy');
    return answer as T;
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
