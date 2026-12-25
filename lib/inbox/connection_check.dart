/// Whether each network signed in to still answers, and keeping it so (Matt, 2026-12-25: "add ack to the social
/// connections so they ping their connection somehow … keeps the services active so they dont disconnect over time and
/// show the connection status on the connection tab").
///
/// Being signed in says nothing of the connection: a network whose connection had died still read "Signed in", and its
/// chats were only quiet. So each is asked every few minutes ([InboxNetwork.ping]), says itself as its connection goes
/// and comes ([ConnectionCheck.said]), and where one stays down although this device is online, it is begun afresh
/// ([InboxNetwork.reconnect]). Settings › Connections shows what comes of it.
///
/// What a check costs the service is each network's own to say: for most it reads the answers the connection's own
/// keep-alive had, and asks for nothing more (native/bridges/ACCOUNT_HELPERS.md).
library;

import 'dart:async';
import 'dart:io' show InternetAddressType, NetworkInterface;

import 'package:flutter/foundation.dart';

import '../app/app_seen.dart';
import 'inbox_network.dart';

/// How a network's connection stands. [none] where it is not signed in, or has no way to say.
enum LinkState {
  none,

  /// Signed in, and not connected yet since the app started.
  connecting,
  up,

  /// The connection looks open, but the service gave no answer.
  silent,

  /// Lost a moment ago: it comes back by itself.
  lost,

  /// Lost for a while.
  down,

  /// This device has no network to reach it over.
  offline,

  /// The service will not have this device for now, and says why ([LinkAnswer.held]).
  held,
}

/// What is known of one network's connection.
class _Link {
  bool? up;
  LinkAnswer? answer;
  DateTime? checked, byHand, lostAt, begun;
  int begins = 0;
  bool wasUp = false;
  Future<void>? asking;
}

class ConnectionCheck extends ChangeNotifier {
  ConnectionCheck({DateTime Function()? now, Future<bool> Function()? online})
      : _now = now ?? DateTime.now,
        _online = online ?? _hasNetwork;

  static ConnectionCheck instance = ConnectionCheck();

  final DateTime Function() _now;
  final Future<bool> Function() _online;
  final Map<InboxNetwork, _Link> _links = {};
  List<InboxNetwork> Function() _networks = () => const [];
  PacedTimer? _timer;
  DateTime? _looked;
  Listenable? _changes;
  bool _offline = false, _disposed = false;

  /// The app was put away since the last look, so the looks came at [_lookAway]'s pace.
  bool _wasAway = false;

  /// How often each network is asked: while the app can be seen, and while it can't. One whose connection is down, or
  /// that gave no answer, is asked at every look.
  static const every = Duration(minutes: 5), everyAway = Duration(minutes: 15);

  /// How often it is looked at which are due.
  static const _look = Duration(minutes: 1), _lookAway = Duration(minutes: 5);

  /// How long a check may take, and how soon after one of their own the person may have another.
  static const _wait = Duration(seconds: 45), _again = Duration(seconds: 10);

  /// Down this long is no longer a moment.
  static const longer = Duration(minutes: 3);

  /// How long a connection is down before it is begun afresh, once its own tries have had their time (five minutes
  /// apart, at the longest); then after thirty minutes more, and every hour. Services mind an app that keeps knocking.
  static Duration beginAfter(int begins) => switch (begins) { 0 => const Duration(minutes: 10), 1 => const Duration(minutes: 30), _ => const Duration(hours: 1) };

  /// Begins looking after [networks]. [changes] tells of one signed in to, which is asked at once, and of one signed out
  /// of: with none signed in to, nothing ticks.
  void follow(List<InboxNetwork> Function() networks, {Listenable? changes}) {
    _networks = networks;
    _changes?.removeListener(_changed);
    _changes = changes?..addListener(_changed);
    AppSeen.now
      ..removeListener(_seen)
      ..addListener(_seen);
    _pace();
  }

  void _pace() {
    if (shown.isNotEmpty == (_timer != null)) return;
    if (_timer case final timer?) {
      timer.cancel();
      _timer = null;
    } else {
      _looked = _now();
      _timer = PacedTimer(_look, _lookAway, () => unawaited(look()));
    }
  }

  void _seen() {
    if (!AppSeen.now.value) _wasAway = true;
  }

  void _changed() {
    _links.removeWhere((n, _) => !_can(n));
    _pace();
    for (final n in shown) {
      final l = _of(n);
      if (l.checked == null && l.asking == null) scheduleMicrotask(() => unawaited(check(n)));
    }
  }

  /// The networks whose connection can be shown: signed in to, and able to say.
  List<InboxNetwork> get shown => [for (final n in _networks()) if (_can(n)) n];

  static bool _can(InboxNetwork n) => !n.soon && n.state == InboxState.ready && n.canPing;

  /// Looks at every network, and asks those that are due.
  @visibleForTesting
  Future<void> look() async {
    final now = _now();
    final gap = now.difference(_looked ?? now);
    _looked = now;
    _links.removeWhere((n, _) => !_can(n));
    final seen = AppSeen.now.value;
    final slept = gap > (seen && !_wasAway ? _look : _lookAway) + const Duration(minutes: 2);
    _wasAway = !seen;
    await Future.wait([
      for (final n in shown)
        () async {
          if (slept) await _quietly(n.afterSleep);
          final l = _of(n);
          final due = slept || l.up != true || l.answer?.answered == false || l.checked == null || now.difference(l.checked!) >= (seen ? every : everyAway);
          if (due) await _ask(n);
          await _mend(n);
        }(),
    ]);
  }

