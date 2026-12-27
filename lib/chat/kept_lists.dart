import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../inbox/chat_links.dart';
import '../me/me.dart';
import '../sms.dart';

/// The relay, preferences and phone handles for the core's account list exchanges.
/// Each account has a last observed base. Links also travel in the signed-in
/// devices' document while they wait for the legacy lists key.
class KeptLists {
  KeptLists._();
  static final KeptLists instance = KeptLists._();

  @visibleForTesting
  KeptLists.forTest({required Future<Map<String, Object?>?> Function() read, required Future<void> Function(Map<String, Object?>) write})
      : _read = read,
        _write = write;

  Future<Map<String, Object?>?> Function() _read = () => Me.instance.kept(strict: true);
  Future<void> Function(Map<String, Object?>) _write = (what) => Me.instance.keep(what);
  AppState? app;
  String get _account => app?.choice('acct_address', '') ?? '';

  core.KeptCheck _check(String account, {AppState? state, String? joined, bool ready = true}) => core.keptCheck(
    account: account, current: _account, same: state == null ? null : identical(state, app),
    joined: joined, now: state?.choice('acct_joined', ''), ready: ready,
  );

  /// A paired computer without its own account can share only links.
  bool Function(String key) shares = (_) => true;

  Future<void> _tail = Future.value();
  Future<void>? _linkRun;
  Timer? _push, _linksRetry;
  core.ListClock? _clock;

  core.ListWork _event(core.ListEvent event, {int before = 0}) {
    final account = _account;
    final work = core.keptNext((
      clock: _clock, event: event, account: account, active: _push?.isActive ?? false,
      linking: _linkRun != null, pending: app?.choice(core.keptNames(account).pending, '') ?? '',
      before: before, random: Random().nextInt(1 << 30),
    ));
    _clock = work.clock;
    if (work.saving case final choice?) app?.keep(choice.key, choice.value);
    if (work.pushMs case final delay?) {
      _push?.cancel();
      _push = Timer(Duration(milliseconds: delay), () {
        if (_check(account).valid) unawaited(push());
      });
    }
    if (work.linksMs case final delay?) {
      _linksRetry?.cancel();
      _linksRetry = Timer(Duration(milliseconds: delay), () => unawaited(syncLinks()));
    }
    return work;
  }

  void linksChanged() => _event(core.ListEvent.linksChanged);

  Future<void> syncLinks() {
    if (!_event(core.ListEvent.linksBegin).startLinks) return _linkRun ?? Future.value();
    _linksRetry?.cancel();
    return _linkRun = _syncLinks().whenComplete(() => _linkRun = null);
  }

  Future<void> _syncLinks() async {
    final account = _account;
    final state = app!;
    final joined = state.choice('acct_joined', '');
    core.KeptCheck check({bool ready = true}) => _check(account, state: state, joined: joined, ready: ready);
    try {
      if (!check(ready: await Me.instance.curlReady()).valid) {
        _event(core.ListEvent.linksSkipped);
        return;
      }
      await exchangeLinks(state, () => check().valid, () => Me.instance.curlKept(strict: true),
          (next) => Me.instance.curlKeep(next, fromRead: true));
      _event(core.ListEvent.linksDone);
    } catch (_) {
      _event(check().linkFailure);
    }
  }

  static String? _document(Map<String, Object?>? value) => value == null ? null : jsonEncode(value);
  static Map<String, Object?> _readBack(String text) => jsonDecode(text) as Map<String, Object?>;

  static Future<void> _attempt(Future<void> Function() run) async {
    for (var number = 1;; number++) {
      try {
        return await run();
      } on MeError catch (e) {
        if (!core.keptRetry(number, e.code)) rethrow;
      }
    }
  }

  @visibleForTesting
  static Future<void> exchangeLinks(AppState state, bool Function() valid,
      Future<Map<String, Object?>?> Function() read,
      Future<void> Function(Map<String, Object?>) write) => _attempt(() async {
    if (!valid()) return;
    final doc = await read();
    if (!valid()) return;
    final plan = core.keptLinks(_document(doc), state.choice(ChatLinks.key, ''));
    for (final edit in plan.edits) {
      state.set(edit.key, edit.value);
      ChatLinks.instance.heard();
    }
    if (plan.remote case final next? when valid()) await write(_readBack(next));
  });

  Future<T> _serial<T>(Future<T> Function() action) {
    final account = _account;
    final run = _tail.then((_) {
      if (!_check(account).valid) throw MeError('Account changed.');
      return action();
    });
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  List<String> _allowed(String? remote, [String local = '{}', String base = '{}']) =>
      core.keptCandidates(remote: remote, local: local, base: base).where(shares).toList();

  Future<void> _send(core.ListExchange plan) async {
    if (plan.fault case final fault?) throw MeError(core.keptProblem(fault));
    if (plan.remote case final next?) await _write(_readBack(next));
  }

  Future<void> recover(Map<String, Object?> edge) => _serial(() async {
    final account = _account;
    final home = await _read();
    if (!_check(account).valid) throw MeError(core.keptProblem(core.ListFault.recovery));
    final old = jsonEncode(edge);
    await _send(core.keptRecover(home: _document(home), edge: old, keys: _allowed(old)));
  });

  void holdBack(String account) {
    final state = app;
    if (state == null) return;
    for (final choice in core.keptHold(account, jsonEncode(state.withPrefix('inbox_')))!) {
      state.keep(choice.key, choice.value);
    }
  }

  Future<bool> _exchange({required bool writing}) async {
    final account = _account;
    final state = app;
    if (state == null) return false;
    bool valid() => _check(account, state: state).valid;
    final start = core.keptStart(account: account, writing: writing, edits: _clock?.edits);
    final names = start.names;
    final base = state.choice(names.base, '{}');
    final remote = _document(await _read());
    if (!valid()) return false;
    final local = jsonEncode(state.withPrefix('inbox_'));
    final held = state.choice(names.held, '{}');
    final keys = _allowed(remote, local, base);
    final phone = start.phone ? await Sms.instance.hiddenLists() : const {};
    if (!valid()) return false;
    final plan = core.keptMerge((
      account: account, remote: remote, local: local, base: base,
      held: held, writing: writing, keys: keys, phone: jsonEncode(phone),
    ));
    await _send(plan);
    if (!valid()) return false;
    for (final choice in plan.saving) {
      state.keep(choice.key, choice.value);
    }
    var changed = false;
    for (final edit in plan.edits) {
      if (!core.keptApply(edit.before, state.choice(edit.key, ''))) continue;
      state.set(edit.key, edit.value);
      changed = true;
      if (edit.links) {
        ChatLinks.instance.heard();
        linksChanged();
      }
    }
    _event(start.completed, before: start.before);
    if (plan.phones case final phones?) {
      final phone = (await Sms.instance.hiddenLists())['phone'];
      if (!valid()) return changed;
      final mine = core.keptRestore(phones, phone is String ? phone : null);
      if (mine != null) changed |= await Sms.instance.addHiddenLists({for (final t in mine.threads) t.key: t.at}, mine.msgs);
    }
    return changed;
  }

  void changed() {
    if (app != null) _event(core.ListEvent.edited);
  }

  Future<void> push() async {
    final account = _account;
    try {
      await _serial(() => _attempt(() async { await _exchange(writing: true); }));
    } catch (_) {
      if (_check(account).valid) _event(core.ListEvent.failed);
    }
  }

  Future<void> unlocked() async {
    try {
      await pull();
    } catch (_) {}
    changed();
  }

  Future<bool> pull() => _serial(() => _exchange(writing: false));
}
