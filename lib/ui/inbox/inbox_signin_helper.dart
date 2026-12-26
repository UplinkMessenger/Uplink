import 'dart:async';
import '../../app/native_client.dart';

import 'package:flutter/services.dart' show Clipboard, ClipboardData, TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../../desktop/private_browser.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/curl_sync.dart';
import '../../inbox/inbox.dart';
import '../../inbox/sign_in_page.dart';
import '../../inbox/synced_sign_in.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../sms.dart';
import '../common/common.dart';
import 'inbox_signin_code.dart';
import '../network/network_warning.dart';
import 'sign_in_page.dart';
import 'sign_in_window.dart';
import '../../l10n/words.dart';
import '../../site.dart';

/// Where to get the browser extension that signs these services in across every device automatically. Suggested on a
/// computer alone: it is for a computer's browser.
const _extensionPage = '$siteUrl/docs/browser-extension/';

/// The services the Uplink keys extension (messaging/extension) captures — the ones it's worth suggesting on this
/// screen. Google Messages has its own guide; LinkedIn is no longer in the extension.
const _extensionServices = {'messenger', 'instagram', 'discord', 'twitter', 'slack'};

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

bool get _onComputer => switch (NativeClient.current) {
  NativeClient.iphone || NativeClient.android => false,
  NativeClient.desktop || NativeClient.browser || NativeClient.other => true,
};

/// Whether [s] is signed in to with a code here: scanned from a computer's screen, or handed to the service's own app on
/// the same Android phone.
bool _codeHere(HelperService s) => s.byCode && (_onComputer || NativeClient.current == NativeClient.android && s.androidApp != null);

/// Whether [s]'s own sign-in page can be shown in this app.
bool _pageHere(HelperService s) => s.page != null && SignInPage.here;

/// How a network is signed in to, the first of them that this app can do: a code to scan, the service's own page in the
/// app, or a browser's sign-in, copied.
enum _Way {
  code,
  page,
  browser;

  static _Way of(HelperService s) => _codeHere(s) ? code : (_pageHere(s) ? page : browser);

  String warning(HelperService s) => switch (this) {
    code => s.codeWarning,
    page => s.pageWarning,
    browser => s.warning,
  };
}

/// The warning in Settings: of the session [n] has, or of the one it would be given here.
String helperWarning(AccountHelper n) =>
    (n.state != InboxState.ready ? _Way.of(n.service) : (n.ownSession ? _Way.code : _Way.browser)).warning(n.service);

/// Signing in to a network that has an account helper: Messenger, Instagram, Discord, X or Slack (Discord, X and
/// Slack came on 2026-11-21, and LinkedIn,
/// one of the first three, is in no build now). First the warning ([HelperService.warning]), which has to be agreed to before anything is asked of the
/// service, as WhatsApp's is (lib/ui/inbox/inbox_signin_whatsapp.dart). Then the three steps Google Messages' setup has
/// (lib/gm/google_signin_flow.dart): sign in to the service in a private window of a browser, copy a request from its
/// developer tools as cURL, paste it here. The helper signs in with those cookies (native/bridges/ACCOUNT_HELPERS.md).
/// Discord's comes with a code to scan instead ([HelperService.byCode], lib/ui/inbox/inbox_signin_code.dart), and the others
/// with the service's own page in this window where the app can show one ([HelperService.page], lib/ui/inbox/sign_in_page.dart):
/// those steps are then the other way.
///
/// On an Android phone none of that can be done: it asks for the sign-in to be made in Uplink on the person's computer, and is signed
/// in with it as it comes (CurlSync), here while it waits. The steps are left for who has no Uplink on a computer.
class HelperSignInScreen extends StatefulWidget {
  const HelperSignInScreen({super.key, required this.network, this.onOpenPrivate, this.synced});
  final AccountHelper network;

  /// The sign-in the account keeps for this service; CurlSync's where not given (a test gives its own).
  final Future<SyncedSignIn?> Function()? synced;

  /// Opens the sign-in page in a private window of a browser on this computer; false where none could be. Null: this
  /// device's own way (a computer's browsers; nothing on a phone).
  final Future<bool> Function(String url)? onOpenPrivate;

