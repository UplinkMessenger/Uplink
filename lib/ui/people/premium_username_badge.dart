import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../me/verified_numbers.dart';
import '../../me/me.dart';
import '../../net/net.dart';
import '../common/common.dart';
import '../common/username_spotlight.dart';
import '../shell/nav_bar.dart' show HoverTip;
import 'premium_mark.dart';

/// Display only a directory-confirmed match of the account and this exact
/// alias. A display name, a verified phone or a paid hold grants no check.
class PremiumUsernameBadge extends StatelessWidget {
  const PremiumUsernameBadge({super.key, required this.id, this.username, this.me = false, this.size = 16, this.numbers});
  final String id;
  final String? username;
  final bool me;
  final double size;
  final VerifiedNumbers? numbers;

  @override
  Widget build(BuildContext context) {
    final name = username;
    final identity = me ? Net.instance.id ?? '' : id;
    if (identity.isEmpty || name == null || name.isEmpty || name.contains('#') || name.contains('@')) return const SizedBox.shrink();
    final source = numbers ?? VerifiedNumbers.instance;
    return ListenableBuilder(
      listenable: source,
      builder: (context, _) {
        if (!source.registered(identity, name)) return const SizedBox.shrink();
        final title = 'Premium username'.t;
        final hint = '@{name} is registered on Monad and linked to this account. The check only applies to this username.'.tf({'name': name});
        return Padding(
          key: ValueKey('premium-$identity-$name'),
          padding: EdgeInsetsDirectional.only(start: context.tokens.space(1)),
          child: HoverTip(
            message: title,
            child: GlacierPressable(
              semanticLabel: title,
              onPressed: () => showChoices(
                context,
                title: title,
                header: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  child: Text(hint, style: pageText(context.tokens, 15, height: 1.4)),
                ),
                choices: [Choice('Done'.t, Lucide.check, () {})],
              ),
              builder: (context, _) => PremiumMark(size: size * 1.18),
            ),
          ),
        );
      },
    );
  }
}

/// Keep the conversation address and custom contact name unchanged. Only
/// substitute a public choice where this row actually draws a handle.
Widget usernameLine(String text, Widget? badge, TextStyle style, {String suffix = ''}) {
  Widget line(String value, Widget? mark, [TextStyle? handleStyle]) {
    final label = Text('$value$suffix', maxLines: 1, overflow: TextOverflow.ellipsis, style: handleStyle ?? style);
    return mark == null ? label : Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: label), mark]);
  }
  if (badge is! PremiumUsernameBadge || badge.username == null || (text != badge.username && text != '@${badge.username}')) return line(text, badge);
  final source = badge.numbers ?? VerifiedNumbers.instance;
  return ListenableBuilder(listenable: source, builder: (context, _) {
    final name = source.displayAs(badge.id, badge.username) ?? badge.username!;
    final handle = text.startsWith('@') ? '@$name' : name;
    final mark = name == badge.username ? badge : PremiumUsernameBadge(id: badge.id, username: name, size: badge.size, numbers: source);
    // Preserve custom contact labels and the user's unread font weight.
    final highlight = source.registered(badge.me ? Net.instance.id ?? '' : badge.id, name);
    return line(handle, mark, highlight ? style.copyWith(color: context.tokens.usernameAccent) : style);
  });
}

/// A migrated free name always includes its assigned digits until the
/// current account has a fresh registration for this particular spelling.
String? myShownUsername(Me me) => me.displayAs ?? originalShownUsername(me);

String? originalShownUsername(Me me) {
  final numbered = me.freeUsername;
  if (numbered == null) return me.username;
  final parsed = core.directoryName(numbered);
  if (parsed == null) return null;
  final registered = VerifiedNumbers.instance.registered(Net.instance.id ?? '', parsed.base);
  return core.directoryDisplay(base: parsed.base, suffix: registered ? null : parsed.suffix, migrated: true, collectible: registered);
}

/// Keep the check attached to the handle, before presence or room details.
/// Leave ordinary text and its accessibility label intact without a badge.
class ProfileHandleText extends StatelessWidget {
  const ProfileHandleText(this.line, {super.key, this.labelKey, this.mark, required this.style, this.maxLines = 1, this.onBanner = false});
  final String line;
  final Key? labelKey;
  final PremiumUsernameBadge? mark;
  final TextStyle style;
  final int maxLines;
  final bool onBanner;

  @override
  Widget build(BuildContext context) {
    final badge = mark;
    final plain = Text(line, key: labelKey, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style);
    if (badge == null || badge.username == null || !line.startsWith('@')) return plain;
    final name = badge.username!;
    final end = name.length + 1;
    if (line != '@$name' && !line.startsWith('@$name · ')) return plain;
    final source = badge.numbers ?? VerifiedNumbers.instance;
    return ListenableBuilder(
      listenable: source,
      builder: (context, _) {
        if (!source.registered(badge.me ? Net.instance.id ?? '' : badge.id, name)) return plain;
        // Banners keep a dark scrim even when the page uses a light theme.
        final accent = context.tokens.usernameAccent;
        final ink = onBanner && accent.computeLuminance() < .4
            ? Color.lerp(accent, style.color ?? const Color(0xffffffff), .7)
            : accent;
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(text: line.substring(0, end), style: TextStyle(color: ink, fontWeight: FontWeight.w600)),
              WidgetSpan(alignment: PlaceholderAlignment.middle, child: badge),
              TextSpan(text: line.substring(end)),
            ],
          ),
          key: labelKey,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      },
    );
  }
}
