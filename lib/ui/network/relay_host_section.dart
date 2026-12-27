import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart';

import '../../art/app_icon.dart';
import '../../desktop/ui/qr.dart';
import '../../kit/settings_kit.dart';
import '../../net/net.dart';
import '../../net/relay_choice.dart';
import '../../relay_host/hosting.dart';
import '../../relay_host/words.dart';
import '../../sms.dart';
import '../common/common.dart';
import 'host_relay_public.dart';
import 'network.dart' show movingWords, relayLimitsWords;
import '../../l10n/words.dart';

/// How the relay on this device is reached, while it is on: the public relay it stays linked to, devices on this
/// network, Direct and its pass phrase. Settings › Host Relay's dashboard draws them under its own sections.
List<Widget> relayHostMoreSections(BuildContext context, Net net) {
  final host = net.relayHost;
  if (host == null || !host.on) return const [];
  Widget icon(LucideIcon i) => AppIcon(i, size: 18);
  // Use the addresses shown in this frame. A network change can remove or
  // replace them between drawing a row and handling the tap.
  final addresses = host.lan ? host.lanUrls : const <String>[];
  final direct = host.directBuilt && host.directOn ? host.directUrl : null;
  final menu = hostingReach(
    on: host.on, up: host.state == HostState.up, place: host.placeCity != null, lan: host.lan,
    addresses: addresses.isNotEmpty, built: host.directBuilt, direct: host.directBuilt && host.directOn,
    url: direct != null, helped: direct != null && host.directHelped,
  );
  if (!menu.show) return const [];
  final local = menu.lan == HostingRoute.available ? addresses.firstOrNull : null;
  return [
    PaneSection(
        title: 'Linked to',
        children: [
          SettingRow(key: const ValueKey('host-via'), icon: icon(Lucide.globe), label: viaWords(host.viaLink, host.via)),
          SettingRowBox(child: RelayHostViaBox(host: host)),
        ],
      ),
    // On relay maps where its time zone's city is (lib/relay_host/zone_place.dart): its circles' people see it there.
    if (menu.place)
      PaneSection(
        children: [
          SettingRow(
            key: const ValueKey('host-place'),
            icon: icon(Lucide.mapPin),
            label: 'On the relay map',
            hint: Text(host.placeShown ? 'At {city}, the city of this device\'s time zone.'.tf({'city': host.placeCity!}) : 'Off: it isn\'t on anyone\'s relay map.'.t),
            control: GlacierSwitch(checked: host.placeShown, onCheckedChange: host.setPlaceShown, ariaLabel: 'On the relay map'),
          ),
        ],
      ),
    PaneSection(
        title: 'On this network',
        description: const Text(lanSeenWords),
        children: [
          SettingRow(
            key: const ValueKey('host-lan'),
            icon: icon(Lucide.wifi),
            label: 'Devices on this network',
            hint: Text(switch (menu.lan) {
              HostingRoute.available => 'They use it at the address below.',
              HostingRoute.missing => 'This device has no address on a network now.',
              HostingRoute.disabled => 'Off: only this app, and Direct, reach it.',
              _ => 'While it runs.',
            }),
            control: GlacierSwitch(checked: host.lan, onCheckedChange: host.setLan, ariaLabel: 'Devices on this network'),
          ),
          if (menu.lan == HostingRoute.available)
            for (final (i, url) in addresses.indexed)
              SettingRow(
                key: ValueKey('host-lan-$i'),
                icon: icon(Lucide.link),
                label: url,
                hint: const Tr('Copy'),
                onPress: () => _copy(context, url, 'Copied its address on this network'),
              ),
          if (local != null) ...[
            SettingRow(key: const ValueKey('host-lan-qr'), icon: AppIcon(LucideMore.qrCode, size: 18), label: 'Show the QR code', hint: const Tr('A phone\'s camera opens it in Uplink, at "Use this relay?".'), onPress: () => showRelayCode(context, local)),
            SettingRow(icon: icon(Lucide.share2), label: 'Share the link', onPress: () => Sms.instance.shareText('A relay on our network', relayLinkTo(local))),
          ],
          if (menu.lan != HostingRoute.disabled) SettingRowBox(child: RelayHostPortBox(host: host)),
        ],
      ),
    PaneSection(
        title: 'From anywhere, over Direct',
        children: [
          if (menu.direct == HostingRoute.missing)
            SettingRow(key: const ValueKey('host-direct'), icon: icon(Lucide.link2), label: 'Over Direct', hint: const Text(directNoneWords))
          else if (menu.direct == HostingRoute.disabled)
            SettingRow(key: const ValueKey('host-direct'), icon: icon(Lucide.link2), label: 'Over Direct', hint: const Text(directOffWords))
          else if (menu.direct != HostingRoute.available || direct == null)
            SettingRow(key: const ValueKey('host-direct'), icon: icon(Lucide.link2), label: 'Over Direct', hint: Text(menu.direct == HostingRoute.starting ? 'Bringing Direct up…' : 'While it runs.'))
          else ...[
            SettingRow(key: const ValueKey('host-direct'), icon: icon(Lucide.link2), label: direct, hint: const Text('Copy. $directOnHint'), onPress: () => _copy(context, direct, 'Copied its address over Direct')),
            if (menu.needsHelper) SettingRow(key: const ValueKey('host-direct-helper'), icon: icon(Lucide.info), label: 'Not findable from afar yet', hint: const Text(directNoHelperWords)),
            SettingRow(key: const ValueKey('host-direct-qr'), icon: AppIcon(LucideMore.qrCode, size: 18), label: 'Show the QR code', onPress: () => showRelayCode(context, direct)),
            SettingRow(icon: icon(Lucide.share2), label: 'Share the link', onPress: () => Sms.instance.shareText('My relay on Uplink', relayLinkTo(direct))),
          ],
        ],
      ),
    ...publicShareSections(host),
    PaneSection(
        title: 'Pass phrase',
        description: Text(host.hasPass ? passWords : noPassWords),
        children: [SettingRowBox(child: RelayHostPassBox(host: host))],
      ),
  ];
}

