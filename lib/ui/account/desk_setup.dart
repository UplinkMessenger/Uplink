/// Setting up a new computer: a window over the app, once, after the username is had (lib/standalone/welcome.dart).
///
/// Its steps stand at the left as Settings' sections do, each with what it is set to now: the language, the other apps
/// whose chats come in, the look, security and notifications. Every one of them is already set to something, so it can
/// be left at any step (Not now), and all of it is in Settings afterwards. Each choice is the app's own setting, made
/// the moment it is pressed: there is nothing here to save.
///
/// **Your other chats** only picks for now. The signing in is a part of its own ([DeskSetup.signIn]); until it is there,
/// picking any opens Settings › Connections once this is done with, where each app signs in as it does today.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../account/account.dart';
import '../../analytics/analytics.dart';
import '../../app_lock/app_lock.dart';
import '../../app_state.dart';
import '../../appearance/backgrounds.dart' show lookCorner;
import '../../art/app_icon.dart';
import '../../inbox/inbox.dart';
import '../../kit/graphite.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../../net/net.dart' show Net;
import '../../net/tunnel/tunnel.dart';
import '../../sms.dart';
import '../../voice/channels.dart' show Voice;
import 'desk_setup_steps.dart';
import '../motion/motion.dart';
import '../shell/window_chrome.dart' show MacChrome;

/// When it comes up, and what the rest of the app hands to it.
abstract final class DeskSetup {
  /// Where it stands with this computer: nothing (one that was here before this was made, never asked), 'due' from the
  /// welcome on, 'done' once it was gone through or passed by.
  static const pref = 'desk_setup';

  /// Signs in to the network whose tile was pressed: the one thing a press does, and nothing is started without one.
  /// It may open a window of its own over this one, which stays as it is under it. The tile turns until the future is
  /// done and then says what is true of the network ([setupConnected]), whatever came of it. Null until there is one:
  /// a press only picks. An Android phone's texts are no network, and are only ever picked.
  static Future<void> Function(BuildContext context, InboxNetwork network)? signIn;

  static Completer<void>? _held;

  /// The welcome is on a computer that has never been asked.
  static void expect(AppState app) {
    final step = core.entrySetup((
      kept: app.choice(pref, ''),
      computer: Sms.computer,
      browser: Sms.browser,
      named: false,
      ended: false,
      locked: false,
      inCall: false,
      current: false,
    ));
    if (step == 'due') app.keep(pref, step);
  }

  /// Not while the account is being made, nor over the callsign that follows it ([release]).
  static void hold() => _held ??= Completer<void>();
  static void release() {
    _held?.complete();
    _held = null;
  }

  /// Once the welcome is done with this device's new account: at once where it isn't making one.
  static Future<void> afterWelcome() => _held?.future ?? Future<void>.value();

  static bool due(AppState app) => app.choice(pref, '') == 'due';

  /// Brings it up over the page [context] is on where it is due and nothing else is there, and answers the apps picked
  /// that still are to be signed in to. Left for the next start where something else has the window.
  static Future<Set<String>> showIfDue(BuildContext context) async {
    final app = AppState.of(context);
    if (!due(app)) return const {};
    final step = core.entrySetup((
      kept: app.choice(pref, ''),
      computer: Sms.computer,
      browser: Sms.browser,
      named: Me.instance.username != null,
      ended: Account.instance.ended,
      locked: AppLock.instance.locked,
      inCall: Voice.instance.session != null,
      current: ModalRoute.of(context)?.isCurrent == true,
    ));
    if (step != 'show') return const {};
    return showDeskSetup(context);
  }
}

/// The window itself, over everything, until it is finished or passed by.
Future<Set<String>> showDeskSetup(BuildContext context, {SetupStep start = SetupStep.language}) async {
  final app = AppState.of(context);
  // The title strip keeps its buttons out of the way, as over the rest of signing up.
  MacChrome.onboarding.value++;
  try {
    final picked = await Navigator.of(context, rootNavigator: true).push(setupRoute<Set<String>>(context, 'desk-setup', (_) => DeskSetupWindow(start: start)));
    return picked ?? const {};
  } finally {
    MacChrome.onboarding.value--;
    app.set(DeskSetup.pref, 'done');
  }
}

