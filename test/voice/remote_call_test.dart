import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/voice/remote_call.dart';
import 'package:ghost_messaging/voice/voice.dart';

/// A call on one device worked from another (GMFB-67; lib/voice/remote_call.dart): the device in the call says how it
/// stands, the other shows it and asks it to mute, deafen, change the volume or leave, and Switch to this device joins
/// the call there.

/// Two devices of one account and the hub between them: what one sends to its own, the other hears.
class _Hub {
  DateTime now = DateTime.utc(2026, 12, 1);
  final devices = <_Port>[];
}

class _Port implements RemoteCallPort {
  _Port(this.hub, this.device, this.deviceName) {
    hub.devices.add(this);
  }
  final _Hub hub;
  late final seat = AppCore(now: () => hub.now);
  late RemoteCall call;
  @override
  final String device, deviceName;
  final sent = <Map<String, Object?>>[];
  @override
  Future<void> sendMine(Envelope envelope, {bool live = false}) async {
    sent.add(envelope.body);
    for (final d in hub.devices) {
      if (!identical(d, this)) await d.call.received(envelope.body, mine: true);
    }
  }
}

/// A device's own call.
class _Here extends ChangeNotifier implements RemoteCallHere {
  VoiceChannel? channel;
  bool muted = false, deafened = false, locked = false;
  int volume = 100;
  final joined = <VoiceChannel>[];

  @override
  ({VoiceChannel channel, bool muted, bool deafened, bool locked, int volume})? get now =>
      channel == null ? null : (channel: channel!, muted: muted, deafened: deafened, locked: locked, volume: volume);
  @override
  Listenable get changes => this;
  @override
  void setMuted(bool on) {
    if (!on && locked) return;
    muted = on;
    notifyListeners();
  }

  @override
  void setDeafened(bool on) {
    deafened = on;
    notifyListeners();
  }

  @override
  void setVolume(int percent) {
    volume = percent;
    notifyListeners();
  }

  @override
  Future<void> leave() async {
    channel = null;
    notifyListeners();
  }

  @override
  Future<void> join(VoiceChannel c) async {
    joined.add(c);
    channel = c;
    notifyListeners();
  }
}

