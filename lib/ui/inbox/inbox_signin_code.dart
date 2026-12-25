import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../inbox/account_helper.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import '../common/common.dart';
import 'sign_in_window.dart';

/// Signing in with a code the service's phone app scans ([HelperService.byCode]), a step at a time: the code; the
/// approval on the phone, with whose account it is; the service's own check that a person is there, done in the person's
/// browser; and what went wrong where it did not finish. Looks as linking WhatsApp does (lib/ui/inbox/inbox_signin_whatsapp.dart).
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

  static Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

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
    // Said by a screen reader as it changes: the person is looking at their phone meanwhile.
    final step = Semantics(liveRegion: true, container: true, child: _step(t, now));
    // Once the phone has the code, nothing here that would end a sign-in nearly done. Nor where the service has been wary
    // and is to be left alone for a while: another way in is another try.
    if (now.error == null ? now.who != null || now.approved || now.check != null : !now.again) return step;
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
        child: Text('{name} lists this sign-in as Chrome on Windows, whatever computer you use. You can end it there under Settings › Devices. Your messages go between this device and {name} only.'.tf(_who)),
      ),
    ]);
  }

  Widget _step(Tokens t, CodeSignIn now) {
    Widget newCode() => SettingRow(key: const ValueKey('code-again'), icon: _icon(Lucide.rotateCcw), label: 'A new code', onPress: () => unawaited(widget.network.beginCode()));
    if (now.error case final why?) {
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
    if (now.check case final page?) {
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
    if (now.approved) {
      return PaneSection(
        title: 'Approved',
        children: [SettingRow(icon: _icon(Lucide.shieldCheck), label: 'Signing in…', hint: Text('{name} is making the sign-in. This takes a few seconds.'.tf(_who)), disabled: true)],
      );
    }
    if (now.who case final who?) {
      return PaneSection(
        title: 'Approve it on your phone',
        description: Text('{name} warns you about a new device there. That device is this computer; the warning doesn\'t mention Uplink.'.tf(_who)),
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
