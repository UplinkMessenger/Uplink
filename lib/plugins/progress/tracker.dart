/// The same runner can be driven by an app timer or a service worker. Only
/// Delivery has posting authority. There is no read-messages operation.
library;

import 'dart:convert';
import 'provider.dart';

typedef Destination = ({String circle, String space, String label});
typedef Grant = ({String circle, String space, String agent, String owner});
typedef Player = ({String name, Map<String, int> levels, int? total, DateTime due});

abstract interface class Delivery {
  String? get account;
  List<Destination> get options;
  Future<Grant> grant(Destination target);
  bool allowed(Grant grant);
  Future<bool> send(Grant grant, Map<String, Object> card, bool Function() authorized);
  Future<void> revoke(Grant grant);
}

bool isHosted(Grant? grant) => grant?.agent.startsWith('hosted:') ?? false;

abstract interface class JobDelivery {
  Future<Grant> prepare(Destination target, bool Function() authorized);
  Future<void> syncRoster(Grant grant, List<String> players);
}

enum TrackIssue { invalid, limit, missing, unavailable, denied, storage, delivery, duplicate, host, stop }

class ProgressTracker {
  ProgressTracker({
    required this.provider,
    required this.delivery,
    required this.enabled,
    required this.read,
    required this.write,
    required this.changed,
    this.clock = DateTime.now,
  });
  final ProgressProvider provider;
  final Delivery delivery;
  final bool Function() enabled;
  final Future<String?> Function() read;
  final Future<void> Function(String value) write;
  final void Function() changed;
  final DateTime Function() clock;
  static const interval = Duration(minutes: 5);
  final _players = <String, Player>{};
  final _latest = <String, Reading>{};
  final _retry = <String, DateTime>{};
  final _errors = <String, TrackIssue>{};
  DateTime? _backoff;
  Grant? _grant;
  Grant? get grant => _grant;
  bool ready = false, busy = false;
  int _epoch = 0;
  TrackIssue? issue;
  String? failedName;

  bool get authorized => enabled() && (_grant == null || delivery.allowed(_grant!));
  bool get sameAccount => _grant == null || _grant!.owner == delivery.account;
  List<Player> get players => sameAccount ? _players.values.toList() : const [];
  TrackIssue? problem(String name) => _errors[provider.key(name)];

  Future<void> restore() async {
    if (ready || busy) return;
    busy = true;
    try {
      final raw = await read();
      if (raw != null && raw.isNotEmpty) {
        final obj = jsonDecode(raw) as Map;
        if (obj['program'] != provider.programHash) throw const FormatException();
        final scope = (
          circle: obj['circle'] as String,
          space: obj['space'] as String,
          agent: obj['agent'] as String,
          owner: obj['owner'] as String,
        );
        final list = <String, Player>{};
        for (final p in obj['players'] as List) {
          final name = p['name'] as String;
          final key = provider.key(name);
          final levels = Map<String, int>.from(p['levels'] as Map);
          if (key == null || list.length >= 25 || levels.isEmpty || list.containsKey(key)) throw const FormatException();
          list[key] = (
            name: name,
            levels: levels,
            total: p['total'] as int?,
            due: DateTime.fromMillisecondsSinceEpoch(p['due'] as int),
          );
        }
        _grant = scope;
        _players.addAll(list);
      }
      ready = true;
    } catch (_) {
      issue = TrackIssue.storage;
    } finally {
      busy = false;
      changed();
    }
  }

  Future<void> _save(Grant scope, Map<String, Player> roster) async {
    try {
      await write(
        jsonEncode({
          'program': provider.programHash,
          'owner': scope.owner,
          'agent': scope.agent,
          'circle': scope.circle,
          'space': scope.space,
          'players': [
            for (final p in roster.values) {'name': p.name, 'levels': p.levels, 'total': p.total, 'due': p.due.millisecondsSinceEpoch},
          ],
        }),
      );
    } catch (_) {
      throw TrackIssue.storage;
    }
  }

  void invalidate() {
    _epoch++;
    _latest.clear();
  }

  Future<Reading> _lookup(String name) async {
    if (_backoff?.isAfter(clock()) == true) throw TrackIssue.unavailable;
    try {
      final value = await provider.read(name);
      if (value == null) throw TrackIssue.missing;
      return value;
    } on RateLimited catch (e) {
      _backoff = clock().add(e.retry);
      throw TrackIssue.unavailable;
    }
  }

  Future<bool> _work(Future<void> Function(int epoch) op) async {
    if (busy || !ready || !enabled() || !sameAccount) return false;
    busy = true;
    issue = null;
    failedName = null;
    changed();
    try {
      await op(_epoch);
      return true;
    } catch (e) {
      issue = e is TrackIssue ? e : TrackIssue.unavailable;
      return false;
    } finally {
      busy = false;
      changed();
    }
  }

