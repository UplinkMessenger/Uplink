// The Google Messages connection page (lib/ui/inbox/gm_web_screen.dart): signing in, the QR code shown on another screen, and
// unpairing. The phone's answers and the pairing room are fakes.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/gm/google_signin_flow.dart';
import 'package:ghost_messaging/net/pair_room.dart';
import 'package:ghost_messaging/ui/inbox/gm_guide_screen.dart';
import 'package:ghost_messaging/ui/inbox/gm_web_screen.dart';

import '../../support/list_harness.dart';

class _Room extends Fake implements PairRoom {
  @override
  bool open = false;
  bool unavailable = false;
  @override
  String? get link => open ? 'https://example.invalid/demo' : null;
  final codes = <String>[];
  int joins = 0;
  bool completed = false;
  @override
  Future<bool> openRoom({void Function()? onCame}) async {
    joins++;
    if (unavailable) throw StateError('Offline');
    return open = true;
  }

  @override
  void showCode(String url) => codes.add(url);
  @override
  void done() => completed = true;
  @override
  void close() => open = false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const available = {'available': true};
  const paired = {'available': true, 'paired': true, 'connected': true};
  const pair = 'Pair with a QR code instead';
  late Map<String, Object?> status;
  late List<String> actions;
  Completer<Map<String, Object?>>? delayed;
  bool failUnpair = false;
  Completer<Map<String, Object?>>? signingIn;

  setUp(() {
    actions = [];
    signingIn = null;
    delayed = null;
    failUnpair = false;
    status = available;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        actions.add(call.method);
        switch (call.method) {
          case 'gmWebState':
            final pending = delayed;
            delayed = null;
            return pending == null ? status : await pending.future;
          case 'gmWebUnpair':
            if (failUnpair) throw PlatformException(code: 'unavailable');
            return status = available;
          case 'gmWebPairGoogle':
            return status = await signingIn!.future;
          case 'gmWebPair':
            return status;
          default:
            return null;
        }
      },
    );
  });

  Future<void> open(WidgetTester t, {PairRoom? room}) async {
    await pumpScreen(t, await loadSheet(t), GmWebScreen(pairing: room), AppState(), size: const Size(820, 2800));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String label) async {
    final button = find.text(label).last;
    await t.ensureVisible(button);
    await t.pump();
    await t.tap(button);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('an account connection cannot overlap a QR request or background poll', (t) async {
    final room = _Room();
    signingIn = Completer();
    await open(t, room: room);
    final pending = t.widget<GoogleSignInFlow>(find.byType(GoogleSignInFlow)).onPair(const {});
    await t.pump();
    final before = actions.length;
    await tap(t, pair);
    await t.pump(const Duration(seconds: 2));
    expect(room.joins, 0);
    expect(actions, hasLength(before));
    expect(actions.where((action) => action == 'gmWebPairGoogle'), hasLength(1));
    signingIn!.complete(paired);
    expect(await pending, isNull);
    await settle(t);
    expect(find.text('Connected'), findsOneWidget);
    await close(t);
  });

  testWidgets('a failed pairing room can be reopened and helper errors can be retried', (t) async {
    final room = _Room()..unavailable = true;
    await open(t, room: room);
    await tap(t, pair);
    expect(room.open, isFalse);
    expect(find.textContaining("Couldn't start pairing"), findsOneWidget);
    room.unavailable = false;
    status = {...available, 'problem': 'Stopped early'};
    await tap(t, pair);
    expect(find.text('Stopped early'), findsOneWidget);
    status = paired;
    await tap(t, 'It stopped');
    expect(room.completed, isTrue);
    expect(find.text('Connected'), findsOneWidget);
    await close(t);
  });

  testWidgets('the desktop helper guide labels its page independently of the phone connection', (t) async {
    const page = GmGuideScreen();
    expect(page.usagePage, 'guide/gm');
    await pumpScreen(t, await loadSheet(t), page, AppState());
    expect(find.textContaining('Google Messages'), findsWidgets);
    await close(t);
  });

  testWidgets('the open display receives the updated code and closes when the phone connects', (t) async {
    final room = _Room();
    await open(t, room: room);
    await tap(t, pair);
    expect(room.joins, 1);
    expect(find.text('https://example.invalid/demo'), findsOneWidget);
    await tap(t, 'Share the link');
    expect(actions.where((m) => m == 'shareText'), hasLength(1));
    status = {...available, 'qr': 'test-frame'};
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(room.codes, contains('test-frame'));
    status = paired;
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(room.completed, isTrue);
    expect(room.open, isFalse);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Share the link'), findsNothing);
    await close(t);
  });

  testWidgets('an older status reply cannot undo an explicit unpair', (t) async {
    status = paired;
    await open(t);
    final first = delayed = Completer<Map<String, Object?>>();
    await t.pump(const Duration(seconds: 1));
    await tap(t, 'Unpair');
    await tap(t, 'Unpair');
    expect(actions.where((m) => m == 'gmWebUnpair'), hasLength(1));
    expect(find.text(pair), findsOneWidget);
    first.complete(paired);
    await t.pump();
    await t.pump();
    expect(find.text(pair), findsOneWidget);
    expect(find.text('Connected'), findsNothing);
    await close(t);
  });

  testWidgets('unpair refusal is visible and leaves the current connection intact', (t) async {
    status = paired;
    failUnpair = true;
    await open(t);
    await tap(t, 'Unpair');
    await tap(t, 'Unpair');
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text("Couldn't unpair Google Messages."), findsOneWidget);
    await close(t);
  });

  testWidgets('leaving the setup page stops waiting for an offline connection', (t) async {
    await open(t);
    await tap(t, pair);
    await t.pumpWidget(const SizedBox());
    final reads = actions.where((m) => m == 'gmWebState').length;
    for (var i = 0; i < 22; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(actions.where((m) => m == 'gmWebState'), hasLength(reads));
    expect(actions, isNot(contains('gmWebPair')));
    expect(t.takeException(), isNull);
  });

  testWidgets('no share action or phone pairing request until a connection is ready', (t) async {
    await open(t);
    await tap(t, pair);
    for (var i = 0; i < 22; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(actions, isNot(contains('gmWebPair')));
    expect(find.text('Share the link'), findsNothing);
    expect(find.text(pair), findsOneWidget);
    expect(find.textContaining("Couldn't connect"), findsOneWidget);
    await close(t);
  });
}
