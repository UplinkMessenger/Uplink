import 'dart:convert';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart' show Clipboard, ClipboardData, TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../art/app_icon.dart';
import '../kit/settings_type.dart';
import '../l10n/words.dart';
import '../ui/common/common.dart';
import '../inbox/curl_sync.dart';
import '../inbox/sign_in_page.dart';
import '../inbox/synced_sign_in.dart';
import '../ui/inbox/sign_in_page.dart';
import '../ui/inbox/sign_in_window.dart';
import 'google_signin.dart';
import '../kit/semantic_colors.dart';

/// Setting up Google Messages, start to end, in one place:
/// sign in to Google in a private window, copy that request, paste it here, tap the emoji Google Messages shows on the
/// phone. The same on a computer (lib/desktop/ui/desk_settings.dart) and on the phone (lib/ui/inbox/gm_web_screen.dart),
/// whose helpers pair the same way (native/bridges/gmessages `pair_google`).
class GoogleSignInFlow extends StatefulWidget {
  const GoogleSignInFlow({super.key, required this.onPair, this.onVerifiedPair, this.onOpenPrivate, this.emoji, this.problem, this.onPhone = false, this.synced});

  /// The Google sign-in the browser extension synced to this account (GMFB-10, @kevin: "Getting rcs is annoying due to
  /// the workaround we are using so maybe making a chrome extension to automate is a better solution"): it does steps
  /// 1 to 3 in a private window of its own. Read from CurlSync where not given (a test gives its own).
  final Future<SyncedSignIn?> Function()? synced;

  /// Hands the cookies to the helper; an error's words, or null once it is asked.
  final Future<String?> Function(Map<String, String> cookies) onPair;

  /// Only for a bundle containing the Google Messages browser verification step.
  /// The result can only come from this foreground sign-in, never a paste or sync.
  final Future<String?> Function(Map<String, String> cookies, String verification)? onVerifiedPair;

  /// Opens [googleSignInUrl] in a private window of a browser on this computer; false where none could be.
  final Future<bool> Function()? onOpenPrivate;

  /// The emoji to tap in Google Messages, once the helper has it.
  final String? emoji;

  /// Why the last try failed, from the helper.
  final String? problem;

  /// On the phone: the browser steps are done on a computer.
  final bool onPhone;

  @override
  State<GoogleSignInFlow> createState() => _GoogleSignInFlowState();
}

enum _Method { embedded, synced, pasted }

class _GoogleSignInFlowState extends State<GoogleSignInFlow> {
  final _pasted = TextEditingController();

  /// What is wrong with what was pasted, or why the helper would not pair.
  String? _error;
  // The helper may report the result long after the button press.
  _Method? _method;

  /// The helper has the cookies and has not answered yet.
  bool _asking = false;

  /// The sign-in page was opened, or its link copied: the paste step is the current one from then.
  bool _opened = false;

  /// The extension's synced Google sign-in, once read; null where there is none.
  SyncedSignIn? _synced;

  @override
  void initState() {
    super.initState();
    _loadSynced();
  }

  Future<void> _loadSynced() async {
    try {
      final entry = await (widget.synced ?? () => CurlSync.instance.entryOf('gmessages'))();
      if (mounted && entry != null && core.gmLogin(jsonEncode(entry.cookies)).ready) {
        setState(() => _synced = entry);
      }
    } catch (_) {
      // The manual steps remain available when the optional sync store is offline.
    }
  }