  /// Stage the whole batch, without posting or creating an agent until every
  /// public name has a good baseline and the original account is still current.
  Future<bool> add(String input, Destination target, {bool hosted = false}) => _work((epoch) async {
    final owner = delivery.account;
    final existing = _grant;
    bool allowed() =>
        owner != null &&
        owner == delivery.account &&
        epoch == _epoch &&
        authorized &&
        (existing == null || (target.space == existing.space && target.circle == existing.circle));
    if (!allowed() || !delivery.options.contains(target)) throw TrackIssue.denied;
    final batch = input.split(',').map((s) => s.trim()).toList();
    if (batch.length > 5) throw TrackIssue.limit;
    final names = <String, String>{};
    for (final name in batch) {
      final key = provider.key(name);
      if (key == null) throw TrackIssue.invalid;
      if (!_players.containsKey(key)) names[key] = name;
    }
    if (names.isEmpty) throw TrackIssue.duplicate;
    if (_players.length + names.length > 25) throw TrackIssue.limit;
    final staged = {..._players};
    final samples = <String, Reading>{};
    for (final entry in names.entries) {
      if (!allowed()) throw TrackIssue.denied;
      failedName = entry.value;
      final data = samples[entry.key] = await _lookup(entry.value);
      staged[entry.key] = (name: entry.value, levels: data.levels, total: data.total, due: clock().add(interval));
    }
    failedName = null;
    if (!allowed()) throw TrackIssue.denied;
    if (hosted && delivery is! JobDelivery) throw TrackIssue.denied;
    final Grant scope;
    try {
      scope = existing ?? (hosted ? await (delivery as JobDelivery).prepare(target, allowed) : await delivery.grant(target));
    } catch (e) {
      throw e is TrackIssue ? e : TrackIssue.host;
    }
    try {
      if (!allowed() || !delivery.allowed(scope)) throw TrackIssue.denied;
      // Keep the job handle before activating the remote lease, including
      // across a crash or timeout. Never run a second local polling loop.
      if (isHosted(scope)) {
        if (existing == null) await _save(scope, staged);
        if (!allowed()) throw TrackIssue.denied;
        await (delivery as JobDelivery).syncRoster(scope, [for (final p in staged.values) p.name]);
        if (!allowed()) throw TrackIssue.denied;
      }
      await _save(scope, staged);
      _grant = scope;
      _players.addAll(staged);
      _latest.addAll(samples);
    } catch (_) {
      if (existing == null) {
        try {
          await delivery.revoke(scope);
          if (isHosted(scope)) await write('');
        } catch (_) {
          if (isHosted(scope)) {
            _grant = scope;
            _players.addAll(staged);
          }
          rethrow;
        }
      }
      rethrow;
    }
  });

  Future<bool> remove(String name) => _work((_) async {
    final key = provider.key(name);
    if (!_players.containsKey(key)) return;
    if (_players.length == 1) return _clear();
    final remaining = {..._players}..remove(key);
    if (isHosted(_grant)) {
      await (delivery as JobDelivery).syncRoster(_grant!, [for (final p in remaining.values) p.name]);
    }
    await _save(_grant!, remaining);
    _players.remove(key);
    _latest.remove(key);
    _retry.remove(key);
    _errors.remove(key);
  });

  Future<Reading?> inspect(String input) async {
    final name = input.trim();
    Reading? result;
    final ok = await _work((epoch) async {
      final key = provider.key(name);
      if (key == null) throw TrackIssue.invalid;
      final owner = delivery.account;
      final cached = _players[key]?.due.isAfter(clock()) == true ? _latest[key] : null;
      final data = cached ?? await _lookup(name);
      if (epoch != _epoch || !enabled() || owner != delivery.account) throw TrackIssue.denied;
      result = data;
    });
    return ok ? result : null;
  }

  Future<void> _clear() async {
    invalidate();
    final scope = _grant;
    if (scope != null) await delivery.revoke(scope);
    await write('');
    _players.clear();
    _retry.clear();
    _errors.clear();
    _grant = null;
  }

  Future<bool> stop() => _work((_) => _clear());

  /// For removal or withdrawal, interrupt pending lookups before disconnecting.
  Future<void> forget() async {
    invalidate();
    if (busy) return;
    busy = true;
    try {
      await _clear();
    } finally {
      busy = false;
      changed();
    }
  }

  /// One due name per tick. Never advance the saved high-water mark for a
  /// gain until the signed card is accepted by the destination.
  Future<void> tick() async {
    final scope = _grant;
    if (scope == null || isHosted(scope) || busy || !ready || !enabled() || _backoff?.isAfter(clock()) == true) return;
    final due = _players.entries.where((e) => !(_retry[e.key] ?? e.value.due).isAfter(clock())).toList()
      ..sort((a, b) => a.value.due.compareTo(b.value.due));
    if (due.isEmpty || !authorized) return;
    final key = due.first.key, player = due.first.value;
    await _work((epoch) async {
      bool allowed() => _epoch == epoch && _grant == scope && authorized;
      try {
        final data = await _lookup(player.name);
        if (!allowed()) return;
        final levels = {...player.levels};
        final gains = <Gain>[];
        for (final skill in data.levels.entries) {
          final old = levels[skill.key];
          if (old == null || skill.value > old) levels[skill.key] = skill.value;
          if (old != null && skill.value > old) gains.add((skill: skill.key, from: old, to: skill.value));
        }
        if (gains.isNotEmpty) {
          final card = provider.card(player.name, data, gains, clock());
          if (!await delivery.send(scope, card, allowed)) throw TrackIssue.delivery;
        }
        final updated = (name: player.name, levels: levels, total: data.total ?? player.total, due: clock().add(interval));
        // The card is already visible. Retain this watermark in memory even
        // if the device store is temporarily locked, so retries don't repost.
        _players[key] = updated;
        await _save(scope, _players);
        _latest[key] = data;
        _retry.remove(key);
        _errors.remove(key);
      } catch (e) {
        _errors[key] = e is TrackIssue ? e : TrackIssue.unavailable;
        _retry[key] = clock().add(e == TrackIssue.missing ? const Duration(hours: 1) : const Duration(minutes: 1));
      }
    });
  }
}
