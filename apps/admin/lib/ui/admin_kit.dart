import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/kit/settings_type.dart' show pageText;
import 'package:ghost_messaging/ui/dialup/bevel.dart' show isBevelChrome;
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/art/app_icon.dart';

/// The admin's colours for its places, as the wallet page has its own (lib/ui/wallet/wallet_home.dart WalletHues):
/// each place's icon on a round of its colour, and the place washed with it where chosen.
abstract final class AdminHues {
  static const overview = Color(0xFF2F80ED);
  static const people = Color(0xFF1FA971);
  static const circle = Color(0xFF8B5CF6);
  static const space = Color(0xFF0EA5B7);
  static const sdk = Color(0xFFE39B2F);
  static const danger = Color(0xFFE5484D);
  static const online = Color(0xFF30A46C);
}

/// A corner's radius in Uplink's look, square under a bevelled one.
double adminRadius(Tokens t, [String size = 'lg']) => isBevelChrome(t) ? 0 : t.radius(size);

/// [icon] on a round of [hue], as the wallet's places are.
class AdminDisc extends StatelessWidget {
  const AdminDisc(this.icon, this.hue, {super.key, this.size = 40, this.iconSize});
  final LucideIcon icon;
  final Color hue;
  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: hue.withValues(alpha: 0.15)),
        child: AppIcon(icon, size: iconSize ?? size * 0.5, color: hue),
      );
}

/// A card on the page's ground, washed with [hue] at its head where given.
class AdminCard extends StatelessWidget {
  const AdminCard({super.key, required this.child, this.hue, this.padding, this.onPressed, this.semanticLabel});
  final Widget child;
  final Color? hue;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onPressed;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget card(bool hovered) => Container(
          padding: padding ?? EdgeInsets.all(t.space(4)),
          decoration: BoxDecoration(
            color: t.color('app-paper'),
            gradient: hue == null ? null : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.alphaBlend(hue!.withValues(alpha: hovered ? 0.18 : 0.12), t.color('app-paper')), t.color('app-paper')], stops: const [0, 0.7]),
            borderRadius: BorderRadius.circular(adminRadius(t)),
            border: Border.all(color: hovered && hue != null ? hue!.withValues(alpha: 0.5) : t.color('app-rule')),
          ),
          child: child,
        );
    final press = onPressed;
    if (press == null) return card(false);
    return GlacierPressable(
      onPressed: press,
      semanticLabel: semanticLabel,
      builder: (context, state) => GlacierFocusRing(visible: state.focused, radius: adminRadius(t), child: card(state.hovered)),
    );
  }
}

/// A card's heading: its disc (or [lead]), its title, and anything at its end.
class AdminCardHead extends StatelessWidget {
  const AdminCardHead({super.key, required this.icon, required this.hue, required this.title, this.end, this.lead, this.subtitle});
  final LucideIcon icon;
  final Color hue;
  final String title;
  final String? subtitle;
  final Widget? end, lead;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(bottom: t.space(3)),
      child: Row(children: [
        lead ?? AdminDisc(icon, hue, size: 32),
        SizedBox(width: t.space(2) + 2),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
            if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ]),
        ),
        ?end,
      ]),
    );
  }
}

/// A place's heading: its disc (or [lead]) large, its name, and what it is for.
class AdminPlaceHead extends StatelessWidget {
  const AdminPlaceHead({super.key, required this.icon, required this.hue, required this.title, required this.hint, this.lead, this.end});
  final LucideIcon icon;
  final Color hue;
  final String title, hint;
  final Widget? lead, end;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(bottom: t.space(5)),
      child: Row(children: [
        lead ?? AdminDisc(icon, hue, size: 52, iconSize: 26),
        SizedBox(width: t.space(3)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.2)),
            const SizedBox(height: 2),
            Text(hint, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.35)),
          ]),
        ),
        if (end != null) ...[SizedBox(width: t.space(3)), end!],
      ]),
    );
  }
}

/// A figure and what it counts, for the overview's row of them.
class AdminStat extends StatelessWidget {
  const AdminStat({super.key, required this.icon, required this.hue, required this.value, required this.label});
  final LucideIcon icon;
  final Color hue;
  final String value, label;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return AdminCard(
      hue: hue,
      child: Row(children: [
        AdminDisc(icon, hue, size: 36),
        SizedBox(width: t.space(3)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Directionality(textDirection: TextDirection.ltr, child: Text(value, style: pageText(t, t.fontSize('2xl'), weight: 'bold', height: 1.1))),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ]),
        ),
      ]),
    );
  }
}

/// A small rounded count or word, as the wallet's sidebar shows a place's count.
class AdminChip extends StatelessWidget {
  const AdminChip(this.text, {super.key, this.hue});
  final String text;
  final Color? hue;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
      decoration: BoxDecoration(color: hue == null ? t.color('app-paper-3') : hue!.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(999)),
      child: Directionality(textDirection: TextDirection.ltr, child: Text(text, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: hue ?? t.color('app-ink-2')))),
    );
  }
}

/// A rounded button in Uplink's look: filled with [hue], or quiet on the page's paper.
class AdminButton extends StatelessWidget {
  const AdminButton({super.key, required this.label, required this.onPressed, this.icon, this.hue, this.filled = false});
  final String label;
  final LucideIcon? icon;
  final Color? hue;
  final bool filled;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final h = hue ?? t.color('app-ink');
    final off = onPressed == null;
    return GlacierPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: 999,
        child: Opacity(
          opacity: off ? 0.5 : 1,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(3) + 2, vertical: t.space(2)),
            decoration: BoxDecoration(
              color: filled ? (state.pressed ? Color.alphaBlend(const Color(0x22000000), h) : h) : (state.hovered ? h.withValues(alpha: 0.12) : t.color('app-paper')),
              borderRadius: BorderRadius.circular(isBevelChrome(t) ? 0 : 999),
              border: Border.all(color: filled ? h : h.withValues(alpha: 0.35)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[AppIcon(icon!, size: 15, color: filled ? const Color(0xFFFFFFFF) : h), SizedBox(width: t.space(2) - 2)],
              Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: filled ? const Color(0xFFFFFFFF) : h)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Words on the page's quiet ink, for a note under a card or an empty list.
class AdminNote extends StatelessWidget {
  const AdminNote(this.text, {super.key, this.icon, this.hue});
  final String text;
  final LucideIcon? icon;
  final Color? hue;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (icon != null) ...[Padding(padding: const EdgeInsets.only(top: 2), child: AppIcon(icon!, size: 15, color: hue ?? t.color('app-ink-3'))), SizedBox(width: t.space(2))],
      Expanded(child: Text(text, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'), height: 1.45))),
    ]);
  }
}
