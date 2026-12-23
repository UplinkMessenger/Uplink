import 'package:flutter/foundation.dart';

/// A gathering is scoped to the space that holds its poll. It carries no room
/// link or address. Older clients can still read the question and vote.
typedef Gathering = ({int needed, int until});

/// Polls in a space's chat: a question with two to ten answers,
/// asked as a message ([PollSpec], the message's words the question), and answered by everyone who may write there.
///
/// **On the wire** a poll is a message with `pl`: `{o: [answers], m: 1 where more than one may be chosen}`; a build
/// from before shows its `x`, "📊 Poll" and the question. A vote is `{t: vote, p: poll id, c: [chosen answers'
/// indexes], at}`, kept by the hub for whoever comes later, and every vote so far goes in a `votes` answer to a
/// `sync?`. Each person's latest vote is theirs; an empty one takes theirs back. The counting is done here, on each
/// device, from the votes it has: no server counts anything.
@immutable
class PollSpec {
  const PollSpec({required this.options, this.multi = false, this.gathering, this.shown = false});

  static const gatheringOptions = ['Count me in', 'Can’t make it'];
  static const maxGroup = 12;
  static const maxWait = Duration(hours: 4);
  final Gathering? gathering;

  Gathering? gatheringAt(int posted) {
    final g = gathering;
    if (g == null || multi || !listEquals(options, gatheringOptions) ||
        g.needed < 2 || g.needed > maxGroup || g.until <= posted ||
        g.until - posted > maxWait.inMilliseconds) {
      return null;
    }
    return g;
  }

  /// The answers, in their order; [least] to [most] of them, none empty, none longer than [optionMost].
  final List<String> options;

  /// Whether more than one answer may be chosen.
  final bool multi;

  /// Everyone here sees who chose what, as whoever answers is told. A poll from before, or handed on by an app from
  /// before, is not: it shows how many chose each and no names.
  ///
  /// It goes as the message's own `pw` and not in `pl`: an older app keeps only what it knows of `pl`, and the poll it
  /// handed on would no longer be what its author signed (space_seals.dart).
  final bool shown;

  // How many answers a poll may have, and the most characters in an answer and in the question.
  static const least = 2;
  static const most = 10;
  static const optionMost = 80;
  static const questionMost = 300;

  Map<String, Object> toJson() => {
    'o': options,
    if (multi) 'm': 1,
    if (gathering case final g?) 'g': [g.needed, g.until],
  };

  /// From what came, or null where it is not a poll this app can show.
  static PollSpec? fromJson(Object? j, {bool shown = false}) {
    if (j is! Map || j['o'] is! List) return null;
    final options = [
      for (final o in (j['o'] as List).take(most))
        if (o is String && o.trim().isNotEmpty) o.trim().length > optionMost ? o.trim().substring(0, optionMost) : o.trim(),
    ];
    if (options.length < least) return null;
    return PollSpec(
      options: options,
      multi: j['m'] == 1,
      shown: shown,
      gathering: switch (j['g']) {
        [int needed, int until] => (needed: needed, until: until),
        _ => null,
      },
    );
  }

  /// [options] as written, tidied: blank ones left out, each cut to [optionMost], no more than [most]; null where
  /// fewer than [least] are left.
  static PollSpec? of(List<String> options, {bool multi = false, bool shown = false}) {
    final kept = [
      for (final o in options)
        if (o.trim().isNotEmpty) o.trim().length > optionMost ? o.trim().substring(0, optionMost) : o.trim(),
    ].take(most).toList();
    return kept.length < least ? null : PollSpec(options: kept, multi: multi, shown: shown);
  }

  @override
  bool operator ==(Object other) => other is PollSpec && other.multi == multi && other.shown == shown && other.gathering == gathering && listEquals(other.options, options);

  @override
  int get hashCode => Object.hash(multi, shown, gathering, Object.hashAll(options));
}

/// One person's vote: the answers they chose (their indexes) and when.
@immutable
class PollVote {
  const PollVote(this.choices, this.at);
  final List<int> choices;
  final int at;

  List<Object> toJson() => [choices, at];

  /// From `[choices, at]`; null where it is not that. The choices are not yet checked against a poll ([valid]).
  static PollVote? fromJson(Object? j) {
    if (j is! List || j.length != 2 || j[0] is! List || j[1] is! int) return null;
    return PollVote([for (final c in j[0] as List) if (c is int) c], j[1] as int);
  }

  /// [choices] as a poll of [spec] allows them: each an answer it has, once, and only one where it is not [PollSpec.multi].
  static List<int> valid(PollSpec spec, Iterable<int> choices) {
    final out = <int>[];
    for (final c in choices) {
      if (c < 0 || c >= spec.options.length || out.contains(c)) continue;
      out.add(c);
      if (!spec.multi) break;
    }
    return out..sort();
  }
}

/// A poll's answers counted: how many chose each, how many voted, and what this device's person chose.
@immutable
class PollTally {
  const PollTally({required this.counts, required this.voters, required this.mine, this.people = const []});
  final List<int> counts;
  final int voters;
  final List<int> mine;

  /// Who chose each answer, whoever did so first at the front: by the id they last voted under, [mine]'s by this
  /// device's own.
  final List<List<String>> people;

  /// The share of [voters] who chose answer [i], from 0 to 1.
  double share(int i) => voters == 0 ? 0 : counts[i] / voters;
}

/// Counts [votes] (voter's id to their vote) for a poll of [spec]: each person once, however many of their devices
/// voted ([personOf]: a voter's id to who they are, their username where known), their latest vote theirs; [me] is
/// this device's person.
PollTally tallyPoll(PollSpec spec, Map<String, PollVote> votes, {required String Function(String id) personOf, required String me}) {
  final latest = <String, PollVote>{}, under = <String, String>{};
  for (final e in votes.entries) {
    final who = personOf(e.key);
    final had = latest[who];
    if (had == null || e.value.at > had.at) {
      latest[who] = e.value;
      under[who] = e.key;
    }
  }
  final self = personOf(me), people = [for (final _ in spec.options) <String>[]];
  var voters = 0;
  for (final who in latest.keys.toList()..sort((a, b) {
    final by = latest[a]!.at.compareTo(latest[b]!.at);
    return by != 0 ? by : a.compareTo(b);
  })) {
    final chosen = PollVote.valid(spec, latest[who]!.choices);
    if (chosen.isEmpty) continue;
    voters++;
    for (final c in chosen) {
      people[c].add(who == self ? me : under[who]!);
    }
  }
  final mine = latest[self];
  return PollTally(counts: [for (final p in people) p.length], people: people, voters: voters, mine: mine == null ? const [] : PollVote.valid(spec, mine.choices));
}
