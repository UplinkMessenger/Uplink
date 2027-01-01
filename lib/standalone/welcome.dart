import 'dart:async';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../account/account.dart';
import '../analytics/analytics.dart';
import '../app_state.dart';
import '../art/app_icon.dart';
import '../circles/circles.dart';
import '../friends/add_link.dart';
import '../friends/pending_add_link.dart';
import '../kit/settings_kit.dart';
import '../me/me.dart';
import '../sms.dart' show Sms;
import '../store_build.dart';
import '../ui/account/account_screens.dart';
import '../ui/account/entry_flow.dart';
import '../ui/common/common.dart' show openDocs, toast;
import '../ui/account/computers.dart' show PairButton;
import '../ui/account/desk_setup.dart' show DeskSetup;
import '../ui/orbit/orbit_scene.dart';
import '../ui/people/referral_page.dart' show referralErrorWords;
import '../ui/inbox/signal_entry.dart';
import '../ui/people/your_callsign.dart';
import '../ui/wallet/stardust_pass.dart';
import '../ui/account/secure_reminder.dart' show startSecureReminder;
import '../kit/semantic_colors.dart';
import 'standalone.dart' show StandaloneCalls;
import '../l10n/words.dart';

/// The first thing a device of its own shows (lib/standalone). Since 2026-11-20 it asks for two things only: the
/// username, which is how anyone reaches someone here, claimed on the
/// relay server's directory (it keeps only the username's hash and this device's public key), and a password, which
/// makes the Uplink account at the same moment (lib/account), so the username can be signed in to on another device.
/// The recovery words came after, to write down and check, until 2026-12-12: the account is made and the
/// app opens, and the conversations list reminds to back the words up or set a password (lib/ui/account/secure_reminder.dart).
///
/// Since 2026-11-30 a device asks for the username alone; the seed phrase step itself gone since 2026-12-12, above):
/// the name shown is the username until it is changed in Settings › Me,
/// and the account is made with no password typed (Account.createWithoutPassword), one being set later in Settings ›
/// Me. A page in a browser still asks for a password: it keeps no recovery words, so the password is what brings the
/// account back to it ([askPassword]).
///
/// The username is claimed first, then the account is made with this install's own identity ("bound"): made the
/// other way round, a fresh install would take the words' identity and have to start again before it had a username.
///
/// Where the device has just deleted everything of an account (lib/account/account.dart: signed out with everything,
/// or removed from another device), or a browser found what it kept couldn't be opened, it says so here
/// ([welcomeNote]) until an account is made or signed in to.
class StandaloneWelcome extends StatefulWidget {
  const StandaloneWelcome({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<StandaloneWelcome> createState() => _StandaloneWelcomeState();
}

/// What the welcome says for the note a device started again with (StandaloneCalls.noteKey); null for none.
String? welcomeNote(String note) {
  final here = Sms.browser ? 'browser' : 'device';
  return switch (note) {
    'removed' => 'This $here was removed from your account from another device, so everything of the account on it was deleted. Sign in again, or start afresh.',
    'signed-out' => 'You\'re signed out, and everything of your account was deleted from this $here.',
    // Settings › Me › Delete your account (Account.deleteAccount).
    'deleted' => 'Your account was deleted, from Uplink\'s server and from this $here.',
    'lost' => 'What this browser kept for Uplink couldn\'t be opened, so it was cleared. Sign in again with your username and password.',
    _ => null,
  };
}

/// Whether the first page asks for a password as well as the username: only in a browser, which keeps no recovery
/// words (Account.keepsWords) and so needs one to open the account again.
bool get askPassword => core.entryAskPassword(Sms.browser);

/// Sends the friend's invite code typed at sign-up (services/relay/lib/referrals.dart takes one from an account with a
/// username, in its first week), once the
/// username is had. Answers what to say: null where nothing was typed, else whether it was taken or why not. Never
/// stops the sign-up: a code refused or not sent can still be entered on the Invite friends page that first week.
Future<({bool ok, String words})?> sendSignupReferral(String typed, Future<Map<String, dynamic>> Function(String code) claim) =>
    _sendReferral(core.signupCode(typed, false), claim);

Future<({bool ok, String words})?> _sendReferral(core.SignupCode? plan, Future<Map<String, dynamic>> Function(String code) claim) async {
  if (plan == null) return null;
  final later = 'You can enter it on the Invite friends page in your first week.'.t;
  Map<String, dynamic>? answer;
  try {
    answer = await claim(plan.code).timeout(Duration(milliseconds: plan.timeoutMs));
  } catch (_) {
    // A failed claim still allows the person to make an account.
  }
  final result = core.signupResult(off: answer?['off'] == true, claimed: answer?['claimed'] == true, failed: answer == null);
  return switch (result) {
    core.SignupResult.disabled => (ok: false, words: 'Inviting friends for Stardust isn’t available on this relay.'.t),
    core.SignupResult.accepted => (ok: true, words: 'Your friend\'s code is in.'.t),
    core.SignupResult.refused => (ok: false, words: '${referralErrorWords(answer?['err'] is String ? answer!['err'] as String : null)} $later'),
    core.SignupResult.unavailable => (ok: false, words: '${'Your friend\'s code couldn\'t be sent just now.'.t} $later'),
  };
}

class _StandaloneWelcomeState extends State<StandaloneWelcome> {
  final _username = TextEditingController();
  final _password = TextEditingController();

  /// A friend's invite code, where one sent them here: optional.
  final _referral = TextEditingController();
  bool _showReferral = false;
  String? _pass;
  bool _signingIn = false;

  /// What is wrong with what was typed, or why the username could not be had; and what is being done now, in
  /// words, while something is.
  String? _problem;
  String? _busy;
  int _attempts = 0;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    // The directory is the relay server's: dialled now, so it is answering by the time a username is typed.
    Me.instance.wake();
    if (StoreBuild.on) return;
    PendingAddLink.link.addListener(_inviteArrived);
    _inviteArrived();
    unawaited(PendingAddLink.prepare(fresh: Circles.instance.all.isEmpty));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A computer that starts here is set up next, whether an account is made or signed in to.
    DeskSetup.expect(AppState.of(context));
  }

  void _inviteArrived() {
    final link = PendingAddLink.link.value;
    final code = PendingAddLink.localCode(link);
    if (!mounted || _busy != null || _showReferral) return;
    setState(() {
      _pass = code == null ? null : link;
      _referral.text = code ?? '';
    });
  }

  @override
  void dispose() {
    PendingAddLink.link.removeListener(_inviteArrived);
    if (_attempts > 0 && !_completed && _busy == null) {
      Analytics.instance.capture(UsageEvent.signupExited, {'attempts': _attempts});
    }
    _username.dispose();
    _password.dispose();
    _referral.dispose();
    super.dispose();
  }

  /// Claims the username, then makes the account; its recovery words are not shown (lib/ui/account/secure_reminder.dart
  /// reminds of them later). A username that cannot be had stops here; an account that cannot be made does not, and
  /// the welcome is done all the same.
  Future<void> _go() async {
    if (_busy != null) return;
    Analytics.instance.capture(UsageEvent.signupSubmitted, {'attempt': ++_attempts});
    final password = _password.text;
    final attempt = core.entrySignup((
      typed: _username.text,
      passwordUnits: password.length,
      referral: _referral.text,
      browser: Sms.browser,
      store: StoreBuild.on,
    ));
    final want = attempt.username;
    if (want == null) {
      Analytics.instance.capture(UsageEvent.signupStopped, {'at': 'username', 'reason': 'not_a_username'});
      return setState(() => _problem = 'A username is 3 to 20 letters, numbers, dots or underscores.');
    }
    if (attempt.shortPassword) {
      Analytics.instance.capture(UsageEvent.signupStopped, {'at': 'password', 'reason': 'too_short'});
      return setState(() => _problem = 'A password is at least $minPassword characters.');
    }
    Analytics.instance.capture(UsageEvent.signupTried);
    setState(() {
      _busy = 'Checking…';
      _problem = null;
    });
    final app = AppState.of(context);
    // Claiming the username can replace this widget before creation finishes.
    final navigator = Navigator.of(context, rootNavigator: true);
    final flow = EntryFlow(app);
    try {
      await flow.begin(core.EntryPage.welcome, referral: attempt.code != null, password: attempt.password);
      if ((await flow.advance(core.EntryEvent.submit))?.action != core.EntryAction.claim) {
        if (mounted) setState(() => _busy = null);
        flow.close();
        return;
      }
      await Me.instance.claimUsername(want);
      if (core.entryClaimedName(want, Me.instance.displayName) case final name?) {
        Me.instance.setProfile(displayName: name);
      }
    } catch (e) {
      flow.close();
      Analytics.instance.capture(UsageEvent.signupStopped, {'at': 'username_claim', 'reason': e is MeError ? 'refused' : 'failed'});
      if (mounted) setState(() => _problem = e is MeError ? e.message : '$e');
      if (mounted) setState(() => _busy = null);
      return;
    }
    // The app may open under this from here on. Its set-up waits for the account and the callsign.
    DeskSetup.hold();
    try {
      await _account(app, navigator, attempt, password, flow);
    } finally {
      flow.close();
      DeskSetup.release();
    }
  }

  /// Once the username is this device's, finish the signup even if the claim already replaced the page.
  Future<void> _account(AppState app, NavigatorState navigator, core.WelcomeAttempt attempt, String password, EntryFlow flow) async {
    var next = await flow.advance(core.EntryEvent.claimed);
    if (next?.action == core.EntryAction.refer) {
      if (mounted) setState(() => _busy = 'Adding your friend\'s code…'.t);
      final said = await _sendReferral(attempt.code, Me.instance.claimReferral);
      final reply = core.entryReferral(said?.ok, attempt.code?.accepted);
      if (reply.accepted case final code?) PendingAddLink.acceptedCode = code;
      Analytics.instance.capture(UsageEvent.onboardingStep, {'step': 'referral', 'choice': said == null ? 'none' : (said.ok ? 'added' : 'refused')});
      if (said != null && mounted) toast(context, said.words);
      next = await flow.advance(reply.event);
    }
    // A different entry session may have superseded this one while the relay was answering.
    if (next?.action != core.EntryAction.make) {
      if (mounted) setState(() => _busy = null);
      return;
    }
    var made = true;
    try {
      if (mounted) setState(() => _busy = 'Creating your account…');
      final draft = Account.instance.draft();
      attempt.password ? await Account.instance.create(draft, password) : await Account.instance.createWithoutPassword(draft);
      // No recovery words step: made with no password, the list reminds in 15 days to back them up or set one.
      next = await flow.advance(core.EntryEvent.created);
      if (next?.action == core.EntryAction.remind) startSecureReminder(app);
    } catch (e) {
      // The username is this device's already. The account is made from Settings › Me; or, where it was made and this
      // device couldn't be added to it (Account.create says so), signed in to there.
      made = false;
      await flow.advance(core.EntryEvent.failed).catchError((_) => null);
      Analytics.instance.capture(UsageEvent.signupStopped, {'at': 'account', 'reason': e is AccountError ? 'refused' : 'failed'});
      if (mounted) toast(context, e is AccountError ? e.message : 'Your account couldn\'t be made just now. Make it from Settings › Me.');
    }
    _completed = true;
    Analytics.instance.capture(UsageEvent.signupDone, {'account': made, 'attempts': _attempts});
    // The claim may already have moved the app past the welcome page.
    if (mounted) widget.onDone();
    // A failed creation leaves no account whose session we can query.
    if (!made) return;
    if (core.entryCallsign((
      made: made,
      ended: Account.instance.stopped,
      signedIn: Account.instance.signedIn,
      username: Me.instance.username,
      claimed: attempt.username!,
    ))) {
      await showYourCallsign(navigator, welcome: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final login = _signingIn ? SignInScreen(fromWelcome: true, onSignUp: () => setState(() => _signingIn = false)) : null;
    return OrbitEntryTheme(
      builder: (context) => OrbitScene(
        welcome: true,
        child: UsageScreen(login?.usagePage ?? 'welcome', child: login ?? _page(context)),
      ),
    );
  }

  Widget _page(BuildContext context) {
    final t = context.tokens;
    final me = Me.instance;
    final busy = _busy;
    final password = askPassword;
    final note = welcomeNote(AppState.maybeOf(context)?.choice(StandaloneCalls.noteKey, '') ?? '');
    return SignalEntry(
      compact: _pass != null,
      title: 'Choose a username'.t,
      action: Account.instance.signedIn ? null : SignalLink(
        key: const ValueKey('welcome-sign-in'),
        label: 'Sign in'.t,
        overSky: true,
        onPressed: busy != null ? null : () => setState(() => _signingIn = true),
      ),
      primary: ListenableBuilder(
        listenable: me,
        builder: (context, _) => PairButton(
          key: const ValueKey('welcome-continue'),
          label: busy ?? (me.ready ? 'Create account'.t : 'Connecting…'.t),
          icon: Lucide.arrowRight,
          onPressed: busy != null || !me.ready ? null : _go,
        ),
      ),
      footer: [
        // What is agreed to by making an account, in the App Store build (App Review 1.2: an app where people
        // write to each other has terms that allow nothing objectionable and no abuse, agreed to before joining).
        if (StoreBuild.on) ...[
          SizedBox(height: t.space(4)),
          Text('By continuing you agree to Uplink\'s terms of use, which allow no objectionable content and no abuse of anyone, and to its privacy policy.'.t, key: const ValueKey('welcome-terms'), style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
          SizedBox(height: t.space(2)),
          Wrap(spacing: t.space(4), children: [
            _DocLink('Terms of use', () => openDocs('terms')),
            _DocLink('Privacy policy', () => openDocs('privacy')),
          ]),
        ],
      ],
      children: [
        SizedBox(height: t.space(2)),
        Text(password ? 'Set a password to sign in again.'.t : 'Friends can reach you by this name.'.t,
            style: pageText(t, t.fontSize('md'), color: t.color('app-ink-2'), height: 1.45)),
        if (note != null) ...[
          SizedBox(height: t.space(4)),
          SettingsCallout(key: const ValueKey('welcome-note'), icon: const AppIcon(Lucide.info, size: 18), child: Text(note)),
        ],
        SizedBox(height: t.space(5)),
        EntryField(
          key: const ValueKey('welcome-username'),
          usernameEntry: UsernameEntry.register,
          controller: _username,
          label: 'Username'.t,
          icon: Lucide.atSign,
          autofill: 'username',
          next: password,
          disabled: busy != null,
          onSubmitted: password ? null : (_) => _go(),
        ),
        if (password) ...[
          SizedBox(height: t.space(3)),
          EntryField(
            key: const ValueKey('welcome-password'),
            controller: _password,
            label: 'Password'.t,
            icon: Lucide.lock,
            type: GlacierInputType.password,
            autofill: 'new-password',
            disabled: busy != null,
            onSubmitted: (_) => _go(),
          ),
        ],
        if (_problem != null) ...[
          SizedBox(height: t.space(2)),
          Semantics(liveRegion: true, child: Text(_problem!, style: pageText(t, t.fontSize('sm'), color: t.danger))),
        ],
        SizedBox(height: t.space(2)),
        if (!StoreBuild.on && _pass != null) ...[
          StardustPass(
            key: const ValueKey('welcome-pass'),
            compact: true,
            arrives: true,
            headline: 'Invited by @{name}'.tf({'name': addLinkUsername(_pass)!}),
            detail: addLinkRelay(_pass) == null
                ? 'New accounts get 1,000 locked Stardust. Your friend earns Stardust too.'.t
                : 'Using this invite rewards your friend with Stardust.'.t,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SignalLink(
              key: const ValueKey('welcome-edit-pass'),
              label: 'Change or remove {code}'.tf({'code': _referral.text}),
              onPressed: busy != null ? null : () {
                PendingAddLink.take();
                setState(() {
                  _pass = null;
                  _showReferral = true;
                  _referral.clear();
                });
              },
            ),
          ),
        ] else if (!StoreBuild.on && !_showReferral)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SignalLink(
              key: const ValueKey('welcome-add-referral'),
              label: 'Add invite code'.t,
              add: true,
              onPressed: busy != null ? null : () => setState(() => _showReferral = true),
            ),
          )
        else if (!StoreBuild.on) ...[
          SizedBox(height: t.space(1)),
          EntryField(
            key: const ValueKey('welcome-referral'),
            controller: _referral,
            label: "Friend's invite code".t,
            icon: Lucide.ticket,
            capitalization: TextCapitalization.characters,
            disabled: busy != null,
            autofocus: true,
            onSubmitted: (_) => _go(),
          ),
          SizedBox(height: t.space(2)),
          Text('Optional. If a friend invited you, their code thanks them with Stardust.'.t, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.4)),
        ],
        SizedBox(height: t.space(3)),
      ],
    );
  }
}

/// A page of the docs, opened in the browser: the welcome's terms and privacy policy.
class _DocLink extends StatelessWidget {
  const _DocLink(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      link: true,
      label: label.t,
      excludeSemantics: true,
      child: HoverTarget(child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: t.space(1)),
          child: Text(label.t, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-accent'), height: 1.3)),
        ),
      )),
    );
  }
}
