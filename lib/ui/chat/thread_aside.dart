/// A thread beside its chat: what a space's threads (lib/ui/spaces/space_thread.dart) and
/// another network's (lib/ui/inbox/inbox_thread.dart) share.
///
/// - [ThreadLine]: "3 replies · Sam, 2m" under the message a thread hangs from, pressed to open it.
/// - [ThreadAside]: the thread's frame, a head with its chat's name and a cross over what it shows.
/// - [threadPlaceOf]: where a thread opens. In a wide window it is the aside at the window's end, the whole height
///   of the window, where a circle's members are shown too (AppShellState.openAside); on a phone it is a page of its
///   own; and with no shell around the chat (the web's own frame, a test of one screen) a panel beside the chat
///   ([BesideThread]).
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import 'chat_rail.dart';
import '../common/common.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../motion/motion.dart';
import '../shell/shell.dart';

/// Where a thread opened from a chat is shown.
enum ThreadPlace {
  /// In the aside at the window's end (the shell's).
  aside,

  /// In a panel beside the chat, the chat's own: there is no shell to hold an aside.
  beside,

  /// As a page of its own, over the chat.
  page,
}

/// Where a thread opened from the chat at [context] goes. The chat asking is built again when that changes.
///
/// The shell's aside is beside the page the pane shows, so it is for a chat that is that page (PaneRoot is round it).
/// A chat anywhere else in a wide window (with no shell, or on a page laid over the pane's) has the thread in a panel
/// of its own.
ThreadPlace threadPlaceOf(BuildContext context) {
  final shell = AppShell.maybeOf(context);
  final wide = shell != null ? AppShell.wideOf(context) : MediaQuery.sizeOf(context).width >= AppShell.wideAt;
  if (!wide) return ThreadPlace.page;
  return shell != null && context.getInheritedWidgetOfExactType<PaneRoot>() != null ? ThreadPlace.aside : ThreadPlace.beside;
}

void threadMenu(BuildContext context, {required VoidCallback open, VoidCallback? jump, VoidCallback? write}) {
  showChoices(context, choices: [
    Choice('Open thread', Lucide.messageSquare, open),
    if (jump != null) Choice('Jump to parent', Lucide.arrowUp, jump),
    if (write != null) Choice('Reply in thread', Lucide.penLine, write),
  ]);
}

/// Under a message whose thread has any, pressed to open it: a card with the thread's mark and how many replies, and
/// the newest reply itself, its writer's face, name and first line and when (GMFB-135, Matt: "Inside the message list
/// itself threads show as a small reply button, show the last reply to the thread and better iconography showing its a
/// thread"; then: a card with the last reply). A bar of the accent at its start ties it to the message over it.
class ThreadLine extends StatelessWidget {
  const ThreadLine({super.key, required this.count, required this.who, required this.at, required this.onOpen, this.onJump, this.onWrite, this.words = '', this.face, this.indent = 0, this.open = false, this.end = false});
  final int count;

  /// Who wrote its newest reply, its words ('' where it has none to show: a picture alone), and when.
  final String who;
  final String words;
  final DateTime at;

  /// The newest reply's writer's face, at [faceSize]; their initial where none is given.
  final Widget Function(double size)? face;
  final VoidCallback onOpen;
  final VoidCallback? onJump, onWrite;

  /// Where it starts, to line up with the message's words.
  final double indent;

  /// Its thread is the one open beside the chat: drawn held down, so the eye finds which message the aside is of.
  final bool open;

  /// At the line's end, not its start: under this person's own bubble, which is at that side.
  final bool end;

