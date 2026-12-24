/// Referring a friend.
///
/// The relay keeps it all (services/relay/lib/referrals.dart): each person with a verified number has a code; a friend enters
/// it in their first week; the one who referred gets 50, then 200 at 15 active days, then 500 when the friend verifies
/// a number of their own, the first two locked until then. Here: the code to share, a place to enter a friend's, and
/// each friend with what they brought. Everything a friend brings spends in the app and is never withdrawn.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../friends/add_link.dart' show referralLink;
import '../../me/me.dart';
import '../../net/net.dart';
import '../../net/relay_choice.dart' show relayHostForLinks;
import '../../platform_info.dart';
import '../../sms.dart' show Sms;
import '../common/common.dart';
import '../market/market_forms.dart' show openSettingsMe;
import '../motion/motion.dart' show Pace, Places, Rises, Unfold;
import '../wallet/stardust_pass.dart';

export '../../friends/add_link.dart' show referralLink;

/// The words a refusal of a code is said in (services/relay/lib/referrals.dart's claim).
String referralErrorWords(String? code) => switch (code) {
  'code' => 'No one has that code. Check it and try again.'.t,
  'self' => 'That\'s your own code.'.t,
  'already' => 'You already entered a friend\'s code.'.t,
  'late' => 'A friend\'s code can only be entered in your account\'s first week.'.t,
  'no_name' => 'Choose a username first.'.t,
  _ => 'That code couldn\'t be used.'.t,
};

String? _myReferralLink(String code) {
  final name = Me.instance.username;
  return name == null ? null : referralLink(name, code, id: Net.instance.id, relay: relayHostForLinks(Net.instance.hubUrl));
}

String referralShareWords(String code) {
  final link = _myReferralLink(code);
  if (link == null) return 'My Uplink invite code is {code}.'.tf({'code': code});
  return 'Join me on Uplink and we can both earn Stardust! Open my invite and choose a username. My invite code is {code}.\n{link}'.tf({'code': code, 'link': link});
}

int _referralTotal(Map standing) {
  final a = standing['amounts'] is Map ? standing['amounts'] as Map : const {};
  int amount(String field, int fallback) => a[field] is int ? a[field] as int : fallback;
  return amount('join', 50) + amount('phone', 500) + amount('active', 200);
}

/// What the relay said last, for the next time a pass is shown: it stands at once and is brought up to date.
abstract final class _Said {
  static Map<String, dynamic>? _last;
  static String? _for;

  /// Whose it is: another account, relay or number has a standing of its own.
  static String get owner {
    final me = Me.instance;
    return '${me.username}@${Net.instance.hubUrl}/${me.number != null}/${me.ready}';
  }

  static Map<String, dynamic>? get last => _for == owner ? _last : null;
  static void keep(Map<String, dynamic> s) {
    _last = s;
    _for = owner;
  }
}

class ReferralPage extends StatefulWidget {
  const ReferralPage({super.key, this.initialCode});
  final String? initialCode;

  /// As on a device where no pass has been shown yet.
  @visibleForTesting
  static void forget() => _Said._for = null;

  @override
  State<ReferralPage> createState() => _ReferralPageState();
}

class _ReferralPageState extends State<ReferralPage> {
  late final _code = TextEditingController(text: widget.initialCode);

  /// The mark on the row of whoever brought this person: the friend's star goes there as their code is used.
  final _pass = GlobalKey(), _by = GlobalKey();
  bool _onItsWay = false;