  /// Google's own page in the app's sign-in window, where the app can show one: it does steps 1 to 3. Nothing is copied, and
  /// no browser ties the sign-in to itself, as Chrome does.
  Future<void> _here() async {
    PageSignIn? got;
    var verificationFailed = false;
    final verify = widget.onVerifiedPair != null;
    await SignInWindow.open(
      context,
      Builder(
        builder: (context) => SignInWindow(
          mark: const AppIcon(Lucide.messageSquare, size: 22),
          title: 'Sign in to Google',
          page: SignInPageView(
            name: 'Google',
            page: googlePage,
            needed: googleCookiesNeeded,
            taken: googleCookieNames.toSet(),
            onGoogleCheckFailed: !verify ? null : () {
              verificationFailed = true;
              SignInWindow.leave(context);
            },
            onSignedIn: (page) {
              got = page;
              SignInWindow.leave(context);
            },
            onOtherWay: () => SignInWindow.leave(context),
          ),
        ),
      ),
    );
    if (!mounted) return;
    final page = got;
    if (page == null && !verificationFailed) return;
    final verification = verify ? page?.values['verification'] : null;
    if (page == null || (verify && (verification == null || verification.isEmpty))) {
      setState(() {
        _method = _Method.embedded;
        _error = 'The security check in the Google window didn’t finish. No pairing request was sent.';
      });
      return;
    }
    await _submit(page.cookies, _Method.embedded, verification: verification);
  }

  Future<void> _pairSynced() async {
    final entry = _synced;
    if (entry != null) await _submit(entry.cookies, _Method.synced);
  }

  @override
  void dispose() {
    _pasted.dispose();
    super.dispose();
  }

  /// Reads the cookies out of what was pasted and hands them to the helper; says which are missing where some are.
  Future<void> _pair() async {
    if (_asking) return;
    _method = _Method.pasted;
    final login = core.gmLogin(_pasted.text);
    if (!login.ready) {
      setState(() => _error = login.empty
          ? 'That doesn\'t look like the copied request. Copy it again with Copy as cURL, and paste all of it.'
          : 'It\'s missing ${login.missing.join(', ')}. Make sure you copied the "config" request, signed in, and pasted all of it.');
      return;
    }
    // The request contains a complete Google sign-in. Never leave it on
    // screen while waiting for pairing or if the helper reports a failure.
    _pasted.clear();
    await _submit((jsonDecode(login.kept) as Map).cast<String, String>(), _Method.pasted);
  }

  Future<void> _submit(Map<String, String> cookies, _Method method, {String? verification}) async {
    if (_asking) return;
    setState(() {
      _error = null;
      _method = method;
      _asking = true;
    });
    String? error;
    try {
      final why = verification == null ? await widget.onPair(cookies) : await widget.onVerifiedPair!(cookies, verification);
      error = method == _Method.synced && why != null
          ? '$why The sign-in may have ended: set up Google Messages again in the extension, or do the steps below.'
          : why;
    } catch (_) {
      error = "Couldn't start pairing. Try again.";
    }
    if (!mounted) return;
    setState(() {
      _asking = false;
      _error = error;
    });
  }

  Future<void> _copyLink(String success) async {
    try {
      await Clipboard.setData(ClipboardData(text: googleSignInUrl));
    } catch (_) {
      if (mounted) toast(context, "Couldn't copy the link. Try again.", tone: GlacierToastTone.danger);
      return;
    }
    if (!mounted) return;
    setState(() => _opened = true);
    toast(context, success);
  }

