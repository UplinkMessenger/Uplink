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

  static List<core.Named> names(Iterable<Mention> all) => [
    for (final m in all)
      if (m.start >= 0 && m.length >= 0) (start: m.start, length: m.length, id: m.id),
  ];

  static List<Mention> _from(List<core.Named> names) => [for (final m in names) Mention(m.start, m.length, m.id)];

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
  static List<Mention> checked(Iterable<Mention> mentions, String text, {bool channelLinks = false}) =>
      mentions.isEmpty ? const [] : _from(core.namesInWords(text: text, names: names(mentions), channels: channelLinks, trim: false));

  static List<Mention> trimmed(Iterable<Mention> mentions, String text) =>
      mentions.isEmpty ? const [] : _from(core.namesInWords(text: text, names: names(mentions), channels: false, trim: true));

  @override
  bool operator ==(Object other) => other is Mention && other.start == start && other.length == length && other.id == id;

  @override
  int get hashCode => Object.hash(start, length, id);

  @override
  String toString() => 'Mention($start+$length $id)';
}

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
  static String written(String name) => core.nameInWords(name);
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
    return core.changeRegion(was: was, now: now, start: _at(wasStart), end: _at(wasEnd), cursor: _at(nowCursor));
  }

  static int? _at(int? value) => value == null || value < 0 ? null : value;

  static MentionEdit of(List<Mention> mentions, {required String was, required String now, int? wasStart, int? wasEnd, int? nowCursor}) {
    if (mentions.isEmpty || was == now) return MentionEdit(mentions);
    final edit = core.namesEdited(was: was, now: now, names: Mention.names(mentions), start: _at(wasStart), end: _at(wasEnd), cursor: _at(nowCursor));
    return MentionEdit(Mention._from(edit.names), text: edit.text, cursor: edit.cursor);
  }
}
