/// Settings › Security as one short page of switches: a shield saying how
/// many protections are on, then a switch for each one. A row's press opens its own page, where what it does, what it
/// costs and its finer choices are (Encryption method, Mask my IP address, Lock the app).
///
/// The rows are the kit's, handed over in a [PaneLive], so Settings' search finds each one.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_lock/app_lock.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../net/net.dart' show Net;
import '../../net/tunnel/tor_state.dart';
import '../../net/tunnel/tunnel.dart';
import '../../sms.dart';
import 'app_lock_ui.dart' show PinSetMode, PinSetScreen, appLockAfterWords;
import '../common/common.dart';
import '../network/hide_from_relay.dart';
import '../network/ip_mask.dart';
import '../motion/motion.dart';
import 'post_quantum.dart';
import 'start_over_screens.dart' show startOverSection;

/// Whether each protection offered on this device is on: post-quantum, the address masked from friends, hidden from the
/// relay too (not in a browser), and the app's lock (not in a browser).
List<bool> protections({Net? net}) {
  final n = net ?? Net.instance;
  final tu = Tunnel.instance;
  final through = tu.on && tu.ready && tu.trouble == null && tu.torState != TorState.failed;
  return [
    postQuantumInUse(n),
    // Through Tor or another relay, nothing goes to a friend's device straight either (Direct is off), as the Mac's
    // bubble says too (IpMaskChip).
    n.masked || through,
    if (hideFromRelayOffered()) through,
    if (!Sms.browser) AppLock.instance.isSet,
  ];
}

/// The Security row's line in Settings' list: how many are on.
String securitySummary() {
  final all = protections();
  return '{n} of {total} on'.tf({'n': all.where((p) => p).length, 'total': all.length});
}

/// What everything on the page listens to.
Listenable _everything(Net? net) => Listenable.merge([net ?? Net.instance, Tunnel.instance, if (!Sms.browser) AppLock.instance]);

/// The page: the shield, the switches. [open] opens a part's own page by its id, at a setting on it where given.
List<Widget> securityPage(BuildContext context, {required void Function(String id, {String? seek}) open, Net? net}) => [
      SecurityShield(net: net),
      PaneLive(listenable: _everything(net), cards: () => securitySwitches(context, open: open, net: net)),
      // Starting over with new keys (docs/security/compromise-recovery.md, section 10): while Recovery.on, or once one is made.
      startOverSection(context),
    ];

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

