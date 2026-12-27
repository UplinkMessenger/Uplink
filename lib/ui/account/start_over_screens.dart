/// Starting over with new keys (docs/security/compromise-recovery.md, section 10; lib/account/recovery.dart): what it does, the
/// device's lock and the password now, new recovery words written down and checked, a new password, then the app starts
/// again as the new keys and a page ticks off what is told. Offered from Settings › Security while [Recovery.on].
library;

import 'dart:async';
import 'dart:math';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../account/account.dart';
import '../../analytics/analytics.dart';
import '../../app_lock/app_lock.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../sms.dart';
import 'account_screens.dart' show RecoveryWordsGrid, RestartScreen, minPassword;
import 'app_lock_ui.dart' show PinPad;
import '../common/common.dart';
import 'computers.dart' show PairButton;
import 'entry_flow.dart';

Widget _icon(LucideIcon icon, {Color? color}) => AppIcon(icon, size: 18, color: color);

/// Settings › Security's row for starting over: offered while [Recovery.on], and, once a start over is made here, where
/// it stands (opening the page that ticks it off). Nothing where neither.
Widget startOverSection(BuildContext context) => ListenableBuilder(
      listenable: Recovery.instance,
      builder: (context, _) {
        final r = Recovery.instance;
        final p = r.progress;
        if (p == null && !Recovery.on) return const SizedBox.shrink();
        return PaneSection(children: [
          if (p != null)
            SettingRow(
              key: const ValueKey('start-over-progress'),
              icon: _icon(p.done ? Lucide.shieldCheck : Lucide.refreshCw),
              label: p.done ? 'You\'ve started over'.t : 'Starting over with new keys'.t,
              hint: Text(startOverLine(p)),
              onPress: () => push(context, (_) => const StartOverProgressScreen()),
            )
          else
            SettingRow(
              key: const ValueKey('start-over'),
              icon: _icon(Lucide.keyRound),
              label: 'I think a device of mine was copied',
              hint: const Tr('Start over with new keys'),
              onPress: () => push(context, (_) => const StartOverScreen()),
            ),
        ]);
      },
    );

/// One line for where [p] stands.
String startOverLine(RecoveryProgress p) {
  if (p.done) return p.contested ? 'Ask your friends to check in person which keys are yours.'.t : 'Anyone with your old keys can\'t use your account any more.'.t;
  if (p.relay == null) return 'Waiting for the relay server'.t;
  return 'Friends told: {n} of {total}'.tf({'n': p.friendsTold, 'total': p.friendsOf ?? '…'});
}

/// The pages of starting over, in the order they are walked.
enum StartOverStep { what, lock, words, check, password, working }

class StartOverScreen extends StatefulWidget implements UsagePage {
  const StartOverScreen({super.key, this.step = StartOverStep.what, this.draft, this.lock});

  /// Where it starts and with which words: for the pictures and tests.
  final StartOverStep step;
  final AccountDraft? draft;
  final AppLock? lock;

  @override
  String get usagePage => 'settings/start-over';

  @override
  State<StartOverScreen> createState() => _StartOverScreenState();
}

class _StartOverScreenState extends State<StartOverScreen> {
  late StartOverStep _step = widget.step;
  EntryFlow? _path;

  Future<core.EntryPageStep?> _event(core.EntryEvent event) async {
    final path = _path ??= EntryFlow(AppState.maybeOf(context));
    // A preview may open directly on a later page. The normal sequence
    // begins at the introduction and only advances with a lock result.
    if (path.step == null) {
      await path.begin(core.EntryPage.startOver);
      if (widget.step != StartOverStep.what) {
        await path.advance(core.EntryEvent.submit);
        await path.advance(widget.step == StartOverStep.lock ? core.EntryEvent.passwordRequired : core.EntryEvent.authenticated);
        if (widget.step.index >= StartOverStep.check.index) await path.advance(core.EntryEvent.submit);
        if (widget.step.index >= StartOverStep.password.index) await path.advance(core.EntryEvent.submit);
      }
    }
    return path.advance(event);
  }

  Future<void> _advance(core.EntryEvent event) async {
    final step = await _event(event);
    if (!mounted || step == null) return;
    _pin = step.page == core.EntryPage.checkPin;
    switch (step.page) {
      case core.EntryPage.checkPin:
      case core.EntryPage.checkPassword:
        _go(StartOverStep.lock);
      case core.EntryPage.writeWords:
        _go(StartOverStep.words);
      case core.EntryPage.checkWords:
        _go(StartOverStep.check);
      case core.EntryPage.newPassword:
        _go(StartOverStep.password);
      default:
        break;
    }
  }