  /// The widest it is drawn: a reply's line is a glance, not the chat's width.
  static const most = 420.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final replies = count == 1 ? '1 reply' : '$count replies';
    final faceSize = t.lenOf('1.25rem');
    final line = words.replaceAll('\n', ' ').trim();
    return Padding(
      padding: EdgeInsetsDirectional.only(start: end ? 0 : indent, end: end ? indent : 0, top: t.space(1), bottom: t.space(1)),
      child: Align(
        alignment: end ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: most),
          child: _Sheets(count: count, open: open, child: GlacierPressable(
            onPressed: onOpen,
            onLongPress: () => threadMenu(context, open: onOpen, jump: onJump, write: onWrite),
            semanticLabel: who.isEmpty ? 'Open the thread, $replies' : 'Open the thread, $replies, the newest from $who',
            builder: (context, state) => Container(
              key: const ValueKey('thread-card'),
              padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), t.space(2)),
              decoration: BoxDecoration(
                color: t.color(open || state.pressed ? 'app-paper-3' : 'app-paper-2'),
                borderRadius: BorderRadius.circular(t.radius('md')),
                border: Border.all(color: t.color(open ? 'app-accent' : 'app-rule'), width: open ? 1 : t.len('glacier-hairline')),
              ),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // The bar that ties it to its message.
                  Container(width: 2, decoration: BoxDecoration(color: t.color('app-accent'), borderRadius: BorderRadius.circular(1))),
                  SizedBox(width: t.space(2)),
                  Flexible(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        _ThreadMark(color: t.color('app-accent'), size: 15),
                        SizedBox(width: t.space(1)),
                        RollText(replies, key: const ValueKey('thread-count'), value: count, style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-accent'))),
                        SizedBox(width: t.space(2)),
                        Flexible(child: Text(ago(at), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
                      ]),
                      if (who.isNotEmpty) ...[
                        SizedBox(height: t.space(1)),
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          face?.call(faceSize) ?? _Initial(name: who, size: faceSize),
                          SizedBox(width: t.space(2)),
                          Flexible(child: Text(who, key: const ValueKey('thread-who'), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'bold', color: t.color('app-ink')))),
                          if (line.isNotEmpty) ...[
                            SizedBox(width: t.space(2)),
                            Flexible(child: Text(line, key: const ValueKey('thread-words'), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
                          ],
                        ]),
                      ],
                    ]),
                  ),
                ]),
              ),
            ),
          )),
        ),
      ),
    );
  }
}

/// A thread is as thick as it is long: sheets under the card, one more as it doubles and doubles again, which the
/// pointer fans out a little. They are painted alone, so the card on them is as it was.
class _Sheets extends StatefulWidget {
  const _Sheets({required this.count, required this.open, required this.child});
  final int count;
  final bool open;
  final Widget child;

  /// How many there are under the card for [count] replies.
  static int of(int count) => count < 2 ? 0 : count < 5 ? 1 : count < 12 ? 2 : count < 30 ? 3 : 4;
  static const rest = 4.0;

  @override
  State<_Sheets> createState() => _SheetsState();
}

class _SheetsState extends State<_Sheets> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    if (isBevelChrome(context.tokens)) return widget.child;
    final t = context.tokens, sheets = _Sheets.of(widget.count);
    return MouseRegion(
      opaque: false,
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: TweenAnimationBuilder<Offset>(
        // How many, and how far they are fanned, in one.
        tween: Tween(end: Offset(sheets.toDouble(), _over ? 1 : 0)),
        duration: Pace.time(context, Pace.medium),
        curve: Pace.arrive,
        builder: (context, v, child) => CustomPaint(
          key: const ValueKey('thread-sheets'),
          painter: v.dx <= 0 ? null : _SheetsPainter(v.dx, v.dy, corner: t.radius('md'), top: t.color(widget.open ? 'app-paper-3' : 'app-paper-2'), ground: t.color('app-paper'), edge: Color.lerp(t.color('app-rule'), t.color('app-accent'), .3)!),
          child: Padding(padding: EdgeInsets.only(bottom: _Sheets.rest * v.dx), child: child),
        ),
        child: widget.child,
      ),
    );
  }
}

class _SheetsPainter extends CustomPainter {
  const _SheetsPainter(this.sheets, this.fan, {required this.corner, required this.top, required this.ground, required this.edge});
  final double sheets, fan, corner;
  final Color top, ground, edge;