/// The card of switches, as things stand now. With no [open] (setting up a new computer, lib/ui/account/desk_setup.dart) a row
/// is its switch alone, and another relay, whose address is typed on its own page, is left to Settings.
PaneSection securitySwitches(BuildContext context, {void Function(String id, {String? seek})? open, Net? net}) {
  net ??= Net.instance;
  final tunnel = Tunnel.instance;
  final way = tunnel.way;
  final torOffered = tunnel.torOffered;
  final troubled = tunnel.trouble != null || tunnel.torState == TorState.failed;
  final through = tunnel.on && tunnel.ready && !troubled;
  final lock = Sms.browser ? null : AppLock.instance;

  Future<void> go(TunnelWay to) async {
    final problem = await chooseTunnel(context, to);
    if (problem != null && context.mounted) toast(context, tunnelSays(problem), tone: GlacierToastTone.danger);
  }

  return PaneSection(
    children: [
      if (lock != null)
        SettingRow(
          key: const ValueKey('security-lock'),
          icon: _icon(Lucide.lockKeyhole),
          label: 'Lock the app',
          hint: Text(lock.isSet ? appLockAfterWords(lock.after) : 'A PIN when you open Uplink'.t),
          control: GlacierSwitch(
            checked: lock.isSet,
            // Set, or set aside, on the PIN's own page: setting it aside asks for it first.
            onCheckedChange: (v) => push<void>(context, (_) => PinSetScreen(lock: lock, mode: v ? PinSetMode.set : PinSetMode.off)),
            ariaLabel: 'Lock the app',
          ),
          onPress: open == null ? null : () => open('app-lock'),
        ),
      SettingRow(
        key: const ValueKey('security-pq'),
        icon: _icon(Lucide.atom),
        label: 'Post-quantum encryption',
        hint: Text(net.postQuantum
            ? 'Protects messages recorded today from future quantum computers'.t
            : net.postQuantumElsewhere
                ? 'On, from another of your devices'.t
                : 'Off. Messages are smaller, but a future quantum computer could open them'.t),
        control: GlacierSwitch(checked: net.postQuantum, onCheckedChange: (v) => chooseEncryptionMethod(context, v, net: net), ariaLabel: 'Post-quantum encryption'),
        onPress: open == null ? null : () => open('encryption-method'),
      ),
      SettingRow(
        key: const ValueKey('security-ip-mask'),
        icon: _icon(Lucide.eyeOff),
        label: ipMaskLabel,
        hint: Text(net.masked
            ? 'Friends see only the relay\'s address'.t
            : through
                ? 'Masked while you go through another relay or Tor'.t
                : 'Calls and links with friends can show your address'.t),
        control: GlacierSwitch(checked: net.masked, onCheckedChange: (v) => setIpMask(context, v, net: net), ariaLabel: ipMaskLabel),
        onPress: open == null ? null : () => open('ip-mask'),
      ),
      if (hideFromRelayOffered()) ...[
        SettingRow(
          key: const ValueKey('security-tor'),
          icon: _icon(Lucide.hatGlasses),
          label: 'Route through Tor',
          hint: Text(way == TunnelWay.tor
              ? tunnelStatusWords(tunnel)!
              : torOffered
                  ? 'Hides your address from the relay too. Slower.'.t
                  : 'Not in Uplink on this device yet.'.t),
          control: GlacierSwitch(
            checked: way == TunnelWay.tor,
            onCheckedChange: torOffered || way == TunnelWay.tor ? (v) => unawaited(go(v ? TunnelWay.tor : TunnelWay.off)) : null,
            ariaLabel: 'Route through Tor',
          ),
          onPress: open == null ? null : () => open('ip-mask', seek: 'Through Tor'.t),
        ),
        if (open != null) SettingRow(
          key: const ValueKey('security-hop'),
          icon: _icon(Lucide.route),
          label: 'Route through another relay',
          hint: Text(way == TunnelWay.hop ? tunnelStatusWords(tunnel)! : 'A second relay carries your connection, so yours never sees your address.'.t),
          control: GlacierSwitch(
            checked: way == TunnelWay.hop,
            onCheckedChange: (v) {
              if (!v) return unawaited(go(TunnelWay.off));
              // Its address is typed on its page the first time.
              if (tunnel.hop.isEmpty) return open('ip-mask', seek: 'Through another relay'.t);
              unawaited(go(TunnelWay.hop));
            },
            ariaLabel: 'Route through another relay',
          ),
          onPress: () => open('ip-mask', seek: 'Through another relay'.t),
        ),
      ],
    ],
  );
}

/// The shield over the switches: how many protections are on.
class SecurityShield extends StatelessWidget {
  const SecurityShield({super.key, this.net});
  final Net? net;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: _everything(net),
      builder: (context, _) {
        final all = protections(net: net);
        final on = all.where((p) => p).length;
        final whole = on == all.length;
        final hue = settingsHue(t);
        if (settingsDesktop(t)) {
          return Wrap(
            key: const ValueKey('security-shield'), alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 4,
            children: [
              const PaneCaps('Protection'),
              RollText('{n} of {total} protections on'.tf({'n': on, 'total': all.length}), value: on,
                  key: const ValueKey('security-count'), style: pageText(t, 12, color: t.color('app-ink-3'))),
            ],
          );
        }
        final side = t.lenOf('4.5rem');
        return Semantics(
          container: true,
          label: '${'End-to-end encrypted'.t}. ${'{n} of {total} protections on'.tf({'n': on, 'total': all.length})}',
          child: ExcludeSemantics(
            child: DecoratedBox(
              key: const ValueKey('security-shield'),
              decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg'))),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(5)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ShareRing(
                    share: all.isEmpty ? 0 : on / all.length,
                    size: side,
                    color: hue,
                    ground: settingsHueWash(t),
                    width: t.lenOf('0.15rem'),
                    child: IconChange(whole ? Lucide.shieldCheck : Lucide.shield, size: side * 0.5, color: hue),
                  ),
                  SizedBox(height: t.space(3)),
                  Text('End-to-end encrypted'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xl'), weight: 'semibold', color: t.color('app-ink'))),
                  SizedBox(height: t.lenOf('0.2rem')),
                  RollText(
                    '{n} of {total} protections on'.tf({'n': on, 'total': all.length}),
                    value: on,
                    key: const ValueKey('security-count'),
                    align: TextAlign.center,
                    style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