/// A window over the app, which stays in sight round it. [dismissible]: a press outside closes it.
Route<T> setupRoute<T>(BuildContext context, String name, WidgetBuilder window, {bool dismissible = false}) {
  final still = Pace.still(context);
  return PageRouteBuilder<T>(
    settings: RouteSettings(name: name),
    opaque: false,
    barrierColor: context.tokens.sheetScrim,
    barrierDismissible: dismissible,
    barrierLabel: dismissible ? 'Close'.t : null,
    transitionDuration: still ? Duration.zero : const Duration(milliseconds: Pace.medium),
    reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 160),
    pageBuilder: (context, _, _) => window(context),
    transitionsBuilder: (context, animation, _, child) => FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: animation.drive(Tween(begin: const Offset(0, .012), end: Offset.zero).chain(CurveTween(curve: Pace.arrive))),
        child: child,
      ),
    ),
  );
}

/// The window's own body: its ground, corners and shadow, in the middle of the app and no larger than there is room for.
class SetupFrame extends StatelessWidget {
  const SetupFrame({super.key, required this.label, required this.size, required this.child});

  /// What it is called to a screen reader.
  final String label;
  final Size size;
  final Widget child;

  /// [most] where the window has room for it, with a margin round it.
  static Size fit(BuildContext context, Size most) {
    final room = MediaQuery.sizeOf(context);
    return Size(math.min(most.width, room.width - 48), math.min(most.height, room.height - 48));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final corners = BorderRadius.circular(lookCorner(t, '1.5rem', most: 1));
    return Center(
      child: FocusScope(
        autofocus: true,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: label,
          child: Container(
            width: size.width,
            height: size.height,
            foregroundDecoration: BoxDecoration(borderRadius: corners, border: Border.all(color: t.controlRule)),
            decoration: BoxDecoration(
              color: t.color('app-paper'),
              borderRadius: corners,
              boxShadow: const [BoxShadow(color: Color(0x73000000), blurRadius: 80, offset: Offset(0, 30))],
            ),
            child: ClipRRect(borderRadius: corners, child: child),
          ),
        ),
      ),
    );
  }
}

/// The steps, in order.
enum SetupStep {
  language(LucideMore.languages),
  chats(LucideMore.messageCircle),
  look(Lucide.palette),
  security(Lucide.shieldCheck),
  notifications(Lucide.bell);

  const SetupStep(this.icon);
  final LucideIcon icon;

  /// Its name in the list, and over its page the question it asks and a line under that.
  String get label => switch (this) {
        language => 'Language'.t,
        chats => 'Your other chats'.t,
        look => 'Look'.t,
        security => 'Security'.t,
        notifications => 'Notifications'.t,
      };

  String get title => switch (this) {
        language => 'Which language?'.t,
        chats => 'Bring your other chats'.t,
        look => 'Pick a look'.t,
        security => 'Go further on security'.t,
        notifications => 'What should reach you?'.t,
      };

  String get words => switch (this) {
        language => 'Pick one and Uplink changes right away.'.t,
        chats => 'Read and answer them all from Uplink. Your friends keep the apps they have.'.t,
        look => 'It changes the whole app, and you can switch any time.'.t,
        security => 'Your Uplink chats are end-to-end encrypted already. These add to that.'.t,
        notifications => 'How Uplink tells you about new messages.'.t,
      };
}

class DeskSetupWindow extends StatefulWidget {
  const DeskSetupWindow({super.key, this.start = SetupStep.language});
  final SetupStep start;

  @override
  State<DeskSetupWindow> createState() => _DeskSetupWindowState();
}

class _DeskSetupWindowState extends State<DeskSetupWindow> {
  late SetupStep _step = widget.start;

  /// The steps gone past: ticked in the list.
  final _been = <SetupStep>{};

  /// The apps picked, and those a sign-in is under way for.
  final _picked = <String>{};
  final _busy = <String>{};
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  core.SetupJourney _walk(SetupStep to) => core.accountSetupWalk(at: _step.index, to: to.index, count: SetupStep.values.length);

