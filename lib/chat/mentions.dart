/// Mentions in a space's chat.
///
/// Writing "@" in a space's chat offers the space's people; the one picked goes into the words as "@Name", and the
/// message says beside its words who was meant ([Mention]: where in the words the name is, and that person's id). So
/// the words read the same on a build from before mentions ("@Maya are you coming?"), a name two people share still
/// means the one who was picked, and whoever reads it guesses nothing from the words.
///
/// - [Mention], [Mention.checked]: what a message carries, and how much of it is believed.
/// - [MentionPerson], [matchMentions]: who is offered for it, and in what order.
/// - [MentionEdit.of]: what becomes of the mentions already in the composer's words as the words are edited.
///
/// Nothing here draws anything or knows of a space: lib/voice/hangout.dart carries them, lib/ui/chat/mention_field.dart
/// writes them and lib/ui/mention_text.dart draws them.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// One "@Name" in a message's words, and who it means.
@immutable
class Mention {
  const Mention(this.start, this.length, this.id);

  /// Where its "@Name" begins in the message's words and how long it is, counted in UTF-16 code units: a Dart
  /// string's own, so the same number on every device the app runs on (an emoji before it counts as two).
  final int start;
  final int length;

  /// Who is meant: their id on the hub (NetCrypto.idOf), as a message's sender is named.
  final String id;

  int get end => start + length;

  /// The most mentions one message carries, and the longest a mention's words may be ("@" and a name).
  static const most = 30;
  static const longest = 81;

  /// What an id may be made of: nothing else is taken from the wire as one.
  static final _id = RegExp(r'^[0-9A-Za-z_.:-]{1,64}$');

  /// The same mention [by] code units further on in the words (earlier, where [by] is below zero).
  Mention moved(int by) => Mention(start + by, length, id);

  /// On the wire, `[start, length, id]`.
  List<Object> toJson() => [start, length, id];

  /// [mentions] as far as they can be believed of [text]: each inside the words, on one line, beginning at an "@",
  /// naming an id that could be one, not ending between the two halves of a character, none over another, in order,
  /// and [most] at the most. The others are left out and the words still say what they say: a mention that names
  /// someone the words do not show is never taken, since it would call them without anyone seeing it.
  ///
  /// Only the workspace renderer opts into [channelLinks]. A #channel received
  /// from the account helper is a link, never a person to notify on the wire.
  static List<Mention> checked(Iterable<Mention> mentions, String text, {bool channelLinks = false}) {
    final sorted = [...mentions]..sort((a, b) => a.start != b.start ? a.start.compareTo(b.start) : a.length.compareTo(b.length));
    final kept = <Mention>[];
    var from = 0;
    for (final m in sorted) {
      if (kept.length >= most) break;
      if (m.start < from || m.length < 2 || m.length > longest || m.end > text.length || !_id.hasMatch(m.id)) continue;
      final prefix = text.codeUnitAt(m.start);
      if (prefix != 0x40 && !(channelLinks && prefix == 0x23 && m.id.startsWith('n:channel:') && m.id.length > 'n:channel:'.length)) continue;
      if (m.end < text.length && _lowHalf(text.codeUnitAt(m.end)) && _highHalf(text.codeUnitAt(m.end - 1))) continue;
      final words = text.substring(m.start, m.end);
      if (words.contains('\n') || words.trim().length != words.length) continue;
      kept.add(m);
      from = m.end;
    }
    return kept;
  }

  /// [mentions], written against [text] as the composer holds it, against its words as they are sent: without the
  /// space at either end ([String.trim], which the sending does too).
  static List<Mention> trimmed(Iterable<Mention> mentions, String text) {
    final words = text.trim();
    final lead = text.length - text.trimLeft().length;
    return checked([for (final m in mentions) m.moved(-lead)], words);
  }

  @override
  bool operator ==(Object other) => other is Mention && other.start == start && other.length == length && other.id == id;

  @override
  int get hashCode => Object.hash(start, length, id);

  @override
  String toString() => 'Mention($start+$length $id)';
}

