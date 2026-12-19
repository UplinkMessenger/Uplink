import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../l10n/words.dart';
import 'semantic_colors.dart';
import 'settings_type.dart';

/// The existing touch rows also supply the ordered reactions and callbacks
/// for the desktop strip. A null picker means a provider has a fixed set.
abstract class MessageReactions extends StatelessWidget {
  const MessageReactions({super.key, required this.emojis, required this.mine, required this.onPick, this.onMore});

  final List<String> emojis;
  final Set<String> mine;
  final ValueChanged<String> onPick;
  final VoidCallback? onMore;
  Key get moreKey => const ValueKey('react-more');

  Widget buildStrip(BuildContext context, BoxDecoration surface) {
    final t = context.tokens;
    final side = t.lenOf('2.125rem');
    final visible = onMore == null ? emojis : emojis.take(5);

    Widget button(String? emoji) {
      final selected = mine.contains(emoji);
      return GlacierPressable(
        key: emoji == null ? moreKey : ValueKey('react-$emoji'),
        onPressed: emoji == null ? onMore : () => onPick(emoji),
        semanticLabel: emoji == null
            ? 'More reactions'.t
            : selected
            ? 'Remove $emoji'
            : 'React $emoji',
        toggled: emoji == null ? null : selected,
        builder: (_, state) {
          final active = state.pressed || state.hovered || state.focused;
          return Container(
            width: side,
            height: side,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active
                  ? t.color('app-paper-3')
                  : selected
                  ? t.chosenWash
                  : null,
              border: selected || state.focused ? Border.all(color: t.chosen, width: 1.5) : null,
            ),
            child: emoji == null
                ? Container(
                    padding: EdgeInsets.all(t.space(1)),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: active ? null : t.color('app-paper-3')),
                    child: AppIcon(Lucide.plus, size: 17, color: t.color('app-ink-2')),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(emoji, style: pageText(t, t.lenOf('1.3125rem'), height: 1.1)),
                  ),
          );
        },
      );
    }

    return Container(
      key: const ValueKey('reaction-pick-row'),
      decoration: surface.copyWith(borderRadius: BorderRadius.circular(side)),
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1) + 1),
      child: Wrap(
        alignment: WrapAlignment.center,
        children: [for (final emoji in visible) button(emoji), if (onMore != null) button(null)],
      ),
    );
  }
}

/// The pointer route owns dismissal, traversal and placement. Scroll the
/// pair together so even a very short window can reach the last action.
class MessageActionList extends StatelessWidget {
  const MessageActionList({super.key, this.reactions, required this.sections, this.hasReminders = false});

  final MessageReactions? reactions;
  final List<List<Widget>> sections;
  final bool hasReminders;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    final line = t.len('glacier-hairline');
    // Some Graphite themes intentionally make the page's rules transparent.
    final surface = BoxDecoration(
      color: t.color('app-paper-2'),
      boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
      borderRadius: BorderRadius.circular(t.lenOf('0.6875rem')),
      border: Border.all(color: ink.withValues(alpha: .12), width: line),
    );
    final width = t.lenOf(hasReminders ? '18rem' : '14rem');
    final strip = reactions;
    final showStrip = strip != null && (strip.emojis.isNotEmpty || strip.onMore != null);
    return SizedBox(
      key: const ValueKey('choice-menu'),
      width: MediaQuery.textScalerOf(context).scale(width).clamp(width, t.lenOf('21rem')),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showStrip) strip.buildStrip(context, surface),
            if (showStrip && sections.isNotEmpty) SizedBox(height: t.space(2) - 1),
            if (sections.isNotEmpty)
              Container(
                key: const ValueKey('message-actions'),
                decoration: surface,
                padding: EdgeInsets.all(t.space(1) + 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, section) in sections.indexed) ...[
                      if (i != 0)
                        Container(
                          height: line,
                          margin: EdgeInsets.symmetric(horizontal: t.space(1) + 2, vertical: t.space(1)),
                          color: ink.withValues(alpha: .1),
                        ),
                      ...section,
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Widget messageActionRow(
  Tokens t,
  PressState state,
  String label, {
  required LucideIcon icon,
  Widget? mark,
  String? hint,
  required bool danger,
  required bool tip,
}) {
  final ink = danger ? Color.lerp(t.danger, t.color('app-ink'), t.isDark ? .28 : .14)! : t.color('app-ink');
  final active = state.hovered || state.pressed || state.focused;
  return Container(
    constraints: BoxConstraints(minHeight: t.lenOf('1.8125rem')),
    padding: EdgeInsets.symmetric(horizontal: t.space(2) + 1, vertical: t.space(1)),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(t.lenOf('0.4375rem')),
      color: !active
          ? null
          : danger
          ? t.failedGround
          : t.color('app-paper-3'),
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: pageText(t, t.lenOf('0.84375rem'), weight: 'medium', color: ink, height: 1.3),
              ),
              if (hint != null && !tip) Text(hint, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
            ],
          ),
        ),
        SizedBox(width: t.space(2)),
        mark ??
            AppIcon(
              icon,
              size: 16,
              color: danger
                  ? ink
                  : tip
                  ? t.hueSwatch('amber')
                  : t.color('app-ink-2'),
            ),
      ],
    ),
  );
}
