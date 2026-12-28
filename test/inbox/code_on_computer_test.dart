// A linking code a phone can't scan off its own screen, drawn by the account's computer (lib/inbox/code_on_computer.dart),
// and the phone's and the computer's screens of it.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/inbox/code_on_computer.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';
import 'package:ghost_messaging/app/keep_running.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/net/pair_room.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_whatsapp.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/inbox/phone_code_window.dart';

import '../support/list_harness.dart';

const _code = 'sgnl://linkdevice?uuid=made-up&pub_key=made-up';

/// The account's own room: what one device sends, the others that are there hear.
class _Room {
  final devices = <_Device>[];
  final said = <Map<String, Object?>>[];
  bool up = true;
  List<String> get words => [for (final b in said) '${b['dir']}'];
}

class _Device implements CodeOnComputerPort {
  _Device(this.room, this.name, {required this.draws}) {
    room.devices.add(this);
  }
  final _Room room;
  @override
  final String name;
  @override
  final bool draws;
  late final codes = CodeOnComputer(this);

  @override
  Future<bool> send(Map<String, Object?> body) async {
    if (!room.up) return false;
    room.said.add(body);
    for (final d in room.devices) {
      if (!identical(d, this)) d.codes.heard(body);
    }
    return true;
  }
}

mixin _Links on InboxNetwork {
  @override
  InboxState state = InboxState.signedOut;
  String? qr;
  int begins = 0;
  Future<void> begin() async {
    begins++;
    state = InboxState.signingIn;
    notifyListeners();
  }

  void issue(String code) {
    qr = code;
    notifyListeners();
  }
}

class _Signal extends Signal with _Links {}

class _WhatsApp extends WhatsApp with _Links {
  @override
  String? pairCode;
  final numbers = <String>[];
  @override
  Future<String?> pairWithPhone(String phone) async {
    numbers.add(phone);
    pairCode = 'ABCD-EFGH';
    notifyListeners();
    return pairCode;
  }
}

class _NoRoom extends Fake implements PairRoom {
  @override
  bool get open => false;
  @override
  String? get link => null;
  @override
  void close() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Room room;
  late _Device phone, mac;
  setUp(() {
    room = _Room();
    phone = _Device(room, 'Android phone', draws: false);
    mac = _Device(room, 'Mac', draws: true);
  });

  group('the code', () {
    test('goes to the computer, is renewed there, and goes away once the phone is done', () => fakeAsync((async) {
          final mine = CodeForComputer(phone.codes, 'signal');
          bool? ok;
          unawaited(mine.show(_code).then((v) => ok = v));
          async.flushMicrotasks();
          expect(ok, isTrue);
          expect(mine.on, 'Mac');
          expect(mac.codes.shown.value!.code, _code);
          expect(mac.codes.shown.value!.from, 'Android phone');
          mine.refresh(_code);
          expect(room.words, ['show', 'shown'], reason: 'the same code is not sent twice');
          mine.refresh('$_code-2');
          async.flushMicrotasks();
          expect(mac.codes.shown.value!.code, '$_code-2');
          expect(room.words, ['show', 'shown', 'show'], reason: 'answered once');
          mine.dispose();
          async.flushMicrotasks();
          expect(mac.codes.shown.value, isNull);
          expect(async.pendingTimers, isEmpty);
        }));

    test('closed on the computer: the phone is told, a renewed code does not open it again, and asking again does', () => fakeAsync((async) {
          final mine = CodeForComputer(phone.codes, 'signal');
          unawaited(mine.show(_code));
          async.flushMicrotasks();
          final first = room.said.first;
          mac.codes.putAway();
          async.flushMicrotasks();
          expect(mine.on, isNull);
          mine.refresh('$_code-2');
          mac.codes.heard({...first, 'code': '$_code-2'});
          expect(mac.codes.shown.value, isNull);
          unawaited(mine.show('$_code-3'));
          async.flushMicrotasks();
          expect(mac.codes.shown.value!.code, '$_code-3');
          expect(mine.on, 'Mac');
          mine.dispose();
        }));

    test('no computer there: said after six seconds, and one that answers late is still heard; the room away: said at once', () => fakeAsync((async) {
          room.devices.remove(mac);
          final mine = CodeForComputer(phone.codes, 'signal');
          bool? ok;
          unawaited(mine.show(_code).then((v) => ok = v));
          async.elapse(const Duration(seconds: 5));
          expect(ok, isNull);
          async.elapse(const Duration(seconds: 1));
          expect(ok, isFalse);
          mac.codes.heard(room.said.first);
          async.flushMicrotasks();
          expect(mine.on, 'Mac');
          room.up = false;
          ok = null;
          unawaited(mine.show(_code).then((v) => ok = v));
          async.flushMicrotasks();
          expect(ok, isFalse);
          mine.dispose();
          async.elapse(CodeOnComputer.forgottenAfter);
        }));

    test('a computer hearing no more of it lets it go; a phone draws none; what is no linking code is not drawn', () => fakeAsync((async) {
          mac.codes.heard({'dir': 'show', 'id': 'a', 'service': 'signal', 'code': _code, 'from': 'Android phone'});
          expect(mac.codes.shown.value, isNotNull);
          async.elapse(CodeOnComputer.forgottenAfter);
          expect(mac.codes.shown.value, isNull);
          phone.codes.heard({'dir': 'show', 'id': 'a', 'service': 'signal', 'code': _code, 'from': 'Mac'});
          expect(phone.codes.shown.value, isNull);
          for (final (service, code) in [('signal', 'https://example.invalid/'), ('whatsapp', _code), ('other', _code), ('signal', '$_code${'x' * 1024}')]) {
            mac.codes.heard({'dir': 'show', 'id': 'b', 'service': service, 'code': code, 'from': 'x'});
            expect(mac.codes.shown.value, isNull, reason: '$service $code');
          }
          mac.codes.heard({'dir': 'show', 'id': 7, 'service': 'signal', 'code': _code});
          mac.codes.heard(const {});
          expect(mac.codes.shown.value, isNull);
        }));
  });

