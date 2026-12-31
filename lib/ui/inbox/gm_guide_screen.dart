import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart';
import '../../art/app_icon.dart';
import '../../kit/settings_type.dart';
import '../common/common.dart';

/// How to run the Google Messages helper on a Mac or a Windows PC, kept running. In Settings ›
/// Messages on the phone and Settings › Google Messages on a computer.
///
/// The helper is in Uplink for Mac and for Windows (native/bridges/gmessages): nothing to install apart from the app.
/// Google Messages keeps one web session at a time, so where the phone runs its own connection (lib/ui/inbox/gm_web_screen.dart)
/// it holds the session and the computer shows the same conversations through the phone.
class GmGuideScreen extends StatelessWidget implements UsagePage {
  const GmGuideScreen({super.key});

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'guide/gm';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget heading(String s) => Padding(
          padding: EdgeInsets.only(top: t.space(6), bottom: t.space(2)),
          child: Text(s, style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink'))),
        );
    Widget para(String s) => Padding(
          padding: EdgeInsets.only(bottom: t.space(3)),
          child: Text(s, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.5)),
        );
    Widget step(int n, String s) => Padding(
          padding: EdgeInsets.only(bottom: t.space(3)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: t.lenOf('1.5rem'),
              height: t.lenOf('1.5rem'),
              margin: EdgeInsetsDirectional.only(end: t.space(3)),
              decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-ink')),
              alignment: Alignment.center,
              child: Text('$n', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-paper'))),
            ),
            Expanded(child: Text(s, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'), height: 1.5))),
          ]),
        );
    Widget box(LucideIcon icon, String title, String s) => Container(
          margin: EdgeInsets.only(bottom: t.space(3)),
          padding: EdgeInsets.all(t.space(4)),
          decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-rule'))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: EdgeInsetsDirectional.only(end: t.space(3), top: 2), child: AppIcon(icon, size: 18)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'))),
                SizedBox(height: t.space(1)),
                Text(s, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.5)),
              ]),
            ),
          ]),
        );
    return GhostPage(
      title: 'Google Messages on a computer',
      body: ListView(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), 0, t.space(4), t.space(10)), children: [
        para('Uplink can show Google Messages conversations, including texts and RCS chats, on your computer. Keep your Android phone online.'),
        heading('1. Get the app'),
        para('Install the latest Uplink from uplinkmessenger.com on your computer and Android phone.'),
        step(1, 'On Mac, open Settings › Google Messages and choose Sign in to Google. Use the same Google account as Google Messages on your phone.'),
        step(2, 'On Windows or Linux, you can use your Android phone for verification. In Uplink on Android, go to Settings › Messages › Google Messages connection.'),
        heading('2. Pair Google Messages'),
        step(1, 'Follow the sign-in steps. If asked, choose Verify. Keep the window open while Google checks your sign-in.'),
        step(2, 'When Uplink shows an emoji, tap the matching one in Google Messages on your phone. Only approve a request you just started.'),
        step(3, 'If you paired on Android, open Settings › Your phone on your computer and select Link an Android phone. Scan the code from Settings › Computers in Uplink on Android.'),
        para('Google has replaced Device pairing\'s QR code with this Google-account pairing where Google Messages is signed in to an account. If yours still offers a QR code scanner, Pair with a QR code instead is on the same page.'),
        heading('3. Keep it running'),
        para('The helper runs while Uplink is open. Closing the window quits it; minimise it instead.'),
        box(Lucide.laptop, 'Windows: start with Windows', 'Press Windows+R, type shell:startup and press Enter. Press Windows+R again, type shell:AppsFolder and press Enter, and drag Uplink from that window into the first (yes to making a shortcut there). Uplink then opens when you sign in. In Power options, keep the PC from sleeping if it should answer all day.'),
        box(Lucide.laptop, 'Mac: open at login', 'Open System Settings › General › Login Items, press + under Open at Login, and choose Uplink from Applications. Keep the Mac awake (System Settings › Energy) if it should answer while you are away.'),
        heading('Good to know'),
        para('Google Messages keeps one web session at a time. If your phone runs its own connection, the phone holds it and the computer shows the same conversations through the phone. If messages.google.com is opened somewhere, it takes the session for a while; Uplink takes it back.'),
        para('Your phone needs to be on and online: Google Messages sends everything through it. The connection goes between the computer and Google only, never through Uplink\'s servers.'),
        para('The helper is open source under the GNU AGPL, built on mautrix-gmessages: github.com/UplinkMessenger/bridges.'),
      ]),
    );
  }
}
