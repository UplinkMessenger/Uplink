import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../inbox/account_helper.dart';
import '../../kit/semantic_colors.dart';
import '../../app/keep_running.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../app/native_client.dart';
import '../../sms.dart';
import '../common/common.dart';
import 'sign_in_window.dart';

/// Signing in with a code the service's phone app scans ([HelperService.byCode]), a step at a time: the code; the
/// approval on the phone, with whose account it is; the service's own check that a person is there, done in the person's
/// browser; and what went wrong where it did not finish. On an Android phone the service's own app beside it is handed the
/// code instead ([HelperService.androidApp]): nothing is scanned, unless that app is on another phone. Looks as linking WhatsApp does (lib/ui/inbox/inbox_signin_whatsapp.dart).
/// The screen round it begins and ends the sign-in (lib/ui/inbox/inbox_signin_helper.dart).
class CodeSignInSteps extends StatefulWidget {
  const CodeSignInSteps({super.key, required this.network, required this.onOtherWay});
  final AccountHelper network;

  /// The person would rather copy a browser's sign-in.
  final VoidCallback onOtherWay;

  @override
  State<CodeSignInSteps> createState() => _CodeSignInStepsState();
}

class _CodeSignInStepsState extends State<CodeSignInSteps> {
  CodeSignIn _now = const CodeSignIn();

  /// The check's page last opened in the browser.
  String? _opened;

  /// The service's app on this very phone, to approve in; null on a computer.
  late final String? _app = core.loginDevice(NativeClient.current.name, widget.network.service.androidApp).app;

  /// The code is drawn here too: the app is on another phone.
  bool _drawn = false;

  @override
  void initState() {
    super.initState();
    // The approval, and the check, are done in another app: Uplink stays connected behind it.
    if (_app != null) KeepRunning.instance?.signingIn(widget.network.service.name);
  }

  @override
  void dispose() {
    if (_app != null) KeepRunning.instance?.signingIn(null);
    super.dispose();
  }

  static Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

  Future<void> _openApp(String code) async {
    final ok = await Sms.instance.openLinkIn(code, app: _app!).catchError((_) => false);
    if (!mounted || ok) return;
    toast(context, 'The {name} app could not be opened. Scan the code with a phone that has it.'.tf(_who));
    setState(() => _drawn = true);
  }

  Map<String, String> get _who => {'name': widget.network.service.name};