  void _go(SetupStep to) {
    if (to == _step) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _been.addAll([for (final i in _walk(to).visited) SetupStep.values[i]]);
      _step = to;
    });
  }

  void _next() {
    final next = _walk(_step).next;
    next == null ? _close(finished: true) : _go(SetupStep.values[next]);
  }

  core.SetupSelection get _selection => setupSelection([for (final app in setupApps) app.id], _picked.toList());

  void _close({required bool finished}) {
    // Which step it was left at, and how many apps were picked: never which.
    Analytics.instance.capture(UsageEvent.onboardingStep, {'step': 'desk_setup_${_step.name}', 'choice': finished ? 'finished' : 'not_now', 'apps': _picked.length});
    Navigator.of(context).pop(core.entryConnect(picked: _picked.toList(), connected: _selection.connected, finished: finished).toSet());
  }

  Future<void> _app(String id) async {
    final signIn = DeskSetup.signIn, network = Inbox.instance.named(id);
    if (signIn == null || network == null) {
      setState(() {
        if (!_picked.remove(id)) _picked.add(id);
      });
      return;
    }
    if (!_busy.add(id)) return;
    setState(() {});
    try {
      await signIn(context, network);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  /// What a step is set to now, under its name in the list.
  String _value(AppState app, SetupStep step) => switch (step) {
        SetupStep.language => Words.languages[Words.instance.language] ?? 'English',
        SetupStep.chats => switch ([for (final i in _selection.chosen) setupAppName(setupApps[i])]) {
            [] => 'None yet'.t,
            final names => names.join(', '),
          },
        SetupStep.look => setupLookName(app),
        SetupStep.security => setupSecurityWords(),
        SetupStep.notifications => app.flag('notif_island') ? 'On'.t : 'Off'.t,
      };

  @override
  Widget build(BuildContext context) {
    final app = AppState.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app, Words.instance, Net.instance, Tunnel.instance, AppLock.instance, Inbox.instance.changes]),
      // Its own direction: the app turns round under it when the language does, and this is a page of the app.
      builder: (context, _) => Directionality(textDirection: Words.instance.direction, child: Builder(builder: (context) => _window(context, app))),
    );
  }

  Widget _window(BuildContext context, AppState app) {
    final size = SetupFrame.fit(context, const Size(940, 624));
    // In a narrow window the steps are their icons.
    final narrow = size.width < 760;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => _close(finished: false)},
      child: SetupFrame(
        key: const ValueKey('desk-setup'),
        label: 'Set up Uplink'.t,
        size: size,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          GlacierScope(
            classes: const {'app-side'},
            child: Builder(builder: (context) => _steps(context, app, narrow: narrow)),
          ),
          Expanded(child: _page(context, app, narrow: narrow)),
        ]),
      ),
    );
  }

  Widget _steps(BuildContext context, AppState app, {required bool narrow}) {
    final t = context.tokens;
    final ink = t.color('app-ink');
    return Container(
      width: narrow ? 74 : 272,
      padding: EdgeInsets.fromLTRB(narrow ? 10 : 14, 22, narrow ? 10 : 14, 22),
      decoration: BoxDecoration(
        color: t.color('app-paper'),
        border: BorderDirectional(end: BorderSide(color: t.color('app-rule'), width: t.len('glacier-hairline'))),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(narrow ? 6 : 10, 0, narrow ? 6 : 10, 18),
          child: Row(children: [
            Image.asset('assets/art/ghost-mark.png', width: 38, height: 30, color: ink, colorBlendMode: BlendMode.srcIn, filterQuality: FilterQuality.medium, excludeFromSemantics: true),
            if (!narrow) ...[
              const SizedBox(width: 12),
              Expanded(child: Text('Set up Uplink'.t, maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('1.0625rem'), weight: 'bold', color: ink, tracking: -.4))),
            ],
          ]),
        ),
        Expanded(
          child: SingleChildScrollView(
            child: TravelScope(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final step in SetupStep.values)
                  _StepRow(
                    key: ValueKey('setup-step-${step.name}'),
                    step: step,
                    value: _value(app, step),
                    on: step == _step,
                    been: _been.contains(step) && step != _step,
                    narrow: narrow,
                    onPressed: () => _go(step),
                  ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: narrow ? Alignment.center : AlignmentDirectional.centerStart,
          child: SetupButton(key: const ValueKey('setup-not-now'), label: 'Not now'.t, tight: narrow, onPressed: () => _close(finished: false)),
        ),
      ]),
    );
  }

  Widget _page(BuildContext context, AppState app, {required bool narrow}) {
    final t = context.tokens;
    final side = narrow ? 22.0 : 36.0;
    final last = _walk(_step).next == null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: Passage(
          place: _step,
          at: _step.index,
          axis: Axis.vertical,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(side, 32, side, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Semantics(header: true, child: Text(_step.title, key: const ValueKey('setup-title'), style: pageText(t, t.lenOf('1.625rem'), weight: 'bold', color: t.color('app-ink'), tracking: -.8, height: 1.2))),
              const SizedBox(height: 7),
              Text(_step.words, style: pageText(t, t.lenOf('0.9375rem'), color: t.color('app-ink-2'), height: 1.45)),
              const SizedBox(height: 22),
              switch (_step) {
                SetupStep.language => SetupLanguages(app: app),
                SetupStep.chats => SetupApps(picked: _picked, busy: _busy, onPressed: _app),
                SetupStep.look => SetupLooks(app: app),
                SetupStep.security => const SetupSecurity(),
                SetupStep.notifications => SetupNotifications(app: app),
              },
            ]),
          ),
        ),
      ),
      Padding(
        // Back's words stand under the page's, and Continue ends where the page does.
        padding: EdgeInsetsDirectional.fromSTEB(side - 14, 10, side, 22),
        child: Row(children: [
          if (_step.index > 0) SetupButton(key: const ValueKey('setup-back'), label: 'Back'.t, onPressed: () => _go(SetupStep.values[_step.index - 1])),
          const Spacer(),
          SetupButton(key: const ValueKey('setup-next'), label: last ? 'Open Uplink'.t : 'Continue'.t, main: true, onPressed: _next),
        ]),
      ),
    ]);
  }
}