  @override
  void paint(Canvas canvas, Size size) {
    final foot = size.height - _Sheets.rest * sheets, line = Paint()..style = PaintingStyle.stroke..strokeWidth = 1;
    for (var i = sheets.ceil(); i >= 1; i--) {
      // The last of them may still be coming out from under the one before.
      final at = i > sheets ? sheets : i.toDouble(), there = (sheets - i + 1).clamp(0.0, 1.0);
      final down = at * (_Sheets.rest + 3.5 * fan), side = at * (6 - 2.5 * fan);
      if (size.width - side * 2 < corner * 2) continue;
      final sheet = RRect.fromLTRBR(side + .5, math.max(.5, foot + down - 24), size.width - side - .5, foot + down - .5, Radius.circular(corner));
      canvas.drawRRect(sheet, Paint()..color = Color.lerp(top, ground, (.2 * at).clamp(0, .8))!.withValues(alpha: there));
      canvas.drawRRect(sheet, line..color = edge.withValues(alpha: edge.a * there * (1 - .16 * at)));
    }
  }

  @override
  bool shouldRepaint(_SheetsPainter old) => old.sheets != sheets || old.fan != fan || old.top != top || old.ground != ground || old.edge != edge;
}

/// A thread's own mark: two speech bubbles, one behind the other, as a thread is replies under a message.
class _ThreadMark extends StatelessWidget {
  const _ThreadMark({required this.color, required this.size});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size * 1.25,
        height: size * 1.15,
        child: Stack(children: [
          PositionedDirectional(end: 0, top: 0, child: Opacity(opacity: 0.55, child: AppIcon(Lucide.messageSquare, size: size * 0.85, color: color))),
          PositionedDirectional(start: 0, bottom: 0, child: AppIcon(Lucide.messageSquare, size: size * 0.85, color: color)),
        ]),
      );
}

/// A face where none is given: the name's first letter in a round.
class _Initial extends StatelessWidget {
  const _Initial({required this.name, required this.size});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final letter = name.trim().isEmpty ? '?' : String.fromCharCode(name.trim().runes.first).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.color('app-paper-3'), shape: BoxShape.circle),
      child: Text(letter, style: pageText(t, size * 0.55, weight: 'bold', color: t.color('app-ink-2'), height: 1)),
    );
  }
}

/// How long ago [d] was, shortly: "now", "5m", "3h", "2d", or the day.
String ago(DateTime d, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final s = n.difference(d);
  if (s.inMinutes < 1) return 'now';
  if (s.inHours < 1) return '${s.inMinutes}m';
  if (s.inDays < 1) return '${s.inHours}h';
  if (s.inDays < 7) return '${s.inDays}d';
  return dayHeading(d, n);
}

/// "2 replies" and a rule across: between the message a thread hangs from and its replies.
class ThreadCount extends StatelessWidget {
  const ThreadCount(this.count, {super.key});
  final int count;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: t.space(3)),
      child: Row(children: [
        Text(count == 0 ? 'No replies yet' : (count == 1 ? '1 reply' : '$count replies'), style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3'))),
        SizedBox(width: t.space(2)),
        Expanded(child: Container(height: t.len('glacier-hairline'), color: t.color('app-rule'))),
      ]),
    );
  }
}

/// What a thread shows, read top to bottom ([children]: the message it hangs from, its count, its replies oldest
/// first), drawn from its foot up as every chat's list is (lib/ui/chat/jump_to_latest.dart): offset 0 is its newest reply,
/// so a thread opens at what was said last. It was drawn from the top and jumped to its end after the first frame,
/// but a list lays out only the rows near what it shows and guesses the rest from them, so the jump fell short of the
/// newest replies
/// wherever they were taller than the guess. A thread too short to fill the list stands at its top, as it did.
class ThreadList extends StatelessWidget {
  const ThreadList({super.key, required this.controller, required this.padding, required this.children,
    required this.chat, required this.marks, this.lead = 0});
  final String chat;
  final List<RailMark> marks;
  final int lead;
  final ScrollController controller;
  final EdgeInsetsGeometry padding;

