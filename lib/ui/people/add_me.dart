import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart';

import '../../art/app_icon.dart';
import '../../desktop/ui/qr.dart';
import '../../friends/add_link.dart';
import '../../friends/buddies.dart';
import '../../friends/pending_add_link.dart';
import '../../kit/settings_kit.dart';
import '../../me/me.dart';
import '../../net/net.dart';
import '../../net/relay_choice.dart';
import '../../sms.dart';
import '../../store_build.dart';
import '../common/common.dart';
import 'referral_page.dart' show ReferralPage;
import 'souls.dart' show soulsCount;
import '../wallet/stardust_pass.dart';
import '../../l10n/words.dart';
import '../calls/call_sign.dart';

/// Profile › Your add-me link (GMFB-34: "A gogho.st/add/USERNAME link and QR code that opens a friend request"):
/// the link, copied or shared, and its QR code to show someone in person. It carries the start of this account's name
/// after `#` (lib/friends/add_link.dart), so whoever opens it adds this key and no other the relay might name.
class AddMeSection extends StatelessWidget {
  const AddMeSection({super.key, required this.username});
  final String username;

  @override
  Widget build(BuildContext context) {
    final link = addMeLink(username, id: Net.instance.id, relay: relayForLinks(Net.instance.hubUrl));
    return PaneSection(
      title: 'Your add-me link',
      description: const Tr('Anyone who opens it, or scans the code, can send you a friend request. You still choose whether to accept.'),
      children: [
        SettingRow(
          key: const ValueKey('add-me-copy'),
          icon: AppIcon(Lucide.link, size: 18),
          label: link.replaceFirst('https://', ''),
          hint: const Tr('Copy'),
          onPress: () => copyWithFeedback(context, link, 'Copied your add-me link'),
        ),
        SettingRow(icon: AppIcon(Lucide.share2, size: 18), label: 'Share it', onPress: () => Sms.instance.shareText('Add me on Uplink', link)),
        SettingRow(key: const ValueKey('add-me-qr'), icon: AppIcon(LucideMore.qrCode, size: 18), label: 'Show the QR code', onPress: () => showAddMeCode(context, username)),
      ],
    );
  }
}

