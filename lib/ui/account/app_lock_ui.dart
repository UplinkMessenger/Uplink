import 'dart:async';
import 'dart:math' show max, min;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../motion/motion.dart';
import '../../account/account.dart';
import '../../app_lock/app_lock.dart';
import '../../app/app_seen.dart';
import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../../voice/channels.dart';
import '../common/common.dart';
import 'computers.dart' show PairButton;
import 'verification_code.dart';
import '../../desktop/ui/qr.dart';
import '../../desktop/ui/windows_caption.dart';
import '../../me/me.dart';
import '../shell/window_chrome.dart';
import '../../l10n/words.dart';

/// The app's lock on the screens (GMFB-46; lib/app_lock/app_lock.dart): [AppLockGate] stands over every page and draws
/// [AppLockScreen] in their place while the app is locked; [AppLockPane] is Settings › Lock the app, with the optional
/// second step under it ([AuthenticatorSetupScreen], [SecurityKeyNameScreen]).

/// Where the device's own way in is Windows Hello, which is a face, a fingerprint or Windows' own PIN: named so.
bool get _hello => !kIsWeb && PlatformInfo.isWindows;

/// Why a security key came to nothing, as [AppLock.keyError] has it.
String appLockKeyErrorWords(String? error) => switch (error) {
      'pin' => 'This key needs its PIN'.t,
      'noKey' => 'No security key found. Plug it in and try again'.t,
      'otherKey' => 'That\'s not a key added to this lock'.t,
      _ => 'That key didn\'t check out. Try again.'.t,
    };

/// The fingerprint or face's switch, by its name on this system.
String appLockBioLabel() => _hello ? 'Unlock with Windows Hello'.t : 'Unlock with fingerprint or face'.t;

/// Over the whole app (lib/main.dart, lib/desktop/main.dart): [child] as it is while the app is open, and while it is
/// locked the lock screen drawn over it, opaque, with [child] taking no touch, no key and no part in what a screen
/// reader says. [child] stays where it is in the tree, so a call going on goes on and the pages are as they were left.
///
/// It also tells [lock] when the app leaves the screen and comes back. With no PIN set (or [AppLock.load] never
/// called, as in a test of another screen) it is [child] and nothing else.
class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.child, this.lock, this.dragStrip = false});
  final Widget child;

  /// The app's own ([AppLock.instance]) where not given.
  final AppLock? lock;

  /// A strip along the lock screen's top that moves the window: on a computer, where the pages' own are covered.
  final bool dragStrip;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  AppLock get _lock => widget.lock ?? AppLock.instance;
  late AppLock _heard;
  bool _was = false;

  /// Locked while nobody could see the app: the lock screen waits until someone can, with only its ground drawn. It
  /// asks for the fingerprint or face as it comes up, and only with the app in front: one that came up in a frame run
  /// meanwhile (lib/perf/pictures_away.dart) never asked.
  bool _later = false;
  Future<void>? _checking;

  Future<void> _back(AppLock lock) async {
    final back = lock.back();
    if (lock.isSet && !lock.locked) {
      setState(() {
        _checking = back;
      });
    }
    await back;
    if (mounted && _checking == back) setState(() => _checking = null);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _heard = _lock..addListener(_changed);
    _was = _heard.locked;
  }

  @override
  void didUpdateWidget(AppLockGate old) {
    super.didUpdateWidget(old);
    if (identical(_heard, _lock)) return;
    _heard.removeListener(_changed);
    _checking = null;
    _heard = _lock..addListener(_changed);
    _was = _heard.locked;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heard.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    // Locked a moment ago: whatever was being typed into lets go, so the keyboard closes and keys go to the lock.
    if (_heard.locked && !_was) {
      FocusManager.instance.primaryFocus?.unfocus();
      _later = !AppSeen.seenIn(WidgetsBinding.instance.lifecycleState);
    }
    _was = _heard.locked;
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_later && AppSeen.seenIn(state)) setState(() => _later = false);
    final lock = _lock;
    if (!lock.loaded) return;
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_back(lock));
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        lock.away();
      case AppLifecycleState.inactive:
        // A computer's window behind another one. On a phone this is the notification shade, a permission question or
        // the fingerprint prompt itself: the app is still what is on the screen.
        if (lock.desktop) lock.away(behind: true);
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = _checking != null || _lock.locked;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        ExcludeFocus(
          excluding: locked,
          child: IgnorePointer(ignoring: locked, child: ExcludeSemantics(excluding: locked, child: widget.child)),
        ),
        // Locking covers the app in that frame. Unlocked, the cover lets go of it.
        Positioned.fill(
          child: _Cover(
            locked: locked,
            // The lock sits above the app navigator. Keep the code field's
            // paste menu inside the lock as well.
            child: _later || _checking != null
                ? ColoredBox(color: context.tokens.color('glacier-bg').withValues(alpha: 1))
                : Overlay.wrap(child: AppLockScreen(lock: _lock, dragStrip: widget.dragStrip)),
          ),
        ),
      ],
    );
  }
}

/// The lock screen over the app: there at once, whole and opaque, and gone in one breath when the PIN was right.
class _Cover extends StatefulWidget {
  const _Cover({required this.locked, required this.child});
  final bool locked;
  final Widget child;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, value: widget.locked ? 1 : 0)
    ..addStatusListener((s) {
      if (s == AnimationStatus.dismissed && mounted) setState(() {});
    });

  /// Each time it locks is a lock screen of its own, which asks for the fingerprint as it comes up; never the one
  /// still going from the time before.
  int _turn = 0;

  @override
  void didUpdateWidget(_Cover old) {
    super.didUpdateWidget(old);
    if (widget.locked == old.locked) return;
    if (widget.locked) {
      _turn++;
      _clock.value = 1;
    } else {
      final time = Pace.time(context);
      time == Duration.zero ? _clock.value = 0 : _clock.animateBack(0, duration: time);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.locked && _clock.isDismissed) return const SizedBox.shrink();
    return IgnorePointer(
      ignoring: !widget.locked,
      child: ExcludeSemantics(
        excluding: !widget.locked,
        child: ExcludeFocus(
          excluding: !widget.locked,
          child: AnimatedBuilder(
            animation: _clock,
            child: KeyedSubtree(key: ValueKey(_turn), child: widget.child),
            builder: (_, child) {
              final gone = widget.locked ? 0.0 : Pace.arrive.transform(1 - _clock.value);
              return Opacity(opacity: 1 - gone, child: Transform.scale(scale: 1 + .035 * gone, child: child));
            },
          ),
        ),
      ),
    );
  }
}

