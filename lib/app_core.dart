/// The app's core, running (native/core/src/running.rs), and what it asks of the app: somewhere to keep things, and the
/// account's other devices.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/packet.dart';

import 'app_state.dart';
import 'friends/buddies.dart';
import 'net/net.dart';
import 'net/own_room.dart';
import 'sms.dart';
import 'standalone/chats.dart';

class AppCore with PeopleHost {
  /// A test may give it a clock and timers of its own.
  AppCore({Net? network, DateTime Function()? now, Timer Function(Duration, void Function())? timer}) : _given = network, _now = now, _timer = timer;

  static final _of = Expando<AppCore>();

  /// The device's core, which keeps the rail with [app]'s choices. It is the one with the conversations, where there are any.
  static AppCore of(AppState app) {
    if (_of[app] case final has?) return has;
    final chats = UsernameChats.app?.seat;
    return _of[app] = (chats == null || chats._hasRail ? AppCore() : chats)..keepRail(app);
  }

  final Net? _given;
  Net get _network => _given ?? Net.instance;

  /// The core itself, which each part of the app adds what it keeps to.
  late final running = Core(this, now: _now ?? DateTime.now, timer: _timer ?? _timersOf(Zone.current));
  final DateTime Function()? _now;
  final Timer Function(Duration, void Function())? _timer;

  /// It wakes where it was made, whoever asked last.
  static Timer Function(Duration, void Function()) _timersOf(Zone zone) => (after, then) => zone.run(() => Timer(after, then));
  String _me = '';

  bool _hasRail = false;

  /// Keeps the rail with [app]'s choices.
  void keepRail(AppState app) {
    _hasRail = true;
    running.add(
      CorePart(
        kept: {for (final name in const ['rail_order', 'rail_order_sync']) name: app.choice(name, '')},
        keep: app.keep,
        begin: (core) {
          if (_me.isNotEmpty) unawaited(core.signedIn(_me));
          unawaited(core.railBegin());
          if (_started) unawaited(core.railSay());
        },
      ),
    );
  }

  /// Whether it speaks to the account's other devices.
  bool get started => _started;
  bool _started = false;

  /// The core, told whose account is signed in to here.
  Core get core {
    final me = _network.id ?? '';
    if (me.isNotEmpty && me != _me) unawaited(running.signedIn(_me = me));
    return running;
  }

  /// Speaks to the account's other devices from now on, where the app runs the account's own network.
  void start() {
    if (_started) return;
    _started = true;
    unawaited(core.railSay());
    _network.listen((r) {
      if (!r.sealed || !Sms.ownNetwork || r.peer.id != Buddies.instance.me?.id) return;
      switch (r.envelope) {
        case Envelope(kind: OwnRoom.helloKind):
          unawaited(core.railSay());
        case Envelope(kind: 'rail-mine', body: {'at': final int at, 'order': final String order} && final body):
          unawaited(core.railHeard(at: at, order: order, ask: body['ask'] == 1));
      }
    });
  }

  /// Tells the account's other devices what the person has read here.
  void Function(String address, int at)? onRead;

  @override
  Future<bool> noteRead(String address, int at) async {
    onRead?.call(address, at);
    return onRead != null;
  }

  /// Not on a computer that follows its phone, which has no network of the account's. What is not kept goes by the
  /// account's own room alone: the relay would hold it for a phone that is closed, and wake it.
  @override
  Future<bool> sendMine({required String kind, required String body, required bool keep}) async {
    final said = jsonDecode(body) as Map<String, Object?>;
    if (tellMine(Envelope(kind: kind, body: said), keep: keep) case final told?) return told;
    return Sms.ownNetwork && (await _network.sendMine(Envelope(kind: kind, body: said, ack: keep), room: keep ? 'kept' : 'live', relay: keep)).sent;
  }
}
