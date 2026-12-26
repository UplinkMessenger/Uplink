// Whether each network signed in to still answers, and keeping it so (lib/inbox/connection_check.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/inbox/code_on_computer.dart';
import 'package:ghost_messaging/inbox/connection_check.dart';
import 'package:ghost_messaging/inbox/inbox_network.dart';
import 'package:ghost_messaging/inbox/telegram_approval.dart';

import 'inbox_screens_test.dart' show FakeNetwork;

const _up = LinkAnswer(connected: true, answered: true, took: Duration(milliseconds: 40));
const _downNow = LinkAnswer(connected: false, answered: false);

class _Net extends FakeNetwork {
  _Net([String id = 'discord']) : super(id, id, const [], {});
  @override
  InboxState state = InboxState.ready;
  @override
  bool canPing = true;

  /// What it answers next; null hangs, and [fails] throws.
  LinkAnswer? answer = _up;
  bool fails = false, hangs = false;
  final pings = <bool>[];
  int begun = 0, slept = 0;

  @override
  Future<LinkAnswer?> ping({bool now = false}) async {
    pings.add(now);
    if (hangs) return Completer<LinkAnswer?>().future;
    if (fails) throw StateError('not running');
    return answer;
  }


  /// Something is on its way, so it is not begun afresh.
  bool busy = false;
  int refused = 0;
  @override
  Future<bool> reconnect() async {
    busy ? refused++ : begun++;
    return !busy;
  }

