// The screen that links a WhatsApp account, by QR code or phone number. lib/ui/inbox/inbox_ui.dart opens it.
import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../inbox/whatsapp.dart';
import '../../app/keep_running.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../app/native_client.dart';
import '../../net/pair_room.dart';
import '../../sms.dart';
import '../common/common.dart';
import '../network/network_warning.dart';
import 'sign_in_window.dart';
import 'inbox_link_code.dart';
import '../../l10n/words.dart';

export '../../inbox/whatsapp.dart' show whatsAppWarning;

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

/// Linking WhatsApp. First
/// the warning ([whatsAppWarning]), which has to be agreed to with "I understand, link WhatsApp" before anything is
/// asked of WhatsApp; then the QR code WhatsApp on the person's phone scans (Settings › Linked devices › Link a device),
/// or an eight-letter code to type there instead ("Link with phone number instead"). On an Android phone the eight-letter
/// code comes first: it is typed in WhatsApp beside Uplink, where a QR code would need another screen. Looks as
/// SignalLinkScreen does.
class WhatsAppLinkScreen extends StatefulWidget {
  const WhatsAppLinkScreen({super.key, required this.network, this.pairing});
  final WhatsApp network;
  final PairRoom? pairing;

  @override
  State<WhatsAppLinkScreen> createState() => _WhatsAppLinkScreenState();
}

class _WhatsAppLinkScreenState extends State<WhatsAppLinkScreen> {
  /// The code on another screen, on the phone (lib/net/pair_room.dart).
  late final _code = InboxLinkCode(widget.pairing, () => widget.network.qr, service: widget.network.id);
  final _phone = TextEditingController();

  /// The warning agreed to: only then is WhatsApp asked for a code.
  bool _agreed = false;

  final bool _onPhone = core.loginDevice(NativeClient.current.name, null).phone;

  /// Linking by phone number rather than the QR code.
  late bool _byNumber = _onPhone;
  bool _asking = false;

  core.LoginPairing get _pairing => core.loginPairing(
    phone: _onPhone,
    byNumber: _byNumber,
    drawn: false,
    qr: widget.network.qr != null,
    code: widget.network.pairCode != null,
    available: _code.available,
  );

  @override
  void initState() {
    super.initState();
    widget.network.addListener(_changed);
  }

  void _agree() {
    setState(() => _agreed = true);
    // By number, WhatsApp is asked once there is one.
    if (_pairing.begin) widget.network.begin();
    if (!_onPhone) return;
    // The code is typed or scanned in WhatsApp, in front of Uplink: Uplink stays connected behind it.
    KeepRunning.instance?.signingIn(widget.network.name);
    unawaited(_ownNumber());
  }

  /// This phone's number to start from, where Android gives it with its country code.
  Future<void> _ownNumber() async {
    final number = await Sms.instance.ownNumber().catchError((_) => null);
    if (!mounted) return;
    final suggested = core.loginNumber(_phone.text, number);
    if (suggested != null) _phone.text = suggested;
  }

  /// Copies the eight-letter code and opens WhatsApp, at its linked devices where it takes that address.
  Future<void> _toWhatsApp(String code) async {
    final launch = core.loginWhatsapp(code);
    await Clipboard.setData(ClipboardData(text: launch.clipboard)).catchError((_) {});
    for (final app in launch.apps) {
      if (await Sms.instance.openApp(app, at: launch.link).catchError((_) => false)) return;
    }
    if (mounted) toast(context, 'WhatsApp could not be opened. The code is copied.'.t);
  }

  void _byQr() {
    setState(() => _byNumber = false);
    if (_pairing.draw) widget.network.begin();
  }

  /// Shows the QR code on another screen: opens the pair room once, puts the code in it and shares the room's link.
  Future<void> _elsewhere() async {
    await _code.share(context, 'WhatsApp');
    if (mounted) setState(() {});
  }

  Future<void> _pair() async {
    if (_asking) return;
    setState(() => _asking = true);
    await widget.network.pairWithPhone(_phone.text);
    if (mounted) setState(() => _asking = false);
  }

  /// The network changed: a new code goes to the pair room too, and once linked the room is told and the screen leaves.
  void _changed() {
    if (!core.loginWindow(widget.network.state.name, true).leave) return _code.refresh();
    _code.close(linked: true);
    if (!mounted) return;
    // Once: the chats that come with it are changes too.
    widget.network.removeListener(_changed);
    toast(context, 'WhatsApp linked${widget.network.account == null ? '' : ' as ${widget.network.account}'}');
    SignInWindow.leave(context);
  }

  @override
  void dispose() {
    if (_onPhone) KeepRunning.instance?.signingIn(null);
    widget.network.removeListener(_changed);
    _code.close();
    _phone.dispose();
    super.dispose();
  }

