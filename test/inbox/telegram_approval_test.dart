import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/inbox/telegram_approval.dart';
import 'package:ghost_messaging/plugins/plugin_sync.dart';

import '../support/plugin_device.dart';
import '../support/shared_record.dart';
import 'inbox_telegram_test.dart' show FakeTd;

/// The account's own room: what one device sends, the others that are there hear.
class _Room {
  final devices = <_Device>[];
  final said = <Map<String, Object?>>[];
  bool up = true;
}

class _Device implements TelegramApprovalPort {
  _Device(this.room, String name, {this.wanted = false}) {
    td.answer = (r) => switch (r['@type']) {
          'confirmQrCodeAuthentication' => {'@type': 'session', 'id': '7'},
          'getMe' => {'@type': 'user', 'id': 1, 'first_name': 'Matt'},
          'loadChats' => {'@type': 'error', 'code': 404},
          _ => {'@type': 'ok'},
        };
    telegram = Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg-$name', link: () async => td.lines);
    approval = TelegramApproval(telegram, this, me: name);
    room.devices.add(this);
  }
  final _Room room;
  final td = FakeTd();
  late final Telegram telegram;
  late final TelegramApproval approval;
  @override
  bool wanted;
  @override
  bool wasIn = false;
  int switchedOn = 0;

  @override
  void nowIn() => wasIn = true;
  @override
  Future<void> switchOn() async => switchedOn++;
  @override
  Future<bool> send(Map<String, Object?> body) async {
    if (!room.up) return false;
    room.said.add(body);
    for (final d in room.devices) {
      if (!identical(d, this)) unawaited(d.approval.heard(body));
    }
    return true;
  }

  Iterable<String> get approved => [for (final r in td.sent) if (r['@type'] == 'confirmQrCodeAuthentication') r['link'] as String];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  void signIn(FakeAsync async, _Device d) {
    unawaited(d.telegram.start(AppState()));
    unawaited(d.telegram.begin());
    async.flushMicrotasks();
    d.td.auth('authorizationStateReady');
    async.flushMicrotasks();
  }

  // Telegram on the phone, once it is asked: the number first, then a link where one is asked for.
  void phoneGoesOn(FakeAsync async, _Device phone) {
    async.flushMicrotasks();
    phone.td.auth('authorizationStateWaitPhoneNumber');
    async.flushMicrotasks();
    expect(phone.td.types, contains('requestQrCodeAuthentication'));
    phone.td.auth('authorizationStateWaitOtherDeviceConfirmation', {'link': 'tg://login?token=phone'});
    async.flushMicrotasks();
  }

  test('signed in on the computer, Telegram is switched on on the phone and approved by the computer', () {
    fakeAsync((async) {
      final room = _Room();
      final mac = _Device(room, 'mac'), old = _Device(room, 'old-laptop'), phone = _Device(room, 'phone', wanted: true);
      unawaited(phone.telegram.start(AppState()));
      signIn(async, mac);
      phoneGoesOn(async, phone);
      expect(phone.switchedOn, 1);
      expect(mac.approved, ['tg://login?token=phone']);
      expect(old.approved, isEmpty);
      phone.td.auth('authorizationStateReady');
      async.flushMicrotasks();
      expect((phone.telegram.state, phone.wasIn), (InboxState.ready, true));

      // Signed out of on the phone: it stays so, whoever says they are signed in.
      phone.td.auth('authorizationStateClosed');
      async.flushMicrotasks();
      unawaited(mac.approval.say());
      unawaited(phone.approval.say());
      async.flushMicrotasks();
      expect((phone.telegram.state, phone.switchedOn, mac.approved.length), (InboxState.signedOut, 1, 1));

      // Until the person signs in to it on another device again: the account's list says so, and the phone asks.
      phone.wasIn = false;
      phone.approval.read();
      phone.approval.read();
      async.flushMicrotasks();
      expect(room.said.where((m) => m['dir'] == 'who'), hasLength(1));
      expect(phone.switchedOn, 2);
    });
  });

  test('a phone opened later asks who is signed in, again until its network is up; of two that are, one approves', () {
    fakeAsync((async) {
      final room = _Room();
      final mac = _Device(room, 'mac'), pc = _Device(room, 'pc');
      signIn(async, mac);
      signIn(async, pc);
      final phone = _Device(room, 'phone', wanted: true);
      unawaited(phone.telegram.start(AppState()));
      room.up = false;
      unawaited(phone.approval.say());
      async.flushMicrotasks();
      room.up = true;
      room.said.clear();
      async.elapse(TelegramApproval.retry);
      expect(room.said.first, {'dir': 'who'});
      phoneGoesOn(async, phone);
      expect([...mac.approved, ...pc.approved], ['tg://login?token=phone']);
    });
  });

  test('signed in to here once since it was last switched on anywhere: until it is switched on, or signed in to, anew', () async {
    final was = PluginSync.instance, sync = PluginDevice(FakeRecord())..open(), app = AppState();
    addTearDown(() => PluginSync.instance = was);
    PluginSync.instance = sync;
    final port = AppTelegramApprovalPort(app, Telegram(apiId: 1, apiHash: 'h', folder: '/tmp/tg-port', link: () async => FakeTd().lines));
    Future<void> switched(bool on) {
      sync.switched('nettelegram', on);
      return pumpEventQueue();
    }

    await switched(true);
    expect(port.wasIn, isFalse);
    port.nowIn();
    await pumpEventQueue();
    expect(port.wasIn, isTrue);
    await switched(false);
    expect(port.wasIn, isTrue);
    await switched(true);
    expect(port.wasIn, isFalse);

    // Signed in to here by a build that noted no time: that counts for all there was until now.
    app.set('tg_in_on', '');
    expect(port.wasIn, isTrue);
    await pumpEventQueue();
    expect(port.wasIn, isTrue);
    await switched(true);
    expect(port.wasIn, isFalse);
  });

  test('a phone that was not asked to have Telegram, and a computer, are left as they are', () {
    fakeAsync((async) {
      final room = _Room();
      final mac = _Device(room, 'mac'), phone = _Device(room, 'phone');
      unawaited(phone.telegram.start(AppState()));
      signIn(async, mac);
      async.elapse(const Duration(minutes: 1));
      expect(phone.switchedOn, 0);
      expect(phone.td.sent, isEmpty);
      // Wanted since: asked for once, as the account's list is read.
      phone.wanted = true;
      phone.approval.read();
      phoneGoesOn(async, phone);
      expect(mac.approved, hasLength(1));
      final said = room.said.length;
      phone.approval.read();
      async.flushMicrotasks();
      expect(room.said, hasLength(said));
    });
  });

  test('not while the person is giving a code, and only a login link is approved', () {
    fakeAsync((async) {
      final room = _Room();
      final mac = _Device(room, 'mac'), phone = _Device(room, 'phone', wanted: true);
      unawaited(phone.telegram.start(AppState()));
      unawaited(phone.telegram.begin());
      async.flushMicrotasks();
      phone.td.auth('authorizationStateWaitCode', {'code_info': {'phone_number': '1', 'type': {'@type': 'authenticationCodeTypeSms'}}});
      async.flushMicrotasks();
      signIn(async, mac);
      expect((phone.switchedOn, phone.telegram.step), (0, InboxStep.code));
      unawaited(mac.approval.heard({'dir': 'link', 'to': 'mac', 'link': 'https://example.com/?token=x'}));
      unawaited(mac.approval.heard({'dir': 'link', 'to': 'another', 'link': 'tg://login?token=x'}));
      async.flushMicrotasks();
      expect(mac.approved, isEmpty);
    });
  });
}
