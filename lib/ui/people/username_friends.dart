import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../friends/buddies.dart';
import '../../inbox/people.dart' show Reach;
import '../../kit/settings_type.dart';
import '../../me/me.dart';
import '../../sms.dart';
import '../common/common.dart';
import '../common/username_spotlight.dart';
import 'person_reach.dart' show openReach;
import 'premium_username_badge.dart';
import '../../me/verified_numbers.dart';
import 'profile_card.dart' show ProfileSubject, showProfile;
import '../../l10n/words.dart';
import '../../stardust/pay_to_dm.dart';

part 'introductions_ui.dart';

/// A one-to-one chat can have a display name, a company label or a bare
/// username. Only use the exact address and its accepted Uplink account.
PremiumUsernameBadge? conversationUsernameBadge(List<Person> people, String shown, {bool addressLine = false}) {
  if (people.length != 1) return null;
  final person = people.single;
  final address = person.address;
  if (!address.startsWith('@') || person.gmGroup != null || person.business?.isNotEmpty == true) return null;
  final buddy = Buddies.instance.byAddress(address);
  if (buddy == null || buddy.state != 'yes' || buddy.id.isEmpty || address != '@${buddy.username}') return null;
  if (buddy.username.contains('@') || buddy.username.contains('#')) return null;
  if (addressLine || person.name == null || person.name!.isEmpty) {
    if (shown != address) return null;
  } else if (buddy.name.isNotEmpty || shown != buddy.username || person.name != buddy.username) {
    return null;
  }
  return PremiumUsernameBadge(id: buddy.id, username: buddy.username);
}

/// The line under a friend request: what they said of themselves, or what the relay's directory said of the username
/// they gave where it hasn't said it is theirs (Buddy.check; found in review, 2026-11-23), which is all a request not
/// checked can be taken at.
String requestLine(Buddy r) => switch (r.check) {
      'ok' => r.name.isEmpty ? (r.bio.isEmpty ? 'Wants to be friends' : r.bio) : '@${r.username}${r.bio.isEmpty ? '' : ' · ${r.bio}'}',
      'nobody' => '@${r.username}, a username this relay doesn\'t know',
      'other' => '@${r.username}, a username the relay gives to someone else',
      _ => '@${r.username}, not checked with the relay yet',
    };

/// Says yes to the friend request [r], and says why not where it can't be (the relay can't check the username yet, or
/// it is someone else's: Buddies.accept).
Future<void> acceptRequest(BuildContext context, Buddy r, {Buddies? buddies}) async {
  try {
    await (buddies ?? Buddies.instance).accept(r);
  } catch (e) {
    if (context.mounted) toast(context, '$e', tone: GlacierToastTone.danger);
  }
}

/// Friend requests at the top of Contacts: the requests waiting for an answer with Accept and Decline on each,
/// and the ones you sent. The friends themselves are listed On Uplink with the friends by number; Remove friend is in
/// their chat's settings and on Me. Asking someone, and choosing a username of your own,
/// is the drawer the Add button beside the search opens (lib/ui/people/add_friend_drawer.dart). Buddies
/// (lib/friends/buddies.dart) does the asking.
class UsernameFriends extends StatefulWidget {
  const UsernameFriends({super.key, this.buddies, this.me, this.pay});

  /// For a test or a picture; the app's own otherwise.
  final Buddies? buddies;
  final Me? me;
  final PayToDm? pay;

  @override
  State<UsernameFriends> createState() => _UsernameFriendsState();
}

