/// A message as a channel's line: everyone on the left, yourself too, a run's first message with the face, the name and
/// the time over it, the words on the page with no bubble.
///
/// A circle's text space draws its chat so (lib/ui/calls/hangout_screen.dart), and so does every group on another network
/// (lib/ui/inbox/inbox_ui.dart): the one widget, [FlatLine], for both, so they cannot come to look
/// apart. What is said in it (words, files, a poll, a sticker) is the chat's own to draw, as its `body`.
///
/// Dial-Up draws neither: it writes every chat as a transcript (lib/ui/chat/message_line.dart).
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/graphite.dart';
import '../../kit/picture_decode.dart';
import '../../kit/settings_type.dart';
import '../common/common.dart' show MenuTarget, messageWhen;
import 'skeleton.dart' show SkeletonPicture;
import '../look/cosmetics_ui.dart' show NameEffectText;
import '../dialup/bevel.dart' show isBevelChrome;
import '../dialup/parts.dart' show DialupFace;
import '../name_tags/name_tags.dart' show NameTag, nameplateStyle;
import '../spaces/plugin_note_card.dart' show NoteWords;
import '../people/photo_stack.dart';
import 'mention_highlight.dart';
import 'reaction_stickers.dart' show ReactionChips, ReactionLoaders;
import '../../l10n/words.dart';

/// One message as a channel's line: the face in a gutter by a run's first message, the name and the time beside it, and
/// what was said under them on the page.
class FlatLine extends StatelessWidget {
  const FlatLine({
    super.key,
    required this.name,
    required this.at,
    required this.first,
    required this.face,
    required this.body,
    this.hasPhotos = false,
    this.nameInk,
    this.nameEffect = '',
    this.nameplate = '',
    this.badge,
    this.badgeFlex = 0,
    this.mentionsMe = false,
    this.accentTint,
    this.onMenu,
    this.onPerson,
    this.onPersonMenu,
    this.reactions = const [],
    this.reactionsKey,
    this.reactionWho = const {},
    this.reactionWhoOf,
    this.loadReactionWho = const {},
    this.onReact,
    this.onAddReaction,
    this.foot,
  });

  /// Who wrote it: "You" for yourself.
  final String name;
  final DateTime at;

  /// The first of a run from one person: the face, the name and the time are drawn with it alone.
  final bool first;

  /// Their face at the size the line has for it.
  final Widget Function(double size) face;

  /// What was said, in at most the width it is given.
  final Widget Function(BuildContext context, double maxWidth) body;
  final bool hasPhotos;

  /// The name's colour (a role's in a circle); the page's own ink where null.
  final Color? nameInk;

  /// The name effect its sender wears (lib/me/cosmetics.dart), drawn in the name's letters; none where empty.
  final String nameEffect;

  /// The nameplate its sender wears (lib/ui/name_tags/name_tags.dart), drawn behind the name in place of its name effect, as in
  /// the members list; none where empty or unknown.
  final String nameplate;

  /// A mark after the name, at a size that stands on the name's line.
  final Widget Function(double size)? badge;

  /// Fixed labels keep their natural width. A badge with flexible text can
  /// share the remaining space with the name and timestamp.
  final int badgeFlex;

  /// Someone else's message that mentions you, on a soft gold wash.
  final bool mentionsMe;

  /// A fainter wash, for a message an agent sent for someone, where [mentionsMe] gives it none.
  final Color? accentTint;

  /// Pressed and held, or pressed with a mouse's other button.
  final VoidCallback? onMenu;

  /// Their face or name pressed: their profile card.
  final VoidCallback? onPerson;
  final VoidCallback? onPersonMenu;

  /// Its reactions, as pills under what was said, as Discord and Slack show them ([ReactionChips]): pressed, yours goes
  /// on or off ([onReact], else the message's menu, [onMenu]); [onAddReaction] the pill with a plus. They were stickers
  /// for a while (GMFB-91), and are pills again.
  final List<({String emoji, int count, bool mine})> reactions;
  final Key? reactionsKey;

  /// Who gave each emoji, by name, shown as a pill is rested on; [reactionWhoOf] is asked only then.
  final Map<String, List<String>> reactionWho;
  final List<String> Function(String emoji)? reactionWhoOf;
  final ReactionLoaders loadReactionWho;
  final ValueChanged<String>? onReact;
  final VoidCallback? onAddReaction;

  /// Under all of it: how its sending went, where that is to be said.
  final Widget? foot;

