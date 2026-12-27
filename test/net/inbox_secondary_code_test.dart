// Linking Signal or WhatsApp by showing the code on another screen, through a pairing room (lib/net/pair_room.dart).
// What is shared is the room's link, never the code itself.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';
import 'package:ghost_messaging/net/pair_room.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_whatsapp.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';

import '../support/list_harness.dart';

class _Room extends Fake implements PairRoom {
  @override
  bool open = false;
  @override
  String? get link => open ? 'https://example.invalid/pair/#fixture' : null;
  final codes = <String>[];
  bool finished = false;
  bool blocked = false;
  int joins = 0;
  int closes = 0;
  VoidCallback? whenJoined;
  Completer<void>? pending;
  @override
  Future<bool> openRoom({void Function()? onCame}) async {
    joins++;
    whenJoined = onCame;
    final before = closes;
    await pending?.future;
    return open = !blocked && before == closes;
  }

  @override
  void showCode(String value) => codes.add(value);
  @override
  void done() => finished = true;
  @override
  void close() {
    open = false;
    closes++;
  }
}

mixin _Codes on InboxNetwork {
  @override
  InboxState state = InboxState.signedOut;
  String? qr;
  int begins = 0;
  Future<void> begin() async {
    state = InboxState.signingIn;
    qr = 'local-code-${++begins}';
    notifyListeners();
  }

  void finish() {
    qr = null;
    state = InboxState.ready;
    notifyListeners();
  }
}

class _Signal extends Signal with _Codes {}

class _WhatsApp extends WhatsApp with _Codes {}

void main() {
  late _Room room;
  final shares = <(String, String)>[];
  var reject = false;
  setUp(() {
    room = _Room();
    shares.clear();
    reject = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'shareText') {
          if (reject) throw PlatformException(code: 'unavailable');
          final args = call.arguments as Map;
          shares.add((args['subject'] as String, args['text'] as String));
        }
        return null;
      },
    );
  });
  const show = 'Show it on another screen';
  Future<void> press(WidgetTester t, String label) async {
    final target = find.text(label);
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Future<_Codes> open(WidgetTester t, String name) async {
    final _Codes n = name == 'Signal' ? _Signal() : _WhatsApp();
    addTearDown(n.dispose);
    final page = n is _Signal
        ? SignalLinkScreen(network: n, pairing: room)
        : WhatsAppLinkScreen(network: n as _WhatsApp, pairing: room);
    await pumpScreen(t, await loadSheet(t), page, AppState(), size: const Size(640, 1300));
    if (name == 'WhatsApp') {
      expect(n.begins, 0);
      expect(find.text(show), findsNothing);
      await press(t, 'I understand, link WhatsApp');
    }
    expect(n.begins, 1);
    expect(room.joins, 0);
    return n;
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 6));
    expect(room.open, isFalse);
    expect(room.closes, greaterThan(0));
  }

  for (final name in ['Signal', 'WhatsApp']) {
    testWidgets('$name pairing shares a room link only and rotates its code for a late viewer', (t) async {
      final n = await open(t, name);
      await press(t, show);
      expect(shares, [('Link $name to Uplink', room.link)]);
      expect(room.codes, ['local-code-1']);
      expect(find.textContaining('Open ${room.link}'), findsOneWidget);
      await press(t, 'A new code');
      expect(room.codes.last, 'local-code-2');
      final count = room.codes.length;
      room.whenJoined!();
      expect(room.codes.length, count + 1);
      expect(room.codes.last, 'local-code-2');
      await press(t, show);
      expect(room.joins, 1);
      expect(shares, [('Link $name to Uplink', room.link), ('Link $name to Uplink', room.link)]);
      n.finish();
      await settle(t);
      expect(room.finished, isTrue);
      expect(room.open, isFalse);
      final finalCount = room.codes.length;
      room.whenJoined!();
      expect(room.codes, hasLength(finalCount));
      expect(find.textContaining('$name linked'), findsWidgets);
      await close(t);
    });
    testWidgets('$name explains a failed relay connection and allows one retry', (t) async {
      room.blocked = true;
      await open(t, name);
      await press(t, show);
      expect(find.textContaining('relay'), findsWidgets);
      expect(shares, isEmpty);
      expect(room.codes, isEmpty);
      room.blocked = false;
      await press(t, show);
      expect(room.joins, 2);
      expect(shares, [('Link $name to Uplink', room.link)]);
      await close(t);
    });
    testWidgets('$name recovers if the system share dialog is unavailable', (t) async {
      reject = true;
      await open(t, name);
      await press(t, show);
      expect(t.takeException(), isNull);
      expect(find.textContaining("Couldn't share"), findsWidgets);
      expect(shares, isEmpty);
      reject = false;
      await press(t, show);
      expect(room.joins, 1);
      expect(shares, [('Link $name to Uplink', room.link)]);
      await close(t);
    });
    testWidgets('$name does not publish a code that expired while waiting for the other screen', (t) async {
      final waiting = room.pending = Completer<void>();
      final n = await open(t, name);
      await press(t, show);
      n.qr = null;
      waiting.complete();
      await settle(t);
      expect(shares, isEmpty);
      expect(room.codes, isEmpty);
      await close(t);
    });
    testWidgets('$name ignores repeated requests while the room opens and does not share after closing', (t) async {
      final waiting = room.pending = Completer<void>();
      await open(t, name);
      await press(t, show);
      await press(t, show);
      expect(room.joins, 1);
      await close(t);
      waiting.complete();
      await settle(t);
      expect(shares, isEmpty);
      expect(room.codes, isEmpty);
    });
  }
}
