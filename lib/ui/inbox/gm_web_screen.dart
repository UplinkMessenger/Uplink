import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../common/boned.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../gm/google_signin_flow.dart';
import '../../kit/settings_kit.dart';
import '../../net/pair_room.dart';
import '../../sms.dart';
import '../common/common.dart';
import '../../l10n/words.dart';

/// Google Messages' web connection on this phone (android GmWeb.kt): Google Messages' conversations whole in Uplink,
/// with pictures, reactions and delivered and read marks, and no need for its notifications.
///
/// Paired by a QR code Google Messages on this phone scans; the phone cannot scan its own screen, so the code is
/// shown on another: a link (satellite.im/pair) shared from here whose secret, after the #, gives a room on Uplink's relay
/// and the key for it. Each new code (one about every half minute) is said there sealed, and the page draws it.
class GmWebScreen extends StatefulWidget {
  const GmWebScreen({super.key, this.pairing});
  final PairRoom? pairing;

  @override
  State<GmWebScreen> createState() => _GmWebScreenState();
}

class _GmWebScreenState extends State<GmWebScreen> {
  Map<String, Object?> _s = const {};

  /// The helper has been asked how it stands, and answered or couldn't: nothing is said of it before.
  bool _read = false;
  Timer? _poll;

  PairRoom? _active;
  PairRoom get _room => _active ??= widget.pairing ?? PairRoom(app: AppState.maybeOf(context));
  bool _opening = false;
  bool _signingIn = false;
  bool _unpairing = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
    _poll = Timer.periodic(Duration(milliseconds: core.panelTiming().paired), (_) => _look());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _active?.close();
    super.dispose();
  }

  core.PanelPair get _plan => core.panelPair(
    paired: _s['paired'] == true, qr: _s['qr'] is String ? _s['qr'] as String : null,
    room: _active?.open == true, opening: _opening, signing: _signingIn, unpairing: _unpairing,
  );

  bool get _paired => _plan.paired;

  void _accept(Map<String, Object?> state) {
    _revision++;
    setState(() {
      _s = state;
      _read = true;
    });
    if (!_room.open) return;
    final plan = _plan;
    if (plan.finish) {
      _room.done();
      _room.close();
    } else if (plan.qr case final code?) {
      _room.showCode(code);
    }
  }

  Future<void> _look() async {
    if (!mounted || !_plan.poll) return;
    final revision = _revision;
    try {
      final state = await Sms.instance.gmWebState();
      if (mounted && revision == _revision) _accept(state);
    } catch (_) {
      // Keep the last known state until the next poll.
    }
  }

  Future<void> _unpair() async {
    if (!_plan.unpair) return;
    _unpairing = true;
    _revision++;
    try {
      final state = await Sms.instance.gmWebUnpair();
      if (mounted) _accept(state);
    } catch (_) {
      if (mounted) toast(context, "Couldn't unpair Google Messages.", tone: GlacierToastTone.danger);
    } finally {
      _unpairing = false;
    }
  }

  Future<void> _pair() async {
    if (!_plan.pair) return;
    _revision++;
    setState(() => _opening = true);
    try {
      if (!_room.open && !await _room.openRoom(onCame: _look)) {
        if (mounted) toast(context, "Couldn't connect to the relay. Try again.", tone: GlacierToastTone.danger);
        return;
      }
      if (!mounted) return;
      final state = await Sms.instance.gmWebPair();
      if (mounted) _accept(state);
    } catch (_) {
      _room.close();
      if (mounted) toast(context, "Couldn't start pairing. Try again.", tone: GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget icon(LucideIcon i) => AppIcon(i, size: 18);
    final s = _s;
    final problem = s['problem'] as String?;
    final children = <Widget>[];
    if (!_read) {
      children.add(Boned(
        label: 'Loading…',
        child: PaneSection(title: 'Connected to Google Messages', footer: Text(boneWords(150)), children: BonedRow.many(2, icon: icon(Lucide.circleCheck), label: 10, hint: 44)),
      ));
    } else if (s['available'] != true) {
      children.add(SettingsCallout(child: const Tr('This copy of Uplink has no Google Messages helper. Update Uplink to get it.')));
    } else if (_paired) {
      final inactive = s['inactive'] == true;
      children.add(PaneSection(
        title: 'Connected to Google Messages',
        footer: const Tr('Uplink now has Google Messages\' conversations whole: RCS and texts, pictures, reactions, and when your messages are delivered and read. Google Messages\' own notifications can be turned off altogether; Uplink shows its own. Google Messages has one web session at a time: if a computer or messages.google.com takes it, this phone takes it back.'),
        children: [
          SettingRow(
            icon: icon(s['connected'] == true && !inactive ? Lucide.circleCheck : Lucide.triangleAlert),
            label: s['connected'] == true ? (inactive ? 'Another device has it for now' : 'Connected') : 'Connecting…',
            hint: Text([if ('${s['phone'] ?? ''}'.isNotEmpty) '${s['phone']}', ?problem].join(' · ').ifEmpty('Through Google\'s servers, as messages.google.com is')),
          ),
          SettingRow(
            icon: icon(Lucide.unlink),
            label: 'Unpair',
            hint: const Tr('Uplink goes back to reading Google Messages\' notifications.'),
            onPress: () => showChoices(context, title: 'Unpair Google Messages from Uplink on this phone?', choices: [
              Choice('Unpair', Lucide.unlink, _unpair, danger: true),
            ]),
          ),
        ],
      ));
    } else if (_opening) {
      children.add(const SettingsCallout(child: Tr('Connecting…')));
    } else if (!_room.open) {
      // Google-account pairing, all in one place (lib/gm/google_signin_flow.dart): QR pairing is gone where Google
      // Messages is signed in to an account.
      children.add(PaneSection(
        title: 'Set up Google Messages in Uplink',
        description: const Tr('Uplink then has every conversation, with pictures, reactions, and when your messages are delivered and read, without needing Google Messages\' notifications.'),
        footer: const Tr('It is done by an open-source helper built on mautrix-gmessages (GNU AGPL), talking to Google directly, never through Uplink\'s servers.'),
        children: [
          SettingRowBox(child: Padding(
            padding: EdgeInsets.symmetric(vertical: t.space(2)),
            child: GoogleSignInFlow(
              onPhone: true,
              emoji: s['emoji'] as String?,
              problem: problem,
              onPair: (cookies) async {
                if (!_plan.pair) return null;
                _revision++;
                setState(() => _signingIn = true);
                try {
                  final r = await Sms.instance.gmWebPairGoogle(cookies);
                  if (mounted) _accept(r);
                  return r['error'] as String?;
                } finally {
                  if (mounted) setState(() => _signingIn = false);
                }
              },
            ),
          )),
        ],
      ));
      children.add(PaneSection(children: [
        SettingRow(icon: icon(LucideMore.qrCode), label: 'Pair with a QR code instead', hint: const Tr('For Google Messages not signed in to a Google account, where Device pairing still has a QR code scanner: shows the code on another screen.'), onPress: _signingIn ? null : _pair),
      ]));
    } else {
      final link = _room.link!;
      children.add(PaneSection(
        title: 'Open this link on another screen',
        description: const Tr('Share it to your computer (or anything with a browser) and open it there. Then on this phone open Google Messages, tap your profile picture, then Device pairing, then QR code scanner, and scan the code it shows.'),
        footer: Text(s['qr'] == null ? 'Getting a code from Google…' : 'A fresh code goes to the page about every half minute, for five minutes.'),
        children: [
          SettingRowBox(child: Padding(padding: EdgeInsets.all(t.space(2)), child: Text(link, style: pageText(t, t.fontSize('sm'), mono: true, color: t.color('app-ink-2'))))),
          SettingRow(icon: icon(Lucide.share2), label: 'Share the link', onPress: () => Sms.instance.shareText('Pair Uplink with Google Messages', link)),
          if (problem != null) SettingRow(icon: icon(Lucide.triangleAlert), label: 'It stopped', hint: Text(problem), onPress: _pair),
        ],
      ));
    }
    return GhostPage(
      title: 'Google Messages connection',
      body: ListView(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(10)), children: children),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