  @override
  State<HelperSignInScreen> createState() => _HelperSignInScreenState();
}

class _HelperSignInScreenState extends State<HelperSignInScreen> {
  final _pasted = TextEditingController();
  final _passcode = TextEditingController();

  /// The sign-in the account keeps for this service, made on another device or by the browser extension, where there is
  /// one: offered first, so a device that has not picked it up yet (or X, which needs the passcode typed here; CurlSync
  /// leaves it) signs in with one press.
  SyncedSignIn? _synced;

  /// Only the passcode is missing (X on a phone, signed in to on another device, where its warning was agreed to): that is
  /// asked for alone, until the person would rather sign in another way.
  late bool _finishing = _n.waitsForPasscode;

  @override
  void initState() {
    super.initState();
    if (_s.byCode) _n.addListener(_codeDone);
    if (_waits) {
      _n.addListener(_came);
      unawaited(CurlSync.instance.pull());
    }
    if (_extensionServices.contains(_s.id)) _look();
  }

  void _look() => (widget.synced ?? () => CurlSync.instance.entryOf(_s.id))().then((e) {
        if (mounted) setState(() => e == null ? _finishing = false : _synced = e);
      }).catchError((_) {});

  /// On an Android phone, a sign-in made on the person's computer is what signs this one in. Not Discord's: the session
  /// its code makes stays on the computer, and a phone has a way of its own ([_codeHere]).
  late final bool _fromComputer = NativeClient.current == NativeClient.android && !_s.byCode;

  /// And this waits for it: not where it is signed in already and another workspace is to be added, which comes by itself
  /// as well.
  late final bool _waits = _fromComputer && _n.state != InboxState.ready;

  /// On a phone: the person has no Uplink on a computer, so the steps are shown.
  bool _alone = false;

  /// It came while this waited for it: signed in, or only the passcode is missing (X's).
  void _came() {
    if (!mounted) return;
    if (_n.state == InboxState.ready) return _leave();
    if (!_n.waitsForPasscode || _finishing) return;
    setState(() => _agreed = _finishing = true);
    _look();
  }

  /// The warning agreed to: only then are the steps shown.
  late bool _agreed = _finishing;
  bool _opened = false;

  /// The way in hand: the first one there is here, until the person takes another.
  late _Way _by = _Way.of(_s);

  /// What the service's own page ended with, until it is signed in with.
  PageSignIn? _got;

  /// It was tried, and why not is worth saying: an older error of the network's isn't this sign-in's.
  bool _tried = false;

  /// As it was opened: the window closes with the title it had, not with that of the next sign-in.
  late final String _title = _s.workspaces && _n.state == InboxState.ready ? 'Add a ${_s.name} workspace' : 'Sign in to ${_s.name}';

  void _agree() {
    if (_n.state == InboxState.ready && _s.byCode) return _leave(); // meanwhile, by a sign-in that came synced
    setState(() => _agreed = true);
    if (_by == _Way.code) unawaited(_n.beginCode());
  }

  /// From the code or the page to the browser's steps, or back. The page is a new one each time.
  void _way(_Way by) {
    if (_n.state == InboxState.ready && _s.byCode) return _leave(); // as above
    if (_by == _Way.code && by != _Way.code) _n.endCode();
    setState(() {
      _by = by;
      _got = null;
      _tried = false;
    });
    if (by == _Way.code) unawaited(_n.beginCode());
  }

  /// The page has the sign-in: signed in with at once, or once the passcode it asks for beside is typed (X's).
  void _fromPage(PageSignIn got) {
    setState(() => _got = got);
    if (!_s.passcode) unawaited(_signInFromPage());
  }

  bool get _canFinish => _got != null && !_n.signingIn && (!_s.passcode || _passcodeWhole);

  Future<void> _signInFromPage() async {
    final got = _got;
    if (got == null || !_canFinish) return;
    _tried = true;
    final ok = await _n.signInFromPage(got, passcode: _s.passcode ? _passcode.text.trim() : null);
    if (!mounted) return;
    if (ok) {
      _passcode.clear();
      return _leave();
    }
    setState(() {});
  }