/// A row of dots for the digits typed and a number pad under it, with the keyboard's digits, Backspace and Enter
/// taken too. Nothing typed is ever drawn as a digit.
class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.onSubmit, this.enabled = true, this.submitLabel = 'Unlock', this.submitIcon = Lucide.lock, this.corner, this.digits, this.wrong = false, this.asks = false});

  /// The last PIN given was not the right one.
  final bool wrong;

  /// Whether whoever holds the pad turns it off while it looks at the PIN and says so with [wrong]. The dots wait for
  /// the answer then.
  final bool asks;

  /// Given the digits when the button under the pad (or Enter) is pressed with four to eight typed; the pad is
  /// cleared first.
  final ValueChanged<String> onSubmit;

  /// False while a PIN is being checked or a wait runs: the keys take nothing.
  final bool enabled;
  final String submitLabel;
  final LucideIcon submitIcon;

  /// What stands at the pad's bottom left, beside the 0: the fingerprint's key on the lock screen.
  final Widget? corner;

  /// Exactly this many digits, where it is not a PIN's four to eight: an authenticator's code is six.
  final int? digits;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  final _focus = FocusNode(debugLabel: 'pin pad');
  String _digits = '';

  /// How many digits the last answer had, and whether it was not the PIN: its dots go out one after the other, from
  /// the last back to the first.
  int _sent = 0;
  bool _refused = false, _asking = false;
  int get _lit => _asking ? _sent : _digits.length;

  @override
  void didUpdateWidget(PinPad old) {
    super.didUpdateWidget(old);
    // The dots stay full while it is looked at.
    if (widget.wrong && !old.wrong) _refused = true;
    if ((widget.wrong && !old.wrong) || (widget.enabled && !old.enabled)) _asking = false;
  }

  @override
  void initState() {
    super.initState();
    // Asked for, not left to autofocus: over the app the pages under the lock hold the focus already, and autofocus
    // gives way to them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  bool _valid(String s) => core.lockDigits(s, widget.digits);

  void _digit(String d) {
    if (!widget.enabled || _digits.length >= (widget.digits ?? 8)) return;
    setState(() {
      _digits += d;
      _asking = false;
      _sent = 0;
      _refused = false;
    });
  }

  void _back() {
    if (!widget.enabled || _digits.isEmpty) return;
    setState(() => _digits = _digits.substring(0, _digits.length - 1));
  }

  void _submit() {
    if (!widget.enabled || !_valid(_digits)) return;
    final pin = _digits;
    setState(() {
      _sent = pin.length;
      _asking = widget.asks;
      _digits = '';
    });
    widget.onSubmit(pin);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _submit();
      return KeyEventResult.handled;
    }
    final c = event.character;
    if (c != null && c.length == 1 && '0123456789'.contains(c)) {
      _digit(c);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _keyOf(Tokens t, String label, {required Key key, required VoidCallback onPressed, Widget? face}) {
    final side = t.lenOf('4rem');
    return GlacierPressable(
      key: key,
      onPressed: widget.enabled ? onPressed : null,
      semanticLabel: label,
      // The pad's own focus keeps the keyboard: a key pressed takes none, or Enter would press it again.
      canRequestFocus: false,
      builder: (context, state) => Container(
        width: side,
        height: side,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: state.pressed ? t.color('app-paper-3') : face == null ? t.color('app-paper-2') : null,
          border: face != null ? null : Border.all(color: t.color('app-rule')),
        ),
        child: face ?? Text(label, style: pageText(t, t.fontSize('xl'), weight: 'medium', color: t.color('app-ink'))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final gap = SizedBox(width: t.space(4), height: t.space(3));
    final side = t.lenOf('4rem');
    Widget row(List<Widget> keys) => Row(mainAxisSize: MainAxisSize.min, children: [keys[0], gap, keys[1], gap, keys[2]]);
    Widget digit(String d) => _keyOf(t, d, key: ValueKey('pin-key-$d'), onPressed: () => _digit(d));
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.45,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Semantics(
            label: '${_digits.length} ${_digits.length == 1 ? 'digit' : 'digits'} typed',
            child: SizedBox(
              key: const ValueKey('pin-dots'),
              height: t.lenOf('1.5rem'),
              // On their own: a dot that fills does not paint the keys again.
              child: RepaintBoundary(child: Row(mainAxisSize: MainAxisSize.min, children: [
                // Four to start with, since four are always asked for; more as more are typed. A code's six from the
                // start.
                for (var i = 0; i < max(widget.digits ?? 4, max(_sent, _digits.length)); i++)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: t.space(1)),
                    child: _PinDot(size: t.lenOf('0.75rem'), on: i < _lit, wrong: _refused, after: max(0, _sent - 1 - i)),
                  ),
              ])),
            ),
          ),
          SizedBox(height: t.space(5)),
          row([digit('1'), digit('2'), digit('3')]),
          gap,
          row([digit('4'), digit('5'), digit('6')]),
          gap,
          row([digit('7'), digit('8'), digit('9')]),
          gap,
          row([
            widget.corner ?? SizedBox(width: side, height: side),
            digit('0'),
            _keyOf(t, 'Delete the last digit', key: const ValueKey('pin-key-back'), onPressed: _back, face: AppIcon(Lucide.arrowLeft, size: 22, wash: false, color: t.color('app-ink-2'))),
          ]),
          SizedBox(height: t.space(5)),
          SizedBox(
            width: side * 3 + t.space(4) * 2,
            child: PairButton(key: const ValueKey('pin-submit'), label: widget.submitLabel, icon: widget.submitIcon, onPressed: widget.enabled && _valid(_digits) ? _submit : null),
          ),
        ]),
      ),
    );
  }
}

/// One of the dots over a [PinPad]: it fills from its middle as its digit is typed, and empties into it again.
class _PinDot extends StatelessWidget {
  const _PinDot({required this.size, required this.on, required this.wrong, required this.after});
  final double size;
  final bool on, wrong;

