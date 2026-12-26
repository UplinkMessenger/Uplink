import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// How many people a gathering waits for, and until when. It is scoped to the space that holds its poll: it carries no
/// room link or address. Older clients can still read the question and vote.
typedef Gathering = ({int needed, int until});

/// Polls in a space's chat: a question with two to ten answers, asked as a message (its words the question), and answered
/// by everyone who may write there. The core counts them (native/core/src/spaces/polls.rs), on each device, from the votes
/// it has: no server counts anything.
@immutable
class PollSpec {
  const PollSpec({required this.options, this.multi = false, this.gathering, this.shown = false});

  PollSpec.from(core.RoomPoll it)
    : this(
        options: it.options,
        multi: it.multi,
        shown: it.shown,
        gathering: switch (it) {
          (:final needed?, :final until?, options: _, multi: _, shown: _) => (needed: needed, until: until),
          _ => null,
        },
      );

  /// As the core reads it.
  core.RoomPoll get asked => (options: options, multi: multi, shown: shown, needed: gathering?.needed, until: gathering?.until);

  static const gatheringOptions = ['Count me in', 'Can’t make it'];
  static const maxGroup = 12;
  static const maxWait = Duration(hours: 4);

  /// Where it calls people together.
  final Gathering? gathering;

  /// The answers, in their order; [least] to [most] of them, none empty, none longer than [optionMost].
  final List<String> options;

  /// Whether more than one answer may be chosen.
  final bool multi;

  /// Everyone here sees who chose what, as whoever answers is told. A poll from before, or handed on by an app from
  /// before, is not: it shows how many chose each and no names.
  final bool shown;

  // How many answers a poll may have, and the most characters in an answer and in the question.
  static const least = 2;
  static const most = 10;
  static const optionMost = 80;
  static const questionMost = 300;

  /// As a message says it, but for [shown], which goes beside it.
  Map<String, Object> toJson() => {
    'o': options,
    if (multi) 'm': 1,
    if (gathering case final g?) 'g': [g.needed, g.until],
  };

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

/// A poll's answers counted: how many voted, and what this device's person chose.
@immutable
class PollTally {
  const PollTally({required this.voters, required this.mine, required this.people});

  PollTally.of(core.RoomTally it) : this(voters: it.voters, mine: it.mine, people: [for (final answer in it.answers) answer.people]);

  final int voters;
  final List<int> mine;

  /// Who chose each answer, whoever did so first at the front: by the id they last voted under, [mine]'s by this
  /// device's own.
  final List<List<String>> people;

  /// How many chose each.
  List<int> get counts => [for (final p in people) p.length];

  /// The share of [voters] who chose answer [i], from 0 to 1.
  double share(int i) => voters == 0 ? 0 : people[i].length / voters;
}