  late final AccountDraft _draft = widget.draft ?? Account.instance.draft();
  final _now = TextEditingController();
  final _password = TextEditingController();
  final _again = TextEditingController();
  late final List<int> _asked = core.entryAskWords(List.generate(12, (i) => i)..shuffle(Random()));
  late final _three = [for (var i = 0; i < 3; i++) TextEditingController()];
  String? _problem;
  bool _busy = false;
  // The app's PIN asked on the lock page, where the app's lock is set and no fingerprint or face passed.
  bool _pin = false;

  AppLock? get _lock => widget.lock ?? (Sms.browser ? null : AppLock.instance);

  @override
  void dispose() {
    _path?.close();
    for (final c in [_now, _password, _again, ..._three]) {
      c.dispose();
    }
    super.dispose();
  }

  void _go(StartOverStep to) => setState(() {
        _problem = null;
        _step = to;
      });

  /// From what it does to the lock: the fingerprint or face (the app lock's, or the device's where no app lock is
  /// set), else the app's PIN, then the password now where one is set.
  Future<void> _start() async {
    if (_busy || _step != StartOverStep.what) return;
    final why = Recovery.instance.whyNot;
    if (why != null) return setState(() => _problem = why.t);
    final lock = _lock;
    setState(() => _busy = true);
    try {
      if ((await _event(core.EntryEvent.submit))?.action != core.EntryAction.authenticate || !mounted) return;
      final available = await lock?.askCanBiometric() ?? false;
      if (!mounted) return;
      String prompt([bool? answer]) => core.lockPrompt(
        replacing: true, hasPin: lock?.isSet ?? false, biometric: lock?.biometric ?? false,
        available: available, answer: answer, noPassword: Account.instance.noPasswordYet,
      );
      var next = prompt();
      if (next == 'biometric') next = prompt(await lock!.askBiometric('Start over with new keys'.t));
      if (!mounted) return;
      await _advance(switch (next) {
        'continue' => core.EntryEvent.authenticated,
        'pin' => core.EntryEvent.pinRequired,
        'password' => core.EntryEvent.passwordRequired,
        _ => core.EntryEvent.failed,
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkPin(String pin) async {
    if (_busy || !_pin) return;
    setState(() => _busy = true);
    try {
      if ((await _event(core.EntryEvent.submit))?.action != core.EntryAction.checkPin || !mounted) return;
      final accepted = await _lock!.check(pin);
      if (!mounted) return;
      if (accepted) {
        await _advance(Account.instance.noPasswordYet ? core.EntryEvent.authenticated : core.EntryEvent.passwordRequired);
      } else {
        await _event(core.EntryEvent.failed);
        if (!mounted) return;
        setState(() => _problem = 'That PIN isn\'t right.'.t);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkPassword() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if ((await _event(core.EntryEvent.submit))?.action != core.EntryAction.checkPassword || !mounted) return;
      await Account.instance.keysWith(_now.text);
      if (mounted) await _advance(core.EntryEvent.authenticated);
    } on AccountError catch (e) {
      await _path?.advance(core.EntryEvent.failed);
      if (mounted) setState(() => _problem = e.message.t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _checked => core.entryWordsMatch(
    draft: _draft.words, positions: _asked, answers: [for (final field in _three) field.text], typed: true,
  );

  Future<void> _make() async {
    if (_step != StartOverStep.password) return;
    final problem = core.entryPassword(_password.text, _again.text);
    if (problem == 'short') return setState(() => _problem = 'A password is at least {n} characters.'.tf({'n': minPassword}));
    if (problem == 'different') return setState(() => _problem = 'The two passwords are not the same.'.t);
    if (_busy) return;
    _busy = true;
    final ask = await _event(core.EntryEvent.submit);
    _busy = false;
    if (!mounted || ask?.action != core.EntryAction.replace) return;
    _go(StartOverStep.working);
    try {
      final again = await Recovery.instance.begin(_draft, _password.text);
      if (!mounted || again) return;
      if ((await _event(core.EntryEvent.restart))?.page == core.EntryPage.restart && mounted) await push<void>(context, (_) => const RestartScreen());
    } catch (e) {
      // Begun, and stopped on the way (the relay out of reach): it goes on by itself, so where it stands is shown, not
      // that nothing has changed, and not a button that would be refused.
      if (!mounted) return;
      final step = await _event(Recovery.instance.underway ? core.EntryEvent.underway : core.EntryEvent.failed);
      if (!mounted || step == null) return;
      if (step.page == core.EntryPage.progress) {
        final pages = Navigator.of(context);
        pages.pop();
        unawaited(pushOn<void>(pages, context, (_) => const StartOverProgressScreen()));
        return;
      }
      if (mounted) {
        setState(() {
          _step = StartOverStep.password;
          _problem = e is AccountError ? e.message.t : 'Your new keys couldn\'t be made just now. Nothing has changed. Try again.'.t;
        });
      }
    }
  }

  Widget _field(TextEditingController c, String label, {bool secret = false, String? autofill, ValueChanged<String>? onSubmitted}) => SettingRowBox(
        child: GlacierInput(
          controller: c,
          placeholder: label,
          ariaLabel: label,
          type: secret ? GlacierInputType.password : GlacierInputType.text,
          autoCorrect: false,
          autoCapitalize: TextCapitalization.none,
          autoComplete: autofill,
          size: GlacierFieldSize.md,
          onSubmitted: onSubmitted,
        ),
      );

  Widget _problemText(BuildContext context) => _problem == null ? const SizedBox.shrink() : Text(_problem!, style: TextStyle(color: context.tokens.danger));

  @override
  Widget build(BuildContext context) => UsageScreen('settings/start-over/${_step.name}', child: _page(context));

  Widget _page(BuildContext context) {
    final t = context.tokens;
    Widget gap([int n = 6]) => SizedBox(height: t.space(n));
    Widget page(String title, List<Widget> children) => GhostPage(
          title: title,
          body: SettingsPaneScope(
            finder: SettingsFinder(),
            child: ListView(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: children,
            ),
          ),
        );
    switch (_step) {
      case StartOverStep.what:
        final points = [
          'You\'ll get new recovery words and choose a new password.'.t,
          'Your friends and circles move to your new keys. They\'ll see that you started over, and should compare a safety number with you.'.t,
          'Your other devices are signed out. Sign in on them again with your new words.'.t,
          'Your computer will need to be paired again.'.t,
          'Your files in My files are copied to the new keys.'.t,
        ];
        return page('Start over with new keys'.t, [
          PaneSection(
            title: 'Start over with new keys',
            description: const Tr('If someone may have copied this phone or another device of yours, new keys shut them out of your account from now on. They can still read what they already copied.'),
            footer: _problemText(context),
            children: [
              for (final p in points) SettingRow(icon: _icon(Lucide.check), label: p),
            ],
          ),
          gap(),
          SettingsCallout(icon: _icon(Lucide.triangleAlert), child: const Tr('Do this on a device you trust. If this device may be the one that was copied, reset it first.')),
          gap(8),
          PairButton(key: const ValueKey('start-over-go'), label: 'Start over', icon: Lucide.arrowRight, onPressed: _busy ? null : _start),
          gap(2),
          PairButton(label: 'Not now', icon: Lucide.x, quiet: true, onPressed: () => Navigator.of(context).pop()),
        ]);
      case StartOverStep.lock:
        return page('Start over with new keys'.t, [
          if (_pin)
            PaneSection(
              title: 'Your app\'s PIN',
              footer: _problemText(context),
              children: [Padding(padding: EdgeInsets.all(t.space(3)), child: PinPad(enabled: !_busy, submitLabel: 'Next'.t, submitIcon: Lucide.arrowRight, onSubmit: _checkPin))],
            )
          else ...[
            PaneSection(
              title: 'Your password now',
              description: const Tr('So nobody holding this device unlocked for a moment can start over for you.'),
              footer: _problemText(context),
              children: [_field(_now, 'Password'.t, secret: true, autofill: 'current-password', onSubmitted: (_) => _checkPassword())],
            ),
            gap(8),
            PairButton(label: 'Next', icon: Lucide.arrowRight, onPressed: _busy ? null : _checkPassword),
          ],
        ]);
      case StartOverStep.words:
        return page('Your new recovery words'.t, [
          PaneSection(
            title: 'Write these down',
            description: const Tr('Your old words stop working once you\'ve started over. These 12 are your account from now on: with them you can sign in without your password.'),
            children: [Padding(padding: EdgeInsets.all(t.space(3)), child: RecoveryWordsGrid(words: _draft.words))],
          ),
          gap(8),
          PairButton(key: const ValueKey('start-over-written'), label: 'I\'ve written them down', icon: Lucide.arrowRight, onPressed: () => _advance(core.EntryEvent.submit)),
        ]);
      case StartOverStep.check:
        return page('Check your words'.t, [
          PaneSection(
            title: 'Type three of them',
            footer: _problemText(context),
            children: [for (var i = 0; i < 3; i++) _field(_three[i], 'Word {n}'.tf({'n': _asked[i] + 1}))],
          ),
          gap(3),
          PaneSection(children: [SettingRow(icon: _icon(Lucide.rotateCcw), label: 'See the words again', onPress: () => _advance(core.EntryEvent.back))]),
          gap(8),
          PairButton(
            label: 'Next',
            icon: Lucide.arrowRight,
            onPressed: () => _checked ? _advance(core.EntryEvent.submit) : setState(() => _problem = 'Those aren\'t the words in those places. Look at what you wrote down.'.t),
          ),
        ]);
      case StartOverStep.password:
        return page('Choose a new password'.t, [
          PaneSection(
            title: 'Choose a new password',
            description: const Tr('Your old password may have been read on the copied device, so a new one is needed. It seals your new backup.'),
            footer: _problem == null ? Text('At least {n} characters.'.tf({'n': minPassword})) : _problemText(context),
            children: [
              _field(_password, 'New password'.t, secret: true, autofill: 'new-password'),
              _field(_again, 'The same again'.t, secret: true, autofill: 'new-password', onSubmitted: (_) => _make()),
            ],
          ),
          gap(8),
          PairButton(key: const ValueKey('start-over-make'), label: 'Make my new keys', icon: Lucide.keyRound, onPressed: _make),
        ]);
      case StartOverStep.working:
        return page('Start over with new keys'.t, [
          gap(10),
          Center(child: Tr('Making your new keys…', style: pageText(t, t.fontSize('lg'), weight: 'medium', color: t.color('app-ink')))),
          gap(2),
          Center(child: Tr('Uplink starts again as your new keys, then tells your friends and circles.', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
        ]);
    }
  }
}

/// While a start over goes on, and once it is done: what is told, ticked off as it is (section 10, pages 5 and 6).
/// Leaving is fine: it goes on, and Settings › Security shows where it is.
class StartOverProgressScreen extends StatelessWidget implements UsagePage {
  const StartOverProgressScreen({super.key});

  @override
  String get usagePage => 'settings/start-over/progress';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return UsageScreen(
      usagePage,
      child: ListenableBuilder(
        listenable: Recovery.instance,
        builder: (context, _) {
          final p = Recovery.instance.progress;
          Widget tick(String label, bool done, {Key? key}) => SettingRow(
                key: key,
                icon: _icon(done ? Lucide.circleCheck : Lucide.circle, color: done ? context.tokens.online : null),
                label: label,
              );
          final rows = p == null
              ? const <Widget>[]
              : [
                  tick('New keys made'.t, p.switched),
                  tick('Your relay knows'.t, p.relay != null),
                  tick('Friends told: {n} of {total}'.tf({'n': p.friendsTold, 'total': p.friendsOf ?? '…'}), p.friendsOf != null && p.friendsTold >= p.friendsOf!, key: const ValueKey('start-over-friends')),
                  tick('Circles: {n} of {total}'.tf({'n': p.circlesTold, 'total': p.circlesOf ?? '…'}), p.circlesOf != null && p.circlesTold >= p.circlesOf!),
                  tick('Paired computers forgotten'.t, p.computers),
                  tick('Files copied: {n} of {total}'.tf({'n': p.filesCopied, 'total': p.filesOf ?? '…'}), p.driveDone),
                ];
          return GhostPage(
            title: (p?.done ?? false) ? 'You\'ve started over'.t : 'Starting over with new keys'.t,
            body: ListView(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
              children: [
                if (p != null && p.done)
                  PaneSection(
                    title: 'You\'ve started over',
                    description: Text(p.contested
                        ? 'Your keys were also moved to other new keys, from a device that isn\'t yours. Ask your friends to check in person which keys are yours.'.t
                        : 'Anyone with your old keys can\'t use your account any more. Compare safety numbers with the people you talk to most.'.t),
                    footer: const Tr('Files in circles\' Files spaces stay on the circles\' keys until each circle gets new ones.'),
                    children: rows,
                  )
                else
                  PaneSection(
                    title: 'Starting over with new keys',
                    description: Text(p != null && p.contested
                        ? 'Your keys were already moved to other new keys, from a device that isn\'t yours. Your move goes ahead: friends will see two new keys and should check with you in person.'.t
                        : 'You can leave this page: it goes on, and friends and circles still to be told are told as they come online.'.t),
                    children: rows,
                  ),
                if (p != null && p.done) ...[
                  SizedBox(height: t.space(8)),
                  PairButton(
                    label: 'Done',
                    icon: Lucide.check,
                    onPressed: () {
                      unawaited(Recovery.instance.dismiss());
                      Navigator.of(context).pop();
                    },
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