  /// How many dots go out before this one.
  final int after;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = wrong && !on ? t.danger : t.color('app-ink');
    final wait = on ? 0 : after * 36;
    final time = Pace.time(context, (on ? Pace.small : Pace.small + 40) + wait);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: on ? 1 : 0),
      duration: time,
      curve: Interval(time == Duration.zero ? 0 : wait / time.inMilliseconds, 1, curve: on ? Pace.arrive : Pace.leave),
      builder: (context, v, _) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Color.lerp(t.color('app-ink-4'), ink, v)!)),
        child: Transform.scale(scale: v, child: Container(width: size, height: size, decoration: BoxDecoration(shape: BoxShape.circle, color: v == 0 ? null : ink))),
      ),
    );
  }
}

/// The lock screen: the PIN on a number pad, the fingerprint or face where that is on, how long to wait after wrong
/// tries, a call that is ringing or going on, and the way back in for someone who forgot the PIN. It shows nothing of
/// what is behind it.
class AppLockScreen extends StatefulWidget {
  const AppLockScreen({super.key, required this.lock, this.dragStrip = false});
  final AppLock lock;
  final bool dragStrip;

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  bool _busy = false;
  bool _wrong = false;

  /// The page for someone who forgot the PIN, in the pad's place; then its second question.
  bool _forgot = false;
  bool _sure = false;
  bool _deleting = false;
  String? _problem;

  /// Draws the wait's line again each second while one runs.
  Timer? _tick;

  /// On the second step: the security key asked for, else the authenticator's code.
  bool _useKey = false;
  final _authenticator = TextEditingController();

