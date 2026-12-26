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

class AppCore implements Host {
  AppCore(this._app, {Net? network}) : _network = network ?? Net.instance;

  static final _of = Expando<AppCore>();

  /// The core that keeps what it knows with [app]'s choices.
  static AppCore of(AppState app) => _of[app] ??= AppCore(app);

  /// The choices it keeps things under.
  static const _names = ['rail_order', 'rail_order_sync'];

  final AppState _app;
  final Net _network;

  late final _core = Core({for (final name in _names) name: _app.choice(name, '')}, keep: _app.keep, host: this, opened: (core) {
    if (_me.isNotEmpty) unawaited(core.signedIn(_me));
    if (_started) unawaited(core.railSay());
  });
  String _me = '';

  /// Whether it speaks to the account's other devices.
  bool get started => _started;
  bool _started = false;

  /// The core, told whose account is signed in to here.
  Core get core {
    final me = _network.id ?? '', core = _core;
    if (me.isNotEmpty && me != _me) unawaited(core.signedIn(_me = me));
    return core;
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

  /// Not on a computer that follows its phone, which has no network of the account's. What is not kept goes by the
  /// account's own room alone: the relay would hold it for a phone that is closed, and wake it.
  @override
  Future<bool> sendMine({required String kind, required String body, required bool keep}) async =>
      Sms.ownNetwork && (await _network.sendMine(Envelope(kind: kind, body: jsonDecode(body) as Map<String, Object?>, ack: keep), room: keep ? 'kept' : 'live', relay: keep)).sent;
}
