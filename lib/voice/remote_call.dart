/// A call on one of your devices, worked from another (GMFB-67, Kevin: "If one device is in a call, it would be really
/// convenient to use other devices to control things like mute and deafen and call volume. For example if I were
/// chatting from my pc a large control panel on my phone with a big mute button could be nice. Just don't forget a
/// switch to this device button would be important.").
///
/// Said between this account's own devices in sealed `voice` envelopes through the hub, as a friend's call answered on
/// one device is (lib/voice/friend_calls.dart, `answered`), each naming the device it is from (`d`):
///
/// - **rcs**, the device in a call says how it stands: the call (its channel), muted, deafened and the output volume;
///   again whenever one changes and periodically while it lasts, and `e: 1` once it has left. A state not heard again in
///   [stale] is taken as gone (that device closed, or lost the hub).
/// - **rcc**, another device asks the one in the call (`to`) to mute or unmute, deafen or undeafen, set the output
///   volume, or leave. Only this account's own devices are listened to, and only the one named does it.
/// - **rcq**, a device that has just started, or has come back, asks whether any other is in a call; one that is says so.
///
/// Switch to this device is joining the call here: the device in it is moved out by the call itself, as any device of
/// the same person coming into a call moves the last one out (VoiceSession's takeover, GMFB-50).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/packet.dart';

import '../app_core.dart';
import '../net/hub_carrier.dart' show HubCarrier;
import '../net/net.dart';
import '../platform_info.dart';
import 'channels.dart';
import 'voice.dart';

/// How a call on another of your devices stands, as that device last said.
@immutable
class RemoteCallState {
  const RemoteCallState({
    required this.device,
    required this.deviceName,
    required this.channel,
    this.muted = false,
    this.deafened = false,
    this.volume = 100,
    this.locked = false,
    required this.heard,
  });

  /// Which device is in the call, and what it is called ("Mac", "Android phone").
  final String device, deviceName;

  /// The call: what Switch to this device joins.
  final VoiceChannel channel;
  final bool muted, deafened;

  /// The output volume there, in percent (0 to VoiceSettings.maxVolume).
  final int volume;

  /// Muted by a moderator: unmuting from here does nothing, as it does nothing there.
  final bool locked;

  /// When it was last heard from.
  final DateTime heard;
}

/// A short device name for the controls on the other devices.
String thisDeviceWord() {
  if (PlatformInfo.isWeb) return 'browser';
  if (PlatformInfo.isMacOS) return 'Mac';
  if (PlatformInfo.isWindows) return 'Windows PC';
  if (PlatformInfo.isLinux) return 'Linux PC';
  if (PlatformInfo.isIOS) return 'iPhone';
  if (PlatformInfo.isAndroid) return 'Android phone';
  return 'other device';
}

/// What a call here is, as this device's own call stands: what [RemoteCall] says of it and does to it.
abstract class RemoteCallHere {
  /// The call this device is in now, with how it stands; null where it is in none.
  ({VoiceChannel channel, bool muted, bool deafened, bool locked, int volume})? get now;

  /// Told when any of it changes.
  Listenable get changes;

  void setMuted(bool on);
  void setDeafened(bool on);
  void setVolume(int percent);
  Future<void> leave();

  /// Comes into [channel] from this device, which moves the call here from the one in it.
  Future<void> join(VoiceChannel channel);
}

/// The app's: Voice's own call.
class _VoiceHere implements RemoteCallHere {
  Voice get _v => Voice.instance;

  @override
  ({VoiceChannel channel, bool muted, bool deafened, bool locked, int volume})? get now {
    final s = _v.session;
    if (s == null || !s.joined) return null;
    return (channel: s.channel, muted: s.muted, deafened: s.deafened, locked: s.locked, volume: _v.settings.outputVolume);
  }

  @override
  Listenable get changes => Listenable.merge([_v.shape, if (_v.app != null) _v.app!]);

  @override
  void setMuted(bool on) => _v.session?.setMuted(on);
  @override
  void setDeafened(bool on) => _v.session?.setDeafened(on);
  @override
  void setVolume(int percent) {
    _v.app?.set('voice_out_volume', '$percent');
    unawaited(_v.settingsChanged());
  }

  @override
  Future<void> leave() => _v.leave();
  @override
  Future<void> join(VoiceChannel channel) => _v.join(channel);
}

/// What [RemoteCall] sends through and who it is: the account's own devices through the hub and the account's own room.
/// A test gives its own.
abstract class RemoteCallPort {
  /// Which of the account's devices this is (HubCarrier.device), and what it is called.
  String get device;
  String get deviceName;

  /// Sends to this account's own other devices; with [live], to those that are there now and kept nowhere, where that
  /// can be told (a call's beat).
  Future<void> sendMine(Envelope envelope, {bool live = false});
}

class _NetPort implements RemoteCallPort {
  @override
  String get device => HubCarrier.device;
  @override
  String get deviceName => thisDeviceWord();

  /// By the hub, and live in the account's own room (lib/net/own_room.dart), which reaches a device of the account on
  /// another relay: by the hub alone, a call on one could not be seen or worked from the other (found as the account's
  /// own room was made, 2026-12-07). Kept nowhere: how a call stands is nothing to a device that comes later, which
  /// asks ([RemoteCall.watch]). But the hub keeps what it is handed for a device that is away: what is said again and
  /// again ([live]) goes by the room alone, or every beat of a call waited there for the phone to open. Only where this
  /// device is not in the room just now does it go by the hub, as the rest does.
  @override
  Future<void> sendMine(Envelope envelope, {bool live = false}) async {
    if (live &&
        (await Net.instance.sendMine(
          Envelope(kind: envelope.kind, body: envelope.body, ack: false),
          room: 'live',
          relay: false,
        )).sent) {
      return;
    }
    await Net.instance.sendMine(envelope, hubOnly: true, room: 'live');
  }
}