  @override
  void initState() {
    super.initState();
    _watchWait();
    if (widget.lock.second) WidgetsBinding.instance.addPostFrameCallback((_) => _startSecond());
    // The fingerprint or face is asked for as the lock comes up, once: put away, its key on the pad asks again.
    final state = WidgetsBinding.instance.lifecycleState;
    if (widget.lock.biometric && widget.lock.canBiometric && (state == null || state == AppLifecycleState.resumed)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_biometric()));
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _authenticator.dispose();
    super.dispose();
  }

  void _watchWait() {
    if (_tick != null) return;
    final refresh = core.accountLockRefresh(widget.lock.wait.inMicroseconds);
    if (refresh == null) return;
    _tick = Timer.periodic(Duration(milliseconds: refresh), (_) {
      if (!mounted) return;
      if (core.accountLockRefresh(widget.lock.wait.inMicroseconds) == null) {
        _tick?.cancel();
        _tick = null;
      }
      setState(() {});
    });
  }

  Future<void> _try(String pin) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _wrong = false;
    });
    final right = await widget.lock.unlockWith(pin);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _wrong = !right;
    });
    _watchWait();
    if (right) _startSecond();
  }

  Future<void> _biometric() async {
    if (!mounted || _busy) return;
    if (await widget.lock.unlockWithBiometric()) _startSecond();
  }

  /// The second step come up: the key where there is one this device can reach (asked for at once, as the fingerprint
  /// is), else the code.
  void _startSecond() {
    final lock = widget.lock;
    if (!mounted || !lock.second) return;
    final method = core.lockSecond(hasKeys: lock.keys.isNotEmpty, canKey: lock.canKey, hasCode: lock.hasCode);
    setState(() {
      _wrong = false;
      _useKey = method != 'code';
    });
    if (method == 'key') unawaited(_key());
  }

  Future<void> _key() async {
    if (_busy || !widget.lock.canKey) return;
    setState(() {
      _busy = true;
      _wrong = false;
    });
    final right = await widget.lock.unlockWithKey();
    if (!mounted) return;
    setState(() {
      _busy = false;
      // Put away or not touched says nothing; the system's refusal, or an answer that didn't check out, says why.
      _wrong = !right && widget.lock.keyError != null;
    });
    _watchWait();
  }

  Future<void> _code() async {
    if (_busy || widget.lock.wait > Duration.zero) return;
    setState(() {
      _busy = true;
      _wrong = false;
    });
    final right = await widget.lock.unlockWithCode(_authenticator.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _wrong = !right;
    });
    _watchWait();
  }

  /// Signs out and deletes everything this device keeps (Account.signOut with everything), where the app can: the
  /// lock goes with what it guarded. Where the app starts again by itself this never comes back.
  Future<void> _deleteAll() async {
    if (_deleting) return;
    setState(() {
      _deleting = true;
      _problem = null;
    });
    try {
      final again = await Account.instance.signOut(everything: true);
      // Still here (an iPhone, a computer that can't open itself again): the lock is gone with everything else, and
      // the page under it says to open the app again.
      if (!again) await widget.lock.remove();
    } catch (_) {
      if (mounted) {
        setState(() {
          _deleting = false;
          _problem = 'That didn\'t work. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pad = MediaQuery.paddingOf(context);
    final ground = t.color('glacier-bg').withValues(alpha: 1);
    return ColoredBox(
      color: ground,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Uplink is locked',
        child: Stack(children: [
          Positioned.fill(
            bottom: widget.lock.second ? MediaQuery.viewInsetsOf(context).bottom : 0,
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding: EdgeInsetsDirectional.fromSTEB(t.space(6), pad.top + t.space(6), t.space(6), pad.bottom + t.space(6)),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: (box.maxHeight - pad.vertical - t.space(6) * 2).clamp(0, double.infinity)),
                  child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: t.lenOf('24rem')), child: _forgot ? _forgotPage(t) : widget.lock.second ? _secondPage(t) : _padPage(t))),
                ),
              ),
            ),
          ),
          if (widget.dragStrip) const PositionedDirectional(start: 0, end: 0, top: 0, height: 40, child: WindowDragArea(child: SizedBox.expand())),
          // On Windows the window's own buttons too, which the strip under the lock has (lib/desktop/ui/windows_caption.dart).
          if (widget.dragStrip && MacChrome.stripEnabled && MacChrome.windowsButtons) ...[
            PositionedDirectional(end: 0, top: 0, child: WindowsCaptionButtons(height: 40, ink: t.color('app-ink-2'))),
            const Positioned(left: 0, right: 0, top: 0, child: WindowsTopEdge()),
          ],
          PositionedDirectional(start: 0, end: 0, top: 0, child: _CallStrip(top: pad.top)),
        ]),
      ),
    );
  }

  Widget _padPage(Tokens t) {
    final lock = widget.lock;
    final wait = lock.wait;
    final waiting = wait > Duration.zero;
    final line = waiting
        ? 'Too many wrong tries. Try again in ${AppLock.waitWords(wait)}.'
        : _busy
            ? 'Checking…'
            : _wrong
                ? 'Wrong PIN. Try again.'
                : 'Enter your PIN';
    return Column(mainAxisSize: MainAxisSize.min, children: [
      AppIcon(Lucide.lock, size: 28, wash: false, color: t.color('app-ink')),
      SizedBox(height: t.space(3)),
      Text('Uplink is locked', textAlign: TextAlign.center, style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink'))),
      SizedBox(height: t.space(2)),
      Text(line, key: const ValueKey('lock-line'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: waiting || _wrong ? t.danger : t.color('app-ink-2'), height: 1.4)),
      SizedBox(height: t.space(5)),
      PinPad(
        enabled: !_busy && !waiting,
        wrong: _wrong,
        asks: true,
        onSubmit: _try,
        corner: lock.biometric && lock.canBiometric
            ? GlacierPressable(
                key: const ValueKey('lock-biometric'),
                onPressed: _biometric,
                semanticLabel: appLockBioLabel(),
                canRequestFocus: false,
                builder: (context, state) => SizedBox(
                  width: t.lenOf('4rem'),
                  height: t.lenOf('4rem'),
                  child: Center(child: AppIcon(Lucide.shieldCheck, size: 24, wash: false, color: t.color('app-ink-2'))),
                ),
              )
            : null,
      ),
      SizedBox(height: t.space(4)),
      _forgotLink(t),
    ]);
  }

  Widget _forgotLink(Tokens t) => GlacierPressable(
        key: const ValueKey('lock-forgot'),
        onPressed: () => setState(() => _forgot = true),
        semanticLabel: 'Forgot your PIN?',
        canRequestFocus: false,
        builder: (context, state) => Padding(
          padding: EdgeInsets.all(t.space(2)),
          child: Text('Forgot your PIN?', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')).copyWith(decoration: TextDecoration.underline)),
        ),
      );

  /// The second step, after the PIN or the fingerprint: the security key touched, or the authenticator's code typed,
  /// with a way between the two where both are set. The way out for someone who has neither is the PIN's: signing out
  /// with everything.
  Widget _secondPage(Tokens t) {
    final lock = widget.lock;
    final wait = lock.wait;
    final waiting = wait > Duration.zero;
    final useKey = _useKey && lock.keys.isNotEmpty || !lock.hasCode;
    final both = lock.hasCode && lock.keys.isNotEmpty;
    final String line;
    if (waiting) {
      line = 'Too many wrong tries. Try again in ${AppLock.waitWords(wait)}.';
    } else if (useKey) {
      line = !lock.canKey
          ? 'This device can\'t reach a security key right now.'.t
          : _busy
              ? 'Waiting for your security key…'.t
              : _wrong
                  ? appLockKeyErrorWords(lock.keyError)
                  : 'Touch your security key'.t;
    } else {
      line = _busy
          ? 'Checking…'
          : _wrong
              ? 'Wrong code. Try again.'.t
              : 'Enter the 6-digit code from your authenticator app'.t;
    }
    return Column(mainAxisSize: MainAxisSize.min, key: const ValueKey('lock-second'), children: [
      AppIcon(useKey ? Lucide.usb : Lucide.smartphone, size: 28, wash: false, color: t.color('app-ink')),
      SizedBox(height: t.space(3)),
      Text('One more step'.t, textAlign: TextAlign.center, style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink'))),
      SizedBox(height: t.space(2)),
      Text(line, key: const ValueKey('lock-line'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: waiting || _wrong ? t.danger : t.color('app-ink-2'), height: 1.4)),
      SizedBox(height: t.space(5)),
      if (useKey)
        SizedBox(
          width: t.lenOf('4rem') * 3 + t.space(4) * 2,
          child: PairButton(key: const ValueKey('lock-key-again'), label: 'Try again'.t, icon: Lucide.rotateCcw, onPressed: !_busy && !waiting && lock.canKey ? () => unawaited(_key()) : null),
        )
      else
        VerificationCode(
          key: const ValueKey('lock-code-pad'),
          controller: _authenticator,
          label: 'Verification code'.t,
          style: CodeStyle.private,
          digits: 6,
          busy: _busy || waiting,
          invalid: _wrong,
          onChanged: () {
            if (_wrong) setState(() => _wrong = false);
          },
          onSubmit: _code,
        ),
      if (both) ...[
        SizedBox(height: t.space(3)),
        SizedBox(
          width: t.lenOf('4rem') * 3 + t.space(4) * 2,
          child: PairButton(
            key: const ValueKey('lock-second-switch'),
            label: useKey ? 'Use your authenticator app instead'.t : 'Use your security key instead'.t,
            icon: useKey ? Lucide.smartphone : Lucide.usb,
            quiet: true,
            onPressed: _busy
                ? null
                : () {
                    setState(() {
                      _authenticator.clear();
                      _useKey = !useKey;
                      _wrong = false;
                    });
                    if (_useKey && lock.canKey && !waiting) unawaited(_key());
                  },
          ),
        ),
      ],
      SizedBox(height: t.space(4)),
      _forgotLink(t),
    ]);
  }

  Widget _forgotPage(Tokens t) {
    Widget words(String s) => Padding(
          padding: EdgeInsets.only(bottom: t.space(3)),
          child: Text(s, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45)),
        );
    final folder = widget.lock.store.folder;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, key: const ValueKey('lock-forgot-page'), children: [
      Text('Forgot your PIN?', style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink'))),
      SizedBox(height: t.space(3)),
      words('The app keeps only a scrambled check of your PIN, so nobody can read it back or reset it, not even Uplink.'),
      if (Sms.standalone) ...[
        // What signing out with everything deleted says where it is asked in Settings › Me (lib/ui/account/account_screens.dart).
        words('The way back in is to sign out and delete everything on this device: your conversations here, your spaces and your choices, your sign-ins to other networks here (Telegram, Signal and the rest) and its call recordings. Your friends and circles stay with your account, and come back when you sign in again.'),
        if (_problem != null) words(_problem!),
        if (!_sure)
          PairButton(key: const ValueKey('lock-forgot-delete'), label: 'Sign out and delete everything here', icon: Lucide.trash2, onPressed: () => setState(() => _sure = true))
        else ...[
          words('Delete everything on this device now? This can\'t be undone.'),
          PairButton(key: const ValueKey('lock-forgot-sure'), label: _deleting ? 'Deleting…' : 'Yes, delete everything here', icon: Lucide.trash2, onPressed: _deleting ? null : _deleteAll),
        ],
      ] else
        words(lockRecoveryText(PlatformInfo.operatingSystem, folder: folder)),
      SizedBox(height: t.space(2)),
      PairButton(
        key: const ValueKey('lock-forgot-back'),
        label: 'Back',
        icon: Lucide.arrowLeft,
        quiet: true,
        onPressed: _deleting
            ? null
            : () => setState(() {
                  _forgot = false;
                  _sure = false;
                  _problem = null;
                }),
      ),
    ]);
  }
}

/// A friend's call ringing, or the call this device is in, on the lock screen: answered, declined or ended without the
/// PIN, as a phone's own lock screen lets a call be. Who is calling is said, as the call's notification says it; no
/// message is.
class _CallStrip extends StatelessWidget {
  const _CallStrip({required this.top});
  final double top;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final v = Voice.instance;
    return ListenableBuilder(
      listenable: v,
      builder: (context, _) {
        final r = v.ringing;
        final ring = r != null && r.callId != null ? r : null;
        final inCall = v.session != null;
        if (ring == null && !inCall) return const SizedBox.shrink();
        Widget button(String label, Color color, VoidCallback onPressed, Key key) => GlacierPressable(
              key: key,
              onPressed: onPressed,
              semanticLabel: label,
              canRequestFocus: false,
              builder: (context, state) => Container(
                padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
                decoration: BoxDecoration(color: color.withValues(alpha: state.buttonOpacity()), borderRadius: BorderRadius.circular(t.radius('full'))),
                child: Text(label, style: pageText(t, t.fontSize('sm'), weight: 'bold', color: const Color(0xFFFFFFFF))),
              ),
            );
        return Padding(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), top + t.space(2), t.space(3), 0),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: t.lenOf('30rem')),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(t.radius('xl')),
                child: ColoredBox(
                  color: t.color('app-ink'),
                  child: Padding(
                    padding: EdgeInsets.all(t.space(3)),
                    child: Row(children: [
                      AppIcon(ring != null && ring.video ? Lucide.video : LucideMore.phoneCall, size: 22, wash: false, color: t.color('app-paper')),
                      SizedBox(width: t.space(3)),
                      Expanded(
                        child: Text(
                          ring != null ? '${ring.from} is calling' : 'On a call',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: pageText(t, t.fontSize('md'), weight: 'bold', color: t.color('app-paper')),
                        ),
                      ),
                      if (ring != null) ...[
                        button('Decline', t.danger, v.dismissRing, const ValueKey('lock-call-decline')),
                        SizedBox(width: t.space(2)),
                        button('Answer', t.online, () => unawaited(v.join(ring.channel, video: ring.video).then<void>((_) {}, onError: (Object _) {})), const ValueKey('lock-call-answer')),
                      ] else
                        button('Hang up', t.danger, () => unawaited(v.leave()), const ValueKey('lock-call-leave')),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// --- Settings › Lock the app ------------------------------------------------------------------------------------------

/// The line under "Lock the app" in Settings' list.
String appLockSummary() {
  final lock = AppLock.instance;
  return lock.isSet ? 'On · ${appLockAfterWords(lock.after)}' : 'Off';
}

/// How long away locks the app, in the language drawn (it was English alone before 2026-12-05).
String appLockAfterWords(int seconds) => switch (seconds) {
      0 => 'Locks at once'.t,
      60 => 'Locks after 1 minute'.t,
      300 => 'Locks after 5 minutes'.t,
      _ => 'Locks after 1 hour'.t,
    };

String _bioHint() => _hello ? 'Your face, fingerprint or Windows Hello PIN, as Windows knows them. Your app PIN always works too.'.t : 'The one this device already knows. Your PIN always works too.'.t;

/// Settings › Lock the app: a PIN set and confirmed, then how long away locks the app, the fingerprint or face where
/// the device has one, and the lock now. Changing the PIN or setting it aside asks for it first.
class AppLockPane extends StatefulWidget implements PaneFindable {
  const AppLockPane({super.key, this.lock});

  /// The app's own ([AppLock.instance]) where not given.
  final AppLock? lock;

  /// What Settings' search finds on it, as the lock stands: setting a PIN, or what a set one offers.
  @override
  List<(String, String)> get findable {
    final l = lock ?? AppLock.instance;
    if (!l.isSet) return [('Lock the app'.t, ''), ('Set a PIN'.t, '4 to 8 digits, asked for when you open the app and when you come back to it.'.t)];
    return [
      ('Lock the app'.t, ''),
      ('Change PIN'.t, 'After your PIN now'.t),
      ('Lock after'.t, ''),
      if (l.canBiometric) (appLockBioLabel(), _bioHint()),
      ('Lock now'.t, ''),
      ('Second step'.t, ''),
      ('Authenticator app'.t, 'A 6-digit code from Authy, Google Authenticator, 1Password or the like, asked for after your PIN.'.t),
      if (l.canKey || l.keys.isNotEmpty) ('Security keys'.t, 'A YubiKey or another FIDO2 key, touched after your PIN.'.t),
    ];
  }

  @override
  State<AppLockPane> createState() => _AppLockPaneState();
}

class _AppLockPaneState extends State<AppLockPane> {
  AppLock get _lock => widget.lock ?? AppLock.instance;

  @override
  void initState() {
    super.initState();
    // Whether this device has a fingerprint or a face to ask for, asked as the page opens: one may have been added
    // since the app started.
    unawaited(_lock.askCanBiometric().then((_) {
      if (mounted) setState(() {});
    }));
    // And whether it can reach a security key: the keys' rows are offered only where it can.
    unawaited(_lock.askCanKey().then((_) {
      if (mounted) setState(() {});
    }));
  }

  /// The PIN asked for before any change to the second step; true where it was given.
  Future<bool> _askPin() async => await push<bool>(context, (_) => PinSetScreen(lock: _lock, mode: PinSetMode.ask)) == true;

  Future<void> _setCode(bool on) async {
    if (!await _askPin() || !mounted) return;
    if (on) {
      await push<void>(context, (_) => AuthenticatorSetupScreen(lock: _lock));
      return;
    }
    try {
      await _lock.turnOffCode();
      if (mounted) toast(context, 'The authenticator app is no longer asked for'.t);
    } catch (_) {
      if (mounted) toast(context, 'That couldn\'t be kept on this device. Nothing changed.'.t);
    }
  }

  Future<void> _addKey() async {
    if (!await _askPin() || !mounted) return;
    await push<void>(context, (_) => SecurityKeyNameScreen(lock: _lock));
  }

  Future<void> _keyChoices(LockKey key) async {
    await showChoices(context, title: key.name, choices: [
      Choice('Rename', Lucide.pencil, () => unawaited(_renameKey(key))),
      Choice('Remove', Lucide.trash2, () => unawaited(_removeKey(key)), danger: true),
    ]);
  }

  Future<void> _renameKey(LockKey key) async {
    if (!await _askPin() || !mounted) return;
    await push<void>(context, (_) => SecurityKeyNameScreen(lock: _lock, renaming: key));
  }

  Future<void> _removeKey(LockKey key) async {
    if (!await _askPin() || !mounted) return;
    try {
      await _lock.removeKey(key.id);
      if (mounted) toast(context, 'The security key is removed'.t);
    } catch (_) {
      if (mounted) toast(context, 'That couldn\'t be kept on this device. Nothing changed.'.t);
    }
  }

  // Apply one setting at a time so two edits cannot both start from the
  // same saved record and overwrite one another.
  Future<void> _saving = Future<void>.value();

  void _saveSetting(Future<void> Function() save) {
    final lock = _lock;
    _saving = _saving.then((_) async {
      if (!mounted || _lock != lock) return;
      try {
        await save();
      } catch (_) {
        if (mounted && _lock == lock) toast(context, 'That couldn\'t be kept on this device. Nothing changed.'.t);
      }
    });
  }

  Future<void> _setBiometric(bool on) async {
    final lock = _lock;
    // Switched on only once the device has taken a fingerprint or a face, so it is known to work here.
    if (on && !await lock.askBiometric(_hello ? 'Unlock Uplink with Windows Hello' : 'Unlock Uplink with your fingerprint or face')) {
      if (mounted) toast(context, _hello ? 'Windows Hello wasn\'t given, so this stays off.'.t : 'Your fingerprint or face wasn\'t taken, so this stays off.');
      return;
    }
    if (mounted && lock == _lock) await lock.setBiometric(on);
  }

  @override
  Widget build(BuildContext context) {
    final lock = _lock;
    Widget icon(LucideIcon i) => AppIcon(i, size: 18);
    const limits = Tr(
        'The lock keeps people out of the app on this device. It does not scramble what the app keeps: someone who can read this device\'s files is not stopped by it. Notifications still arrive. The PIN is kept only as a scrambled check that can\'t be read back, so a forgotten one can\'t be reset: the way back in is to delete what the app keeps on this device.');
    return ListenableBuilder(
      listenable: lock,
      builder: (context, _) {
        if (!lock.isSet) {
          return PaneSection(
            title: 'Lock the app',
            footer: limits,
            children: [
              SettingRow(
                key: const ValueKey('lock-set'),
                icon: icon(Lucide.lock),
                label: 'Set a PIN',
                hint: const Tr('4 to 8 digits, asked for when you open the app and when you come back to it.'),
                onPress: () => push(context, (_) => PinSetScreen(lock: lock, mode: PinSetMode.set)),
              ),
            ],
          );
        }
        final phone = !kIsWeb && PlatformInfo.isAndroid;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          PaneSection(
            title: 'Lock the app',
            footer: limits,
            children: [
              SettingRow(
                icon: icon(Lucide.lock),
                label: 'Lock the app',
                hint: Text(phone ? 'On. While a PIN is set the app switcher shows nothing of the app and screenshots of it are off; while it is locked, notifications say "New message" without the words.' : 'On.'),
                control: GlacierSwitch(
                  checked: true,
                  onCheckedChange: (v) {
                    if (!v) push(context, (_) => PinSetScreen(lock: lock, mode: PinSetMode.off));
                  },
                  ariaLabel: 'Lock the app',
                ),
              ),
              SettingRow(
                key: const ValueKey('lock-change'),
                icon: icon(Lucide.keyRound),
                label: 'Change PIN',
                hint: const Tr('After your PIN now'),
                onPress: () => push(context, (_) => PinSetScreen(lock: lock, mode: PinSetMode.change)),
              ),
              SettingRow(
                icon: icon(Lucide.clock),
                label: 'Lock after',
                hint: Text(lock.desktop ? 'How long the app is hidden, or behind another window, before it locks. Behind another window it takes at least ten seconds.' : 'How long you are away from the app before it locks.'),
                layout: SettingRowLayout.stacked,
                control: GlacierSegmentedControl(
                  key: const ValueKey('lock-after'),
                  fullWidth: true,
                  value: '${lock.after}',
                  onValueChange: (v) => _saveSetting(() => lock.setAfter(core.accountLockInterval(v))),
                  ariaLabel: 'Lock after',
                  options: const [
                    GlacierSegmentedOption(value: '0', label: Tr('At once')),
                    GlacierSegmentedOption(value: '60', label: Tr('1 minute')),
                    GlacierSegmentedOption(value: '300', label: Tr('5 minutes')),
                    GlacierSegmentedOption(value: '3600', label: Tr('1 hour')),
                  ],
                ),
              ),
              if (lock.canBiometric)
                SettingRow(
                  icon: icon(Lucide.shieldCheck),
                  label: appLockBioLabel(),
                  hint: Text(_bioHint()),
                  control: GlacierSwitch(checked: lock.biometric, onCheckedChange: (v) => _saveSetting(() => _setBiometric(v)), ariaLabel: appLockBioLabel()),
                ),
              SettingRow(
                key: const ValueKey('lock-now'),
                icon: icon(Lucide.logOut),
                label: 'Lock now',
                onPress: lock.lockNow,
              ),
            ],
          ),
          SizedBox(height: context.tokens.space(6)),
          PaneSection(
            title: 'Second step',
            footer: const Tr(
                'Asked for after your PIN or your fingerprint, so the PIN alone doesn\'t open the app. It is the same kind of lock as the PIN: it keeps people out of the app\'s screens and scrambles nothing the app keeps. It is kept on this device only. Lost both, the way back in is the same as for a forgotten PIN.'),
            children: [
              SettingRow(
                key: const ValueKey('lock-code'),
                icon: icon(Lucide.smartphone),
                label: 'Authenticator app',
                hint: const Tr('A 6-digit code from Authy, Google Authenticator, 1Password or the like, asked for after your PIN.'),
                control: GlacierSwitch(checked: lock.hasCode, onCheckedChange: (v) => unawaited(_setCode(v)), ariaLabel: 'Authenticator app'),
              ),
              for (final k in lock.keys)
                SettingRow(
                  key: ValueKey('lock-key-${k.id}'),
                  icon: icon(Lucide.usb),
                  label: k.name,
                  hint: Text(lock.canKey ? 'Security key'.t : 'Security key · This device can\'t reach it right now'.t),
                  onPress: () => unawaited(_keyChoices(k)),
                ),
              if (lock.canKey)
                SettingRow(
                  key: const ValueKey('lock-key-add'),
                  icon: icon(Lucide.plus),
                  label: lock.keys.isEmpty ? 'Add a security key'.t : 'Add another security key'.t,
                  hint: const Tr('A YubiKey or another FIDO2 key, touched after your PIN.'),
                  onPress: () => unawaited(_addKey()),
                ),
            ],
          ),
        ]);
      },
    );
  }
}

/// What [PinSetScreen] is opened for.
enum PinSetMode { set, change, off, ask }

/// A page with the number pad: a new PIN typed and typed again ([PinSetMode.set]); the PIN now, then a new one twice
/// ([PinSetMode.change]); the PIN now, and the lock set aside ([PinSetMode.off]); or the PIN now and nothing else, the
/// page closing with true once it is given ([PinSetMode.ask]: before a change to the second step).
class PinSetScreen extends StatefulWidget {
  const PinSetScreen({super.key, required this.lock, required this.mode, this.forHiddenChats = false});
  final bool forHiddenChats;
  final AppLock lock;
  final PinSetMode mode;

  @override
  State<PinSetScreen> createState() => _PinSetScreenState();
}

class _PinSetScreenState extends State<PinSetScreen> {
  /// Whether the PIN now has been given, where it is asked for.
  late bool _known = widget.mode == PinSetMode.set;

  @override
  void initState() {
    super.initState();
    if (!_known) _watchWait();
  }

  /// The new PIN as first typed, until it is typed again.
  String? _first;
  String? _problem;
  bool _busy = false;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// Draws the wait's line again each second while one runs.
  void _watchWait() {
    if (_tick != null) return;
    final refresh = core.accountLockRefresh(widget.lock.wait.inMicroseconds);
    if (refresh == null) return;
    _tick = Timer.periodic(Duration(milliseconds: refresh), (_) {
      if (!mounted) return;
      if (core.accountLockRefresh(widget.lock.wait.inMicroseconds) == null) {
        _tick?.cancel();
        _tick = null;
      }
      setState(() {});
    });
  }

  Future<void> _typed(String pin) async {
    if (_busy) return;
    final lock = widget.lock;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      String next([bool? checked]) => core.lockPinAction(
        mode: widget.mode.name, known: _known, checked: checked, same: _first == null ? null : _first == pin,
      );
      var action = next();
      if (action == 'check') action = next(await lock.check(pin));
      if (!mounted) return;
      switch (action) {
        case 'retry':
          _problem = 'Wrong PIN. Try again.';
          _watchWait();
          return;
        case 'accept':
          Navigator.of(context).pop(true);
          return;
        case 'remove':
          await lock.remove();
          if (mounted) {
            toast(context, 'The app is no longer locked');
            Navigator.of(context).maybePop();
          }
          return;
        case 'choose':
          _known = true;
          return;
        case 'repeat':
          _first = pin;
          return;
        case 'mismatch':
          _first = null;
          _problem = 'Those two weren\'t the same. Start again.';
          return;
        case 'save':
          break;
        default:
          return;
      }
      await lock.setPin(pin);
      if (mounted) {
        if (widget.forHiddenChats) {
          Navigator.of(context).pop(true);
          return;
        }
        toast(context, widget.mode == PinSetMode.change ? 'Your PIN is changed' : 'The app is locked with your PIN');
        Navigator.of(context).maybePop();
      }
    } catch (_) {
      _first = null;
      _problem = 'The PIN couldn\'t be kept on this device. Nothing changed.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final lock = widget.lock;
    final wait = !_known ? lock.wait : Duration.zero;
    final waiting = wait > Duration.zero;
    final line = waiting
        ? 'Too many wrong tries. Try again in ${AppLock.waitWords(wait)}.'
        : _busy
            ? 'One moment…'
            : _problem ?? (!_known ? 'Enter your PIN now' : (_first == null ? 'Choose a PIN of 4 to 8 digits' : 'Type it again'));
    return GhostPage(
      title: widget.forHiddenChats ? (widget.mode == PinSetMode.set ? 'Set a hidden chats PIN'.t : 'Unlock hidden chats'.t) : switch (widget.mode) { PinSetMode.set => 'Set a PIN', PinSetMode.change => 'Change PIN', PinSetMode.off => 'Turn off the lock', PinSetMode.ask => 'Confirm with your PIN'.t },
      body: SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(6), t.space(6), t.space(6), t.space(8) + MediaQuery.paddingOf(context).bottom),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(line, key: const ValueKey('pin-set-line'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('md'), color: waiting || _problem != null ? t.danger : t.color('app-ink'), height: 1.4)),
            SizedBox(height: t.space(5)),
            PinPad(
              enabled: !_busy && !waiting,
              onSubmit: _typed,
              submitLabel: !_known ? 'Next' : (_first == null ? 'Next' : 'Set this PIN'),
              submitIcon: !_known || _first == null ? Lucide.check : Lucide.lock,
            ),
          ]),
        ),
      ),
    );
  }
}