class _UsernameFriendsState extends State<UsernameFriends> {
  Buddies get _buddies => widget.buddies ?? Buddies.instance;
  Me get _me => widget.me ?? Me.instance;
  PayToDm get _pay => widget.pay ?? PayToDm.instance;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: Listenable.merge([_buddies, _me, _pay]),
      builder: (context, _) {
        final b = _buddies;
        // A request paid to reach this account is at the top of Messages instead ([PaidRequests]; GMFB-161).
        final requests = b.requests;
        final paid = _pay.paid(requests).toSet();
        final rows = core.screenCircleRows([for (final r in requests) paid.contains(r)], false);
        final unpaid = [for (final i in rows) requests[i]];
        Widget heading(String words) => Padding(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(4), t.space(4), t.space(1)),
              child: Text(words, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'))),
            );
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (b.introductions.available && b.introductions.items.isNotEmpty)
            IntroductionsRow(buddies: b, onPress: () => openIntroductions(context, b)),
          // Who asked: an answer on each, right there.
          if (unpaid.isNotEmpty) ...[
            heading(unpaid.length == 1 ? 'Friend request' : 'Friend requests · ${unpaid.length}'),
            for (final r in unpaid)
              _Row(
                key: ValueKey('request-${r.username}'),
                account: r.checked ? r : null,
                name: r.shown,
                title: r.shown,
                sub: requestLine(r),
                // Who is asking, and the two answers.
                onPress: () => showProfile(context, ProfileSubject.ghost(username: r.username, name: r.shown), more: [
                  Choice('Accept', Lucide.userCheck, () => acceptRequest(context, r, buddies: b)),
                  Choice('Decline', Lucide.x, () => b.decline(r), danger: true),
                ]),
                trailing: Row(mainAxisSize: MainAxisSize.min, spacing: t.space(2), children: [
                  _Pill(key: ValueKey('decline-${r.username}'), label: 'Decline', onPress: () => b.decline(r)),
                  _Pill(key: ValueKey('accept-${r.username}'), label: 'Accept', filled: true, onPress: () => acceptRequest(context, r, buddies: b)),
                ]),
              ),
          ],
          // The ones sent: a press takes one back.
          if (b.asked.isNotEmpty) ...[
            heading('Waiting for them'),
            for (final a in b.asked)
              _Row(
                icon: Lucide.clock,
                account: a,
                title: a.shown,
                said: 'Friend request sent'.t,
                onPress: () => showChoices(context, title: 'Take back your request to @${a.username}?', choices: [
                  Choice('Take it back', Lucide.x, () => b.remove(a), danger: true),
                ]),
              ),
          ],
        ]);
      },
    );
  }
}

/// Requests paid to reach this account (GMFB-161, "Pay to DM me"; lib/stardust/pay_to_dm.dart), at the top of
/// Messages rather than in Contacts' requests: who, what they paid, and Block (it's kept) or Accept (it goes back to
/// them). Nothing where there are none.
class PaidRequests extends StatelessWidget {
  const PaidRequests({super.key, this.buddies, this.pay});
  final Buddies? buddies;
  final PayToDm? pay;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final b = buddies ?? Buddies.instance;
    final p = pay ?? PayToDm.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([b, p]),
      builder: (context, _) {
        final paid = p.paid(b.requests);
        if (paid.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(1)),
            child: Text('Paid to reach you'.t, key: const ValueKey('paid-requests'), style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'))),
          ),
          for (final r in paid)
            _Row(
              key: ValueKey('paid-${r.username}'),
              account: r.checked ? r : null,
              name: r.shown,
              title: r.shown,
              sub: 'Paid {n} stardust to reach you'.tf({'n': '${p.paidFor(r)!.count}'}),
              onPress: () => showProfile(context, ProfileSubject.ghost(username: r.username, name: r.shown), more: [
                Choice('Accept', Lucide.userCheck, () => acceptRequest(context, r, buddies: b)),
                Choice('Decline', Lucide.x, () => b.decline(r)),
                Choice('Block', Lucide.ban, () => b.block(r.id, username: r.username, key: r.key), danger: true),
              ]),
              trailing: Row(mainAxisSize: MainAxisSize.min, spacing: t.space(2), children: [
                _Pill(key: ValueKey('block-${r.username}'), label: 'Block'.t, onPress: () => b.block(r.id, username: r.username, key: r.key)),
                _Pill(key: ValueKey('accept-paid-${r.username}'), label: 'Accept'.t, filled: true, onPress: () => acceptRequest(context, r, buddies: b)),
              ]),
            ),
        ]);
      },
    );
  }
}

/// A line as the Contacts list draws its people: a face (or a mark), a name and a line under it, and what goes at the
/// end. Held, or pressed with a mouse's other button, it does what a press does.
class _Row extends StatelessWidget {
  const _Row({super.key, required this.title, this.sub, this.said, this.name, this.icon, required this.onPress, this.trailing, this.account});
  final Buddy? account;
  final String title;
  final String? sub;