  @override
  Future<void> afterSleep() async => slept++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late bool online;
  late ConnectionCheck checks;
  late List<_Net> nets;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    now = DateTime(2026, 12, 25, 12);
    online = true;
    checks = ConnectionCheck(now: () => now, online: () async => online);
    nets = [_Net()];
    checks.follow(() => nets);
    addTearDown(checks.dispose);
    addTearDown(() => AppSeen.set(true));
  });

  /// Looks once a minute for [d], as the app does.
  Future<void> pass(Duration d) async {
    for (var i = 0; i < d.inMinutes; i++) {
      now = now.add(const Duration(minutes: 1));
      await checks.look();
    }
  }

  test('the sign-in helpers and connection checks keep their deadlines', () async {
    final times = jsonDecode(File('native/core/vectors/signin_timing_v1.json').readAsStringSync()) as Map;
    expect(CodeForComputer.patience.inMilliseconds, times['codeWait']);
    expect(CodeOnComputer.forgottenAfter.inMilliseconds, times['codeForget']);
    expect(TelegramApproval.retry.inMilliseconds, times['approvalRetry']);
    expect(TelegramApproval.tries, times['approvalTries']);
    expect(TelegramApproval.patience.inMilliseconds, times['approvalWait']);
    expect(ConnectionCheck.longer.inMilliseconds, times['slow']);
    expect(ConnectionCheck.every.inMilliseconds, times['visible']);
    expect(ConnectionCheck.everyAway.inMilliseconds, times['away']);
    for (final row in (times['again'] as List).cast<List>()) {
      expect(ConnectionCheck.beginAfter(row[0] as int).inMilliseconds, row[1]);
    }
    await checks.look();
    final n = nets.single, start = now;
    for (final row in (times['manual'] as List).cast<List>()) {
      now = start.add(Duration(milliseconds: row[0] as int));
      n.pings.clear();
      await checks.check(n, byHand: true);
      expect(n.pings, row[1] == true ? [true] : <bool>[], reason: row.toString());
    }
  });

  test('each is asked at first and every five minutes, and every fifteen with the app put away', () async {
    final n = nets.single;
    expect(checks.stateOf(n), LinkState.connecting);
    await checks.look();
    expect(checks.stateOf(n), LinkState.up);
    expect(checks.answerOf(n)!.took, const Duration(milliseconds: 40));
    expect(n.pings, [false]);
    await pass(const Duration(minutes: 4));
    expect(n.pings, hasLength(1));
    await pass(const Duration(minutes: 1));
    expect(n.pings, hasLength(2));
    AppSeen.set(false);
    // Coming and going from the screen looks at once, and asks nothing that is not due.
    n.pings.clear();
    await pass(const Duration(minutes: 14));
    expect(n.pings, isEmpty);
    await pass(const Duration(minutes: 1));
    expect(n.pings, hasLength(1));
  });

  test('one not signed in to, not offered yet or with no way to say is left alone', () async {
    final out = _Net('slack')..state = InboxState.signedOut, mute = _Net('none')..canPing = false;
    nets = [out, mute];
    await checks.look();
    await checks.checkAll(byHand: true);
    expect([...out.pings, ...mute.pings], isEmpty);
    expect([checks.stateOf(out), checks.stateOf(mute)], [LinkState.none, LinkState.none]);
    expect(checks.shown, isEmpty);
  });

  test('a connection lost is said at once, asked for every minute, and is well again once it answers', () async {
    final n = nets.single;
    await checks.look();
    var told = 0;
    checks.addListener(() => told++);
    checks.said(n, false);
    checks.said(n, false);
    expect(told, 1);
    expect(checks.stateOf(n), LinkState.lost);
    n.answer = _downNow;
    n.pings.clear();
    await pass(const Duration(minutes: 3));
    expect(n.pings, hasLength(3));
    expect(checks.stateOf(n), LinkState.down);
    n.answer = _up;
    await pass(const Duration(minutes: 1));
    expect(checks.stateOf(n), LinkState.up);
    expect(n.begun, 0);
    // And without being asked.
    checks.said(n, false);
    checks.said(n, true);
    expect(checks.stateOf(n), LinkState.up);
    expect(checks.answerOf(n)!.answered, isTrue);
  });

  test('not connected yet since the app started is not a connection lost', () async {
    final n = nets.single..answer = _downNow;
    await checks.look();
    expect(checks.stateOf(n), LinkState.connecting);
    await pass(const Duration(minutes: 3));
    expect(checks.stateOf(n), LinkState.down);
  });

  test('open, but nothing answers', () async {
    final n = nets.single..answer = const LinkAnswer(connected: true, answered: false);
    await checks.look();
    expect(checks.stateOf(n), LinkState.silent);
    await pass(const Duration(hours: 1));
    expect(n.begun, 0, reason: 'its connection is up: beginning it afresh mends nothing');
  });

  test('down for ten minutes it is begun afresh, then after thirty more, then every hour', () async {
    final n = nets.single..answer = _downNow;
    await checks.look();
    await pass(const Duration(minutes: 9));
    expect(n.begun, 0);
    await pass(const Duration(minutes: 1));
    expect(n.begun, 1);
    await pass(const Duration(minutes: 29));
    expect(n.begun, 1);
    await pass(const Duration(minutes: 1));
    expect(n.begun, 2);
    await pass(const Duration(minutes: 59));
    expect(n.begun, 2);
    await pass(const Duration(minutes: 61));
    expect(n.begun, 4);
    // Well again: it starts from ten minutes the next time.
    n.answer = _up;
    await pass(const Duration(minutes: 1));
    checks.said(n, false);
    n.answer = _downNow;
    await pass(const Duration(minutes: 10));
    expect(n.begun, 5);
  });

  test('never while this device has no network, nor while the service won\'t have it', () async {
    final n = nets.single..answer = _downNow;
    online = false;
    await checks.look();
    expect(checks.stateOf(n), LinkState.offline);
    await pass(const Duration(hours: 2));
    expect(n.begun, 0);
    // The time without one counts for nothing: its own tries come first, as after any other loss.
    online = true;
    await pass(const Duration(minutes: 9));
    expect(n.begun, 0);
    await pass(const Duration(minutes: 1));
    expect(n.begun, 1);
    nets = [_Net('whatsapp')..answer = const LinkAnswer(connected: false, answered: false, held: 'Temporarily banned')];
    await checks.look();
    await pass(const Duration(hours: 3));
    expect(checks.stateOf(nets.single), LinkState.held);
    expect(nets.single.begun, 0);
  });

  test('not while something is on its way: then as soon as that is done, and the wait begins there', () async {
    final n = nets.single
      ..answer = _downNow
      ..busy = true;
    await checks.look();
    await pass(const Duration(minutes: 13));
    expect([n.begun, n.refused], [0, 4]);
    n.busy = false;
    await pass(const Duration(minutes: 1));
    expect(n.begun, 1);
    await pass(const Duration(minutes: 29));
    expect(n.begun, 1);
    await pass(const Duration(minutes: 1));
    expect(n.begun, 2);
  });

  test('a VPN or a virtual machine by itself is no network', () {
    for (final name in ['utun4', 'tun0', 'bridge100', 'vmnet8', 'docker0', 'br-1f2e3d', 'veth3a1b', 'awdl0', 'wg0', 'vEthernet (WSL (Hyper-V firewall))', 'VirtualBox Host-Only Network']) {
      expect(ConnectionCheck.anyNetwork([name]), isFalse, reason: name);
    }
    for (final name in ['en0', 'eth0', 'wlan0', 'wlp3s0', 'enp4s0', 'rmnet_data1', 'ppp0', 'Wi-Fi', 'Ethernet', 'vEthernet (Home)', 'pdp_ip0']) {
      expect(ConnectionCheck.anyNetwork(['utun4', name]), isTrue, reason: name);
    }
    expect(ConnectionCheck.anyNetwork([]), isFalse);
  });

  test('a helper that isn\'t running counts as down, and when it last answered is still known', () async {
    final at = DateTime(2026, 12, 25, 11, 59);
    final n = nets.single..answer = LinkAnswer(connected: true, answered: true, heard: at);
    await checks.look();
    n.fails = true;
    await pass(const Duration(minutes: 5));
    expect(checks.stateOf(n), LinkState.lost);
    expect(checks.answerOf(n)!.heard, at);
    await pass(const Duration(minutes: 10));
    expect(n.begun, 1);
  });

  testWidgets('a helper that hangs is given up on after a while, and holds up nobody else', (tester) async {
    final hung = _Net()..hangs = true, well = _Net('slack');
    nets = [hung, well];
    unawaited(checks.look());
    await tester.pump(const Duration(seconds: 1));
    expect(checks.stateOf(well), LinkState.up);
    expect(checks.checking(hung), isTrue);
    expect(checks.checking(), isTrue);
    // Asked again meanwhile, it is the same question.
    unawaited(checks.check(hung, byHand: true));
    await tester.pump(const Duration(seconds: 45));
    expect(hung.pings, hasLength(1));
    expect(checks.checking(), isFalse);
    expect(checks.stateOf(hung), LinkState.connecting);
    expect(checks.answerOf(hung)!.connected, isFalse);
  });

  test('by hand the service itself is asked, but not twice in ten seconds; a page opened asks only what is older', () async {
    final n = nets.single;
    await checks.checkAll(byHand: true);
    await checks.checkAll(byHand: true);
    await checks.checkAll();
    expect(n.pings, [true]);
    now = now.add(const Duration(seconds: 11));
    await checks.checkAll();
    await checks.checkAll(byHand: true);
    expect(n.pings, [true, true]);
    now = now.add(const Duration(minutes: 1));
    await checks.check(n);
    expect(n.pings, [true, true, false]);
    // Just asked by itself: by hand it is asked all the same.
    await checks.check(n, byHand: true);
    expect(n.pings, [true, true, false, true]);
  });

  test('after a sleep every one is told, and asked', () async {
    final n = nets.single;
    await checks.look();
    await pass(const Duration(minutes: 1));
    expect([n.slept, n.pings.length], [0, 1]);
    now = now.add(const Duration(minutes: 4));
    await checks.look();
    expect([n.slept, n.pings.length], [1, 2]);
  });

  test('signed out of while it was asked: the answer is not kept for the next account', () async {
    final n = nets.single..hangs = true;
    unawaited(checks.check(n));
    checks.said(n, true);
    checks.forget(n);
    expect(checks.stateOf(n), LinkState.connecting);
    expect(checks.answerOf(n), isNull);
  });

  testWidgets('signed in to, one is asked at once and then every so often; signed out of the last, nothing ticks', (tester) async {
    final n = _Net()..state = InboxState.signedOut;
    nets = [n];
    final changes = ChangeNotifier();
    checks.follow(() => nets, changes: changes);
    void tell(InboxState s) {
      n.state = s;
      changes.notifyListeners();
    }

    await tester.pump(const Duration(minutes: 10));
    expect(n.pings, isEmpty);
    tell(InboxState.ready);
    tell(InboxState.ready);
    await tester.pump();
    expect(n.pings, hasLength(1));
    expect(checks.stateOf(n), LinkState.up);
    now = now.add(const Duration(minutes: 5));
    await tester.pump(const Duration(minutes: 1));
    expect(n.pings, hasLength(2));
    tell(InboxState.signedOut);
    expect(checks.answerOf(n), isNull);
    now = now.add(const Duration(minutes: 30));
    await tester.pump(const Duration(minutes: 30));
    expect(n.pings, hasLength(2));
  });

  test('what a helper answers, and one from before it knew how', () {
    final a = LinkAnswer.of({'linked': true, 'connected': true, 'answered': true, 'heard': 1798200000000, 'ms': 42, 'phone_idle': true, 'workspaces': [{'id': 'T1', 'connected': true}, {'id': 'T2', 'connected': false}]});
    expect([a.connected, a.answered, a.phoneIdle], [true, true, true]);
    expect(a.heard, DateTime.fromMillisecondsSinceEpoch(1798200000000));
    expect(a.took, const Duration(milliseconds: 42));
    expect(a.out, ['T2']);
    final held = LinkAnswer.of({'linked': true, 'connected': false, 'answered': false, 'held': 'Banned until tomorrow'});
    expect([held.held, held.heard, held.took], ['Banned until tomorrow', null, null]);
    final old = LinkAnswer.of({'linked': true, 'connected': true, 'workspaces': [{'id': 'T1'}]}, status: true);
    expect([old.connected, old.answered, old.out], [true, true, isEmpty]);
    expect(LinkAnswer.of({'logged_in': true}, status: true).connected, isTrue);
  });
}