  /// Asks every network now: [byHand] where the person asked, and each service itself is asked where it can be. Those
  /// asked a moment ago are not asked again.
  Future<void> checkAll({bool byHand = false}) => Future.wait([for (final n in shown) check(n, byHand: byHand)]);

  /// The same for one.
  Future<void> check(InboxNetwork n, {bool byHand = false}) async {
    if (!_can(n)) return;
    final l = _of(n), now = _now();
    final last = byHand ? l.byHand : l.checked;
    if (last != null && now.difference(last) < (byHand ? _again : _look)) return;
    if (byHand) l.byHand = now;
    await _ask(n, byHand: byHand);
  }

  Future<void> _ask(InboxNetwork n, {bool byHand = false}) {
    final l = _of(n);
    return l.asking ??= () async {
      _tell();
      LinkAnswer? a;
      try {
        a = await n.ping(now: byHand).timeout(_wait);
      } catch (_) {
        // Its helper isn't running, or gives no answer: no connection to speak of.
      }
      // Signed out of meanwhile, or in to another account: what was asked says nothing now.
      if (!identical(_links[n], l) || !_can(n)) return;
      l.answer = a ?? LinkAnswer(connected: false, answered: false, heard: l.answer?.heard);
      l.checked = _now();
      _set(l, l.answer!.connected);
      if (l.up != true || !l.answer!.answered) {
        _offline = !await _online();
        if (_offline) _notDown();
      }
    }()
        .whenComplete(() {
      l.asking = null;
      _tell();
    });
  }

  /// The network says that its connection came up, or went, by itself.
  void said(InboxNetwork n, bool up) {
    final l = _of(n);
    if (l.up == up && (!up || l.answer?.answered != false)) return;
    _set(l, up);
    // Up again is an answer; what an earlier check said no longer stands.
    if (up) l.answer = LinkAnswer(connected: true, answered: true, heard: _now());
    _tell();
  }

  /// Signed out of [n]: what was known of its connection was that account's.
  void forget(InboxNetwork n) {
    if (_links.remove(n) != null) _tell();
  }

  /// With no network there is nothing any of them could have done: how long each has been down is counted from the end of
  /// that, or all would be begun afresh as the network is back, over their own tries.
  void _notDown() {
    for (final l in _links.values.where((l) => l.lostAt != null)) {
      l
        ..lostAt = _now()
        ..begun = null
        ..begins = 0;
    }
  }

  void _set(_Link l, bool up) {
    l.up = up;
    if (up) {
      l
        ..lostAt = null
        ..begun = null
        ..begins = 0
        ..wasUp = true;
      _offline = false;
    } else {
      l.lostAt ??= _now();
    }
  }

  /// Begins [n]'s connection afresh where it has been down too long for its own tries to mend it.
  Future<void> _mend(InboxNetwork n) async {
    final l = _of(n);
    final lost = l.lostAt;
    if (l.up != false || lost == null || l.answer?.held != null || _offline || !_can(n)) return;
    final now = _now();
    if (now.difference(l.begun ?? lost) < beginAfter(l.begins)) return;
    // One that had better not be, with a message on its way say, is asked again at the next look.
    var begun = false;
    await _quietly(() async => begun = await n.reconnect());
    if (!begun) return;
    l
      ..begun = now
      ..begins += 1;
  }

  /// How [n]'s connection stands.
  LinkState stateOf(InboxNetwork n) {
    if (!_can(n)) return LinkState.none;
    final l = _links[n];
    if (l == null || l.up == null) return LinkState.connecting;
    if (l.answer?.held != null && l.up != true) return LinkState.held;
    if (l.up == true && l.answer?.answered != false) return LinkState.up;
    if (_offline) return LinkState.offline;
    if (l.up == true) return LinkState.silent;
    if (_now().difference(l.lostAt ?? _now()) >= longer) return LinkState.down;
    return l.wasUp ? LinkState.lost : LinkState.connecting;
  }

  /// What the last check of [n] said; null before the first.
  LinkAnswer? answerOf(InboxNetwork n) => _links[n]?.answer;

  /// When [n] was last asked; null before the first.
  DateTime? checkedAt(InboxNetwork n) => _links[n]?.checked;

  /// Whether [n] is being asked now, or any is.
  bool checking([InboxNetwork? n]) => n == null ? _links.values.any((l) => l.asking != null) : _links[n]?.asking != null;

  _Link _of(InboxNetwork n) => _links.putIfAbsent(n, _Link.new);

  static Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } catch (_) {}
  }

  /// What a VPN, a virtual machine or a container leaves in place with no network behind it.
  static final _notANetwork = RegExp(r'^(utun|tun\d|tap\d|wg\d|bridge\d|vmnet|vmenet|vboxnet|virbr|docker|br-|veth[0-9a-f]|awdl|llw)|^vEthernet \((WSL|Default Switch)|VirtualBox|VMware');

  /// Whether [names] are of networks this device could reach a service over.
  @visibleForTesting
  static bool anyNetwork(Iterable<String> names) => names.any((n) => !_notANetwork.hasMatch(n));

  /// Whether this device has an address of its own on any network. Nothing is sent to find out. Taken to be so where it
  /// can't be told.
  static Future<bool> _hasNetwork() async {
    try {
      final all = await NetworkInterface.list(includeLoopback: false, includeLinkLocal: false).timeout(const Duration(seconds: 5));
      return anyNetwork([
        for (final i in all)
          if (i.addresses.any((a) => a.type == InternetAddressType.IPv4 || a.type == InternetAddressType.IPv6)) i.name,
      ]);
    } catch (_) {
      return true;
    }
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _changes?.removeListener(_changed);
    AppSeen.now.removeListener(_seen);
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