  /// A pause this long starts a new run, its name and time shown again, as Slack and Discord do.
  static const pause = Duration(minutes: 5);

  /// Whether two messages are too far apart in time to be of one run.
  static bool apart(DateTime a, DateTime b) => core.chatLineApart(a.microsecondsSinceEpoch, b.microsecondsSinceEpoch);

  // A little larger than it was at 2.25rem.
  static double faceSize(Tokens t) => t.lenOf(t.graphite ? '2rem' : '2.5rem');

  /// Where the words start, from the line's left edge.
  static double wordsLeft(Tokens t) => faceSize(t) + t.space(4);

  static double captionGap(BuildContext context) => MentionHighlight.active(context) ? 13 : context.tokens.space(1);

  /// [child], pressed for the writer's profile card, with a hand over it on a computer.
  Widget _toPerson(Widget child) {
    final on = onPerson;
    if (on == null) return child;
    return MenuTarget(
      open: onPersonMenu, focusable: true,
      child: HoverTarget(
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: on, onSecondaryTap: onPersonMenu == null ? on : null, onLongPress: onPersonMenu, child: Semantics(button: true, child: child)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: onMenu,
      onSecondaryTap: onMenu,
      child: mentionsMe ? MentionHighlight.line(context.tokens, first: first, builder: _line) : _line(context),
    );
  }

  Widget _line(BuildContext context) {
    final t = context.tokens;
    final size = faceSize(t);
    final gutter = size + t.space(3);
    final maxWidth = math.min(MediaQuery.sizeOf(context).width - gutter - t.space(6), hasPhotos ? PhotoStack.maxAcross(context) : t.lenOf('34rem'));
    // A nameplate a little smaller than the name would be, with room round it for what it draws above and below its
    // box, and its wings out in the gap by the face, short of the face itself. The wings are at a plate's left in
    // every script, by the face only where the face is at the left.
    final plated = first && nameplate.isNotEmpty && nameplateStyle(nameplate) != null;
    final roomy = plated && NameTag.standsOutOf(nameplate);
    // The light plates (a line under the name, brackets) at the name's own size, as other names in the chat are.
    final authorSize = t.graphite ? t.lenOf('0.875rem') : t.fontSize('md');
    final plateSize = authorSize * (roomy ? 0.72 : 1);
    final pull = plated && Directionality.of(context) == TextDirection.ltr ? math.min(NameTag.leftRoomOf(nameplate, plateSize), gutter - size - 2) : 0.0;
    return Container(
        color: mentionsMe ? null : accentTint?.withValues(alpha: 0.05),
        margin: EdgeInsets.only(top: first && !mentionsMe && accentTint != null ? t.space(2) : 0),
        padding: mentionsMe
            ? EdgeInsets.symmetric(horizontal: t.space(1), vertical: 12)
            : accentTint != null
            ? EdgeInsetsDirectional.fromSTEB(t.space(1), first ? t.space(1) : 2, t.space(1), first ? t.space(1) : 2)
            : EdgeInsetsDirectional.only(top: first ? (t.graphite ? t.space(5) : t.space(3)) : 2, start: t.space(1), end: t.space(1)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: gutter,
            child: first ? Align(alignment: AlignmentDirectional.topStart, child: _toPerson(face(size))) : null,
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (first)
                Padding(
                  padding: EdgeInsets.only(top: roomy ? t.space(1) : 0, bottom: roomy ? t.space(2) : mentionsMe ? 6 : 2),
                  child: Transform.translate(
                    key: const ValueKey('flat-line-head'),
                    offset: Offset(-pull, 0),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                      Flexible(
                        child: _toPerson(plated
                            ? FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: NameTag(name, key: const ValueKey('flat-line-plate'), id: nameplate, style: pageText(t, plateSize, weight: 'semibold')))
                            : NameEffectText(name, key: const ValueKey('flat-line-name'), id: nameEffect, style: pageText(t, authorSize, weight: 'semibold', color: nameInk ?? t.color('app-ink')))),
                      ),
                      // A little larger than the 15 it was, its middle where it was against the name.
                      if (badge != null) Flexible(flex: badgeFlex, child: Baseline(baseline: 20, baselineType: TextBaseline.alphabetic, child: badge!(19))),
                      SizedBox(width: t.space(2)),
                      // Cut short rather than past the line's end where the pane is narrow (the members beside it).
                      Flexible(child: Text(messageWhen(at), maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: pageText(t, t.graphite ? t.lenOf('0.6875rem') : t.fontSize('xs'), color: t.color('app-ink-3')))),
                    ]),
                  ),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: reactions.isEmpty
                      ? body(context, maxWidth)
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          body(context, maxWidth),
                          ReactionChips(
                            key: reactionsKey,
                            kinds: reactions,
                            onToggle: onReact ?? (onMenu == null ? null : (_) => onMenu!()),
                            onAdd: onAddReaction,
                            who: reactionWho,
                            whoOf: reactionWhoOf,
                            loadWho: loadReactionWho,
                          ),
                        ]),
                ),
              ),
              ?foot,
            ]),
          ),
        ]),
    );
  }
}

