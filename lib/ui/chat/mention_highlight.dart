import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../kit/graphite.dart';

/// Only the incoming lines that ping you get this treatment. Leave composed
/// mentions, ordinary names and the colours of sent bubbles alone.
class MentionHighlight extends InheritedWidget {
  const MentionHighlight._({required super.child});

  static const _gold = Color(0xffffda55);

  static bool active(BuildContext context) => context.dependOnInheritedWidgetOfExactType<MentionHighlight>() != null;

  static Widget line(Tokens t, {required bool first, required WidgetBuilder builder}) {
    // Extend the wash into the list padding without moving the face or
    // narrowing the space available for words and attachments.
    final extra = (t.touchLayout ? 12.0 : 14.0) - t.space(1);
    return Padding(
      padding: EdgeInsets.only(top: first ? t.space(2) : 4, bottom: 4),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            left: -extra,
            right: -extra,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: _gold.withValues(alpha: t.isDark ? 0.09 : 0.18),
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          MentionHighlight._(child: Builder(builder: builder)),
        ],
      ),
    );
  }

  @override
  bool updateShouldNotify(MentionHighlight oldWidget) => false;

  static TextStyle label(Tokens t) => TextStyle(
    color: t.isDark ? const Color(0xffffe481) : const Color(0xff735200),
    fontWeight: FontWeight.w600,
    height: 1.2,
    leadingDistribution: TextLeadingDistribution.even,
  );
}

/// A real text span keeps selection, copying, wrapping and profile taps intact.
class MentionSpan extends TextSpan {
  const MentionSpan({super.text, super.style, super.recognizer, super.mouseCursor, super.semanticsLabel});

  /// Widen existing spaces next to a label. No synthetic characters get
  /// copied and a mention at the start of a line stays flush with the text.
  static List<InlineSpan> spaced(List<InlineSpan> spans) {
    final result = <InlineSpan>[];
    for (final (i, span) in spans.indexed) {
      if (span is! TextSpan || span is MentionSpan || span.recognizer != null || span.children != null || span.semanticsLabel != null) {
        result.add(span);
        continue;
      }
      final text = span.text ?? '';
      final left = i > 0 && spans[i - 1] is MentionSpan && text.startsWith(' ');
      final right = i + 1 < spans.length && spans[i + 1] is MentionSpan && text.endsWith(' ');
      if (!left && !right) {
        result.add(span);
        continue;
      }
      final space = TextSpan(
        text: ' ',
        style: (span.style ?? const TextStyle()).copyWith(letterSpacing: left && right && text.length == 1 ? 14 : 7),
      );
      if (left) result.add(space);
      final start = left ? 1 : 0, end = right ? text.length - 1 : text.length;
      if (end > start) result.add(TextSpan(text: text.substring(start, end), style: span.style));
      if (right && end >= start) result.add(space);
    }
    return result;
  }
}

class MentionUnderlay extends SingleChildRenderObjectWidget {
  const MentionUnderlay({super.key, required super.child});

  @override
  RenderProxyBox createRenderObject(BuildContext context) => _RenderMentionUnderlay();
}

class _RenderMentionUnderlay extends RenderProxyBox {
  @override
  void paint(PaintingContext context, Offset offset) {
    // Text can have semantics and selection proxies around its paragraph.
    RenderBox? words = child;
    while (words is RenderProxyBox) {
      words = words.child;
    }
    if (words is RenderParagraph) {
      final paragraph = words;
      final paint = Paint()..color = MentionHighlight._gold.withValues(alpha: 0.15);
      var end = 0;
      // Use the displayed runs, not source indices. Markdown markers disappear
      // and an inline widget occupies one UTF-16 position.
      paragraph.text.visitChildren((span) {
        final start = end;
        end += span is TextSpan ? span.text?.length ?? 0 : 1;
        if (span is MentionSpan) {
          // Leave punctuation immediately next to a handle outside the tint.
          double pad(int? code) => code == null || code <= 32 ? 7 : 1;
          final before = start == 0 ? 7.0 : pad(paragraph.text.codeUnitAt(start - 1));
          final after = pad(paragraph.text.codeUnitAt(end));
          final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: end));
          for (final box in boxes) {
            final rect = box.toRect().shift(offset);
            if (rect.isEmpty) continue;
            final rtl = box.direction == TextDirection.rtl;
            final leading = box == boxes.first ? before : 7.0;
            final trailing = box == boxes.last ? after : 7.0;
            final padded = Rect.fromLTRB(
              rect.left - (rtl ? trailing : leading),
              rect.top - 2,
              rect.right + (rtl ? leading : trailing),
              rect.bottom + 3,
            );
            context.canvas.drawRRect(RRect.fromRectAndRadius(padded, const Radius.circular(7)), paint);
          }
        }
        return true;
      });
    }
    super.paint(context, offset);
  }
}