void _copy(BuildContext context, String text, String said) {
  unawaited(Clipboard.setData(ClipboardData(text: text)));
  toast(context, said);
}

Widget _words(BuildContext context, List<String> paragraphs) {
  final t = context.tokens;
  return Padding(
    padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
    child: Text(paragraphs.join('\n\n'), key: const ValueKey('host-words'), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
  );
}

/// A relay's address as a QR code holding the link that opens it in the app ([relayLinkTo]), to be scanned from this
/// screen.
void showRelayCode(BuildContext context, String address) {
  final t = context.tokens;
  showChoices(
    context,
    header: Padding(
      padding: EdgeInsets.all(t.space(4)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        QrView(key: const ValueKey('host-code'), data: relayLinkTo(address), size: t.lenOf('15rem'), label: 'This relay, as a QR code'),
        SizedBox(height: t.space(3)),
        Text(address, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        Text('Scan to use this relay in Uplink', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
      ]),
    ),
    choices: const [],
  );
}

/// The relay picker's "Use this relay?" (Settings › Routes' address field, and a relay's link opened): what moving
/// means, what someone who hosts it sees where it runs in an app ([joinHostedWords]), and its pass phrase asked for
/// where it asks one. The person's yes, and the phrase they gave.
Future<({bool yes, String? pass})> decideRelay(BuildContext context, String url, RelayCheck check, {String? from}) async {
  var yes = false;
  // A relay hosted from an app is moved to only while it talks to other relays: its hello says so only while its
  // public relay lets it stay (services/relay/lib/federation.dart, card).
  final usable = hostingJoin(check.hosted, check.relay?.fed ?? false);
  final pass = TextEditingController();
  final t = context.tokens;
  await showChoices(
    context,
    title: 'Use ${relayInUseWords(url).replaceFirst('Your own relay: ', '')}?',
    header: Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text([movingWords(from ?? Net.instance.hubUrl), if (check.hosted) joinHostedWords, if (url.startsWith('ws://')) lanSeenWords, if (!usable) hostedNotLinkedWords, relayLimitsWords].join('\n\n'), key: const ValueKey('relay-words'), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
        if (check.asksPass) ...[
          SizedBox(height: t.space(3)),
          GlacierInput(key: const ValueKey('relay-pass'), controller: pass, type: GlacierInputType.password, placeholder: 'Its pass phrase'.t, ariaLabel: 'The relay\'s pass phrase', autoCorrect: false, size: GlacierFieldSize.md),
        ],
      ]),
    ),
    choices: [if (usable) Choice('Use this relay', Lucide.check, () => yes = true, hint: check.asksPass ? 'It asks for a pass phrase: whoever runs it can give it to you.' : 'It answered as an Uplink relay.')],
  );
  final phrase = pass.text.trim();
  pass.dispose();
  return (yes: yes, pass: phrase.isEmpty ? null : phrase);
}

/// Asked before a relay's link is followed at all: the app connects to the address only on a yes.
Future<bool> checkFirst(BuildContext context, String url) async {
  var yes = false;
  await showChoices(
    context,
    title: 'Check this relay?',
    header: _words(context, [checkFirstWords(url)]),
    choices: [Choice('Check it', Lucide.check, () => yes = true)],
  );
  return yes;
}

/// A relay's link was opened (`ghostmsg://relay?a=…`, from a host's QR code or a shared link): asked first, then used.
Future<void> askToUseRelay(BuildContext context, String link, {Net? net}) async {
  final address = relayInLink(link);
  if (address == null) return toast(context, 'That relay link isn\'t complete. Ask for it again.', tone: GlacierToastTone.danger);
  final n = net ?? Net.instance;
  final r = await n.useRelay(address, askFirst: (url) => checkFirst(context, url), decide: (url, check) => decideRelay(context, url, check, from: n.hubUrl));
  if (!context.mounted || r.declined) return;
  toast(context, r.problem ?? 'Using ${relayInUseWords(n.hubUrl)}', tone: r.problem == null ? GlacierToastTone.neutral : GlacierToastTone.danger);
}

/// Its port on the local network, changed.
class RelayHostPortBox extends StatefulWidget {
  const RelayHostPortBox({super.key, required this.host});
  final RelayHosting host;

