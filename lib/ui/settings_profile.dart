import 'package:ghost_messaging/ui/motion_preview.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../art/lucide.g.dart';
import '../kit/settings_kit.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import '../me/me.dart';
import 'cosmetics_ui.dart' show CosmeticBanner, DressedFace;
import 'profile_card.dart' show ProfileFace;
import 'profile_panorama.dart' show PanoramaName;

/// A live preview of the same face, banner and nameplate seen by friends.
class SettingsProfilePreview extends StatelessWidget implements PaneFindable {
  const SettingsProfilePreview({super.key, required this.onEdit, this.picture = false});

  final VoidCallback onEdit;
  final bool picture;

  @override
  List<(String, String)> get findable => [
    ('Profile'.t, 'Edit profile'.t),
    if (Me.instance.username == null) ('Choose a username'.t, 'So friends can find and add you'.t),
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final me = Me.instance;
    final name = me.displayName.isNotEmpty ? me.displayName : me.username == null ? 'Choose a username'.t : '@${me.username}';
    final subtitle = me.username == null ? 'So friends can find and add you'.t
        : me.displayName.isNotEmpty ? '@${me.username}' : me.bio.isNotEmpty ? me.bio : 'Add your name and a line about you'.t;
    const white = Color(0xffffffff);
    return SettingsFindableMark(name: 'Profile'.t, child: SettingsFindableMark(name: name,
      child: GlacierPressable(
        key: ValueKey(picture ? 'profile-picture' : 'settings-profile-edit'),
        onPressed: onEdit,
        builder: (context, state) => GlacierFocusRing(
          visible: state.focused, radius: 14,
          child: ClipRRect(borderRadius: BorderRadius.circular(14), child: Stack(children: [
            Positioned.fill(child: CosmeticBanner(
              id: me.cosmetics.banner, picture: me.banner,
              fallback: Image.asset('assets/art/profile-panorama.webp', fit: BoxFit.cover, cacheWidth: 1200),
            )),
            const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Color(0x10101016), Color(0x40101016), Color(0xf5101016)], stops: [0, .36, 1],
            )))),
            LayoutBuilder(builder: (context, box) {
              final wide = box.maxWidth > 490;
              final size = wide ? 66.0 : 48.0;
              final edit = Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0x44ffffff)), borderRadius: BorderRadius.circular(8),
                  color: state.hovered || state.pressed ? const Color(0xe5454550) : const Color(0xaf20202a),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const AppIcon(Lucide.pencil, size: 15, color: white, wash: false),
                  const SizedBox(width: 8),
                  Flexible(child: Text((picture ? (me.picture.isEmpty ? 'Choose a picture' : 'Change your picture') : 'Edit profile').t, style: pageText(t, 13, weight: 'medium', color: white))),
                ]),
              );
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 76, 20, 20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    DecoratedBox(
                      decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x55ffffff), spreadRadius: 2)]),
                      child: DressedFace(size: size, cosmetics: me.cosmetics,
                          face: ProfileFace(name: me.shownName, picture: me.pictureSharp, size: size)).previewMotion(context, MotionTarget.profile, value: me.pictureSharp),
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      PanoramaName(name, dress: me.cosmetics),
                      const SizedBox(height: 4),
                      Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: pageText(t, 13, height: 1.35, color: const Color(0xffe2e2e9))),
                    ])),
                    if (wide) ...[const SizedBox(width: 12), ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .34), child: edit)],
                  ]),
                  if (!wide) ...[const SizedBox(height: 14), edit],
                ]),
              );
            }),
          ])),
        ),
      ),
    ));
  }
}