  /// Signed in with the code: said, and the screen leaves.
  void _codeDone() {
    if (!mounted || !_agreed || _by != _Way.code || _n.state != InboxState.ready) return;
    _n.removeListener(_codeDone);
    _leave();
  }

  bool _left = false;
  void _leave() {
    if (_left) return;
    _left = true;
    toast(context, 'Signed in to ${_s.name}${_n.account == null ? '' : ' as ${_n.account}'}');
    SignInWindow.leave(context);
  }

  AccountHelper get _n => widget.network;
  HelperService get _s => _n.service;

  @override
  void dispose() {
    if (_waits) _n.removeListener(_came);
    if (_s.byCode) {
      _n.removeListener(_codeDone);
      // Not while the tree is being taken down: others listen to the network too.
      if (_by == _Way.code) scheduleMicrotask(_n.endCode);
    }
    _pasted.dispose();
    _passcode.dispose();
    super.dispose();
  }

  /// Opens the service's sign-in page in a private window; where none could be opened, the link is copied instead.
  Future<void> _open() async {
    final open = widget.onOpenPrivate ?? (_onComputer ? openPrivately : null);
    final ok = open != null && await open(_s.signInUrl);
    if (!mounted) return;
    setState(() => _opened = true);
    if (!ok) {
      await Clipboard.setData(ClipboardData(text: _s.signInUrl));
      if (mounted) toast(context, 'The link is copied. Open a private window and paste it.');
    }
  }

  bool get _passcodeWhole => RegExp(r'^[0-9]{4}$').hasMatch(_passcode.text.trim());

  // Keyboard submission and the two buttons must check the same fields.
  bool _canSignIn({bool synced = false}) =>
      !_n.signingIn && (synced ? _synced != null : _pasted.text.trim().isNotEmpty) && (!_s.passcode || _passcodeWhole);