  group('the screens', () {
    late List<MethodCall> opened;
    late Set<String> apps;
    late List<List<String>> kept;
    String? copied;
    setUp(() {
      copied = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      opened = [];
      apps = {'org.thoughtcrime.securesms', 'com.whatsapp'};
      kept = [];
      NativeClient.overrideForTest = NativeClient.android;
      CodeOnComputer.instance = phone.codes;
      KeepRunning.instance = KeepRunning(keep: (names, {required calls}) => kept.add(names));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
        if (call.method == 'ownNumber') return '+15550100199';
        if (call.method != 'openApp') return null;
        opened.add(call);
        return apps.contains((call.arguments as Map)['app']);
      });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      NativeClient.overrideForTest = null;
      CodeOnComputer.instance = null;
      CodeOnComputer.started = null;
      KeepRunning.instance = null;
    });

    testWidgets('Signal on an Android phone: put on the computer, Signal opened, linked', (t) async {
      final signal = _Signal();
      addTearDown(signal.dispose);
      await pumpScreen(t, await loadSheet(t), SignalLinkScreen(network: signal, pairing: _NoRoom()), AppState(), size: const Size(420, 1100));
      expect(find.byType(QrView), findsNothing, reason: 'this phone could not scan it');
      expect(kept.last, ['Signal']);
      await t.tap(find.byKey(const ValueKey('link-on-computer')));
      await settle(t);
      expect(room.said, isEmpty, reason: 'there is no code yet');
      expect(find.text('Asking Signal for a code…'), findsOneWidget);
      signal.issue(_code);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('link-on-computer')));
      await settle(t);
      expect(mac.codes.shown.value!.code, _code);
      expect(find.textContaining(RegExp('the code is on your computer', caseSensitive: false)), findsOneWidget);
      expect(find.textContaining('point it at the code on Mac'), findsOneWidget);
      signal.issue('$_code-2');
      await settle(t);
      expect(mac.codes.shown.value!.code, '$_code-2');
      await t.tap(find.byKey(const ValueKey('signal-open')));
      await settle(t);
      expect(opened.single.arguments, {'app': 'org.thoughtcrime.securesms', 'at': 'sgnl://linkdevice'}, reason: 'without the code');
      apps.clear();
      await t.tap(find.byKey(const ValueKey('signal-open')));
      await settle(t);
      expect(find.text('Signal could not be opened.'), findsOneWidget);
      signal.state = InboxState.ready;
      signal.issue('');
      await settle(t);
      expect(mac.codes.shown.value, isNull);
      expect(find.textContaining('Signal linked'), findsWidgets);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 7));
      expect(kept.last, isEmpty);
    });

    testWidgets('Signal on another phone: the code is drawn; no computer there: said, and the other ways are still offered', (t) async {
      room.devices.remove(mac);
      final signal = _Signal()..qr = _code;
      addTearDown(signal.dispose);
      await pumpScreen(t, await loadSheet(t), SignalLinkScreen(network: signal, pairing: _NoRoom()), AppState(), size: const Size(420, 1100));
      await t.tap(find.byKey(const ValueKey('link-on-computer')));
      await t.pump(CodeForComputer.patience);
      await settle(t);
      expect(find.textContaining('No computer of yours answered'), findsOneWidget);
      expect(find.text('Show it on another screen'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('signal-draw')));
      await settle(t);
      expect(t.widget<QrView>(find.byType(QrView)).data, _code);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 7));
    });

    testWidgets('WhatsApp on an Android phone: by number first, the code copied and WhatsApp opened', (t) async {
      final whatsapp = _WhatsApp();
      addTearDown(whatsapp.dispose);
      await pumpScreen(t, await loadSheet(t), WhatsAppLinkScreen(network: whatsapp, pairing: _NoRoom()), AppState(), size: const Size(420, 1100));
      expect(kept, isEmpty, reason: 'nothing is begun before the warning is agreed to');
      await t.tap(find.text('I understand, link WhatsApp'));
      await settle(t);
      expect(whatsapp.begins, 0);
      expect(kept.last, ['WhatsApp']);
      expect(find.byType(QrView), findsNothing);
      await t.tap(find.text('Get a code'));
      await settle(t);
      expect(whatsapp.numbers, ['+15550100199'], reason: 'this phone\'s own number is there to start from');
      expect(find.text('ABCD-EFGH'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('whatsapp-open')));
      await settle(t);
      expect(opened.single.arguments, {'app': 'com.whatsapp', 'at': 'https://wa.me/settings/linked_devices'});
      expect(copied, 'ABCDEFGH');
      apps = {'com.whatsapp.w4b'};
      await t.tap(find.byKey(const ValueKey('whatsapp-open')));
      await settle(t);
      expect((opened.last.arguments as Map)['app'], 'com.whatsapp.w4b');
      apps = {};
      await t.tap(find.byKey(const ValueKey('whatsapp-open')));
      await settle(t);
      expect(find.textContaining('WhatsApp could not be opened'), findsOneWidget);
      await t.ensureVisible(find.text('Scan a QR code instead'));
      await t.tap(find.text('Scan a QR code instead'));
      await settle(t);
      expect(whatsapp.begins, 1);
      const code = 'https://wa.me/settings/linked_devices#1';
      whatsapp.issue(code);
      await settle(t);
      await t.ensureVisible(find.byKey(const ValueKey('link-on-computer')));
      await t.tap(find.byKey(const ValueKey('link-on-computer')));
      await settle(t);
      expect(mac.codes.shown.value!.code, code);
      expect(find.text('The code is on your computer'), findsOneWidget);
      expect(find.text('Mac'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 7));
      expect(kept.last, isEmpty);
    });

    testWidgets('on the computer the code opens by itself, is renewed, and goes; closed by the person, the phone is told', (t) async {
      NativeClient.overrideForTest = NativeClient.desktop;
      final key = GlobalKey<NavigatorState>();
      CodeOnComputer.instance = null;
      PhoneCodeWindow.navigateWith(key);
      await pumpScreen(t, await loadSheet(t), Navigator(key: key, onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('Chats'))), AppState());
      CodeOnComputer.instance = phone.codes;
      CodeOnComputer.started!();
      CodeOnComputer.instance = mac.codes;
      CodeOnComputer.started!();
      final mine = CodeForComputer(phone.codes, 'signal');
      addTearDown(mine.dispose);
      unawaited(mine.show(_code));
      await settle(t);
      expect(t.widget<QrView>(find.byType(QrView)).data, _code);
      expect(find.text('Link Signal on your phone'), findsOneWidget);
      expect(find.textContaining('Android phone asked for this'), findsOneWidget);
      mine.refresh('$_code-2');
      await settle(t);
      expect(t.widget<QrView>(find.byType(QrView)).data, '$_code-2');
      mine.end();
      await settle(t);
      expect(find.byType(QrView), findsNothing);
      expect(find.text('Chats'), findsOneWidget);
      unawaited(mine.show(_code));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('sign-in-close')));
      await settle(t);
      expect(find.byType(QrView), findsNothing);
      expect(mine.on, isNull);
      expect(room.words.last, 'closed');
    });
  });
}
