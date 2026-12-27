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
import 'package:uplink_core/uplink_core.dart' as core;

import '../app/app_seen.dart';
import 'inbox_network.dart';
import 'sign_in_help.dart';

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

/// The app owns the actual connections. The core decides which to ask, how long to wait,
/// what to show on the screen, and when a reconnect is appropriate.
class ConnectionCheck extends ChangeNotifier {
  ConnectionCheck({DateTime Function()? now, Future<bool> Function()? online, SignInHelp? help})
      : _help = help ?? SignInHelp(now: now),
        _online = online ?? _hasNetwork {
    _help.connection = _handle;
    _help.changed = _apply;
  }

  static ConnectionCheck instance = ConnectionCheck(help: SignInHelp.app);
  final SignInHelp _help;
  final Future<bool> Function() _online;
  final _keys = Expando<String>();
  int _counter = 0;
  String _id(InboxNetwork n) => _keys[n] ??= '${++_counter}';
  Map<String, InboxNetwork> _live = {};
  Map<String, core.HelpLink> _links = {};
  final _sleep = <String, Future<void>>{};
  final _pending = <String, Completer<void>>{};
  List<InboxNetwork> Function() _networks = () => const [];
  Listenable? _changes;
  bool _disposed = false;

  static final _times = core.connectionTimes();
  static final every = Duration(milliseconds: _times.every), everyAway = Duration(milliseconds: _times.away);
  static final longer = Duration(milliseconds: _times.longer);
  static Duration beginAfter(int begins) => Duration(milliseconds: core.signInWait(begins));

  void follow(List<InboxNetwork> Function() networks, {Listenable? changes}) {
    _networks = networks;
    _changes?.removeListener(_changed);
    _changes = changes?..addListener(_changed);
    AppSeen.now
      ..removeListener(_seen)
      ..addListener(_seen);
    _help.networks = () {
      _live = {for (final n in shown) _id(n): n};
      return _live.keys.toList();
    };
    unawaited(_help.step(core.HelpEvent.follow, yes: AppSeen.now.value));
  }

  void _seen() => unawaited(_help.step(core.HelpEvent.seen, yes: AppSeen.now.value));
  void _changed() => unawaited(_help.step(core.HelpEvent.signedIn));

  List<InboxNetwork> get shown => [for (final n in _networks()) if (_can(n)) n];
  static core.ConnectionProbe _probe(InboxNetwork n, [int? standing]) =>
      core.connectionProbe(soon: n.soon, ready: n.state == InboxState.ready, ping: n.canPing, standing: standing);
  static bool _can(InboxNetwork n) => _probe(n).eligible;

  @visibleForTesting
  Future<void> look() => _help.step(core.HelpEvent.look);

  Future<void> checkAll({bool byHand = false}) => Future.wait([for (final n in shown) check(n, byHand: byHand)]);

  Future<void> check(InboxNetwork n, {bool byHand = false}) async {
    if (!_can(n) || _disposed) return;
    final id = _id(n);
    _live[id] = n;
    await _help.step(core.HelpEvent.check, id: id, yes: byHand);
    await _pending[id]?.future;
  }

  void said(InboxNetwork n, bool up) {
    if (_disposed) return;
    final id = _id(n);
    _live[id] = n;
    unawaited(_help.step(core.HelpEvent.said, id: id, yes: up));
  }

  void forget(InboxNetwork n) {
    if (_disposed) return;
    final id = _id(n);
    unawaited(_help.step(core.HelpEvent.forget, id: id));
    _live.remove(id);
    _keys[n] = null;
  }

  void _apply(List<core.HelpLink> links) {
    _links = {for (final link in links) link.id: link};
    // A timeout or sign-out ends the wait even if the device never returns.
    for (final id in _pending.keys.toList()) {
      if (_links[id]?.checking != true) _pending.remove(id)!.complete();
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _handle(core.HelpJob job, core.HelpStep result) async {
    final id = job.id;
    final n = _live[id];
    if (n == null || _disposed) return;
    switch (job.task) {
      case core.HelpTask.slept:
        final waking = _sleep[id] = _quietly(n.afterSleep);
        await waking;
        if (identical(_sleep[id], waking)) _sleep.remove(id);
      case core.HelpTask.ping:
        final pending = _pending[id] = Completer<void>();
        unawaited(_ping(n, job, pending));
        await pending.future;
      case core.HelpTask.reconnect:
        await _quietly(() async {
          if (_can(n) && await n.reconnect() && !_disposed && identical(_live[id], n)) {
            await _help.step(core.HelpEvent.begun, id: id);
          }
        });
      default:
        break;
    }
  }

  Future<void> _ping(InboxNetwork n, core.HelpJob job, Completer<void> pending) async {
    bool current() => !_disposed && identical(_pending[job.id], pending) && identical(_live[job.id], n) && _can(n);
    if (_sleep[job.id] case final waking?) await waking;
    if (!current()) return;
    LinkAnswer? answer;
    try {
      answer = await n.ping(now: job.manual);
    } catch (_) {
      // A helper that has stopped has no answer.
    }
    if (!current()) return;
    final online = core.connectionOnline(connected: answer?.connected == true, answered: answer?.answered == true) ?? await _online();
    if (!current()) return;
    // The answer can ask us to reconnect. Let the core record the result before the next look,
    // even though the ping itself is no longer outstanding when _apply runs.
    _pending.remove(job.id);
    try {
      await _help.step(core.HelpEvent.answered, number: job.number, yes: online, answer: answer?.value);
    } finally {
      pending.complete();
    }
  }

  LinkState stateOf(InboxNetwork n) {
    return LinkState.values[_probe(n, _links[_id(n)]?.standing).standing];
  }

  LinkAnswer? answerOf(InboxNetwork n) {
    final answer = _links[_id(n)]?.answer;
    return answer == null ? null : LinkAnswer.fromCore(answer);
  }

  DateTime? checkedAt(InboxNetwork n) {
    final at = _links[_id(n)]?.checked;
    return at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
  }

  bool checking([InboxNetwork? n]) => n == null ? _links.values.any((l) => l.checking) : _links[_id(n)]?.checking == true;

  static Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } catch (_) {}
  }

  @visibleForTesting
  static bool anyNetwork(Iterable<String> names) => core.signInNetwork(names.toList());

  static Future<bool> _hasNetwork() async {
    try {
      final all = await NetworkInterface.list(includeLoopback: false, includeLinkLocal: false).timeout(Duration(milliseconds: _times.probe));
      return anyNetwork([
        for (final i in all)
          if (i.addresses.any((a) => a.type == InternetAddressType.IPv4 || a.type == InternetAddressType.IPv6)) i.name,
      ]);
    } catch (_) {
      return _times.unknown;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _changes?.removeListener(_changed);
    AppSeen.now.removeListener(_seen);
    _help.networks = null;
    _help.connection = null;
    _help.changed = null;
    if (!identical(_help, SignInHelp.app)) _help.dispose();
    for (final pending in _pending.values) {
      pending.complete();
    }
    _pending.clear();
    super.dispose();
  }
}