/// A step in the list: its icon, its name, what it is set to, and a tick once it has been gone past.
class _StepRow extends StatelessWidget {
  const _StepRow({super.key, required this.step, required this.value, required this.on, required this.been, required this.narrow, required this.onPressed});
  final SetupStep step;
  final String value;
  final bool on, been, narrow;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = lookCorner(t, '0.75rem', most: 1);
    final ink = t.color('app-ink');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Semantics(
        selected: on,
        child: GlacierPressable(
          semanticLabel: '${step.label}, $value',
          onPressed: onPressed,
          builder: (context, state) => GlacierFocusRing(
            visible: state.focused,
            radius: radius,
            offset: -1,
            child: TravelMark(
              on: on,
              color: t.selection,
              radius: radius,
              child: ExcludeSemantics(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 58),
                  padding: EdgeInsets.symmetric(horizontal: narrow ? 0 : 13, vertical: 8),
                  alignment: narrow ? Alignment.center : null,
                  child: narrow
                      ? AppIcon(step.icon, size: 21, color: on ? ink : t.color('app-ink-2'), wash: false)
                      : Row(children: [
                          AppIcon(step.icon, size: 21, color: on ? ink : t.color('app-ink-2'), wash: false),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(step.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.9375rem'), weight: 'semibold', color: ink)),
                              const SizedBox(height: 1),
                              Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.lenOf('0.8125rem'), color: t.color('app-ink-2'))),
                            ]),
                          ),
                          if (been) ...[const SizedBox(width: 8), AppIcon(Lucide.check, size: 17, color: t.online, wash: false)],
                        ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The window's buttons: Continue, filled ([main]), and the quiet ones.
class SetupButton extends StatelessWidget {
  const SetupButton({super.key, required this.label, required this.onPressed, this.main = false, this.tight = false});
  final String label;
  final VoidCallback onPressed;
  final bool main, tight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final radius = lookCorner(t, '0.8125rem', most: 1);
    final (fill, ink) = main ? (t.color('app-accent'), t.color('app-on-accent')) : (const Color(0x00000000), t.color('app-ink-2'));
    return GlacierPressable(
      semanticLabel: label,
      onPressed: onPressed,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        radius: radius,
        child: AnimatedScale(
          scale: state.pressed ? .98 : 1,
          duration: Pace.time(context, Pace.touch),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: EdgeInsets.symmetric(horizontal: main ? 24 : tight ? 4 : 14, vertical: 10),
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(radius)),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: ExcludeSemantics(child: Text(label, textAlign: TextAlign.center, style: pageText(t, t.lenOf(tight ? '0.75rem' : '0.9375rem'), weight: 'semibold', color: ink))),
            ),
          ),
        ),
      ),
    );
  }
}
