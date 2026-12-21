/// Loading layouts for conversations and messages.
library;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../kit/settings_type.dart' show pageText;
import '../sms.dart' show Conversation, Person;
import 'boned.dart';
import 'chat_rail.dart' show ChatRail;
import 'common/avatar.dart' show Avatar;
import 'conversations.dart' show ConversationRow;
import 'flat_line.dart' show FlatLine;

export 'common/skeleton.dart';

/// A list of conversations in bones: lib/ui/conversations.dart's own rows ([ConversationRow]), in whatever look.
/// More than fill the room there is, cut off at its foot; nothing to scroll.
class SkeletonCards extends StatelessWidget {
  const SkeletonCards({super.key, this.label = 'Loading', this.most = 14, this.shrink = false});
  final String label;
  final int most;

  /// As tall as its cards, as rows of a list that holds real ones (more being read at its foot); otherwise it
  /// fills the room there is.
  final bool shrink;

  /// A conversation of stand-in words, the [i]th.
  static Conversation standIn(int i) => Conversation(
        id: -1 - i,
        date: DateTime.now().subtract(Duration(minutes: 7 * i + 3)),
        people: [Person(address: '', name: boneWords(13, i))],
        // Long enough for both its lines in some rows and one in others, as people write.
        snippet: boneWords(i % 3 == 1 ? 22 : 64, i + 3),
        unread: false,
        error: false,
        archived: false,
      );

  @override
  Widget build(BuildContext context) => BonedList(
        key: fillKey,
        label: label,
        count: most,
        fill: !shrink,
        row: (context, i) => ConversationRow(conversation: standIn(i), onPress: _nothing, onLongPress: _nothing),
      );

  Key? get fillKey => shrink ? null : const ValueKey('skeleton-cards');
  static void _nothing() {}
}

/// One message of a chat in bones: whose it is, its place in its run, and how long its words are.
class StandIn {
  const StandIn._(this.i, {required this.mine, required this.first, required this.last, required this.who, required this.letters});

  /// Its place from the newest, 0.
  final int i;
  final bool mine;

  /// The first and the last of a run from one person.
  final bool first, last;

  /// Which of the others wrote it.
  final int who;
  final int letters;

  String get text => boneWords(letters, i);

  /// What they are called: as long as a name is.
  String get name => boneWords(9, who + 2);
  String get id => 'bone-$i';
  DateTime get at => DateTime.now().subtract(Duration(minutes: i * 2 + 2));

  // Whose each is, the newest first: mostly theirs, some of one's own, never a regular beat.
  static const _who = [1, 0, 0, 2, 2, 0, 3, 1, 0, 2, 0, 1];
  static const _letters = [22, 30, 12, 92, 18, 26, 120, 15, 44, 20, 70, 14];

  /// The one [i] from the newest; with one other person in the chat ([group] false) everyone else's are one run.
  static StandIn nth(int i, {bool group = true}) {
    int who(int n) => switch (_who[(n + _who.length) % _who.length]) { 0 => 0, final w => group ? w : 1 };
    return StandIn._(i, mine: who(i) == 0, who: who(i), first: who(i + 1) != who(i), last: i == 0 || who(i - 1) != who(i), letters: _letters[i % _letters.length]);
  }
}

/// A chat's messages in bones, the newest at the foot as a chat has them: [row] is the chat's own way of drawing a
/// message (its bubble, its line), given stand-in words, so each is in its real shape and place.
class SkeletonChat extends StatelessWidget {
  const SkeletonChat({super.key, this.label = 'Loading messages', this.bottom = 0, this.most = 16, this.shrink = false, this.padding, this.group = true, required this.row});

  /// A circle's channel, or a group's chat on a network, where there is no room yet to draw its own lines with.
  const SkeletonChat.lines({super.key, this.label = 'Loading messages', this.bottom = 0, this.most = 16, this.shrink = false, this.padding}) : group = true, row = _line;

  final String label;

  /// The room kept clear under them (the composer's).
  final double bottom;

  /// As tall as its messages, over the oldest of a chat while earlier ones are read; otherwise it fills the room there
  /// is.
  final bool shrink;
  final int most;

  /// The list's own, where it fills the room: as the chats have it where not given.
  final EdgeInsetsGeometry? padding;
  /// Whether the chat has several others, whose runs are told apart.
  final bool group;
  final Widget Function(BuildContext context, StandIn m) row;

  static Widget _line(BuildContext context, StandIn m) => FlatLine(
        name: m.name,
        at: m.at,
        first: m.first,
        face: (size) => Avatar(people: [Person(address: '', name: m.name)], size: size),
        body: (context, maxWidth) => Text(m.text, style: pageText(context.tokens, context.tokens.fontSize('md'), height: 1.4)),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (shrink) return BonedList(label: label, count: most, row: (context, i) => row(context, StandIn.nth(most - 1 - i, group: group)));
    return BonedList(
      key: const ValueKey('skeleton-chat'),
      label: label,
      fill: true,
      reverse: true,
      count: most,
      padding: padding ?? EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), ChatRail.gutter, t.space(2) + bottom),
      row: (context, i) => row(context, StandIn.nth(i, group: group)),
    );
  }
}
