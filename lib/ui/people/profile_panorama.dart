import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../kit/gradient_fill.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../me/cosmetics.dart';
import '../look/cosmetics_ui.dart';
import '../name_tags/name_tags.dart' show NameTag, nameplateStyle;
import '../shell/nav_bar.dart' show HoverTip;
import 'premium_username_badge.dart';

/// Graphite's shared profile header. A personal photo or equipped banner
/// always takes precedence over the default panorama.
class ProfilePanorama extends StatelessWidget {
  const ProfilePanorama({
    super.key,
    required this.banner,
    required this.picture,
    required this.name,
    required this.face,
    required this.subtitle,
    required this.onClose,
    this.leading,
    this.dot,
    this.copy,
    this.faceAction,
    this.usernameKey,
    this.usernameMark,
    this.framed = false,
  });

  static const paper = Color(0xFF19191B);
  static const width = 344.0;
  static const inset = 18.0;
  static const faceSize = 58.0;
  final String banner, picture, subtitle;
  final Widget name, face;
  final Widget? leading, dot, copy;

  /// An action on your own card. Keep the full width for names and badges below it.
  final Widget? faceAction;
  final Key? usernameKey;
  final PremiumUsernameBadge? usernameMark;
  final VoidCallback onClose;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final avatar = Stack(clipBehavior: Clip.none, children: [
      DecoratedBox(
        decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [
          BoxShadow(color: Color(0x30FFFFFF), spreadRadius: 2),
        ]),
        child: face,
      ),
      if (dot != null) PositionedDirectional(end: -2, bottom: 0, child: dot!),
    ]);
    final identity = Row(children: [
      if (faceAction == null) ...[avatar, const SizedBox(width: 13)],
      Expanded(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          name,
          const SizedBox(height: 4),
          ProfileHandleText(subtitle, onBanner: true, labelKey: usernameKey, maxLines: 2, mark: usernameMark,
              style: pageText(t, 12.5, height: 1.4, color: const Color(0xFFDDDDE3))),
        ],
      )),
      if (copy != null) ...[const SizedBox(width: 8), copy!],
    ]);
    return Stack(children: [
      Positioned.fill(
        child: CosmeticBanner(
          id: banner,
          picture: picture,
          fallback: Image.asset('assets/art/profile-panorama.webp', fit: BoxFit.cover, cacheWidth: 960),
        ),
      ),
      const Positioned.fill(
        child: GradientFill(LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [paper, Color(0xE6101016), Color(0x10101016), Color(0x30101016)],
          stops: [0, .27, .69, 1],
        )),
      ),
      // Grow with the contents if a nameplate or larger text needs more space.
      Container(
        constraints: const BoxConstraints(minHeight: 174),
        padding: const EdgeInsets.fromLTRB(inset, 76, inset, 10),
        alignment: AlignmentDirectional.bottomStart,
        child: faceAction == null ? identity : Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(child: Align(alignment: AlignmentDirectional.centerEnd, child: faceAction)),
            ]),
            const SizedBox(height: 10),
            identity,
          ],
        ),
      ),
      PositionedDirectional(
        start: framed ? 28 : 10,
        end: framed ? 28 : 10,
        top: framed ? 28 : 10,
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          leading ?? const SizedBox.shrink(),
          PanoramaButton(icon: Lucide.x, label: 'Close profile', onPressed: onClose),
        ]),
      ),
    ]);
  }
}

class PanoramaName extends StatelessWidget {
  const PanoramaName(this.name, {super.key, required this.dress, this.marks = const [], this.peek = false});
  final String name;
  final Cosmetics dress;
  final List<Widget> marks;
  final bool peek;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final prefix = peek ? 'profile-peek' : 'profile';
    final plate = nameplateStyle(dress.nameplate) != null;
    return Row(children: [
      Flexible(
        child: plate
            ? Padding(
                key: peek ? const ValueKey('profile-peek-name') : null,
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: NameTag(name, key: ValueKey('$prefix-plate'), id: dress.nameplate, style: pageText(t, 18, weight: 'bold')),
                ),
              )
            : NameEffectText(name, key: ValueKey('$prefix-name'), id: dress.name, maxLines: 2,
                style: pageText(t, 26, weight: 'bold', color: const Color(0xFFFFFFFF), height: 1.14, tracking: -1)),
      ),
      ...marks,
    ]);
  }
}

class PanoramaButton extends StatelessWidget {
  const PanoramaButton({super.key, required this.icon, required this.label, required this.onPressed, this.square = false});
  final LucideIcon icon;
  final String label;
  final VoidCallback onPressed;
  final bool square;

  @override
  Widget build(BuildContext context) {
    return HoverTip(
      message: label.t,
      child: GlacierPressable(
        onPressed: onPressed,
        semanticLabel: label.t,
        builder: (context, state) => Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: square ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: square ? BorderRadius.circular(8) : null,
            border: square ? Border.all(color: const Color(0x22FFFFFF)) : null,
            color: state.pressed || state.focused
                ? const Color(0xDD35353A)
                : square ? const Color(0x10FFFFFF) : const Color(0x80131318),
          ),
          child: AppIcon(icon, size: square ? 16 : 18, wash: false, color: const Color(0xFFF1F1F3)),
        ),
      ),
    );
  }
}