  /// Top to bottom, as they are read.
  final List<Widget> children;

  /// How near its foot (the newest reply) the list counts as there: a reply that comes then is followed.
  static const near = 80.0;

  /// Whether [scroll]'s list is at its foot ([near]), or not yet drawn.
  static bool atFoot(ScrollController scroll) => !scroll.hasClients || scroll.position.pixels < near;

  /// Takes [scroll]'s list to its foot, once the frame being built is drawn.
  static void follow(ScrollController scroll, State state) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (state.mounted && scroll.hasClients && scroll.position.pixels > 0) scroll.animateTo(0, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
      });

  @override
  Widget build(BuildContext context) {
    if (marks.length >= ChatRail.fewest) {
      // Root and count stay outside the foldable range. Pending uploads
      // occupy the first rows at the foot, just as in the parent channel.
      // Each line keeps its place in the tree, and what it holds, as others
      // come in under it.
      late final places = {
        for (final (i, child) in children.indexed) ?child.key: children.length - 1 - i,
      };
      return ChatRail.timeline(
        controller: controller, chat: chat, marks: marks, lead: lead,
        padding: padding.resolve(Directionality.of(context)), itemCount: children.length,
        findChildIndexCallback: (key) => places[key],
        itemBuilder: (_, i) => children[children.length - 1 - i],
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ListView(controller: controller, reverse: true, shrinkWrap: true, padding: padding, children: children.reversed.toList()),
    );
  }
}

/// A thread's frame beside its chat: a head with "Thread", the chat's name and a cross that puts it away, over what
/// the thread shows ([child]: its first message, its replies and a box to reply in).
class ThreadAside extends StatelessWidget {
  const ThreadAside({super.key, required this.chat, required this.onClose, required this.child});

  /// The chat the thread is in, by its name: said beside "Thread".
  final String chat;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      container: true,
      label: 'Thread',
      child: ColoredBox(
        color: t.color('glacier-bg'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            // Clear of what is cut into the screen's top, where it reaches it (the aside is as tall as the window); as
            // tall as the chat's own header beside it, so the rules under the two line up.
            padding: EdgeInsetsDirectional.fromSTEB(t.space(4), MediaQuery.paddingOf(context).top, t.space(1), 0),
            child: SizedBox(height: GhostPage.barOf(t), child: Row(children: [
              AppIcon(Lucide.messageSquare, size: 16, color: t.color('app-ink-3')),
              SizedBox(width: t.space(2)),
              Text('Thread', style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'))),
              SizedBox(width: t.space(2)),
              Expanded(child: Text(chat, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))),
              IconTap(key: const ValueKey('thread-panel-close'), icon: Lucide.x, label: 'Close the thread', onPressed: onClose),
            ])),
          ),
          Container(key: const ValueKey('thread-rule'), height: t.len('glacier-hairline'), color: t.color('app-rule')),
          Expanded(child: child),
        ]),
      ),
    );
  }
}

/// A chat with its thread beside it where there is no shell to hold an aside ([ThreadPlace.beside]): the panel at the
/// chat's right, or in the chat's place where the two have no room side by side. The chat alone with no [panel].
class BesideThread extends StatelessWidget {
  const BesideThread({super.key, required this.chat, this.panel});
  final Widget chat;
  final Widget? panel;

  @override
  Widget build(BuildContext context) {
    final panel = this.panel;
    if (panel == null) return chat;
    final t = context.tokens;
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < ShellAside.besideAt) return panel;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: chat),
        Container(width: t.len('glacier-hairline'), color: t.color('app-rule')),
        SizedBox(width: ShellAside.widthIn(box.maxWidth), child: panel),
      ]);
    });
  }
}