  /// Signs in with what was pasted, or ([synced]) with the sign-in the account keeps. Only a pasted one is shared on to
  /// the account's other devices: the other came from there.
  Future<void> _signIn({bool synced = false}) async {
    if (!_canSignIn(synced: synced)) return;
    final kept = synced ? _synced : null, passcode = _s.passcode ? _passcode.text.trim() : null;
    final ok = await (kept == null ? _n.signIn(_pasted.text, passcode: passcode) : _n.signInSynced(kept, passcode: passcode));
    if (ok && kept != null) CurlSync.instance.took(_s.id, kept);
    if (!mounted || !ok) return;
    _pasted.clear();
    _passcode.clear();
    _leave();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: _n,
      builder: (context, _) {
        return SignInWindow(
          network: _n,
          title: _title,
          page: _agreed && _by == _Way.page && _got == null
              ? SignInPageView(name: _s.name, page: _s.page!, needed: _s.needed, taken: _s.taken, onSignedIn: _fromPage, onOtherWay: () => _way(_Way.browser))
              : null,
          children: !_agreed
              ? _warning(t)
              : switch (_by) {
                  _Way.code => [CodeSignInSteps(network: _n, onOtherWay: () => _way(_Way.browser))],
                  _Way.page => _finish(t),
                  _Way.browser => _steps(t),
                },
        );
      },
    );
  }

  /// The service's warning, with the row that agrees to it and one that goes back.
  List<Widget> _warning(Tokens t) => [
        NetworkWarning(more: _by.warning(_s)),
        SizedBox(height: t.space(3)),
        PaneSection(
          children: [
            SettingRow(key: const ValueKey('helper-agree'), icon: _icon(Lucide.shieldCheck), label: 'I understand, sign in to ${_s.name}', onPress: _agree),
            SettingRow(icon: _icon(Lucide.arrowLeft), label: 'Not now', onPress: () => SignInWindow.leave(context)),
          ],
        ),
        // Not Discord's: the session its code makes stays on this computer.
        if (_onComputer && !_s.byCode) ...[
          SizedBox(height: t.space(3)),
          SettingsFootnote(child: Text(_onPhones)),
        ],
      ];

  /// What becomes of the sign-in on the account's phones (CurlSync), said before it is made.
  String get _onPhones => _s.passcode
      ? 'Android phones on your Uplink account get this sign-in too, and ask only for your {name} Chat passcode. It goes to them sealed: only your own devices can open it.'.tf({'name': _s.name})
      : 'Android phones on your Uplink account are signed in to {name} too, with nothing to do there. The sign-in goes to them sealed: only your own devices can open it.'.tf({'name': _s.name});

  /// After the page: the passcode where the service asks for one beside it (X's), the wait while the helper signs in with
  /// what the page ended with, and why it didn't work where it didn't. The page itself is gone by now.
  List<Widget> _finish(Tokens t) {
    final who = {'name': _s.name};
    final error = _tried ? _n.error : null;
    if (_got == null) return const []; // the page is in the window
    if (_n.signingIn) {
      return [
        PaneSection(
          title: 'Signing in…',
          children: [SettingRow(icon: _icon(Lucide.shieldCheck), label: 'Asking {name} for your chats…'.tf(who), disabled: true)],
        ),
      ];
    }
    return [
      if (error != null) ...[
        PaneSection(
          title: 'Not signed in',
          children: [
            SettingRowBox(
              child: Padding(
                padding: EdgeInsets.all(t.space(3)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  AppIcon(Lucide.triangleAlert, size: 20, color: t.danger),
                  SizedBox(width: t.space(3)),
                  Expanded(child: Text(error, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'), height: 1.45))),
                ]),
              ),
            ),
            SettingRow(key: const ValueKey('page-again'), icon: _icon(Lucide.rotateCcw), label: 'Sign in on the page again', onPress: () => _way(_Way.page)),
            SettingRow(key: const ValueKey('page-other-way'), icon: _icon(Lucide.globe), label: 'Use my browser instead', onPress: () => _way(_Way.browser)),
          ],
        ),
        SizedBox(height: t.space(4)),
      ],
      if (_s.passcode)
        PaneSection(
          title: 'Your {name} Chat passcode'.tf(who),
          description: Text('You\'re signed in to {name}. Its messages are locked with a 4-digit passcode, the one {name} asks for on its messages page. Uplink uses it once to open them and doesn\'t keep it. {name} locks them for good after a few wrong ones, so check it on {name} if you\'re not sure.'.tf(who)),
          children: [
            SettingRowBox(
              child: GlacierInput(
                key: const ValueKey('page-passcode'),
                controller: _passcode,
                placeholder: '4 digits'.t,
                ariaLabel: 'Your {name} Chat passcode'.tf(who),
                type: GlacierInputType.password,
                inputMode: TextInputType.number,
                autoCorrect: false,
                autoFocus: true,
                size: GlacierFieldSize.md,
                onChange: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_signInFromPage()),
              ),
            ),
            SettingRow(key: const ValueKey('page-finish'), icon: _icon(Lucide.arrowRight), label: 'Sign in', disabled: !_canFinish, onPress: () => unawaited(_signInFromPage())),
          ],
        ),
    ];
  }

  /// On a phone, after the warning: to sign in on the computer, while this waits.
  List<Widget> _onTheComputer() {
    final who = {'name': _s.name};
    return [
      PaneSection(
        title: _synced == null ? 'Sign in on your computer' : 'Or sign in again on your computer',
        description: Text((_s.passcode
                ? 'Open Uplink on your computer, press Connect and sign in to {name} there. This phone then asks only for your {name} Chat passcode. Both have to be signed in to the same Uplink account.'
                : 'Open Uplink on your computer, press Connect and sign in to {name} there. This phone is then signed in by itself. Both have to be signed in to the same Uplink account.')
            .tf(who)),
        children: [
          if (_waits) SettingRow(key: const ValueKey('helper-waits'), icon: const GhostSpinner(size: 18), label: _n.signingIn ? 'Signing in…' : 'Waiting for your computer…', disabled: true),
          SettingRow(key: const ValueKey('helper-alone'), icon: _icon(Lucide.globe), label: 'I don\'t have Uplink on a computer', onPress: () => setState(() => _alone = true)),
        ],
      ),
    ];
  }

  /// After the warning: the extension's synced sign-in where there is one (else a suggestion to get the extension),
  /// then the three numbered steps. The step to do next has the darker edge.
  List<Widget> _steps(Tokens t) {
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
              // 0: the extension's way, before the numbered steps.
              child: n == 0
                  ? AppIcon(pluginIcon, size: 13, color: current ? t.color('app-paper') : t.color('app-ink-3'))
                  : Text('$n', style: pageText(t, t.fontSize('xs'), weight: 'bold', color: current ? t.color('app-paper') : t.color('app-ink-3'))),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'))),
                SizedBox(height: t.space(1)),
                ...body,
              ]),
            ),
          ]),
        );
    Widget text(String s, {bool small = false}) => Padding(
          padding: EdgeInsets.only(bottom: t.space(2)),
          child: Text(s, style: pageText(t, small ? t.fontSize('xs') : t.fontSize('sm'), color: small ? t.color('app-ink-3') : t.color('app-ink-2'), height: 1.45)),
        );
    Widget button(String label, VoidCallback? onPressed, {bool filled = false, Key? key}) => GlacierPressable(
          key: key,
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

    Widget extensionSuggestion() => Container(
          margin: EdgeInsets.only(bottom: t.space(4)),
          padding: EdgeInsets.all(t.space(4)),
          decoration: BoxDecoration(
            color: t.color('app-paper-2'),
            borderRadius: BorderRadius.circular(t.radius('lg')),
            border: Border.all(color: t.color('app-ink'), width: 1.5),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              AppIcon(pluginIcon, size: 20, color: t.color('app-ink')),
              SizedBox(width: t.space(2)),
              Expanded(child: Text('Easier: the Uplink keys extension', style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink')))),
            ]),
            SizedBox(height: t.space(2)),
            Text(
              'Add our browser extension (Chrome and Edge) and ${_s.name} links itself: sign in once in your browser and every device on your Uplink account is signed in too — no copying a request. The steps below still work if you\'d rather not.',
              style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45),
            ),
            SizedBox(height: t.space(3)),
            button('Get the extension', () => Sms.instance.openLink(_extensionPage), filled: true, key: const ValueKey('helper-extension')),
          ]),
        );

    final pasting = _opened || _pasted.text.isNotEmpty;
    final busy = _n.signingIn;
    // Adding a workspace beside those signed in (lib/inbox/workspaces.dart), its failure is said while the rest stay in.
    final error = _n.state == InboxState.ready && !(_s.workspaces && _n.error != null) ? null : _n.error;
    Widget passcodeField() => Padding(
          padding: EdgeInsets.only(bottom: t.space(3)),
          child: GlacierInput(
            key: const ValueKey('helper-passcode'),
            controller: _passcode,
            placeholder: '${_s.name} Chat passcode (4 digits)',
            ariaLabel: 'Your ${_s.name} Chat passcode',
            type: GlacierInputType.password,
            inputMode: TextInputType.number,
            autoCorrect: false,
            size: GlacierFieldSize.md,
            onChange: (_) => setState(() {}),
          ),
        );
    Widget errorRow() => Padding(
          padding: EdgeInsets.only(top: t.space(3)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: EdgeInsetsDirectional.only(end: t.space(2), top: 2), child: AppIcon(Lucide.triangleAlert, size: 16, color: t.danger)),
            Expanded(child: Text(error!, style: pageText(t, t.fontSize('sm'), color: t.danger, height: 1.4))),
          ]),
        );
    return [
      if (_codeHere(_s))
        Padding(
          padding: EdgeInsets.only(bottom: t.space(4)),
          child: Align(alignment: AlignmentDirectional.centerStart, child: button(_onComputer ? 'Scan a code instead' : 'Approve it in {name} instead'.tf({'name': _s.name}), () => _way(_Way.code), key: const ValueKey('helper-by-code'))),
        ),
      if (_pageHere(_s))
        Padding(
          padding: EdgeInsets.only(bottom: t.space(4)),
          child: Align(alignment: AlignmentDirectional.centerStart, child: button('Sign in on {name}\'s page here instead'.tf({'name': _s.name}), () => _way(_Way.page), key: const ValueKey('helper-by-page'))),
        ),
      // The sign-in the account keeps: one press (X: and its passcode).
      if (_synced != null)
        card(0, 'Use the sign-in you have', [
          text(_s.passcode
              ? 'You\'re signed in to {name} in your browser or on another device. Enter your {name} Chat passcode to finish: {name} uses it to open your encrypted chats, and Uplink doesn\'t keep it.'.tf({'name': _s.name})
              : 'You\'re signed in to {name} in your browser or on another device. Sign in with that here.'.tf({'name': _s.name})),
          if (_s.passcode) passcodeField(),
          button(busy ? 'Asking ${_s.name}…' : 'Sign in', _canSignIn(synced: true) ? () => _signIn(synced: true) : null, filled: true, key: const ValueKey('helper-synced-sign-in')),
          if (error != null) errorRow(),
        ], current: true),
      if (_finishing) ...[
        if (_synced != null) Align(alignment: AlignmentDirectional.centerStart, child: button('Sign in another way'.t, () => setState(() => _finishing = false), key: const ValueKey('helper-another-way'))),
      ] else ...[
      if (_fromComputer && !_alone) ..._onTheComputer() else ...[
      if (_onComputer && _extensionServices.contains(_s.id) && _synced == null) extensionSuggestion(),
      if (!_onComputer)
        text('This needs a computer\'s browser (its developer tools). Do steps 1 and 2 on a computer, then get the copied text to this phone (a note or an email to yourself) and paste it in step 3. Or sign in to ${_s.name} from Uplink on the computer itself.'),
      card(1, 'Sign in to ${_s.name} in a private window', [
        text('Open ${_s.name} in a private (incognito) window and sign in to your account there. A private window keeps the browser from changing the sign-in afterwards.'),
        Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
          if (_onComputer) button('Open in a private window', _open, filled: !pasting),
          button('Copy the link', () async {
            await Clipboard.setData(ClipboardData(text: _s.signInUrl));
            if (!mounted) return;
            toast(context, 'Copied. Paste it in a private window.');
            setState(() => _opened = true);
          }, filled: !_onComputer && !pasting),
        ]),
        SizedBox(height: t.space(2)),
        text('Firefox: Ctrl+Shift+P (Shift+Cmd+P on a Mac). Chrome and Edge: Ctrl+Shift+N (Shift+Cmd+N). Safari: File › New Private Window.', small: true),
      ], current: !pasting),
      card(2, 'Copy the sign-in', [
        text('Once you\'re signed in and see your messages: open the developer tools (F12, or Option+Cmd+I on a Mac), choose Network, and reload the page. Right-click ${_s.copyFrom}, then Copy › Copy as cURL (on Windows, "Copy as cURL (bash)").'),
        text('Safari: turn on Settings › Advanced › Show features for web developers first, then Develop › Show Web Inspector › Network.', small: true),
      ], current: pasting && _pasted.text.isEmpty),
      card(3, 'Paste it here', [
        GlacierInput(
          key: const ValueKey('helper-pasted'),
          controller: _pasted,
          placeholder: "curl '${_s.signInUrl}' …",
          ariaLabel: 'The copied request',
          autoCorrect: false,
          autoCapitalize: TextCapitalization.none,
          size: GlacierFieldSize.md,
          onChange: (_) => setState(() {}),
          onSubmitted: (_) => _signIn(),
        ),
        SizedBox(height: t.space(3)),
        if (_s.passcode) passcodeField(),
        Row(children: [
          button(busy ? 'Asking ${_s.name}…' : 'Sign in', _canSignIn() ? _signIn : null, filled: true, key: const ValueKey('helper-sign-in')),
          SizedBox(width: t.space(3)),
          Expanded(child: Text('Then close the private window. Don\'t sign out in it: that would sign Uplink out too.', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
        ]),
        if (error != null && _synced == null) errorRow(),
      ], current: _pasted.text.isNotEmpty),
      SizedBox(height: t.space(2)),
      SettingsFootnote(child: Text('What you paste is your sign-in. Your other devices on your Uplink account sign in with it too: it goes to them sealed, and only they can open it. Your messages go between this device and {name} only, never through Uplink\'s servers.'.tf({'name': _s.name}))),
      ],
      ],
    ];
  }
}