/// Tells this account's other devices how a call here stands and does what they ask of it; and keeps how a call on
/// another of them stands, for the remote control (lib/ui/calls/remote_call_ui.dart).
class RemoteCall extends ChangeNotifier {
  RemoteCall({RemoteCallPort? port, RemoteCallHere? here, DateTime Function()? now, AppCore? seat, bool probe = true})
    : _port = port ?? _NetPort(),
      _here = here ?? _VoiceHere(),
      _now = now,
      _probe = probe,
      _given = seat;
  static RemoteCall instance = RemoteCall();

  final RemoteCallPort _port;
  final RemoteCallHere _here;
  final DateTime Function()? _now;
  final AppCore? _given;
  @visibleForTesting
  static final stale = Duration(milliseconds: core.remoteStale());

  bool _watching = false, _own = false;
  final bool _probe;
  AppCore? _seat;
  core.CorePart? _part;
  StreamSubscription<core.RemoteCalls?>? _changes;
  RemoteCallState? shown;
  List<RemoteCallState> elsewhere = const [];

  core.Core get _core {
    if (_seat case final seat?) return seat.running;
    final app = _port is _NetPort && _here is _VoiceHere ? Voice.instance.app : null;
    _own = app == null && _given == null;
    final seat = _seat = _given ?? (app == null ? AppCore(now: _now) : AppCore.of(app));
    seat.remote = this;
    seat.running.add(
      _part = core.CorePart(
        begin: (core) {
          core.remoteBegin(device: _port.device, name: _port.deviceName, watch: _watching, probe: _probe).ignore();
          _changed();
        },
      ),
    );
    _changes = seat.running.remoteCalls().listen(_show, onError: (_) {});
    return seat.running;
  }

  void _show(core.RemoteCalls? state) {
    if (state == null) return;
    elsewhere = List.unmodifiable([
      for (final it in state.devices)
        RemoteCallState(
          device: it.device,
          deviceName: it.name.isEmpty ? 'other device' : it.name,
          channel: VoiceChannel.of(it.callValue.channel),
          muted: it.callValue.muted,
          deafened: it.callValue.deafened,
          volume: it.callValue.volume,
          locked: it.callValue.locked,
          heard: DateTime.fromMillisecondsSinceEpoch(it.heard),
        ),
    ]);
    shown = state.shown == null ? null : elsewhere[state.shown!];
    notifyListeners();
  }

  void watch() {
    if (_watching) return;
    _watching = true;
    _here.changes.addListener(_changed);
    if (_seat == null) {
      _core;
    } else {
      _core.remoteBegin(device: _port.device, name: _port.deviceName, watch: true, probe: _probe).ignore();
      _changed();
    }
    _routes();
    Net.instance.addListener(_routes);
  }

  bool? _in;
  void _routes() {
    final own = Net.instance.own;
    final step = core.remoteRoute(previous: _in, joined: own?.joined ?? false, siblings: own?.siblings ?? false);
    if (step.probe) _core.remoteBack().ignore();
    _in = step.known;
  }

  void _changed() {
    final n = _here.now;
    _core.remoteHere(n == null ? null : (channel: n.channel.wire, muted: n.muted, deafened: n.deafened, locked: n.locked, volume: n.volume)).ignore();
  }

  void send(String packet, bool live) {
    final envelope = Envelope(kind: 'voice', body: jsonDecode(packet) as Map<String, dynamic>);
    _port.sendMine(envelope, live: live).ignore();
  }

  void change(core.RemoteCommand command, int value) {
    switch (command) {
      case core.RemoteCommand.mute:
        _here.setMuted(value != 0);
      case core.RemoteCommand.deafen:
        _here.setDeafened(value != 0);
      case core.RemoteCommand.volume:
        _here.setVolume(value);
      case core.RemoteCommand.leave:
        unawaited(_here.leave());
    }
  }

  Future<void> received(Map<String, Object?> b, {required bool mine, int? at}) => _core.remoteHeard(mine: mine, time: at ?? 0, packet: jsonEncode(b));

  Future<void> ask(RemoteCallState s, String command, [Object? value]) => _core.remoteAsk(
    device: s.device,
    command: core.RemoteCommand.values.byName(command),
    value: core.remoteValue(value is num ? value.toInt() : null, value == true),
  );

  Future<void> switchHere(RemoteCallState s) async {
    await _here.join(s.channel);
    await _core.remoteMoved(s.device, s.channel.room);
  }

  Future<void> hide(RemoteCallState s) => _core.remoteHide(s.device);

  @override
  void dispose() {
    if (_watching) _here.changes.removeListener(_changed);
    Net.instance.removeListener(_routes);
    _watching = false;
    unawaited(_changes?.cancel());
    if (_seat case final seat?) {
      if (identical(seat.remote, this)) {
        seat.remote = null;
        seat.running.remoteEnd().ignore();
      }
      if (_part case final part?) seat.running.remove(part);
      if (_own) seat.end().ignore();
      _seat = null;
    }
    super.dispose();
  }
}
