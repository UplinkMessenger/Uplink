import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'polls.dart';

/// Outcome of recording a vote in [SpaceVotes]:
/// - [changed]: the effective vote value changed (listeners showing poll tallies should be notified).
/// - [dirty]: persisted state changed (either the vote itself or a newly attached author seal).
typedef VoteTakeResult = ({bool changed, bool dirty});

/// Poll votes and their author seals for one space's chat (lib/voice/polls.dart, lib/voice/space_seals.dart).
///
/// Enforces last-write-wins ordering per `(poll, voter)` timestamp, idempotent duplicate/out-of-order handling,
/// seal upgrades when an already-held unsigned vote arrives signed, bounded persistence (prioritizing active polls
/// still in chat history), and history sync serialization.
class SpaceVotes {
  /// The most polls whose votes are kept, newest first: older polls' votes are evicted on save.
  static const pollsKept = 200;

  /// Each poll's votes: by poll id, then voter id.
  final Map<String, Map<String, PollVote>> _votes = {};

  /// Each vote's author seal, by poll id and voter id, when the held vote came signed (`vs` beside `votes`).
  final Map<String, Map<String, String>> _seals = {};

  bool get isEmpty => _votes.isEmpty;

  Iterable<MapEntry<String, PollVote>> votesFor(String poll) => _votes[poll]?.entries ?? const [];

  /// Each local change must sort after this voter's last entry, even when
  /// a vote and withdrawal share one clock tick. Incoming votes keep their
  /// original timestamps and the normal replay checks in [take].
  int nextLocalTime(String poll, String voter, int now) {
    final last = _votes[poll]?[voter]?.at;
    return last == null || now > last ? now : last + 1;
  }

  /// Whether [voter]'s vote at [at] in [poll] is already held (or superseded by a newer one), and already has a seal
  /// when [sealed] is true: avoids re-verifying seals on replayed kept packets or history sync.
  bool holds(String poll, String voter, int at, {required bool sealed}) {
    final had = _votes[poll]?[voter];
    return had != null && (had.at > at || (had.at == at && (!sealed || _seals[poll]?[voter] != null)));
  }

  /// Records [vote] as [voter]'s vote in [poll] when newer than what is held, or attaches [seal] when the exact same
  /// vote arrives signed after being held unsigned.
  VoteTakeResult take(String poll, String voter, PollVote vote, {String? seal}) {
    if (poll.isEmpty || voter.isEmpty) return (changed: false, dirty: false);
    final of = _votes[poll] ??= {};
    final had = of[voter];
    if (had != null && had.at == vote.at) {
      // The same vote come again signed, where it was held unsigned: keep its seal without firing a UI change.
      if (seal != null && _seals[poll]?[voter] == null && listEquals(had.choices, vote.choices)) {
        (_seals[poll] ??= {})[voter] = seal;
        return (changed: false, dirty: true);
      }
      return (changed: false, dirty: false);
    }
    if (had != null && had.at > vote.at) return (changed: false, dirty: false);
    of[voter] = vote;
    // Touch insertion order so the most recently updated polls are kept on eviction.
    _votes.remove(poll);
    _votes[poll] = of;
    if (seal != null) {
      (_seals[poll] ??= {})[voter] = seal;
    } else {
      _seals[poll]?.remove(voter);
      if (_seals[poll]?.isEmpty ?? false) _seals.remove(poll);
    }
    return (changed: true, dirty: true);
  }

  /// Attaches [seal] to [voter]'s held vote in [poll] if it still matches timestamp [at] (used when this device signs
  /// its own vote asynchronously). Returns true when stored state changed.
  bool sealOn(String poll, String voter, int at, String seal) {
    final had = _votes[poll]?[voter];
    if (had == null || had.at != at || _seals[poll]?[voter] == seal) return false;
    (_seals[poll] ??= {})[voter] = seal;
    return true;
  }

  /// Counts [poll]'s votes against [spec], deduplicating across a person's devices via [personOf].
  PollTally tally(String poll, PollSpec spec, {required String Function(String id) personOf, required String me}) =>
      tallyPoll(spec, _votes[poll] ?? const {}, personOf: personOf, me: me);

  /// Votes of [pollIds] filtered by [only] (voter and optional seal), in the `votes` wire shape.
  Map<String, Object> toJsonFor(Iterable<String> pollIds, bool Function(String voter, String? seal) only) {
    final out = <String, Object>{};
    for (final id in pollIds) {
      final of = _votes[id];
      if (of == null || of.isEmpty) continue;
      final votes = {
        for (final e in of.entries)
          if (only(e.key, _seals[id]?[e.key])) e.key: e.value.toJson(),
      };
      if (votes.isNotEmpty) out[id] = votes;
    }
    return out;
  }

  /// Author seals matching the poll/voter entries present in [votes], in the `vs` wire shape.
  Map<String, Object> sealsJson(Map<String, Object> votes) => {
        for (final p in votes.keys)
          if (_seals[p]?.isNotEmpty ?? false)
            p: {
              for (final e in _seals[p]!.entries)
                if (votes[p] is Map && (votes[p] as Map).containsKey(e.key)) e.key: e.value,
            },
      };

  /// Iterates over incoming `votes` ([all]) paired with optional `vs` ([seals]), bounded to [pollsKept] polls.
  static Iterable<({String poll, String voter, PollVote vote, String? seal})> said(Object? all, [Object? seals]) sync* {
    if (all is! Map) return;
    for (final p in all.entries.take(pollsKept)) {
      if (p.key is! String || p.value is! Map) continue;
      final poll = p.key as String;
      final sealsOf = seals is Map ? seals[poll] : null;
      for (final v in (p.value as Map).entries) {
        final vote = PollVote.fromJson(v.value);
        final voter = v.key;
        final seal = sealsOf is Map ? sealsOf[voter] : null;
        if (voter is! String || vote == null) continue;
        yield (poll: poll, voter: voter, vote: vote, seal: seal is String ? seal : null);
      }
    }
  }

  /// Encodes votes and seals for persistence, keeping at most [pollsKept] polls: active polls still present in chat
  /// history ([activePolls]) take precedence over evicted/older ones, newest first within each group.
  ({String votesJson, String sealsJson}) encodeForStorage({required Set<String> activePolls}) {
    final ordered = [
      ..._votes.keys.where((k) => !activePolls.contains(k)),
      ..._votes.keys.where(activePolls.contains),
    ].reversed.take(pollsKept).toList();
    final votesMap = {
      for (final id in ordered) id: {for (final e in _votes[id]!.entries) e.key: e.value.toJson()},
    };
    final sealsMap = {
      for (final id in ordered)
        if (_seals[id]?.isNotEmpty ?? false) id: _seals[id],
    };
    return (votesJson: jsonEncode(votesMap), sealsJson: jsonEncode(sealsMap));
  }

  /// Restores votes and seals from persisted JSON strings. Malformed entries are ignored safely.
  void loadFromStorage({String? votesJson, String? sealsJson}) {
    try {
      Object? seals;
      try {
        seals = jsonDecode(sealsJson ?? '{}');
      } catch (_) {}
      final all = jsonDecode(votesJson ?? '{}');
      if (all is! Map) return;
      for (final p in all.entries) {
        if (p.value is! Map) continue;
        final sealsOf = seals is Map ? seals[p.key] : null;
        for (final v in (p.value as Map).entries) {
          final vote = PollVote.fromJson(v.value);
          final seal = sealsOf is Map ? sealsOf[v.key] : null;
          if (vote != null) take('${p.key}', '${v.key}', vote, seal: seal is String ? seal : null);
        }
      }
    } catch (_) {}
  }
}