  @override
  State<RelayHostPortBox> createState() => _RelayHostPortBoxState();
}

class _RelayHostPortBoxState extends State<RelayHostPortBox> {
  late final _port = TextEditingController(text: widget.host.port == 0 ? '' : '${widget.host.port}');
  String? _problem;

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    final n = int.tryParse(_port.text.trim());
    final problem = n == null ? 'A port is a number from 1024 to 65535.' : await widget.host.setPort(n);
    if (!mounted) return;
    setState(() => _problem = problem);
    if (problem == null) toast(context, 'Devices on this network use port $n now');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      GlacierInput(key: const ValueKey('host-port-field'), controller: _port, type: GlacierInputType.number, placeholder: '7787'.t, ariaLabel: 'The port devices on this network use', size: GlacierFieldSize.md, onSubmitted: (_) => _use()),
      if (_problem != null) Padding(padding: EdgeInsets.only(top: t.space(2)), child: Text(_problem!, key: const ValueKey('host-port-problem'), style: pageText(t, t.fontSize('sm'), color: t.color('app-danger')))),
      SizedBox(height: t.space(2)),
      SettingRow(key: const ValueKey('host-port'), icon: const AppIcon(Lucide.check, size: 18), label: 'Use this port', hint: const Tr('Anyone on it now signs in again at the new one.'), onPress: _use),
    ]);
  }
}

/// Its pass phrase, set, changed or taken away.
class RelayHostPassBox extends StatefulWidget {
  const RelayHostPassBox({super.key, required this.host});
  final RelayHosting host;

  @override
  State<RelayHostPassBox> createState() => _RelayHostPassBoxState();
}

class _RelayHostPassBoxState extends State<RelayHostPassBox> {
  final _pass = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  Future<void> _set(String? phrase) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.host.setPass(phrase);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      return toast(context, widget.host.problem ?? 'Could not save the relay pass phrase. Check storage permissions and retry.', tone: GlacierToastTone.danger);
    }
    if (!mounted) return;
    if (_pass.text == phrase) _pass.clear();
    setState(() => _busy = false);
    toast(context, phrase == null ? 'It asks for no pass phrase now' : 'It asks for the pass phrase now: everyone on it signs in again with it');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      GlacierInput(key: const ValueKey('host-pass-field'), controller: _pass, type: GlacierInputType.password, placeholder: widget.host.hasPass ? 'A new pass phrase' : 'A long pass phrase', ariaLabel: 'The relay\'s pass phrase', autoCorrect: false, size: GlacierFieldSize.md, onSubmitted: (v) => v.trim().isEmpty ? null : _set(v)),
      SizedBox(height: t.space(2)),
      SettingRow(key: const ValueKey('host-pass-set'), icon: const AppIcon(Lucide.keyRound, size: 18), label: widget.host.hasPass ? 'Change the pass phrase' : 'Ask for this pass phrase', hint: const Tr('Give it to whoever you let use it. Everyone on it signs in again.'), disabled: _busy, onPress: () => _pass.text.trim().isEmpty ? null : _set(_pass.text)),
      if (widget.host.hasPass) SettingRow(key: const ValueKey('host-pass-clear'), icon: const AppIcon(Lucide.lock, size: 18), label: 'Ask for no pass phrase', disabled: _busy, onPress: () => _set(null)),
    ]);
  }
}

/// The public relay it stays linked to, chosen: Uplink's own unless the person names another.
class RelayHostViaBox extends StatefulWidget {
  const RelayHostViaBox({super.key, required this.host});
  final RelayHosting host;

  @override
  State<RelayHostViaBox> createState() => _RelayHostViaBoxState();
}

class _RelayHostViaBoxState extends State<RelayHostViaBox> {
  late final _via = TextEditingController(text: widget.host.via == Net.defaultHub ? '' : widget.host.via);
  String? _problem;

  @override
  void dispose() {
    _via.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    final problem = await widget.host.setVia(_via.text);
    if (!mounted) return;
    setState(() => _problem = problem);
    if (problem == null) toast(context, 'It stays linked to ${Uri.tryParse(widget.host.via)?.host ?? widget.host.via} now');
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(viaChoiceWords, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'))),
      SizedBox(height: t.space(2)),
      GlacierInput(key: const ValueKey('host-via-field'), controller: _via, placeholder: 'satellite.im'.t, ariaLabel: 'The public relay it stays linked to', inputMode: TextInputType.url, autoCorrect: false, size: GlacierFieldSize.md, onSubmitted: (_) => _use()),
      if (_problem != null) Padding(padding: EdgeInsets.only(top: t.space(2)), child: Text(_problem!, key: const ValueKey('host-via-problem'), style: pageText(t, t.fontSize('sm'), color: t.color('app-danger')))),
      SizedBox(height: t.space(2)),
      SettingRow(key: const ValueKey('host-via-use'), icon: const AppIcon(Lucide.globe, size: 18), label: 'Stay linked to this relay', hint: const Tr('Empty: Uplink\'s own.'), onPress: _use),
    ]);
  }
}
