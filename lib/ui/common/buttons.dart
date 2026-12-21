import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../kit/graphite.dart';
import '../../l10n/words.dart';
import '../dialup/dialup.dart';
import '../interaction_motion.dart';

Widget chatTitleSurface(Tokens t, PressState state, Widget child, {double focusOffset = -2}) => GlacierFocusRing(
  visible: state.focused, radius: 8, offset: focusOffset,
  child: Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(8),
      color: state.hovered || state.pressed ? t.color('app-paper-2') : null,
    ),
    child: child,
  ),
);

/// Solid buttons keep their shape, with a lighter response while pointing
/// than while held. Disabled controls never receive either state.
extension ButtonFeedback on PressState {
  double buttonOpacity([double held = .8]) => pressed ? held : hovered ? .92 : 1;

  Color bannerButton({bool solid = true}) => const Color(0xFFFFFFFF).withValues(
    alpha: solid ? buttonOpacity() : pressed ? .4 : hovered ? .3 : .2,
  );
}

/// Keep the full row clickable. Split the existing page gutter between the
/// highlight and its contents so headings, avatars and labels stay aligned.
Widget insetRow(Tokens t, PressState state, {required double vertical, bool raised = false, required Widget child}) {
  final side = t.space(4);
  final inset = math.min(6.0, side / 2);
  final gap = math.min(2.0, vertical / 2);
  final radius = t.radius('md');
  return Padding(
    padding: EdgeInsets.symmetric(horizontal: inset, vertical: gap),
    child: GlacierFocusRing(
      visible: state.focused, radius: radius, offset: -2,
      child: Container(
        decoration: BoxDecoration(
          color: state.pressed ? t.color('app-paper-3') : state.hovered ? t.color(raised ? 'app-paper-3' : 'glacier-hover') : null,
          borderRadius: BorderRadius.circular(radius),
        ),
        padding: EdgeInsets.symmetric(horizontal: side - inset, vertical: vertical - gap),
        child: child,
      ),
    ),
  );
}

/// A round icon button with the kit's press and focus ring; [label] is what a screen reader says. Under Dial-Up it
/// is that look's own button instead.
class IconTap extends StatelessWidget implements UsageLabeled {
  const IconTap({super.key, required this.icon, required this.label, required this.onPressed, this.mark, this.size = 20, this.color, this.filled = false, this.box});

  final Widget? mark;
  final LucideIcon icon;
  final String label;
  final VoidCallback? onPressed;
  final double size;
  final Color? color;

  /// Ink-filled disc with the icon in paper: the one main action on a screen (Send).
  final bool filled;

  /// The button's side; 2.75rem (a full touch target) by default.
  final double? box;

  /// What a press on it is called in usage events, where these are the app's own words (lib/analytics).
  @override
  String? get usageLabel => label;

  @override
  Widget build(BuildContext context) {
    final label = this.label.t;
    final t = context.tokens;
    final box = this.box ?? t.lenOf('2.75rem');
    // Dial-Up: the one main action (Send) is a raised button with its word on it; the composer's own buttons stand
    // up as raised squares (RetroIcons); every other is a flat tool button that sinks while held.
    if (isBevelChrome(t)) {
      if (filled) return DialupSendButton(onPressed: onPressed, label: DialupSendButton.wordFor(label), semanticLabel: label);
      if (RetroIcons.of(context)) return RetroButton(onPressed: onPressed, icon: mark == null ? icon : null, semanticLabel: label, padding: EdgeInsets.zero, child: mark);
      return DialupTool(icon: icon, mark: mark, label: label, onPressed: onPressed, size: size, color: color, box: box);
    }
    final motion = UiMotion.of(context);
    // A generous tap target can surround a smaller tool. Keep the wash inside
    // that target even in a tight header or at the edge of a banner.
    final side = filled ? box : math.min(box, size + 12);
    final corner = filled && t.graphite && icon != Lucide.send ? 7.0 : null;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) {
        final off = onPressed == null;
        // A filled disc (Send) wears the app's accent: the bubble colour chosen everywhere (lib/accent.dart).
        // Off, it is grey with a grey icon, no colour at all until there is something to send (Matt, 2026-11-15: "on the
        // send button it should be gray with no colored icon until the message has text").
        final ink = filled ? (off ? t.color('app-ink-3') : t.color('app-on-accent')) : (color ?? t.color(state.pressed ? 'app-ink-3' : 'app-ink'));
        final Color? ground;
        if (filled) {
          final accent = t.color('app-accent');
          ground = off ? t.color('app-paper-3') : state.hovered && !state.pressed ? Color.lerp(accent, ink, .1) : accent;
        } else {
          ground = state.pressed ? t.color('app-paper-3') : state.hovered ? ink.withValues(alpha: .10) : null;
        }
        return SizedBox.square(
          dimension: box,
          child: Center(child: GlacierFocusRing(
            visible: state.focused,
            radius: corner,
            child: AnimatedScale(
              scale: motion != UiMotion.off && state.pressed ? .92 : 1,
              duration: motion.time(state.pressed ? 90 : 155),
              curve: motion.curve,
              child: Container(
                width: side,
                height: side,
                decoration: BoxDecoration(
                  shape: corner == null ? BoxShape.circle : BoxShape.rectangle,
                  borderRadius: corner == null ? null : BorderRadius.circular(corner),
                  color: ground,
                ),
                alignment: Alignment.center,
                child: Opacity(
                  opacity: off && !filled ? 0.4 : 1,
                  child: mark ?? (icon == Lucide.mic || icon == LucideMore.micOff
                      ? MotionCue(cue: Cue.swap, value: icon, ms: 180, child: AppIcon(icon, size: size, color: ink))
                      : AppIcon(icon, size: size, color: ink)),
                ),
              ),
            ),
          )),
        );
      },
    );
  }
}