/// Recovery guidance for a phone or a paired computer. Standalone accounts
/// use the separate sign-out confirmation on the lock screen.
String lockRecoveryText(String system, {String? folder}) => switch (system) {
  'android' => 'The way back in is to delete what the app keeps on this phone: open Android\'s Settings, then Apps, Uplink, Storage, and clear its storage. That signs this phone out and deletes its conversations with friends and other networks, its spaces and its choices. Your texts are kept by Android and stay. Your friends and circles stay with your account, and come back when you sign in again.',
  'ios' => 'The way back in is to delete Uplink from this iPhone and install it again, then pair it with your phone again. Your phone keeps everything of its own.',
  _ => 'The way back in is to close Uplink and delete its folder on this computer${folder == null ? '' : ' ($folder)'}, then open it and pair it with your phone again. That deletes everything the app keeps here. Your phone keeps everything of its own.',
};


/// The name an authenticator app shows for the code: the person's username where they have one, else this device.
String _codeWho() {
  final name = Me.instance.username;
  if (name != null && name.isNotEmpty) return name;
  if (kIsWeb) return 'Uplink';
  if (PlatformInfo.isAndroid) return 'Android';
  if (PlatformInfo.isIOS) return 'iPhone';
  if (PlatformInfo.isMacOS) return 'Mac';
  if (PlatformInfo.isWindows) return 'Windows';
  return 'Linux';
}