  /// For a screen reader in place of [sub], where the heading says it to everyone else.
  final String? said;

  /// Whose initials the face shows; [icon] stands in where there is nobody.
  final String? name;
  final LucideIcon? icon;
  final VoidCallback onPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final user = account;
    if (user == null || user.id.isEmpty) return _build(context);
    final numbers = VerifiedNumbers.instance;
    return ListenableBuilder(listenable: numbers, builder: (context, _) =>
        _build(context, numbers.displayAs(user.id, user.username)));
  }

  Widget _build(BuildContext context, [String? selected]) {
    final t = context.tokens;
    final face = name != null
        ? Avatar(people: [Person(address: '@$name', name: name)], size: t.lenOf('2.5rem'))
        : Container(
            width: t.lenOf('2.5rem'),
            height: t.lenOf('2.5rem'),
            decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-paper-3')),
            child: Center(child: AppIcon(icon ?? Lucide.userPlus, size: 18, color: t.color('app-ink'))),
          );
    final vertical = t.space(2) + 2;
    final user = account;
    final shown = selected ?? user?.username ?? '';
    final label = user != null && user.name.isEmpty && title == user.username ? shown : title;
    final titleIsHandle = user != null && user.id.isNotEmpty && user.name.isEmpty && title == user.username;
    final titleText = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(
      t, t.fontSize('md'), weight: 'medium', color: titleIsHandle ? t.usernameAccent : null,
    ));
    Widget subtitle(String text) {
      final style = pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'));
      if (user != null && user.id.isNotEmpty && !titleIsHandle) {
        final handle = '@${user.username}';
        if (text == handle || text == '$handle · ${user.bio}') {
          return Text.rich(TextSpan(children: [
            TextSpan(text: '@$shown', style: TextStyle(color: t.usernameAccent, fontWeight: FontWeight.w600)),
            WidgetSpan(alignment: PlaceholderAlignment.middle, child: PremiumUsernameBadge(id: user.id, username: shown, size: 14)),
            TextSpan(text: text.substring(handle.length)),
          ]), semanticsLabel: text.replaceFirst(handle, '@$shown'), maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
        }
      }
      return Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    final body = Row(children: [
      face,
      SizedBox(width: t.space(3)),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (titleIsHandle)
            Row(children: [Flexible(child: titleText), PremiumUsernameBadge(id: user.id, username: shown)])
          else
            titleText,
          if (sub case final sub?) subtitle(sub),
        ]),
      ),
      if (trailing != null) ...[SizedBox(width: t.space(2)), trailing!],
    ]);
    return GlacierPressable(
      onPressed: onPress,
      onLongPress: onPress,
      semanticLabel: [label, ?(sub ?? said)?.replaceFirst('@${user?.username}', '@$shown')].join(', '),
      builder: (context, state) => insetRow(t, state, vertical: vertical, child: body),
    );
  }
}

/// A small capsule: Accept (filled, the page's ink) or Decline (a ring).
class _Pill extends StatelessWidget {
  const _Pill({super.key, required this.label, required this.onPress, this.filled = false});
  final String label;
  final VoidCallback? onPress;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = filled ? t.color('app-paper') : t.color('app-ink');
    return GlacierPressable(
      onPressed: onPress,
      semanticLabel: label,
      builder: (context, state) => AnimatedOpacity(
        duration: const Duration(milliseconds: 120),
        opacity: onPress == null ? 0.5 : state.buttonOpacity(),
        child: Container(
          constraints: BoxConstraints(minHeight: t.lenOf('2.1rem')),
          padding: EdgeInsets.symmetric(horizontal: t.space(3)),
          decoration: ShapeDecoration(
            color: filled ? t.color('app-ink') : const Color(0x00000000),
            shape: StadiumBorder(side: filled ? BorderSide.none : BorderSide(color: t.color('app-rule'))),
          ),
          child: Center(
            widthFactor: 1, heightFactor: 1,
            child: Text(label, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
          ),
        ),
      ),
    );
  }
}