  Future<void> _openCheck(String page) async {
    final ok = await Sms.instance.openLink(page);
    if (!mounted) return;
    if (!ok) return toast(context, 'Your browser could not be opened.'.t);
    setState(() => _opened = page);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // As it was last, while the window goes once signed in: there is no code any more.
    final now = _now = widget.network.codeSignIn ?? _now;
    final choice = core.loginCode(
      error: now.error != null, again: now.again, who: now.who != null, approved: now.approved,
      check: now.check != null, app: _app != null, drawn: _drawn,
    );
    // Said by a screen reader as it changes: the person is looking at their phone meanwhile.
    final step = Semantics(liveRegion: true, container: true, child: _step(t, now, choice.stage));
    // Once the phone has the code, nothing here that would end a sign-in nearly done. Nor where the service has been wary
    // and is to be left alone for a while: another way in is another try.
    if (!choice.other) return step;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      step,
      SizedBox(height: t.space(4)),
      PaneSection(
        title: 'Another way',
        children: [
          SettingRow(
            key: const ValueKey('code-other-way'),
            icon: _icon(Lucide.globe),
            label: 'Use a browser\'s sign-in instead',
            hint: Text('The browser and Uplink then share one sign-in, which {name} is more likely to end.'.tf(_who)),
            onPress: widget.onOtherWay,
          ),
        ],
      ),
      SizedBox(height: t.space(4)),
      SettingsFootnote(
        child: Text(_app == null
            ? '{name} lists this sign-in as Chrome on Windows, whatever computer you use. You can end it there under Settings › Devices. Your messages go between this device and {name} only.'.tf(_who)
            : '{name} lists this sign-in as Chrome on Windows, though it is this phone. You can end it there under Settings › Devices. Your messages go between this device and {name} only.'.tf(_who)),
      ),
    ]);
  }

  Widget _step(Tokens t, CodeSignIn now, core.LoginStage stage) {
    Widget newCode() => SettingRow(key: const ValueKey('code-again'), icon: _icon(Lucide.rotateCcw), label: 'A new code', onPress: () => unawaited(widget.network.beginCode()));
    if (stage == core.LoginStage.error) {
      final why = now.error!;
      return PaneSection(
        title: 'Not signed in',
        children: [
          SettingRowBox(
            child: Padding(
              padding: EdgeInsets.all(t.space(3)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AppIcon(Lucide.triangleAlert, size: 20, color: t.danger),
                SizedBox(width: t.space(3)),
                Expanded(child: Text(why, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'), height: 1.45))),
              ]),
            ),
          ),
          if (now.again) newCode(),
          SettingRow(icon: _icon(Lucide.arrowLeft), label: 'Not now', onPress: () => SignInWindow.leave(context)),
        ],
      );
    }
    if (stage == core.LoginStage.check) {
      final page = now.check!;
      return PaneSection(
        title: '{name} wants to check that you\'re a person'.tf(_who),
        description: Text('Do {name}\'s check in your browser within five minutes. This window carries on by itself once it\'s done.'.tf(_who)),
        children: [
          SettingRow(
            key: const ValueKey('code-check'),
            icon: _icon(Lucide.externalLink),
            label: _opened == page ? 'Open the check again' : 'Open the check',
            onPress: () => unawaited(_openCheck(page)),
          ),
        ],
      );
    }
    if (stage == core.LoginStage.approved) {
      return PaneSection(
        title: 'Approved',
        children: [SettingRow(icon: _icon(Lucide.shieldCheck), label: 'Signing in…', hint: Text('{name} is making the sign-in. This takes a few seconds.'.tf(_who)), disabled: true)],
      );
    }
    if (stage == core.LoginStage.who) {
      final who = now.who!;
      return PaneSection(
        title: _app == null ? 'Approve it on your phone' : 'Approve it in {name}'.tf(_who),
        description: Text(_app == null
            ? '{name} warns you about a new device there. That device is this computer; the warning doesn\'t mention Uplink.'.tf(_who)
            : '{name} warns you about a new device there. That device is this phone; the warning doesn\'t mention Uplink.'.tf(_who)),
        children: [
          SettingRow(
            icon: _icon(Lucide.userRound),
            label: who.isEmpty ? 'Your {name} account'.tf(_who) : who,
            hint: const Tr('The account your phone is signed in to. If it isn\'t the one you mean, don\'t approve it: switch accounts on the phone and start again.'),
          ),
          newCode(),
        ],
      );
    }
    if (stage == core.LoginStage.app) {
      final code = now.qr;
      return PaneSection(
        title: 'Approve it in {name}'.tf(_who),
        description: Text('Uplink opens the {name} app on this phone. Approve the sign-in there, then come back here.'.tf(_who)),
        children: [
          SettingRow(
            key: const ValueKey('code-open-app'),
            icon: _icon(Lucide.externalLink),
            label: code == null ? 'Asking {name} for a code…'.tf(_who) : 'Open {name}'.tf(_who),
            disabled: code == null,
            onPress: code == null ? null : () => unawaited(_openApp(code)),
          ),
          SettingRow(
            key: const ValueKey('code-draw'),
            icon: _icon(Lucide.smartphone),
            label: '{name} is on another phone'.tf(_who),
            hint: const Tr('Shows a code to scan with it.'),
            onPress: () => setState(() => _drawn = true),
          ),
        ],
      );
    }
    return PaneSection(
      title: 'Scan this with {name}'.tf(_who),
      description: Text('On your phone, open {name}, tap your picture, then Settings, then Scan QR Code, and point it at this code.'.tf(_who)),
      children: [
        SignInCode(data: now.qr, waiting: 'Asking {name} for a code…'.tf(_who), label: 'The code to scan with {name}'.tf(_who)),
        newCode(),
      ],
    );
  }
}
