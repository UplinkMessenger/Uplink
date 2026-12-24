import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../voice/voice.dart' show SpaceKind;
import 'semantic_colors.dart';

/// A browser can adopt a single-column layout without changing its input
/// devices. A narrow desktop browser keeps desktop menus.
bool useDesktopMenus({required bool touchLayout, required bool browser, required TargetPlatform platform}) {
  if (!touchLayout) return true;
  if (!browser) return false;
  return switch (platform) {
    TargetPlatform.macOS || TargetPlatform.windows || TargetPlatform.linux => true,
    _ => false,
  };
}

/// Uplink and its colour themes share the same widgets on phones and computers.
/// Platform affects tap targets and navigation, independent of the palette.
extension GraphiteTokens on Tokens {
  bool get graphite =>
      attrs['desktop-layout'] == 'graphite' || (isDark && !attrs.containsKey('theme-preset'));

  // The default, system-light palette also uses the new space hierarchy.
  bool get spaceTree => graphite || !attrs.containsKey('theme-preset');

  bool get touchLayout => attrs['platform'] == 'mobile';

  bool get desktopMenus => useDesktopMenus(touchLayout: touchLayout, browser: kIsWeb, platform: defaultTargetPlatform);

  double get treeRowHeight => touchLayout ? 44 : 32;

  // Take the gap between adjacent fills from inside the existing hit box.
  EdgeInsets get treeRowMargin => const EdgeInsets.symmetric(horizontal: 11, vertical: 1);
  EdgeInsets get treeRowPadding => const EdgeInsets.symmetric(horizontal: 10, vertical: 5);

  TextStyle get sectionLabel => textAt(
    lenOf('0.6875rem'),
    color: color('app-ink-3'),
    weight: 'semibold',
    tracking: 1.15,
  );
  TextStyle get treeLabel =>
      textAt(lenOf('0.875rem'), color: color('app-ink-2'), weight: 'medium');
  // Keep drafts, DMs and channel messages on the same type scale.
  double get chatTextSize => graphite ? lenOf('0.875rem') : fontSize('md');
  EdgeInsets get chatBubblePadding => graphite
      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
      : EdgeInsets.symmetric(horizontal: space(3), vertical: space(2));

  double chatBubbleWidth(double available, double fraction) =>
      graphite ? math.min(available * fraction, lenOf('40rem')) : available * fraction;

  Color get selection => color('app-graphite-selection');
  Color get unreadBlue => color('app-graphite-unread');

  /// Search outlines, hover fills and place marks, where a theme's hairline is too faint for them (Orbit's).
  Color get controlRule => colorOf('var(--app-control-rule, var(--app-rule))');

  // Paint list marks above the row so selection never moves its contents.
  BoxDecoration? rowMark(bool selected, double radius) {
    final kind = raw(selected ? 'app-selection-mark' : 'app-row-mark');
    if (kind == null || kind == 'none') return null;
    final ink = color(selected ? 'app-selection-stroke' : 'app-row-stroke');
    final border = switch (kind) {
      'bar' => BorderDirectional(start: BorderSide(color: ink, width: 3)),
      'line' => Border(bottom: BorderSide(color: ink, width: selected ? 2 : 1)),
      _ => Border.all(color: ink, width: selected ? 1.5 : 1),
    };
    return BoxDecoration(border: border, borderRadius: kind == 'frame' ? BorderRadius.circular(radius) : null);
  }

  /// A missing stroke lets the conversation decide when a bubble needs a rim.
  Border? messageStroke(bool outgoing) {
    final token = outgoing ? 'app-sent-stroke' : 'app-received-stroke';
    if (raw(token) == null) return null;
    final stroke = color(token);
    return stroke.a == 0 ? const Border() : Border.all(color: stroke, width: 1.25);
  }

  Color spaceIconInk(SpaceKind kind, {bool selected = false}) => switch (kind) {
    SpaceKind.text => colorOf(selected ? 'var(--app-channel-mark, #bdd0ff)' : 'var(--app-channel-mark, #95aff0)'),
    SpaceKind.voice => colorOf(selected ? 'var(--app-voice-mark, #a0e8c7)' : 'var(--app-voice-mark, #7ecbab)'),
    SpaceKind.open => hueSwatch('purple'),
    SpaceKind.files => hueSwatch('amber'),
  };
}

/// The title and menu affordance shared by circles and connected workspaces.
class TreeTitle extends StatelessWidget {
  const TreeTitle(this.name, this.detail, {this.pictured = false, this.highlighted = false, super.key});
  final bool pictured;
  final bool highlighted;
  final String name;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textAt(
                  t.lenOf('0.71875rem'),
                  color: pictured ? const Color(0xE6FFFFFF) : t.color('app-ink-3'),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textAt(
                  t.lenOf('1.0625rem'),
                  weight: 'bold',
                  tracking: -0.4,
                  color: pictured ? const Color(0xFFFFFFFF) : t.color('app-ink'),
                ),
              ),
            ],
          ),
        ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: highlighted ? (pictured ? const Color(0x33FFFFFF) : t.color('glacier-hover')) : null,
            shape: BoxShape.circle,
          ),
          child: AppIcon(
            Lucide.chevronDown,
            size: 17,
            color: pictured ? const Color(0xFFFFFFFF) : t.color(highlighted ? 'app-ink' : 'app-ink-2'),
          ),
        ),
      ],
    );
  }
}

/// A broken orbit surrounding the hollow center of the create/join mark.
/// Its parent provides the original hit target, label and focus ring.
class NewSpaceMark extends StatelessWidget {
  const NewSpaceMark({super.key, required this.size, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _Orbit(color));
}

class _Orbit extends CustomPainter {
  const _Orbit(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.5;
    final bounds = Rect.fromCircle(center: center, radius: r - 1);
    const step = math.pi / 6;
    for (var i = 0; i < 12; i++) {
      canvas.drawArc(bounds, step * i, step * 0.45, false, pen);
    }
    canvas.drawCircle(center, r * 0.31, pen);
  }

  @override
  bool shouldRepaint(_Orbit oldDelegate) => oldDelegate.color != color;
}