  /// Opened from a smaller pass, whose stars are carried here: the rest of the page comes up after them.
  late final bool _carried = _standing != null && Places.standing(Places.pass) != null;
  Map<String, dynamic>? _standing = _Said.last;
  String? _problem;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    Me.instance.addListener(_phoneChanged);
    unawaited(_load());
  }

  bool _verified = Me.instance.number != null;
  void _phoneChanged() {
    if (_verified == (Me.instance.number != null)) return;
    _verified = !_verified;
    unawaited(_load());
  }

  @override
  void dispose() {
    Me.instance.removeListener(_phoneChanged);
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final owner = _Said.owner, s = await Me.instance.referral();
      if (owner == _Said.owner) _Said.keep(s);
      if (mounted) setState(() => _standing = s);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _claim() async {
    final typed = _code.text.trim();
    if (typed.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final owner = _Said.owner, s = await Me.instance.claimReferral(typed);
      if (owner == _Said.owner) _Said.keep(s);
      if (!mounted) return;
      setState(() {
        _standing = s;
        if (s['claimed'] != true) _problem = referralErrorWords(s['err'] as String?);
        _onItsWay = s['claimed'] == true && s['by'] is String;
      });
      if (_onItsWay) WidgetsBinding.instance.addPostFrameCallback((_) => _toThem());
    } catch (_) {
      if (mounted) setState(() => _problem = 'The relay server did not answer.'.t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// It is worth something to the friend whose code it is.
  void _toThem() {
    final mark = _by.currentContext;
    void landed() {
      if (mounted) setState(() => _onItsWay = false);
    }

    mark == null ? landed() : StardustPass.give(_pass, mark, landed);
  }

  String _friendWords(Map f, Map amounts) {
    final days = f['days'] is int ? f['days'] as int : 0;
    final need = amounts['days'] is int ? amounts['days'] as int : 15;
    return switch (f['state']) {
      'confirmed' => f['active'] == true ? 'Joined, active for {need} days, number verified'.tf({'need': '$need'}) : 'Joined, number verified, active {days} of {need} days'.tf({'days': '$days', 'need': '$need'}),
      'dropped' => 'Not counted: no new phone number was verified in time'.t,
      _ => 'Joined, active {days} of {need} days, number not verified yet'.tf({'days': '$days', 'need': '$need'}),
    };
  }

  /// What the page is laid out with, in bones, until the relay says.
  static const _standIn = <String, dynamic>{'code': 'ABCD2345', 'friends': <Object>[], 'earned': 0, 'locked': 0};

  List<Widget> _body(Tokens t, {Map<String, dynamic>? standIn}) {
    final s = standIn ?? _standing;
    final gap = SizedBox(height: t.space(5));
    final style = pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-2'));
    if (s == null && _failed) {
      return [
        PaneSection(children: [
          SettingRow(
            key: const ValueKey('referral-loading'),
            icon: AppIcon(Lucide.userPlus, size: 18),
            label: 'The relay server can\'t be reached right now.'.t,
            onPress: () {
              setState(() => _failed = false);
              unawaited(_load());
            },
          ),
        ]),
      ];
    }
    if (s!['off'] == true) {
      return [
        PaneSection(
          title: 'Invite friends',
          description: const Tr('Inviting friends for Stardust isn\'t on for this relay server.'),
          children: const [],
        ),
      ];
    }
    final amounts = s['amounts'] is Map ? s['amounts'] as Map : const {};
    final join = amounts['join'] ?? 50, active = amounts['active'] ?? 200, phone = amounts['phone'] ?? 500, days = amounts['days'] ?? 15;
    final friends = [for (final f in (s['friends'] as List? ?? const [])) if (f is Map) f];
    final by = s['by'], canClaim = s['canClaim'] == true;
    final claim = <Widget>[
      if (canClaim || by is String) ...[
        Unfold(
          from: Alignment.topCenter,
          child: !canClaim ? null : PaneSection(
            title: 'Were you invited?',
            description: const Tr('Enter your friend\'s code in your first week, and they get Stardust for bringing you.'),
            children: [
              SettingRowBox(
                child: GlacierInput(
                  key: const ValueKey('referral-enter'),
                  controller: _code,
                  placeholder: 'ABCD2345',
                  ariaLabel: 'Your friend\'s code'.t,
                  maxLength: 512,
                  disabled: _busy,
                  onSubmitted: (_) => unawaited(_claim()),
                ),
              ),
              SettingRow(
                key: const ValueKey('referral-enter-go'),
                icon: AppIcon(Lucide.check, size: 18),
                label: _busy ? 'Working…'.t : 'Use this code'.t,
                hint: _problem == null ? null : Text(_problem!, key: const ValueKey('referral-problem')),
                disabled: _busy,
                onPress: _busy ? null : () => unawaited(_claim()),
              ),
            ],
          ),
        ),
        Unfold(
          child: canClaim || by is! String ? null : PaneSection(children: [
            SettingRow(
              key: const ValueKey('referral-by'),
              icon: AnimatedOpacity(key: _by, opacity: _onItsWay ? 0 : 1, duration: Pace.time(context, Pace.small), child: AppIcon(Lucide.userCheck, size: 18)),
              label: by.isEmpty ? 'A friend invited you'.t : 'Invited by {name}'.tf({'name': '@$by'}),
            ),
          ]),
        ),
      ],
      if (widget.initialCode != null && s['canClaim'] != true && s['by'] == null)
        Text(referralErrorWords('late'), style: style),
    ];
    return [
      if (claim.isNotEmpty && widget.initialCode != null) ...[...claim, gap],
      ReferralPass(passKey: standIn == null ? _pass : null, standing: s),
      _after(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: t.space(4)),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (amount, label) in [
            (join, 'Joined'.t),
            (phone, 'Phone verified'.t),
            (active, '{days} active days'.tf({'days': '$days'})),
          ])
            Expanded(child: Column(children: [
              Text('+$amount', style: pageText(t, t.fontSize('xl'), weight: 'bold', color: t.color('app-ink'))),
              const SizedBox(height: 3),
              Text(label, textAlign: TextAlign.center, style: style),
            ])),
        ]),
        SizedBox(height: t.space(3)),
        Text('Rewards unlock when your friend verifies a new number within {days} days. Sending a message counts as an active day. Use these rewards in Uplink.'.tf({'days': '${amounts['within'] ?? 90}'}), style: style),
        if (claim.isNotEmpty && widget.initialCode == null) ...[gap, ...claim],
        gap,
        PaneSection(
          title: 'Your friends',
          description: friends.isEmpty ? const Tr('No one has joined with your code yet.') : null,
          children: [
            SettingRow(
              key: const ValueKey('referral-earned'),
              icon: const StardustIcon(),
              label: 'Stardust from friends',
              value: Text('${s['earned'] ?? 0}', style: style),
            ),
            SettingRow(
              key: const ValueKey('referral-locked'),
              icon: AppIcon(Lucide.lock, size: 18),
              label: 'Locked until they verify their number',
              value: Text('${s['locked'] ?? 0}', style: style),
            ),
            for (final (i, f) in friends.indexed)
              SettingRow(
                key: ValueKey('referral-friend-$i'),
                icon: AppIcon(f['state'] == 'confirmed' ? Lucide.circleCheck : (f['state'] == 'dropped' ? Lucide.circleX : Lucide.clock), size: 18),
                label: (f['name'] is String && (f['name'] as String).isNotEmpty) ? '@${f['name']}' : 'A friend'.t,
                hint: Text(_friendWords(f, amounts)),
                value: Text(f['state'] == 'confirmed' ? '+${f['earned']}' : (f['state'] == 'dropped' ? '0' : '${f['locked']}'), style: style),
              ),
          ],
        ),
      ])),
    ];
  }

  Widget _after(Widget rest) => _carried ? Rises(wait: 180, child: rest) : rest;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: 'Invite friends'.t,
      body: SettingsPaneScope(
        finder: SettingsFinder(),
        child: LayoutBuilder(
          builder: (context, box) {
            final side = math.max(t.space(4), (box.maxWidth - 640) / 2);
            return ListView(
              padding: EdgeInsetsDirectional.fromSTEB(side, t.space(3), side, t.space(8) + MediaQuery.paddingOf(context).bottom),
              children: _standing == null && !_failed
                  ? [
                      Boned(
                        key: const ValueKey('referral-loading'),
                        label: 'Loading…'.t,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _body(t, standIn: _standIn)),
                      ),
                    ]
                  : _body(t),
            );
          },
        ),
      ),
    );
  }
}

