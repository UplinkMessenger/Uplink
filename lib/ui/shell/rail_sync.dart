/// The rail's order and folders, the same on every device of the account (GMFB-157, @kevin: "It would be great to be able
/// to sort circles into folders especially if you have like slack and discord linked"). The order itself is
/// lib/ui/shell/rail_order.dart's.
///
/// It goes between the account's devices as the note does (lib/notes/notes_doc.dart), sealed to the account's own key:
/// the order whole, with when the person last changed it, kept for the devices that are away. As the app starts, and
/// when another device says it is here, this one says its order to those that are there, by the account's own room
/// alone (so a closed phone isn't woken for it), and one with a newer order answers with that.
///
/// The newer order wins, whole. One put in order before this was synced has no time of its own, and any change made since
/// wins over it; between two of those, the one with more folders, then the longer, so every device settles on the same one.
/// Circles and workspaces that aren't on a device keep their places in the order (RailOrder.arrange). Which folders
/// are open is each device's own.
///
/// The room keeps what it is given for a month, and a device that is not in it hears nothing, so the order is on the
/// account's record on the relay too (lib/account/shared_choices.dart), where a device finds it however long it was away.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../account/shared_choices.dart';
import '../../app_state.dart';
import '../../friends/buddies.dart';
import '../../net/net.dart';
import '../../net/own_room.dart';
import 'package:uplink_crypto/packet.dart';
import '../../sms.dart';
import 'rail_order.dart';

/// Where [RailSync] keeps what it knows, and how it reaches the account's other devices. The app's is
/// [AppRailSyncPort]; a test's is its own.
abstract class RailSyncPort {
  String read();
  void write(String json);

  /// Sends [body] to the account's other devices, [keep] for those away too. Whether it went.
  Future<bool> send(Map<String, Object?> body, {required bool keep});

  /// Who is signed in to here; empty where it isn't known yet.
  String get account;

  /// Now, in milliseconds since the epoch.
  int now();
}

class RailSync {
  RailSync(this._order, this._port) {
    Object? kept;
    try {
      kept = jsonDecode(_port.read());
    } catch (_) {}
    if (kept is Map) {
      _account = kept['me'] is String ? kept['me'] as String : '';
      _at = kept['at'] is int ? kept['at'] as int : 0;
      _told = kept['told'] is int ? kept['told'] as int : 0;
    } else {
      _at = _unsaid;
    }
    _order.onChanged = _changed;
  }

  static RailSync? _instance;
  static RailSync? get instance => _instance;

  /// The app's own, once.
  static void startApp(AppState app) {
    if (_instance != null) return;
    final port = AppRailSyncPort(app);
    final sync = _instance = RailSync(RailOrder.of(app), port);
    port.listen(sync);
    unawaited(sync.say());
  }

  /// What a message about the rail is sent as.
  static const kind = 'rail-mine';

  /// How long after a change it is sent, so a run of moves goes once.
  static const sendAfter = Duration(seconds: 2);

  /// How soon what could not be sent (the network not up yet, as the app starts) is tried again, and how many times.
  static const retry = Duration(seconds: 5);
  static const tries = 24;

  final RailOrder _order;
  final RailSyncPort _port;

  /// Whose order this is, when the person last changed it (on any device), and the last change of this device's that
  /// was sent.
  String _account = '';
  int _at = 0, _told = 0;

  Timer? _later;
  int _failed = 0;

  /// When an order kept before it was synced was made, or another account's: before any change since, after none at all.
  int get _unsaid => _order.shared == '[]' ? 0 : 1;

  void _write() => _port.write(jsonEncode({'me': _account, 'at': _at, 'told': _told}));

  /// Another account signed in to here than the one the order is of (another person's, or the same one started over
  /// with new keys): the order stays, and gives way to any that account has.
  void _whose() {
    final me = _port.account;
    if (me.isEmpty || me == _account) return;
    if (_account.isNotEmpty) {
      _at = _unsaid;
      _told = 0;
    }
    _account = me;
    _write();
  }

  void _changed() {
    _whose();
    // Later than the order it replaces, whatever this device's clock says.
    final now = _port.now();
    _at = now > _at ? now : _at + 1;
    _write();
    SharedChoices.instance?.touched();
    _failed = 0;
    _again(sendAfter);
  }

