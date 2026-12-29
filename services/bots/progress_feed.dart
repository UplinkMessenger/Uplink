/// Pilot for an optional hosted bot. A worker can only produce pending public
/// events. It has neither an Uplink account nor the means to send to a Space.
library;

import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/plugins/progress/provider.dart';
import 'package:ghost_messaging/plugins/progress/tracker.dart';

/// One private state file per job, one writer. The public data checkpoint and
/// its event are committed together. The client can retry an unacknowledged read.
final class ProgressFeed implements Delivery {
  ProgressFeed._(this._state, ProgressProvider provider, DateTime Function() clock) {
    _tracker = ProgressTracker(
      provider: provider,
      delivery: this,
      enabled: () => !_closed && !failed,
      read: () async => _checkpoint,
      write: (value) async => _commit(value, [..._events, ?_pending], _next + (_pending == null ? 0 : 1)),
      changed: () {},
      clock: clock,
    );
  }

  final File _state;
  late final ProgressTracker _tracker;
  bool _closed = false, failed = false;
  int _next = 1;
  String? _checkpoint;
  Map<String, Object>? _pending;
  List<Map<String, Object?>> _events = [];
  static const _target = (circle: '', space: 'outbox', label: 'Pending events');
  static const _scope = (circle: '', space: 'outbox', agent: 'worker', owner: 'job');
  static const capacity = 64;

  static Future<ProgressFeed> open({
    required File state,
    required ProgressProvider provider,
    required List<String> players,
    DateTime Function() clock = DateTime.now,
  }) async {
    if (players.isEmpty ||
        players.length > 5 ||
        players.any((s) => provider.key(s) == null || s.trim() != s || s.contains(',')) ||
        players.map(provider.key).toSet().length != players.length) {
      throw const FormatException('Provide one to five distinct player names.');
    }
    final feed = ProgressFeed._(state, provider, clock);
    if (await state.exists()) {
      final raw = jsonDecode(await state.readAsString()) as Map;
      feed._checkpoint = raw['checkpoint'] as String;
      feed._next = raw['next'] as int;
      feed._events = List<Map<String, Object?>>.from(raw['events'] as List);
      if (feed._events.length > capacity || feed._next < 1) throw const FormatException();
    }
    final job = feed._tracker;
    await job.restore();
    if (!job.ready) throw StateError('Invalid checkpoint or changed provider.');
    if (feed._checkpoint == null) {
      if (!await job.add(players.join(','), _target)) throw StateError('Could not initialize roster (${job.issue}).');
    } else if (job.grant != _scope || jsonEncode(job.players.map((p) => p.name).toList()) != jsonEncode(players)) {
      throw StateError('A different roster requires its own state file.');
    }
    return feed;
  }

  // Small bounded files. A synchronous rename keeps HTTP acknowledgements and
  // poll commits serialized on the same isolate, including during a slow fetch.
  void _commit(String checkpoint, List<Map<String, Object?>> events, int next) {
    try {
      final data = jsonEncode({'checkpoint': checkpoint, 'events': events, 'next': next});
      File('${_state.path}.tmp')
        ..writeAsStringSync(data, flush: true)
        ..renameSync(_state.path);
      _events = events;
      _next = next;
      _checkpoint = checkpoint;
      _pending = null;
    } on FileSystemException {
      failed = true;
      rethrow;
    }
  }

  String get events => jsonEncode({'events': _events});
  bool acknowledge(int id) {
    if (failed || _closed || _events.isEmpty || _events.first['id'] != id) return false;
    _commit(_checkpoint!, _events.sublist(1), _next);
    return true;
  }

  Future<void> poll() async {
    if (_events.length < capacity && !_closed && !failed) await _tracker.tick();
  }

  void close() {
    _closed = true;
    _tracker.invalidate();
  }

  @override
  String get account => _scope.owner;
  @override
  List<Destination> get options => const [_target];
  @override
  Future<Grant> grant(Destination target) async {
    if (target != _target) throw TrackIssue.denied;
    return _scope;
  }

  @override
  bool allowed(Grant grant) => grant == _scope && !failed && !_closed;
  @override
  Future<bool> send(Grant grant, Map<String, Object> card, bool Function() authorized) async {
    if (!allowed(grant) || !authorized() || _events.length >= capacity || _pending != null) return false;
    _pending = {'id': _next, 'provider': _tracker.provider.id, 'card': card};
    return true;
  }

  @override
  Future<void> revoke(Grant grant) async => close();
}