/// Setting the authenticator app up as a second step (opened after the PIN): a new secret as a QR code and as text to
/// copy, then the code the app makes from it typed back, and only then kept ([AppLock.turnOnCode]). Put away before
/// that, nothing changes.
class AuthenticatorSetupScreen extends StatefulWidget {
  const AuthenticatorSetupScreen({super.key, required this.lock, this.who});
  final AppLock lock;

  /// The name in the authenticator's list; the person's username or this device where not given.
  final String? who;

  @override
  State<AuthenticatorSetupScreen> createState() => _AuthenticatorSetupScreenState();
}

class _AuthenticatorSetupScreenState extends State<AuthenticatorSetupScreen> {
  late final String _secret = widget.lock.newCodeSecret();
  bool _busy = false;
  String? _problem;

  final _authenticator = TextEditingController();

  @override
  void dispose() {
    _authenticator.dispose();
    super.dispose();
  }

  Future<void> _typed() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      if (await widget.lock.turnOnCode(_secret, _authenticator.text)) {
        if (mounted) {
          toast(context, 'Your authenticator app is set up'.t);
          Navigator.of(context).maybePop();
        }
        return;
      }
      _problem = 'That code isn\'t right. Check the time on both devices and try again.'.t;
    } catch (_) {
      _problem = 'That couldn\'t be kept on this device. Nothing changed.'.t;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final link = core.lockLink(_secret, widget.who ?? _codeWho());
    // In fours, as authenticator apps print a key; read left to right in every language.
    final grouped = [for (var i = 0; i < _secret.length; i += 4) _secret.substring(i, min(i + 4, _secret.length))].join(' ');
    Widget words(String s) => Text(s, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2'), height: 1.45));
    return GhostPage(
      title: 'Set up an authenticator app'.t,
      body: SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(6), t.space(6), t.space(6), t.space(8) + MediaQuery.paddingOf(context).bottom),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: t.lenOf('24rem')),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              words('Scan this with Authy, Google Authenticator, 1Password or another authenticator app, or paste the key into it.'.t),
              SizedBox(height: t.space(4)),
              QrView(key: const ValueKey('lock-code-qr'), data: link, size: 200, label: 'The authenticator key, as a QR code'.t),
              SizedBox(height: t.space(3)),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(grouped, key: const ValueKey('lock-code-secret'), textAlign: TextAlign.center, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink')).copyWith(fontFamily: 'monospace', letterSpacing: 1)),
              ),
              SizedBox(height: t.space(2)),
              PairButton(
                key: const ValueKey('lock-code-copy'),
                label: 'Copy the key'.t,
                icon: Lucide.copy,
                quiet: true,
                onPressed: () => copyWithFeedback(context, _secret, 'Copied'.t),
              ),
              SizedBox(height: t.space(6)),
              Text(
                _problem ?? (_busy ? 'One moment…'.t : 'Enter the 6-digit code it shows'.t),
                key: const ValueKey('lock-code-line'),
                textAlign: TextAlign.center,
                style: pageText(t, t.fontSize('md'), color: _problem != null ? t.danger : t.color('app-ink'), height: 1.4),
              ),
              SizedBox(height: t.space(4)),
              VerificationCode(
                controller: _authenticator,
                label: 'Verification code'.t,
                digits: 6,
                // Leave the QR code visible until the phone user opens the keyboard.
                autofocus: widget.lock.desktop,
                busy: _busy,
                invalid: _problem != null,
                onChanged: () {
                  if (_problem != null) setState(() => _problem = null);
                },
                onSubmit: _typed,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A security key named and added ([AppLock.addKey]: touched as the page asks), or one added before renamed
/// ([renaming]). Opened after the PIN.
class SecurityKeyNameScreen extends StatefulWidget {
  const SecurityKeyNameScreen({super.key, required this.lock, this.renaming});
  final AppLock lock;
  final LockKey? renaming;

  @override
  State<SecurityKeyNameScreen> createState() => _SecurityKeyNameScreenState();
}

class _SecurityKeyNameScreenState extends State<SecurityKeyNameScreen> {
  late final _name = TextEditingController(text: widget.renaming?.name ?? (widget.lock.keys.isEmpty ? 'YubiKey' : 'YubiKey ${widget.lock.keys.length + 1}'));
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final name = core.accountKeyName(_name.text);
    if (_busy || name == null) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final r = widget.renaming;
      if (r != null) {
        await widget.lock.renameKey(r.id, name);
      } else if (await widget.lock.addKey(name, userName: _codeWho()) == null) {
        final e = widget.lock.keyError;
        _problem = e == null ? 'The key wasn\'t added. Try again.'.t : appLockKeyErrorWords(e);
        return;
      }
      if (mounted) {
        toast(context, r != null ? 'The security key is renamed'.t : 'Your security key is added'.t);
        Navigator.of(context).maybePop();
      }
    } catch (_) {
      _problem = 'That couldn\'t be kept on this device. Nothing changed.'.t;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final adding = widget.renaming == null;
    return GhostPage(
      title: adding ? 'Add a security key'.t : 'Rename the security key'.t,
      body: SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(4), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
        child: PaneSection(
          title: 'Name',
          footer: _problem != null
              ? Text(_problem!, key: const ValueKey('lock-key-problem'), style: pageText(t, t.fontSize('sm'), color: t.danger))
              : adding
                  ? const Tr('Your key is asked to make a sign-in for Uplink on this device. Its public half is kept with the lock; the key keeps the rest.')
                  : null,
          children: [
            SettingRowBox(
              child: GlacierInput(
                key: const ValueKey('lock-key-name'),
                controller: _name,
                ariaLabel: 'Name',
                maxLength: 40,
                size: GlacierFieldSize.md,
                onSubmitted: (_) => unawaited(_go()),
              ),
            ),
            SettingRow(
              key: const ValueKey('lock-key-go'),
              icon: AppIcon(adding ? Lucide.usb : Lucide.check, size: 18),
              label: _busy ? (adding ? 'Touch your security key'.t : 'One moment…'.t) : (adding ? 'Add this key'.t : 'Save'),
              disabled: _busy,
              onPress: () => unawaited(_go()),
            ),
          ],
        ),
      ),
    );
  }
}