  Future<void> _open() async {
    var opened = false;
    try {
      opened = await widget.onOpenPrivate!();
    } catch (_) {
      // The system may refuse to launch a private browser window.
    }
    if (!mounted) return;
    if (opened) {
      setState(() => _opened = true);
    } else {
      await _copyLink('No browser could be opened privately: the link is copied. Open a private window and paste it.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final emoji = widget.emoji;
    Widget card(int n, String title, List<Widget> body, {bool current = false}) => Container(
          margin: EdgeInsets.only(bottom: t.space(3)),
          padding: EdgeInsets.all(t.space(4)),
          decoration: BoxDecoration(
            color: t.color('app-paper-2'),
            borderRadius: BorderRadius.circular(t.radius('lg')),
            border: Border.all(color: current ? t.color('app-ink') : t.color('app-rule'), width: current ? 1.5 : 1),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: t.lenOf('1.6rem'),
              height: t.lenOf('1.6rem'),
              margin: EdgeInsetsDirectional.only(end: t.space(3)),
              decoration: BoxDecoration(shape: BoxShape.circle, color: current ? t.color('app-ink') : t.color('app-paper-3')),
              alignment: Alignment.center,
              child: Text('$n', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: current ? t.color('app-paper') : t.color('app-ink-3'))),
            ),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'))),
              SizedBox(height: t.space(1)),
              ...body,
            ])),
          ]),
        );
    Widget text(String s, {bool small = false}) => Padding(
          padding: EdgeInsets.only(bottom: t.space(2)),
          child: Text(s, style: pageText(t, small ? t.fontSize('xs') : t.fontSize('sm'), color: small ? t.color('app-ink-3') : t.color('app-ink-2'), height: 1.45)),
        );
    Widget button(String label, VoidCallback? onPressed, {bool filled = false}) => GlacierPressable(
          onPressed: onPressed,
          semanticLabel: label,
          builder: (context, state) => Container(
            padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
            decoration: BoxDecoration(
              color: filled ? t.color('app-ink').withValues(alpha: onPressed == null ? 0.4 : state.buttonOpacity(.85)) : (state.pressed ? t.color('app-paper-3') : const Color(0x00000000)),
              borderRadius: BorderRadius.circular(t.radius('full')),
              border: filled ? null : Border.all(color: t.color('app-ink-3')),
            ),
            child: Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: filled ? t.color('app-paper') : t.color('app-ink'))),
          ),
        );

    // The emoji: the last step, alone.
    if (emoji != null) {
      return Container(
        padding: EdgeInsets.all(t.space(6)),
        decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('xl'))),
        child: Column(children: [
          Text('On your phone', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-ink-3'))),
          SizedBox(height: t.space(2)),
          Text('Google Messages asks you to tap an emoji. Tap this one:', textAlign: TextAlign.center, style: pageText(t, t.fontSize('md'), color: t.color('app-ink'))),
          SizedBox(height: t.space(4)),
          Text(emoji, style: TextStyle(fontSize: t.lenOf('5rem'))),
          SizedBox(height: t.space(3)),
          text('If nothing shows on the phone, open Google Messages: the question is waiting there.', small: true),
        ]),
      );
    }

    final pasting = _opened || _pasted.text.isNotEmpty;
    final failure = _error ?? widget.problem;
    final embedded = SignInPage.here && !widget.onPhone;
    final synced = _synced;
    final method = _method ?? (embedded ? _Method.embedded : _Method.pasted);
    Widget alert(String detail) => Padding(
      padding: EdgeInsets.only(top: t.space(3)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsetsDirectional.only(end: t.space(2), top: 2), child: AppIcon(Lucide.triangleAlert, size: 16, color: t.danger)),
        Expanded(child: Text(detail, style: pageText(t, t.fontSize('sm'), color: t.danger, height: 1.4))),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (embedded)
        Container(
          key: const ValueKey('gm-page'),
          margin: EdgeInsets.only(bottom: t.space(3)),
          padding: EdgeInsets.all(t.space(4)),
          decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg')), border: Border.all(color: t.color('app-ink'), width: 1.5)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sign in to Google here', style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'))),
            SizedBox(height: t.space(1)),
            if (widget.onVerifiedPair != null)
              text('Use the Google account on your phone. Keep this window open while Google verifies your sign-in. Then tap the matching emoji in Google Messages on your phone.')
            else
              text('Google\'s own page opens in Uplink. Sign in with the Google account Google Messages on your phone uses, then tap the emoji on your phone.'),
            button(_asking ? 'Asking Google…' : 'Sign in to Google', _asking ? null : _here, filled: true),
            if (method == _Method.embedded && failure != null) alert(failure),
            SizedBox(height: t.space(2)),
            text('Or sign in with a browser, as below.', small: true),
          ]),
        ),
      // The browser extension's sign-in, where it has synced one (GMFB-10); else where to get it, which is for a computer's
      // browser: not said on a phone.
      if (synced != null || !widget.onPhone)
        Container(
          key: const ValueKey('gm-synced'),
          margin: EdgeInsets.only(bottom: t.space(3)),
          padding: EdgeInsets.all(t.space(4)),
          decoration: BoxDecoration(
            color: t.color('app-paper-2'),
            borderRadius: BorderRadius.circular(t.radius('lg')),
            border: Border.all(color: synced != null ? t.color('app-ink') : t.color('app-rule'), width: synced != null ? 1.5 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(synced != null ? 'Your browser has signed in for you' : 'Or let your browser do steps 1 to 3', style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'))),
            SizedBox(height: t.space(1)),
            if (synced != null) ...[
              text('The Uplink keys extension signed in to Google in a private window and synced it to your account. Pair with it, then tap the emoji on your phone.'),
              Row(children: [
                button(_asking ? 'Asking Google…' : 'Use the Google sign-in from your browser', _asking ? null : _pairSynced, filled: true),
              ]),
              if (method == _Method.synced && failure != null) alert(failure),
            ] else
              text('The Uplink keys extension for Chrome signs in to Google in a private window and hands the sign-in to all your devices: add it from uplinkmessenger.com/docs/browser-extension, open it, and choose Set up Google Messages. This page then has a button for it.', small: true),
          ]),
        ),
      if (widget.onPhone)
        text('Use a private browser window on a computer for the first two steps. The copied request can sign someone in to your Google account. Keep it private. Never email it or share a screenshot.'),
      card(1, 'Sign in to Google in a private window', [
        text('Open this link in a private (incognito) window and sign in with the Google account Google Messages on your phone uses. A private window keeps the browser from changing the sign-in afterwards. Don\'t go anywhere else in that window.'),
        Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
          if (widget.onOpenPrivate != null) button('Open in a private window', _open, filled: !pasting),
          button('Copy the link', () => _copyLink(widget.onOpenPrivate == null ? 'Copied' : 'Copied. Paste it in a private window.'),
              filled: widget.onOpenPrivate == null && !pasting),
        ]),
        SizedBox(height: t.space(2)),
        text('Firefox works best (Ctrl+Shift+P, ⇧⌘P on a Mac). Chrome and Edge: Ctrl+Shift+N (⇧⌘N). Safari: File › New Private Window. If Google refuses a sign-in from Chrome, use Firefox: Chrome can lock a sign-in to itself.', small: true),
      ], current: !pasting),
      card(2, 'Copy the sign-in', [
        text('Once it shows a page of text (messages.google.com/web/config): open the developer tools (F12, or ⌥⌘I on a Mac), choose Network, and reload the page. Right-click the request named "config", then Copy › Copy as cURL (on Windows, "Copy as cURL (bash)").'),
        text('Safari: turn on Settings › Advanced › Show features for web developers first, then Develop › Show Web Inspector › Network.', small: true),
      ], current: pasting && _pasted.text.isEmpty),
      card(3, 'Paste it here', [
        GlacierInput(
          controller: _pasted,
          type: GlacierInputType.password,
          placeholder: "curl 'https://messages.google.com/web/config' …",
          ariaLabel: 'The copied request',
          autoCorrect: false,
          spellCheck: false,
          autoCapitalize: TextCapitalization.none,
          size: GlacierFieldSize.md,
          onChange: (_) => setState(() => _error = null),
          onSubmitted: (_) => _pair(),
        ),
        SizedBox(height: t.space(3)),
        Row(children: [
          button(_asking ? 'Asking Google…' : 'Pair', _asking || _pasted.text.trim().isEmpty ? null : _pair, filled: true),
          SizedBox(width: t.space(3)),
          Expanded(child: Text('Then close the private window. Don\'t sign out in it.', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
        ]),
        if (method == _Method.pasted && failure != null) alert(failure),
      ], current: _pasted.text.isNotEmpty),
      card(4, 'Tap the emoji on your phone', [
        if (widget.onPhone)
          text('After you sign in, tap Verify if prompted. Wait for the emoji, then tap the matching one in Google Messages. You can switch back to Uplink to see your conversations.'.t)
        else
          text('Google Messages on your phone asks you to choose an emoji. Uplink shows here which one.'),
      ]),
    ]);
  }
}