/// The two halves of a character outside the basic plane (an emoji), as UTF-16 writes it: a surrogate pair.
bool _highHalf(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
bool _lowHalf(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

/// Someone who can be mentioned in a space, as the list offers them.
@immutable
class MentionPerson {
  const MentionPerson({required this.id, required this.name, this.username, this.here = false, this.last = 0, this.role});

  final String id;

  /// The name they go by here: what goes into the words after the "@".
  final String name;
  final String? username;

  /// In the space now.
  final bool here;

  /// When they last wrote in it (ms since 1970); 0 where this device has nothing of theirs.
  final int last;

  /// Their role in the space, for the colour of their name; null where it has none to show.
  final Object? role;

  /// The name as it is written into a message: on one line, no space at its ends, not longer than a mention may be.
  static String written(String name) {
    final one = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (one.length <= Mention.longest - 1) return one;
    var cut = Mention.longest - 1;
    // Not between the two halves of a character.
    if (_lowHalf(one.codeUnitAt(cut)) && _highHalf(one.codeUnitAt(cut - 1))) cut--;
    return one.substring(0, cut).trimRight();
  }
}

/// The people of [people] that [query] (what is written after the "@") finds, best first, [most] at the most. An empty query
/// finds everyone.
List<MentionPerson> matchMentions(String query, Iterable<MentionPerson> people, {int most = 8}) {
  final all = people.toList();
  final among = [for (final p in all) (id: p.id, name: p.name, username: p.username ?? '', isHere: p.here, last: p.last)];
  return [for (final at in core.searchMembers(among: among, written: query, most: most)) all[at]];
}

/// What became of the mentions in the composer's words when the words changed.
///
/// A mention before the change stays where it is, one after it moves along with the words, and one the change went
/// into is a mention no longer: its letters stay as plain words. Deleting into a mention takes the whole of it, as
/// the other chat apps do ([text] and [cursor] then say what the words should be instead of what was asked).
@immutable
class MentionEdit {
  const MentionEdit(this.mentions, {this.text, this.cursor});

  /// The mentions as they are in the words now.
  final List<Mention> mentions;

  /// Where a deletion took part of a mention: the words with all of it gone, and where the cursor then stands.
  final String? text;
  final int? cursor;

  /// The stretch of [was] that was replaced and the stretch of [now] it became. Where the cursor was ([wasStart] to
  /// [wasEnd]) and is ([nowCursor]) are used where they explain the change exactly (a letter typed, a selection
  /// typed over, a backspace, a forward delete): "@Anna" then "a" typed after it and "a" typed inside it make the same
  /// words, and only the cursor says which. Otherwise it is whatever lies between what the two have in common at
  /// each end.
  static ({int start, int oldEnd, int newEnd}) region(String was, String now, {int? wasStart, int? wasEnd, int? nowCursor}) {
    if (wasStart != null && wasEnd != null && nowCursor != null && wasStart >= 0 && wasEnd >= wasStart && wasEnd <= was.length && nowCursor >= 0 && nowCursor <= now.length) {
      final start = math.min(wasStart, nowCursor);
      if (now.length - nowCursor == was.length - wasEnd && now.substring(0, start) == was.substring(0, start) && now.substring(nowCursor) == was.substring(wasEnd)) {
        return (start: start, oldEnd: wasEnd, newEnd: nowCursor);
      }
      final gone = was.length - now.length;
      if (wasStart == wasEnd && nowCursor == wasStart && gone > 0 && now.substring(0, wasStart) == was.substring(0, wasStart) && now.substring(wasStart) == was.substring(wasStart + gone)) {
        return (start: wasStart, oldEnd: wasStart + gone, newEnd: wasStart);
      }
    }
    final most = math.min(was.length, now.length);
    var head = 0;
    while (head < most && was.codeUnitAt(head) == now.codeUnitAt(head)) {
      head++;
    }
    var tail = 0;
    while (tail < most - head && was.codeUnitAt(was.length - 1 - tail) == now.codeUnitAt(now.length - 1 - tail)) {
      tail++;
    }
    return (start: head, oldEnd: was.length - tail, newEnd: now.length - tail);
  }

  /// [mentions], written against [was], as they are once the words are [now].
  static MentionEdit of(List<Mention> mentions, {required String was, required String now, int? wasStart, int? wasEnd, int? nowCursor}) {
    if (mentions.isEmpty || was == now) return MentionEdit(mentions);
    final r = region(was, now, wasStart: wasStart, wasEnd: wasEnd, nowCursor: nowCursor);
    bool touched(Mention m) => m.start < r.oldEnd && m.end > r.start;
    final hit = [for (final m in mentions) if (touched(m)) m];
    // Only a deletion: where it stops part way into a mention, the whole mention goes with it.
    if (r.newEnd == r.start && r.oldEnd > r.start && hit.any((m) => m.start < r.start || m.end > r.oldEnd)) {
      final from = hit.fold(r.start, (int at, m) => math.min(at, m.start));
      final to = hit.fold(r.oldEnd, (int at, m) => math.max(at, m.end));
      return MentionEdit(
        [for (final m in mentions) if (m.end <= from) m else if (m.start >= to) m.moved(from - to)],
        text: was.substring(0, from) + was.substring(to),
        cursor: from,
      );
    }
    final by = now.length - was.length;
    return MentionEdit([for (final m in mentions) if (m.end <= r.start) m else if (m.start >= r.oldEnd) m.moved(by)]);
  }
}