/// The Friends page's card: your invite code and invite link, each to copy, the way to share them, and Invite friends
/// for the rest. Until a phone number is verified, the way to get a code.
class InviteCodeCard extends StatefulWidget {
  const InviteCodeCard({super.key, this.standing, this.onOpenPass});

  /// In small drawers, open the full pass instead of showing all its actions.
  final VoidCallback? onOpenPass;

  /// For a test: what the relay said; asked of it otherwise.
  final Map<String, dynamic>? standing;

  @override
  State<InviteCodeCard> createState() => _InviteCodeCardState();
}

class _InviteCodeCardState extends State<InviteCodeCard> {
  Map<String, dynamic>? _s;
  bool _failed = false;

  String? _owner;
  @override
  void initState() {
    super.initState();
    _s = widget.standing;
    if (_s != null) return;
    Me.instance.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    Me.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    final me = Me.instance;
    final owner = _Said.owner;
    if (_owner == owner) return;
    _owner = owner;
    setState(() {
      _failed = false;
      _s = _Said.last;
    });
    if (me.username == null) return;
    unawaited(me.referral().then((s) {
      if (!mounted || owner != _owner) return;
      _Said.keep(s);
      setState(() => _s = s);
    }, onError: (_) {
      if (mounted && owner == _owner) setState(() => _failed = true);
    }));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final username = Me.instance.username;
    // Nothing where the relay can't be asked or has referrals off, or there is no username to link; in bones, as tall as
    // it will be, while the relay is asked: the friends under it were pushed down as it came.
    if (username == null || _s?['off'] == true || (_s == null && _failed)) return const SizedBox.shrink();
    final waiting = _s == null;
    final s = _s ?? _ReferralPageState._standIn;
    if (widget.onOpenPass case final open?) {
      final label = 'Invite friends and earn up to {total} Stardust'.tf({'total': '${_referralTotal(s)}'});
      final pass = GlacierPressable(
        onPressed: open,
        semanticLabel: label,
        builder: (context, state) => DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: state.focused ? t.color('app-ink') : const Color(0x00000000), width: 2)),
          child: StardustPass(compact: true, headline: label),
        ),
      );
      return Padding(padding: EdgeInsets.only(top: t.space(3)), child: waiting ? Boned(child: pass) : pass);
    }
    final card = Padding(
      key: ValueKey(waiting ? 'invite-card-waiting' : 'invite-card'),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(3)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ReferralPass(standing: s, inFriends: true),
        SettingRow(
          key: const ValueKey('invite-card-open'),
          icon: AppIcon(Lucide.userPlus, size: 18),
          label: 'Friends you’ve invited'.t,
          hint: Text('{earned} earned · {locked} locked'.tf({'earned': '${s['earned'] ?? 0}', 'locked': '${s['locked'] ?? 0}'})),
          onPress: () => unawaited(push<void>(context, (_) => const ReferralPage())),
        ),
      ]),
    );
    return waiting ? Boned(label: 'Loading…'.t, child: card) : card;
  }
}

