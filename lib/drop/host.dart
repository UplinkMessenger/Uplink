// Connects the Drop and Share Location plugins to the account, friends and network, and keeps what has arrived.
// What arrives is kept in memory for 15 minutes and never written down. The exchange itself is lib/drop/wire.dart.
import 'dart:async';
import 'package:flutter/widgets.dart';
import '../account/account.dart';
import '../app_lock/app_lock.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../net/net.dart';
import 'package:uplink_crypto/packet.dart';
import '../net/switchboard.dart';
import '../platform_info.dart';
import '../plugins/pack/pack.dart';
import '../plugins/plugin.dart';
import '../plugins/registry.dart';
import '../sms.dart';
import '../vault/host.dart' show verifiedBuddy;
import 'wire.dart';

export '../plugins/pack/pack.dart' show CoreFeature;

PackPlugin? transferPlugin(AppState app, {bool location = false}) {
  if (PlatformInfo.isWeb || !Sms.ownNetwork) return null;
  final feature = location ? CoreFeature.sharelocation : CoreFeature.drop;
  final registry = PluginRegistry.instance;
  return registry.plugins
      .whereType<PackPlugin>()
      .where(
        (p) =>
            p.source == PluginSource.reviewed &&
            p.approval != null &&
            !p.paused &&
            p.pack.core == feature &&
            registry.isOn(p, AppStore(app)),
      )
      .firstOrNull;
}

class Parcel {
  Parcel(this.peer, this.data, this.location, this.allowed);
  final String peer;
  final Json data;
  final bool location;
  final Permit allowed;
  final int until = clock() + 900000;
  bool get active => until > clock() && allowed();
  String get from => peer == Net.instance.id
      ? 'My devices'
      : '@${Buddies.instance.byId(peer)?.username}';
}

class Transfers extends ChangeNotifier {
  Transfers._(this.app, this.alert) {
    Net.instance.listen(_receive);
    AppLock.instance.addListener(_clean);
    PluginRegistry.instance.addListener(_clean);
    app.addListener(_clean);
    Net.instance.addListener(_clean);
    Account.instance.addListener(_clean);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _clean());
  }
  static Transfers? _live;
  static Transfers? get live => _live;
  static Transfers bind(AppState app, ValueChanged<String> alert) {
    _live?.dispose();
    return _live = Transfers._(app, alert);
  }

  final AppState app;
  final ValueChanged<String> alert;
  late final Timer _timer;
  final _items = <Parcel>[];
  Iterable<Parcel> inbox(bool pin) =>
      _items.where((p) => p.location == pin && p.active);
  void forget(Parcel item) {
    _items.remove(item);
    notifyListeners();
  }

  final _wires = <bool, TransferWire>{};
  Future<String?> Function()? armed;
  int _epoch = 0;
  int _checking = 0;
  String? get me => Net.instance.id;

  Permit? grant(bool pin) {
    final plugin = transferPlugin(app, location: pin);
    final who = me;
    if (plugin == null ||
        !validId(who) ||
        Buddies.instance.me?.id != who ||
        AppLock.instance.locked) {
      return null;
    }
    final version = _epoch;
    final authorized = PluginRegistry.instance.authorize(plugin, AppStore(app));
    final device = Account.instance.device;
    final address = Account.instance.address;
    return () =>
        identical(_live, this) &&
        version == _epoch &&
        !AppLock.instance.locked &&
        who == me &&
        Buddies.instance.me?.id == who &&
        device == Account.instance.device &&
        address == Account.instance.address &&
        authorized() &&
        identical(plugin, transferPlugin(app, location: pin));
  }

  bool allowed(String peer, bool pin) => peer == me
      ? !pin && Account.instance.signedIn
      : verifiedBuddy(app, peer) && Net.instance.byId(peer)?.key != null;

  TransferWire? _wire(bool pin) {
    final old = _wires[pin];
    if (old != null && old.active) return old;
    old?.close();
    final permit = grant(pin);
    if (permit == null || !permit()) return null;
    return _wires[pin] = TransferWire(
      seat: AppCore.of(app),
      account: me!,
      device: Account.instance.device,
      location: pin,
      permit: permit,
      send: (peer, packet) async {
        if (!permit() || !allowed(peer, pin)) return false;
        final e = Envelope(
          kind: pin ? 'pin.v1' : 'drop.v1',
          body: packet,
          ack: false,
        );
        if (peer == me) {
          return (await Net.instance.sendMine(
            e,
            hubOnly: true,
            // Require a hub-vouched sender on every account packet.
          )).sent;
        }
        final target = Net.instance.byId(peer);
        if (target == null || target.key == null) return false;
        return (await Net.instance.send(target, e)).sent;
      },
      clipboard: () async {
        final one = armed;
        armed = null;
        if (one == null || !permit()) return null;
        return one();
      },
      accept: (peer, data, pulled) {
        if (!permit() || !allowed(peer, pin)) return;
        _items.insert(
          0,
          Parcel(peer, data, pin, () => permit() && allowed(peer, pin)),
        );
        if (_items.length > 32) _items.removeLast();
        notifyListeners();
        if (!pulled) {
          alert(
            pin
                ? 'Location received. Tap the pin in your friend chat.'
                : 'Received in Drop. Open Drop in Plugin settings.',
          );
        }
      },
    );
  }

  Future<bool> offer(
    String peer,
    Json? data,
    Permit current, {
    bool pin = false,
  }) async {
    bool ok() => current() && allowed(peer, pin);
    if (!ok()) return false;
    final wire = _wire(pin);
    if (wire == null) return false;
    return wire.offer(peer, data, ok);
  }

  void _receive(Received r) async {
    final kind = r.envelope.kind;
    final pin = kind == 'pin.v1';
    if ((!pin && kind != 'drop.v1') ||
        !r.sealed ||
        r.peer.key == null ||
        _checking >= 12) {
      return;
    }
    final peer = r.peer.id, packet = r.envelope.body;
    final device = packet['d'];
    if (device is! String || !validId(device) || !allowed(peer, pin)) return;
    final wire = _wire(pin);
    if (wire == null || wire.device == device) return;
    bool current() => wire.active && allowed(peer, pin);
    _checking++;
    try {
      if (peer == me) {
        final hub = r.device;
        if (hub == null ||
            hub.isEmpty ||
            await Friends.instance.vouchOwn(device, hub) == null) {
          return;
        }
      }
      if (current()) await wire.receive(peer, packet, current);
    } catch (_) {
      // Verification failed or a route disappeared.
    } finally {
      _checking--;
    }
  }

  void _clean() {
    if (AppLock.instance.locked) {
      _epoch++;
      armed = null;
    }
    for (final w in _wires.values) {
      w.prune();
    }
    final before = _items.length;
    _items.removeWhere((p) => !p.active);
    if (before != _items.length || AppLock.instance.locked) notifyListeners();
  }

  @override
  void dispose() {
    if (!identical(_live, this)) return;
    _live = null;
    _timer.cancel();
    AppLock.instance.removeListener(_clean);
    PluginRegistry.instance.removeListener(_clean);
    app.removeListener(_clean);
    Net.instance.removeListener(_clean);
    Account.instance.removeListener(_clean);
    Net.instance.unlisten(_receive);
    for (final w in _wires.values) {
      w.close();
    }
    _items.clear();
    armed = null;
    super.dispose();
  }
}