void main() {
  final friday = 'f' * 64, a = 'a' * 64, b = 'b' * 64, c = 'c' * 64;
  final hang = VoiceChannel(seed: friday, name: 'Friday hang', circle: 'circle-1');

  late _Hub hub;
  late _Port macPort, phonePort;
  late _Here mac, phone;
  late RemoteCall onMac, onPhone;

  setUp(() {
    hub = _Hub();
    macPort = _Port(hub, 'mac-1', 'Mac');
    phonePort = _Port(hub, 'phone-1', 'Android phone');
    mac = _Here();
    phone = _Here();
    onMac = macPort.call = RemoteCall(port: macPort, seat: macPort.seat, here: mac);
    onPhone = phonePort.call = RemoteCall(port: phonePort, seat: phonePort.seat, here: phone);
    onMac.watch();
    onPhone.watch();
  });

  tearDown(() async {
    onMac.dispose();
    onPhone.dispose();
    for (final port in hub.devices) {
      await port.seat.end();
    }
  });

  // Each side shares changes after 150 ms. Give both the command and its reply a turn.
  Future<void> settle() async {
    for (var round = 0; round < 2; round++) {
      for (final port in hub.devices) {
        await port.seat.running.settled;
      }
      hub.now = hub.now.add(const Duration(milliseconds: 200));
      for (final port in hub.devices) {
        await port.seat.running.settled;
      }
    }
  }

  testWidgets('a disposed watcher no longer asks other devices about the call', (tester) async {
    final port = _Port(_Hub(), 'desk', 'Desk');
    final watcher = RemoteCall(port: port, here: _Here());
    watcher.watch();
    await tester.pump(const Duration(seconds: 3));
    expect(port.sent.where((message) => message['t'] == 'rcq'), hasLength(1));
    watcher.dispose();
    await tester.pump(const Duration(seconds: 10));
    expect(port.sent.where((message) => message['t'] == 'rcq'), hasLength(1));
  });

  test('a call on the Mac shows on the phone, with how it stands, and goes when the Mac leaves', () async {
    expect(onPhone.shown, isNull);
    mac.channel = hang;
    mac.notifyListeners();
    await settle();
    final s = onPhone.shown!;
    expect(s.deviceName, 'Mac');
    expect(s.channel.name, 'Friday hang');
    expect(s.channel.circle, 'circle-1', reason: 'enough of the call to join it from the phone');
    expect(s.muted, isFalse);
    expect(onMac.shown, isNull, reason: 'the Mac is in the call itself');

    mac.muted = true;
    mac.volume = 140;
    mac.notifyListeners();
    await settle();
    expect(onPhone.shown!.muted, isTrue);
    expect(onPhone.shown!.volume, 140);

    await mac.leave();
    await settle();
    expect(onPhone.shown, isNull);
  });

  test('the phone mutes, deafens, turns down and hangs up the Mac\'s call', () async {
    mac.channel = hang;
    mac.notifyListeners();
    await settle();
    final s = onPhone.shown!;

    await onPhone.ask(s, 'mute', true);
    expect(onPhone.shown!.muted, isTrue, reason: 'shown at once, before the Mac answers');
    await settle();
    expect(mac.muted, isTrue);

    await onPhone.ask(onPhone.shown!, 'deafen', true);
    await settle();
    expect(mac.deafened, isTrue);

    await onPhone.ask(onPhone.shown!, 'volume', 60);
    await settle();
    expect(mac.volume, 60);
    expect(onPhone.shown!.volume, 60);

    await onPhone.ask(onPhone.shown!, 'leave');
    await settle();
    expect(mac.channel, isNull);
    expect(onPhone.shown, isNull);
  });

  test('Switch to this device joins the call on the phone, and the phone shows no remote for it', () async {
    mac.channel = hang;
    mac.notifyListeners();
    await settle();
    await onPhone.switchHere(onPhone.shown!);
    expect(phone.joined.single.seed, friday);
    expect(phone.joined.single.circle, 'circle-1');
    await settle();
    expect(onPhone.shown, isNull);
  });

  test('only this account\'s own devices are heard, and only the device named does what is asked', () async {
    mac.channel = hang;
    mac.notifyListeners();
    await settle();
    // From someone else: nothing.
    await onMac.received({'t': 'rcc', 'd': 'stranger', 'to': 'mac-1', 'c': 'mute', 'v': true}, mine: false);
    expect(mac.muted, isFalse);
    // To another device of the account: not this one's to do.
    await onMac.received({'t': 'rcc', 'd': 'phone-1', 'to': 'laptop-2', 'c': 'leave'}, mine: true);
    expect(mac.channel, isNotNull);
  });

  test('a device that starts later is told of a call already going, when it asks', () async {
    mac.channel = hang;
    mac.notifyListeners();
    await settle();
    final laptopPort = _Port(hub, 'laptop-2', 'Windows PC');
    final laptop = laptopPort.call = RemoteCall(port: laptopPort, seat: laptopPort.seat, here: _Here());
    addTearDown(laptop.dispose);
    expect(laptop.shown, isNull);
    await laptopPort.sendMine(Envelope(kind: 'voice', body: {'t': 'rcq', 'd': 'laptop-2'}));
    await settle();
    expect(laptop.shown?.deviceName, 'Mac');
  });

  test('a call not heard from in a while is forgotten; one put away stays away until the next call', () async {
    var now = DateTime(2026, 12, 1, 12);
    final p = _Port(_Hub(), 'phone-9', 'Android phone');
    final r = p.call = RemoteCall(port: p, here: _Here(), now: () => now);
    addTearDown(r.dispose);
    await r.received({'t': 'rcs', 'd': 'mac-1', 'n': 'Mac', 'c': {'s': a, 'n': 'A'}, 'm': 0, 'f': 0, 'o': 100}, mine: true);
    expect(r.shown?.channel.name, 'A');
    await r.hide(r.shown!);
    expect(r.shown, isNull);
    await r.received({'t': 'rcs', 'd': 'mac-1', 'n': 'Mac', 'c': {'s': a, 'n': 'A'}, 'm': 1, 'f': 0, 'o': 100}, mine: true);
    expect(r.shown, isNull, reason: 'the same call, still put away');
    await r.received({'t': 'rcs', 'd': 'mac-1', 'n': 'Mac', 'c': {'s': b, 'n': 'B'}, 'm': 0, 'f': 0, 'o': 100}, mine: true);
    expect(r.shown?.channel.name, 'B', reason: 'a new call is shown again');
    now = now.add(RemoteCall.stale + const Duration(seconds: 1));
    await r.received({'t': 'rcs', 'd': 'other', 'n': 'Linux PC', 'c': {'s': c, 'n': 'C'}, 'm': 0, 'f': 0, 'o': 100}, mine: true);
    expect(r.elsewhere.map((s) => s.channel.name), ['C'], reason: 'B was not heard from again in time');
  });

  test('a call muted by a moderator is not unmuted from the phone', () async {
    mac.channel = hang;
    mac.muted = true;
    mac.locked = true;
    mac.notifyListeners();
    await settle();
    expect(onPhone.shown!.locked, isTrue);
    await onPhone.ask(onPhone.shown!, 'mute', false);
    expect(onPhone.shown!.muted, isTrue, reason: 'not shown unmuted');
    await settle();
    expect(mac.muted, isTrue);
  });
}