/// A day's turn between a chat's messages: its name, small, across the middle.
class DayTurn extends StatelessWidget {
  const DayTurn(this.words, {super.key});
  final String words;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(top: t.space(4), bottom: t.space(1)),
      child: t.graphite ? Row(children: [
        Expanded(child: Container(height: 1, color: t.color('app-rule'))),
        Flexible(child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textAt(t.lenOf('0.6875rem'), color: t.color('app-ink-3'))),
        )),
        Expanded(child: Container(height: 1, color: t.color('app-rule'))),
      ]) : Text(words, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'))),
    );
  }
}

/// The message a message answers, quoted at its head on a quiet ground: the writer ([who], nothing where not known), and
/// the start of their words.
class FlatQuote extends StatelessWidget {
  const FlatQuote({super.key, required this.who, required this.text, required this.ink});
  final String who;
  final String text;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      decoration: BoxDecoration(color: ink.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(4)),
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (who.isNotEmpty) Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent'))),
        // Record call's line with its icon, not its emoji (GMFB-43).
        if (text.isNotEmpty) NoteWords(text, maxLines: 2, style: pageText(t, t.fontSize('sm'), color: ink.withValues(alpha: 0.75))),
      ]),
    );
  }
}

/// "(edited)" after a message's words, small and faint, changed by its writer since. [onTap], where what it said
/// before can be shown, makes it a press.
/// After a message of this person's own the automod held as it went (lib/automod/): "(held for review)", as small as
/// [editedMark].
InlineSpan heldMark(TextStyle style, Color ink) =>
    TextSpan(text: '  (${'held for review'.t})', style: style.copyWith(fontSize: (style.fontSize ?? 14) * 0.78, color: ink.withValues(alpha: 0.55), fontWeight: FontWeight.w400));

InlineSpan editedMark(TextStyle style, Color ink, {Key? key, VoidCallback? onTap}) {
  final small = style.copyWith(fontSize: (style.fontSize ?? 14) * 0.78, color: ink.withValues(alpha: 0.55), fontWeight: FontWeight.w400);
  if (onTap == null) return TextSpan(text: '  (edited)', style: small);
  // The gap apart from the press, so a mark that goes to the next line starts at its edge.
  return TextSpan(style: small, children: [
    const TextSpan(text: '  '),
    WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: HoverTarget(
        child: GestureDetector(key: key, behavior: HitTestBehavior.opaque, onTap: onTap, child: Tr('(edited)', style: small)),
      ),
    ),
  ]);
}

/// A face [size] across from a profile picture as Uplink keeps one (base64; lib/me/pictures.dart), or null where [picture]
/// is none that can be read.
Widget? faceOfPicture(BuildContext context, String? picture, double size) {
  if (picture == null || picture.isEmpty) return null;
  // The same bytes each build, unpacked at the face's size (lib/kit/picture_decode.dart): one a message row.
  final bytes = pictureBytes(picture);
  if (bytes == null) return null;
  final image = Image.memory(bytes, width: size, height: size, frameBuilder: SkeletonPicture.sized(size, size), fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: faceDecodeWidth(context, size));
  // Dial-Up's faces are square in a sunken ring, as Avatar draws them there.
  if (isBevelChrome(context.tokens)) return DialupFace(size: size, child: image);
  return ClipOval(child: SizedBox(width: size, height: size, child: image));
}

/// [picture] (as lib/ui/calls/hangout_screen.dart's SpacePicture gives it) filling [size] square with no frame or shape of its own, or null where there
/// is none: for a face that frames it itself (RippleAvatar's child, VoiceFace's).
Widget? pictureOfSpace(BuildContext context, String? picture, double size) {
  if (picture == null || picture.isEmpty) return null;
  final bytes = pictureBytes(picture);
  if (bytes == null) return null;
  return Image.memory(bytes, width: size, height: size, frameBuilder: SkeletonPicture.sized(size, size), fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: faceDecodeWidth(context, size));
}