/// The add-me link as a QR code, big, to be scanned from this screen.
void showAddMeCode(BuildContext context, String username) {
  final t = context.tokens;
  showChoices(
    context,
    header: Padding(
      padding: EdgeInsets.all(t.space(4)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (CallSign.on) ...[
          SignMark(name: username, size: t.lenOf('13rem'), wait: 320),
          SizedBox(height: t.space(4)),
        ],
        QrView(key: const ValueKey('add-me-code'), data: addMeLink(username, id: Net.instance.id, relay: relayForLinks(Net.instance.hubUrl)), size: t.lenOf(CallSign.on ? '7rem' : '15rem'), label: 'Your add-me link, as a QR code'),
        SizedBox(height: t.space(3)),
        Text('@$username', style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink'))),
        Text('Scan to add me on Uplink', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
      ]),
    ),
    choices: const [],
  );
}

/// What is said before a friend request is sent from an add-me link while the app uses a relay of one's own.
String addMeElsewhereWords(String hubUrl, String name) =>
    'You use ${relayInUseWords(hubUrl).replaceFirst('Your own relay: ', 'your own relay, ')}. @$name is looked up there, so this may be someone other than the person who shared the link, or nobody. If they are on another relay, add them as @$name@their.relay in Add a friend instead.';

/// The same, where the link carries its person's key and names no relay: they are looked for on this app's relay and
/// then on Uplink's, and the key holds either answer to the person who shared the link.
String addMeUnnamedWords(String hubUrl, String name) =>
    'You use ${relayInUseWords(hubUrl).replaceFirst('Your own relay: ', 'your own relay, ')}, and this link names no relay. @$name is looked for there first, then on Uplink\'s relay; either way it is only ever the person whose link this is.';

/// What is said before a friend request is sent to someone the link says is on another relay than this app's.
String addMeOtherRelayWords(String theirs, String name) =>
    '@$name is on $theirs, another relay than yours. The request goes from your relay to theirs, where both pass messages to each other; if they don\'t yet, it is sent again by itself for two weeks.';

/// Uplink's own relay, as a username on it is written from another relay: `maya@satellite.im`.
const ghostRelayHost = 'satellite.im';

/// Someone's add-me link was opened: asked whether to send them a friend request, then sent.
void askToAdd(BuildContext context, String link, {String? acceptedCode}) {
  final name = addLinkUsername(link);
  if (name == null) return toast(context, 'That add-me link isn\'t complete. Ask for it again.', tone: GlacierToastTone.danger);
  final me = Me.instance;
  final b = Buddies.instance;
  final i = screenPersonIndex([for (final x in b.all) x.username], name);
  final had = i == null ? null : b.all[i];
  final choice = screenAddChoice(
    name: name, mine: me.username, state: had?.state, store: StoreBuild.on,
    code: PendingAddLink.localCode(link), accepted: acceptedCode,
  );
  if (choice.stop == 'self') return toast(context, "That's your own add-me link.");
  if (choice.stop == 'already') return toast(context, 'You and @$name are friends already.');
  if (choice.stop == 'name') return toast(context, 'Choose a username first (Settings › Me › Profile), then open the link again.');
  final code = choice.code, accepted = choice.accepted, friends = choice.friends;
  // An add-me link names a username, and usernames are kept on each relay apart (GMFB-25): on a relay of one's own the
  // name is looked up there, which may be someone else than whoever shared the link. Since relays talk to each other
  // (docs/network/open-network.md, section 4) someone on another relay can be added too, by @name@their.relay.
  final net = Net.instance;
  // The start of their account's name, where the link carries it: the relay's answer must be that key.
  final key = addLinkKey(link);
  // Which relay the link says they are on (lib/friends/add_link.dart): none named is Uplink's own.
  final plan = addPlan(name, theirs: addLinkRelay(link), mine: relayForLinks(net.hubUrl), onDefault: net.onDefaultHub, hubUrl: net.hubUrl, hasKey: key != null, here: (host) => net.homes?.isHere(host) ?? false);
  final welcome = me.locked;
  showChoices(context, title: friends ? 'You and @$name are friends already.' : 'Send @$name a friend request?', header: accepted
      ? StardustPass(
          compact: true,
          arrives: true,
          headline: 'Invite accepted'.t,
          detail: welcome != null && welcome.grownN > 0
              ? 'Your {amount} Stardust unlocks when your account and verified number are both {days} days old.'.tf({'amount': soulsCount(welcome.grownN), 'days': '${welcome.age}'})
              : 'Your friend’s code is in.'.t,
        )
      : plan.note == null ? null : Text(plan.note!), choices: [
    if (code != null && !accepted)
      Choice('Review invite'.t, Lucide.ticket, () => unawaited(push<void>(context, (_) => ReferralPage(initialCode: code))), hint: 'Use this code in your first week.'.t),
    if (!friends) Choice('Send a friend request', Lucide.userPlus, () async {
      try {
        Buddy got;
        try {
          got = await b.add(plan.ask, keyPrefix: key);
        } on MeError {
          // Not on this app's relay, or someone else is there under the name: on Uplink's, where the link
          // names no relay; the key holds that answer to the same person.
          if (plan.then == null) rethrow;
          got = await b.add(plan.then!, keyPrefix: key);
        }
        if (context.mounted) toast(context, got.state == 'yes' ? 'You and @$name are friends' : 'Asked @$name');
      } catch (e) {
        if (context.mounted) toast(context, '$e', tone: GlacierToastTone.danger);
      }
    }),
  ]);
}

/// How an add-me link's person is asked for (GMFB-25): what Buddies.add is given ([ask]: the name, or `name@relay` for
/// someone on another relay), what it is given next where that finds nobody of the link's key ([then]), and what is
/// said first ([note]).
///
/// [theirs]: the relay the link names, null for none (Uplink's, or a link from before). [mine]: this app's
/// relay as a link would name it, null on Uplink's own ([onDefault]) and for a relay no link can name. [here]:
/// whether a host is this app's relay under any of its names.
({String ask, String? then, String? note}) addPlan(String name, {required String? theirs, required String? mine, required bool onDefault, required String hubUrl, required bool hasKey, required bool Function(String host) here}) {
  final plan = screenAddLink(
    name: name, theirs: theirs, mine: mine, local: theirs != null && theirs != mine && here(theirs),
    defaultHub: onDefault, key: hasKey, official: ghostRelayHost,
  );
  final note = switch (plan.note) {
    'other' => addMeOtherRelayWords(theirs!, name),
    'unnamed' => addMeUnnamedWords(hubUrl, name),
    'elsewhere' => addMeElsewhereWords(hubUrl, name),
    _ => null,
  };
  return (ask: plan.ask, then: plan.fallback, note: note);
}