  /// Linking by phone number. On a phone the code, once it is there, comes first with what to do with it: the rest may be
  /// below the edge of a small screen.
  Widget _numbered(Tokens t, WhatsApp n, Widget? error, core.LoginPairing pairing) {
    final code = n.pairCode;
    final first = pairing.codeFirst;
    final number = <Widget>[
      SettingRowBox(
        child: GlacierInput(controller: _phone, type: GlacierInputType.tel, placeholder: '+1 555 010 0199'.t, ariaLabel: 'Your WhatsApp number', autoCorrect: false, size: GlacierFieldSize.md, onSubmitted: (_) => _pair()),
      ),
      SettingRow(icon: _icon(Lucide.arrowRight), label: _asking ? 'Asking WhatsApp…' : code == null ? 'Get a code' : 'A new code', disabled: _asking, onPress: _pair),
    ];
    return PaneSection(
      title: 'Link with your phone number',
      description: first
          ? null
          : _onPhone
              ? const Tr('The number your WhatsApp uses, with its country code. WhatsApp then gives Uplink an eight-letter code to type in WhatsApp on this phone. Uplink becomes another of your devices, and your recent chats come across.')
              : const Tr('Your WhatsApp number, with its country code. Uplink gets an eight-letter code from WhatsApp: in WhatsApp on your phone, Settings › Linked devices › Link a device › Link with phone number instead, then type it there.'),
      footer: error,
      children: [
        if (!first) ...number,
        if (code != null)
          SettingRowBox(
            child: Padding(
              padding: EdgeInsets.all(t.space(4)),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(code, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w600, letterSpacing: 4)),
                ),
              ),
            ),
          ),
        if (first)
          SettingRow(
            key: const ValueKey('whatsapp-open'),
            icon: _icon(Lucide.externalLink),
            label: 'Copy it and open WhatsApp',
            hint: const Tr('There: Linked devices › Link a device › Link with phone number instead. Or press the notification WhatsApp sends. The code works for about two and a half minutes.'),
            onPress: () => unawaited(_toWhatsApp(code!)),
          )
        else if (code != null)
          SettingRow(
            icon: _icon(Lucide.keyRound),
            label: 'Copy the code',
            onPress: () {
              Clipboard.setData(ClipboardData(text: code.replaceAll('-', '')));
              toast(context, 'Code copied');
            },
          ),
        if (first) ...number,
        SettingRow(icon: _icon(Lucide.arrowLeft), label: 'Scan a QR code instead', onPress: _byQr),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = widget.network;
    return ListenableBuilder(
      listenable: Listenable.merge([n, _code.computer]),
      builder: (context, _) {
        final error = n.error == null ? null : Text(n.error!, style: TextStyle(color: t.danger));
        final pairing = _pairing;
        final sections = <Widget>[
          if (!_agreed) const NetworkWarning(more: whatsAppWarning),
          if (!_agreed) SizedBox(height: t.space(3)),
          if (!_agreed)
            PaneSection(
              children: [
                SettingRow(icon: _icon(Lucide.shieldCheck), label: 'I understand, link WhatsApp', onPress: _agree),
                SettingRow(icon: _icon(Lucide.arrowLeft), label: 'Not now', onPress: () => SignInWindow.leave(context)),
              ],
            )
          else if (!_byNumber)
            PaneSection(
              title: 'Scan this with WhatsApp',
              description: const Tr('In WhatsApp on your phone: Settings › Linked devices › Link a device, then point it at this code. Uplink becomes another of your devices, as WhatsApp Web is, and your recent chats come across.'),
              footer: error,
              children: [
                SignInCode(data: n.qr, waiting: 'Asking WhatsApp for a code…'.t),
                if (_code.computer?.on case final computer?)
                  SettingRow(icon: _icon(Lucide.laptop), label: 'The code is on your computer', hint: computer.isEmpty ? null : Text(computer))
                else
                  ?_code.computerRow(context, n.name),
                if (pairing.share)
                  SettingRow(
                    icon: _icon(Lucide.share2),
                    label: 'Show it on another screen',
                    hint: Text(_code.link != null
                        ? 'Open ${_code.link} on a computer or tablet: the code is drawn there, and changes there as it does here.'
                        : 'This phone can\'t scan its own screen: a link opens the code on any other screen, sealed so only that page can read it. Or link with your phone number.'),
                    onPress: _elsewhere,
                  ),
                SettingRow(icon: _icon(Lucide.smartphone), label: 'Link with phone number instead', onPress: () => setState(() => _byNumber = true)),
                SettingRow(icon: _icon(Lucide.rotateCcw), label: 'A new code', onPress: n.begin),
              ],
            )
          else
            _numbered(t, n, error, pairing),
        ];
        return SignInWindow(
          network: n,
          title: 'Link WhatsApp',
          children: [
            ...sections,
            SizedBox(height: t.space(4)),
            if (_agreed) const SettingsFootnote(child: Text('Your messages go between this device and WhatsApp only, never through Uplink\'s servers.')),
          ],
        );
      },
    );
  }
}