  void _again(Duration after) {
    _later?.cancel();
    _later = Timer(after, () => unawaited(say()));
  }

  Map<String, Object?> _body({bool ask = false}) => {...said, if (ask) 'ask': 1};

  /// The order here, with when the person last changed it.
  Map<String, Object?> get said => {'at': _at, 'order': _order.shared};

  /// Which of two orders as [said] is kept: above 0 the first, below 0 the second. One that is none gives way.
  static int newer(Object? a, Object? b) {
    ({int at, String order})? read(Object? said) => said is Map && said['at'] is int && said['order'] is String ? (at: said['at'] as int, order: said['order'] as String) : null;
    final one = read(a), two = read(b);
    if (one == null || two == null) return (one == null ? 0 : 1) - (two == null ? 0 : 1);
    return _compare(one.at, one.order, two.at, two.order);
  }

  /// Says the order here to the account's other devices: kept for them where it has a change not sent yet, else to
  /// those that are there, which answer where theirs is newer. Tried again where it did not go.
  Future<void> say() async {
    _later?.cancel();
    _whose();
    final at = _at, keep = at > _told;
    if (await _port.send(_body(ask: !keep), keep: keep)) {
      _failed = 0;
      if (keep && at > _told) {
        _told = at;
        _write();
      }
      return;
    }
    if (++_failed <= tries && !(_later?.isActive ?? false)) _again(retry);
  }

  /// Something another device of the account said of its rail.
  void heard(Map body) {
    final at = body['at'], order = body['order'];
    if (at is! int || order is! String) return;
    try {
      if (jsonDecode(order) is! List) return;
    } catch (_) {
      return;
    }
    _whose();
    final which = _compare(at, order, _at, _order.shared);
    if (which > 0) {
      // Theirs, as they said it: nothing of this device's is left to send.
      _later?.cancel();
      _at = _told = at;
      _write();
      SharedChoices.instance?.touched();
      if (order != _order.shared) _order.replaceWith(order);
    } else if (which < 0 && body['ask'] == 1) {
      unawaited(_port.send(_body(), keep: false));
    }
  }

  /// Which of two orders is kept: above 0 the first, below 0 the second, 0 where they are the same.
  static int _compare(int at, String order, int at2, String order2) {
    if (at != at2) return at.compareTo(at2);
    if (order == order2) return 0;
    int folders(String o) => RailOrder.decode(o).whereType<RailFolder>().length;
    final f = folders(order).compareTo(folders(order2));
    if (f != 0) return f;
    final l = order.length.compareTo(order2.length);
    return l != 0 ? l : order.compareTo(order2);
  }

  @visibleForTesting
  void dispose() {
    _later?.cancel();
    _order.onChanged = null;
  }
}

/// The app's: kept with the app's choices, and sent to the account's own devices.
class AppRailSyncPort implements RailSyncPort {
  AppRailSyncPort(this.app, {Net? network}) : _network = network ?? Net.instance;
  final AppState app;
  final Net _network;

  static const _key = 'rail_order_sync';

  @override
  String read() => app.choice(_key, '');

  @override
  void write(String json) => app.keep(_key, json);

  @override
  int now() => DateTime.now().millisecondsSinceEpoch;

  @override
  String get account => _network.id ?? '';

  /// Only where this install runs the account's own network: a computer that follows its phone has none.
  @override
  Future<bool> send(Map<String, Object?> body, {required bool keep}) async {
    if (!Sms.ownNetwork) return false;
    try {
      // Not kept, by the account's own room alone: the relay would hold it for a phone that is closed, and wake it.
      return (await _network.sendMine(Envelope(kind: RailSync.kind, body: body, ack: keep), room: keep ? 'kept' : 'live', relay: keep)).sent;
    } catch (_) {
      return false;
    }
  }

  /// What the account's other devices say of their rail, and their saying they are here.
  void listen(RailSync sync) {
    _network.listen((r) {
      if (!r.sealed || !Sms.ownNetwork) return;
      final me = Buddies.instance.me?.id;
      if (me == null || r.peer.id != me) return;
      if (r.envelope.kind == RailSync.kind) {
        sync.heard(r.envelope.body);
      } else if (r.envelope.kind == OwnRoom.helloKind) {
        unawaited(sync.say());
      }
    });
  }
}
