/// Work account keys travel only inside an authenticated copy for this
/// account. A computer that adopted its phone's identity uses the same
/// encrypted device route as Notes. Signed-in devices also use a relay
/// record so a new device can restore when all the others are offline.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_crypto/packet.dart';

import '../account/own_things.dart';
import '../account/shared_choices.dart';
import '../app_state.dart';
import '../desktop/own_calls.dart';
import '../net/net.dart';
import '../net/own_room.dart';
import '../net/switchboard.dart' show Received;
import '../sms.dart';
import 'work.dart';

/// The stored phone account is consulted only at handover and startup,
/// never synchronously in a widget's build method.
class WorkSync extends SharedPart {
  WorkSync({required this.owner, required this.work, required this.key, required this.current, required this.send});

  static const kind = 'work-v1';
  final String owner;
  final Work work;
  final Future<Uint8List?> Function() key;
  final bool Function() current;
  final Future<bool> Function(Map<String, Object?> body, {required bool keep}) send;
  final changed = ValueNotifier<int>(0);
  bool _closed = false;
  bool _dirty = false;
  String? _lines;
  DateTime? _answered;
  Timer? _retry;
  bool get _active => !_closed && current() && work.active;

  static WorkSync? _activeDevice;
  static String address(AppState app) {
    final signedIn = app.choice('acct_address', '');
    if (signedIn.isNotEmpty) return signedIn;
    final device = _activeDevice;
    return device != null && device._active ? device.owner : '';
  }

  /// Follow the phone only while this is still the identity it handed
  /// over. An explicit sign-out from the phone retires that vault, but
  /// must never affect an independently signed-in desktop.
  static Future<void> phoneChanged(AppState app, {required bool same, required bool cleared, required bool keyed}) async {
    if (app.choice('acct_address', '').isNotEmpty) return;
    final old = _activeDevice;
    if (!same || cleared) {
      if (old != null) {
        old.stop();
        await Work.leave(old.owner);
        if (same && cleared) {
          await Sms.instance.secretKeep(Work.vaultKey(old.owner), '');
        }
      }
      return;
    }
    if (keyed) startApp(app);
  }

  static WorkSync? startApp(AppState app) {
    if (kIsWeb) return null;
    final calls = Sms.calls;
    final signedIn = app.choice('acct_address', '');
    final owner = signedIn.isNotEmpty
        ? signedIn
        : calls is DeskOwnCalls
        ? calls.phoneAccount?.address ?? ''
        : '';
    final old = _activeDevice;
    if (owner.isNotEmpty && old != null && old.owner == owner && old._active) {
      if (!old.ready) unawaited(old.refresh());
      return old;
    }
    old?.stop();
    if (owner.isEmpty || !Sms.ownNetwork || OwnThings.turned) return null;
    final net = Net.instance;
    final it = _activeDevice = WorkSync(
      owner: owner,
      work: Work.forUser(owner),
      current: () => !OwnThings.turned && Sms.ownNetwork && identical(Sms.calls, calls) && app.choice('acct_address', '') == signedIn,
      key: () async => (await net.mine())?.key,
      send: (body, {required keep}) async => (await net.sendMine(
        Envelope(kind: kind, body: body),
        room: keep ? 'kept' : 'live',
      )).sent,
    );
    net.listen(it.received);
    unawaited(it.start());
    return it;
  }

  Future<void> start() {
    work.onLeave = stop;
    work.onAccountsSaved = _saved;
    return refresh();
  }

  void stop() {
    _closed = true;
    _retry?.cancel();
    work.onAccountsSaved = null;
    work.onLeave = null;
    _lines = null;
    if (identical(_activeDevice, this)) {
      Net.instance.unlisten(received);
      _activeDevice = null;
    }
  }

  Future<void> received(Received event) async {
    if (!_active || !event.sealed || event.peer.id != Net.instance.id) return;
    final packet = event.envelope;
    if (packet.kind == OwnRoom.helloKind) {
      await refresh();
    } else if (packet.kind == kind) {
      await receive(packet.body);
    }
  }

  void _saved() {
    _dirty = true;
    unawaited(refresh(ask: false));
  }

  void _later() {
    if (!_active || _retry != null) return;
    _retry = Timer(const Duration(seconds: 30), () {
      _retry = null;
      unawaited(refresh());
    });
  }

  Future<void> refresh({bool ask = true}) async {
    if (!_active) return;
    try {
      final sync = await _merge('');
      if (!sync || !_active) return;
      final lines = _lines!;
      if (_dirty || ask) {
        final sent = await send({if (ask) 'ask': true, if (lines != '{}') 'copy': lines}, keep: _dirty);
        if (!_active) return;
        if (sent && _lines == lines) {
          _dirty = false;
          _retry?.cancel();
          _retry = null;
        } else if (!sent) {
          _later();
        }
      }
    } catch (_) {
      _later();
    }
  }

  Future<void> receive(Map<String, Object?> body) async {
    if (!_active) return;
    final incoming = body['copy'];
    if (incoming != null && incoming is! String) return;
    try {
      if (!await _merge(incoming as String? ?? '') || !_active) return;
      if (body['ask'] != true || _lines == '{}' || _lines == incoming) return;
      final now = DateTime.now();
      if (_answered != null && now.difference(_answered!) < const Duration(seconds: 2)) {
        return;
      }
      _answered = now;
      if (!await send({'copy': _lines}, keep: false)) _later();
    } catch (_) {
      _later();
    }
  }

  Future<bool> _merge(String incoming) async {
    final mine = await key();
    if (!_active) return false;
    if (mine == null) {
      _later();
      return false;
    }
    final next = await work.exchange(owner, mine, incoming, current: () => _active);
    if (!_active || next == null) return false;
    if (_lines != next) {
      _lines = next;
      changed.value++;
    }
    return true;
  }

  @override
  String get id => 'work_v1';
  @override
  bool get ready => _active && _lines != null;
  @override
  Map<String, Object?> read() => ready ? (jsonDecode(_lines!) as Map).cast() : const {};
  @override
  Future<void> apply(Map<String, Object?> lines) async {
    if (!ready) return;
    if (!await _merge(jsonEncode(lines))) {
      throw StateError('Could not open the Work account copy');
    }
    // A delayed relay record can lose to a local edit or disconnect.
    if (_active && !mapEquals(read(), lines)) changed.value++;
  }
}
