import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../me/verified_numbers.dart';
import 'special_badges.dart';
import 'premium_username_badge.dart';
import '../shell/nav_bar.dart' show HoverTip;

/// The verified-number badge beside someone's name in a space, a circle's members or their profile card
/// (lib/me/verified_numbers.dart): drawn where the
/// relay says they verified a phone number by a texted code ([me]: where you verified yours); nothing otherwise, and
/// nothing while it is being asked.
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key, required this.id, this.username, this.me = false, this.size = 14, this.numbers, this.special = true, this.premium = true});
  final String id;
  final String? username;
  final bool me;
  final double size;
  final VerifiedNumbers? numbers;

  /// The special badges' marks after it; false where they are shown elsewhere (the profile card's tray).
  final bool special;

  /// A profile with a separate @handle draws its premium mark there.
  final bool premium;

  @override
  Widget build(BuildContext context) {
    final n = numbers ?? VerifiedNumbers.instance;
    return ListenableBuilder(
      listenable: n,
      builder: (context, _) {
        final yes = me ? n.mine : n.of(id, username: username) == true;
        // The special badges given from the admin page beside it (lib/ui/people/special_badges.dart), told with the same answer.
        final Widget special = this.special ? SpecialBadgeMarks(id: id, username: username, me: me, size: size) : const SizedBox.shrink();
        if (!yes && (!premium || username == null)) return special;
        final t = context.tokens;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          if (premium && username != null)
            PremiumUsernameBadge(id: id, username: username, me: me, size: size, numbers: n),
          if (yes) Padding(
            key: ValueKey('verified-$id'),
            padding: EdgeInsetsDirectional.only(start: t.space(1)),
            // Named in a tip on a computer (GMFB-126).
            child: HoverTip(message: 'Verified phone number', child: Semantics(label: 'Verified phone number', child: AppIcon(Lucide.smartphone, size: size, color: t.color('app-accent')))),
          ),
          special,
        ]);
      },
    );
  }
}