/// Use the same link everywhere someone can copy or share a pass.
class ReferralPass extends StatelessWidget {
  const ReferralPass({super.key, this.passKey, required this.standing, this.inFriends = false, this.canShare});

  /// Of the pass itself, for [StardustPass.give].
  final GlobalKey? passKey;

  final Map<String, dynamic> standing;
  final bool inFriends;

  /// Whether the enclosing app provides a native sharing sheet.
  final bool? canShare;

  /// Both say whether it was done.
  Future<bool> _copy(BuildContext context, String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) toast(context, 'Copied.'.t);
      return true;
    } catch (_) {
      if (context.mounted) toast(context, 'Couldn’t copy. Try again.'.t);
      return false;
    }
  }

  Future<bool> _share(BuildContext context, String code) async {
    try {
      await Sms.instance.shareText('Uplink', referralShareWords(code));
      return true;
    } catch (_) {
      if (context.mounted) toast(context, 'Couldn’t open sharing. Try copying the link.'.t);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final code = standing['code'] as String?;
    final link = code == null ? null : _myReferralLink(code);
    final prefix = inFriends ? 'invite-card' : 'referral';
    final native = canShare ?? (PlatformInfo.isIOS || PlatformInfo.isAndroid);

    Widget button(String id, String label, VoidCallback action, Widget Function(Color ink) mark, {bool solid = false, bool iconOnly = false}) => GlacierPressable(
      key: ValueKey('$prefix-$id'),
      semanticLabel: label,
      onPressed: action,
      builder: (context, state) {
        final ink = solid ? passInk : const Color(0xfffff8e8);
        return Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(vertical: 9, horizontal: iconOnly ? 10 : 13),
          decoration: BoxDecoration(
            gradient: solid ? const LinearGradient(colors: [Color(0xffffc86f), Color(0xffffe9a6), Color(0xffffcf78)]) : null,
            color: solid ? passGold : Color(0x11ffffff),
            border: Border.all(color: state.focused ? const Color(0xffffffff) : solid ? passGold : const Color(0x44ffffff), width: 1.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            mark(ink),
            if (!iconOnly) ...[
              const SizedBox(width: 8),
              Flexible(child: Text(label, textAlign: TextAlign.center, style: pageText(t, 14, weight: 'bold', color: ink))),
            ],
          ]),
        );
      },
    );

    /// One that gives the link or the code away.
    Widget gives(String id, String label, LucideIcon icon, Future<bool> Function() give, {bool solid = false, bool iconOnly = false}) => PassGives(
      give: give,
      icon: icon,
      size: 18,
      color: solid ? passInk : const Color(0xfffff8e8),
      builder: (context, mark, press) => button(id, label, press, (_) => mark, solid: solid, iconOnly: iconOnly),
    );

    return StardustPass(
      key: passKey,
      arrives: !inFriends,
      headline: 'Earn up to'.t,
      reward: '{total} Stardust'.tf({'total': '${_referralTotal(standing)}'}),
      detail: code == null
          ? 'Verify your number to get your invite link.'.t
          : 'For each friend who joins, verifies their number and stays active.'.t,
      actions: code == null
          ? button('need-phone', 'Verify my number'.t, () => openSettingsMe(context, 'Verify your number'), (ink) => AppIcon(Lucide.phone, color: ink, size: 18, wash: false), solid: true)
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: native && link != null
                    ? gives('share', 'Invite a friend'.t, Lucide.share2, () => _share(context, code), solid: true)
                    : gives(inFriends ? 'link' : 'copy', link == null ? 'Copy invite code'.t : 'Copy invite link'.t, Lucide.link, () => _copy(context, link ?? code), solid: true)),
                if (native && link != null) ...[
                  const SizedBox(width: 8),
                  gives(inFriends ? 'link' : 'copy', 'Copy invite link'.t, Lucide.link, () => _copy(context, link), iconOnly: true),
                ],
              ]),
              const SizedBox(height: 6),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Flexible(child: !inFriends || link == null
                    ? Text('Your invite code'.t, style: pageText(t, 13, color: const Color(0xffcdc9db)))
                    : GlacierPressable(
                        semanticLabel: 'Copy invite link'.t,
                        onPressed: () => unawaited(_copy(context, link)),
                        builder: (context, state) => Text(link, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr,
                            style: pageText(t, 12, color: state.focused ? passGold : const Color(0xffcdc9db))),
                      )),
                const SizedBox(width: 10),
                Flexible(
                  child: PassGives(
                    give: () => _copy(context, code),
                    icon: Lucide.copy,
                    size: 14,
                    color: passGold,
                    builder: (context, mark, press) => GlacierPressable(
                      key: ValueKey('$prefix-code'),
                      semanticLabel: 'Copy invite code {code}'.tf({'code': code}),
                      onPressed: press,
                      builder: (context, state) => ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 38),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Flexible(child: Text(code, key: ValueKey('$prefix-code-value'), style: pageText(t, 14, weight: 'bold', mono: true, color: passGold, tracking: 1)
                              .copyWith(decoration: state.focused ? TextDecoration.underline : null))),
                          const SizedBox(width: 6),
                          mark,
                        ]),
                      ),
                    ),
                  ),
                ),
              ]),
            ]),
    );
  }
}
