import 'dart:async';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../app_core.dart';
import '../net/net.dart' show Net;

/// The room the two meet in: the relay's hub in the app (lib/account/handover_hub.dart), two ends in memory in a test.
abstract class HandoverRoom {
  /// Joins the room [name] with [token]. Throws where the relay can't be reached or won't let this app in.
  Future<void> join(String name, String token);

  /// Says [packet] to whoever else is in the room. Throws where it can't be said.
  void say(Uint8List packet);

  /// What the others in the room said.
  Stream<Uint8List> get heard;

  /// Leaves the room.
  void leave();
}

/// The lifetime of one screen and its room. A test may supply a clock of its own.
class AccountTransfer {
  AccountTransfer({required this.room, required this.relay, this.scan, this.onWords, DateTime Function()? now}) {
    final app = Net.instance.app;
    _own = now != null || app == null;
    _host = _own ? AppCore(now: now) : AppCore.of(app!);
  }

  final HandoverRoom room;
  final String relay;
  final String? scan;
  final void Function(List<String>)? onWords;
  late final AppCore _host;
  late final bool _own;
  core.Core get _core => _host.running;

  static int _last = 0;
  final _session = ++_last;
  void Function()? onChange;
  bool _closed = false;
  StreamSubscription<core.TransferView?>? _shown;
  StreamSubscription<List<core.TransferOrder>>? _orders;
  StreamSubscription<Uint8List>? _heard;
  bool _left = false;
  core.TransferPhase phase = core.TransferPhase.starting;
  String? digits, otherRelay, codeText;

  Future<void> start() async {
    if (_closed) return;
    try {
      _orders = _core.transferOrders(_session).listen(_send, onError: (_) => _failed());
      if (!await _core.transferStart(session: _session, relay: relay, scan: scan)) {
        _failed();
        return;
      }
      if (_closed) return;
      if (scan == null) codeText = await _core.transferPicture(_session);
      if (_closed) return;
      _shown = _core.transferView(_session).listen(_show, onError: (_) => _failed());
    } catch (_) {
      _failed();
    }
  }

  // The feed can end with both a final packet and a request to leave.
  void _send(List<core.TransferOrder> orders) {
    for (final order in orders) {
      if (_left) return;
      switch (order.action) {
        case core.TransferAction.join:
          unawaited(_join(order.room, order.token));
        case core.TransferAction.say:
          try {
            room.say(order.packet);
          } catch (_) {
            // Only the other device can confirm delivery.
          }
        case core.TransferAction.leave:
          _leaveRoom();
      }
    }
  }

  Future<void> _join(String name, String token) async {
    if (_closed) return;
    var joined = false;
    try {
      _heard = room.heard.listen((packet) {
        if (!_closed && !_left) _core.transferPacket(_session, packet).ignore();
      });
      await room.join(name, token);
      joined = true;
    } catch (_) {
      // The core decides what the page shows when joining fails.
    }
    if (_left || _closed) {
      if (joined) room.leave();
      return;
    }
    try {
      await _core.transferJoined(_session, joined);
    } catch (_) {
      _failed();
    }
  }

  void _leaveRoom() {
    if (_left) return;
    _left = true;
    unawaited(_heard?.cancel());
    unawaited(_orders?.cancel());
    room.leave();
  }

  void _failed() {
    if (_closed) return;
    phase = core.TransferPhase.failed;
    _leaveRoom();
    onChange?.call();
  }

  void _show(core.TransferView? view) {
    if (_closed) return;
    if (view == null) return _failed();
    phase = view.phase;
    digits = view.digits;
    otherRelay = view.otherRelay;
    if (phase == core.TransferPhase.done && onWords != null) {
      _core.transferTake(_session).then<void>((words) {
        if (!_closed && words != null) onWords!(words.split(' '));
      }).catchError((_) => _failed());
    }
    onChange?.call();
  }

  Future<bool> approve(List<String> words) async {
    if (_closed) return false;
    try {
      return await _core.transferConfirm(_session, words.join(' '));
    } catch (_) {
      return false;
    }
  }

  void refuse() {
    phase = core.TransferPhase.refused;
    onChange?.call();
    close();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    onChange = null;
    codeText = null;
    unawaited(_shown?.cancel());
    _leave().ignore();
  }

  Future<void> _leave() async {
    try {
      await _core.transferClose(_session);
    } finally {
      _leaveRoom();
      if (_own) await _host.end();
    }
  }
}
