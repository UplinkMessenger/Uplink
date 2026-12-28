import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_voice/voice_settings.dart' show VoiceChoices;

import 'appearance/custom_theme.dart';
import 'appearance/looks.dart';
import 'sms.dart';
import 'store_build.dart';

/// What the app remembers of the person's choices: Android's SharedPreferences ("ui"), read once and written through
/// the channel. The native side reads the same file where a choice is its to act on (delivery and read reports as a
/// message is sent, previews and the code button as a notification is made). Calls' settings read their choices here
/// ([VoiceChoices], packages/uplink_voice).
class AppState extends ChangeNotifier implements VoiceChoices {
  Brightness _systemBrightness = Brightness.light;

  // Every getter in one frame sees the same derived choices. Compare
  // the inputs, including system brightness, so restores and previews
  // that replace preferences without notifications also invalidate it.
  Object? _displayInputs;
  late core.SettingsDisplay _shown;
  core.SettingsDisplay get _display {
    final dark = _systemBrightness == Brightness.dark;
    final chosen = choice(Look.pref, ''), color = choice('bubble', ''), scale = choice('text_scale', '');
    final inputs = (theme, dark, chosen, color, scale, textSize);
    if (_displayInputs != inputs) {
      _shown = core.settingsDisplay(theme: theme, dark: dark, chosen: chosen, bubble: color, scale: scale, size: textSize);
      _displayInputs = inputs;
    }
    return _shown;
  }

  Look get defaultLook => Look.named(_display.defaultLook);

  /// Every choice, a string under its key, as last read or set.
  final Map<String, String> _prefs = {};

  core.Core? _running;
  bool _readLegacy = false;

  /// Keep the old copy for Android and earlier versions. That copy can have
  /// changed while the app was away, so give it to each new core as a whole.
  void keepSettings(core.Core running) {
    _running = running;
    running.add(core.CorePart(begin: _begin));
  }

  void _begin(core.Core running) {
    if (!identical(running, _running)) return;
    // A failed read is not an empty snapshot. Keep the last committed rows.
    if (!_readLegacy) {
      _recover(running).ignore();
      return;
    }
    running.settingsBegin([for (final MapEntry(:key, :value) in _prefs.entries) (name: key, value: value)]).ignore();
  }

  Future<void> _recover(core.Core running) async {
    await running.settingsBegin(null);
    if (!identical(running, _running) || _readLegacy) return;
    if (_prefs.isNotEmpty) {
      await running.settingsChange([for (final MapEntry(:key, :value) in _prefs.entries) (name: key, value: value)]);
    }
    if (!identical(running, _running) || _readLegacy) return;
    final kept = await running.settingsChanges().first;
    if (!identical(running, _running) || _readLegacy) return;
    // A choice made while reading is newer than the database snapshot.
    final before = _prefs.length;
    for (final one in kept.changes) {
      if (one.value case final value?) _prefs.putIfAbsent(one.name, () => value);
    }
    if (_prefs.length != before) {
      pluginsStamp++;
      choicesChanged?.call(this);
      notifyListeners();
    }
  }

  void endSettings(core.Core running) {
    if (identical(running, _running)) _running = null;
  }

  void _write(String key, String value) {
    _prefs[key] = value;
    _running?.settingsChange([(name: key, value: value)]).ignore();
    Sms.instance.setPref(key, value);
  }

  /// Reads the choices, once, before anything is drawn. Where they cannot be read every choice is its default.
  Future<void> load() async {
    _systemBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    try {
      _prefs.addAll(await Sms.instance.prefs());
      _readLegacy = true;
      if (_running case final running?) _begin(running);
    } catch (_) {}
    // A look that has been taken out of the app is Uplink from here on (lib/appearance/looks.dart).
    Look.settle(this);
  }

  /// Read again from Android, which changed some itself: a chat background that someone shared.
  Future<void> reload() async {
    try {
      final next = await Sms.instance.prefs();
      _prefs
        ..clear()
        ..addAll(next);
      _readLegacy = true;
      if (_running case final running?) _begin(running);
      pluginsStamp++;
      choicesChanged?.call(this);
      notifyListeners();
    } catch (_) {}
  }

  /// What was chosen under [key], or [fallback] where nothing was.
  @override
  String choice(String key, String fallback) => _prefs[key] ?? fallback;

  /// The choices whose keys start with [prefix] (Uplink's own lists of a network's chats: lib/chat/kept_lists.dart).
  Map<String, String> withPrefix(String prefix) => {for (final e in _prefs.entries) if (e.key.startsWith(prefix)) e.key: e.value};

  /// A switch: on unless it was switched off ([fallback] false: off unless switched on).
  @override
  bool flag(String key, {bool fallback = true}) => _flag(key, fallback);

  // Row builders read the same switches hundreds of times. Compare the
  // actual inputs, including silent restores. Bound dynamic plugin keys.
  final _flags = <String, ({String? value, bool? fallback, bool computer, bool store, bool on})>{};

  bool _flag(String key, bool? fallback) {
    final value = _prefs[key], computer = Sms.computer, store = StoreBuild.on;
    final last = _flags[key];
    if (last != null && last.value == value && last.fallback == fallback && last.computer == computer && last.store == store) return last.on;
    final on = core.settingsFlag(name: key, value: value, fallback: fallback, computer: computer, store: store);
    if (_flags.length >= 128 && last == null) _flags.clear();
    _flags[key] = (value: value, fallback: fallback, computer: computer, store: store, on: on);
    return on;
  }

  /// A choice changed: kept, and everything drawn from the choices drawn again. One set to what it already is changes
  /// nothing and draws nothing (docs/reports/performance-audit.md: every write used to rebuild the whole app).
  void set(String key, String value) {
    if (_prefs[key] == value) return;
    final effect = core.settingsEffect(key);
    if (effect.plugins) pluginsStamp++;
    _write(key, value);
    if (effect.filters) choicesChanged?.call(this);
    notifyListeners();
  }

  /// Told when a plugin's choice, a filter choice or a filing changes, or the choices are read again: the rules that
  /// hush a hidden kind's notifications are written again from them (lib/plugins/notify_hush.dart, GMFB-18).
  static void Function(AppState app)? choicesChanged;

  /// Something kept here that no screen draws from these choices: a store's own bookkeeping (when a space was last
  /// seen, a space's messages), whose owner tells its own listeners, or what is read only as something opens (the
  /// reactions and emoji used most). Kept as [set] keeps, and nothing is drawn again for it: a write a second while the
  /// app is open must not rebuild the app.
  void keep(String key, String value) {
    if (_prefs[key] == value) return;
    _write(key, value);
    kept?.call(key);
  }

  /// Told of each choice [keep] keeps, which no listener is: what the account's devices share may be among them
  /// (lib/account/shared_choices.dart).
  static void Function(String key)? kept;

  void setFlag(String key, bool on) => set(key, on ? 'on' : 'off');

  /// Plugins (lib/plugins/registry.dart) keep their switches and their own choices here, under `plugin…`. This goes
  /// up whenever one of those changes, so that what was worked out from them is worked out again.
  int pluginsStamp = 0;

  /// Something the screens draw from has changed that is not one of these choices: the phone's wallpaper palette.
  void changed() => notifyListeners();

  /// system, light, dark.
  String get theme => choice('theme', 'dark');
  void setTheme(String v) => set('theme', v);

  /// The emoji set (lib/emoji/emoji_sets.dart): 'system' is the phone's own.
  String get emoji => choice('emoji', 'system');
  void setEmoji(String v) => set('emoji', v);

  /// Orbit supplies the reply color in dark mode. A chosen color overrides it.
  String get bubble => _display.bubble;
  void setBubble(String v) => set('bubble', v);

  /// The look of the whole app (lib/appearance/looks.dart).
  Look get look => Look.named(_display.look);

  /// Choosing a look makes your bubbles the look's own ('theme'); going back to Uplink puts back the colour they had
  /// under Uplink (white where none was chosen), unless a colour was chosen since. Leaving Uplink keeps that colour
  /// (`bubble_before_look`), where it was thrown away and Pink came back as white, and Ghost Keyboard's enter key with
  /// it. The look already chosen changes nothing, so a tap on its card keeps a colour picked under it. Ghost Keyboard
  /// is told the nearest of its colours first (`theme_bubble`, AccentSync.kt), so the 'theme' that follows already has
  /// a colour it knows.
  ///
  /// Each look keeps the pack it was last drawn in ([Look.packPref]), noted as it is left and as it is chosen, so
  /// choosing the look again brings its pack back ([Look.last]): Uplink in Lamplight is still in Lamplight after a
  /// while in Sharp.
  void setLook(Look l) => _choose(l.name, false);

  void settleLook() => _choose('', CustomTheme.used(this) != null);

  void _choose(String name, bool custom) {
    final changes = core.settingsLook(
      current: look.name,
      next: name,
      prefs: [
        for (final key in const [Look.pref, 'bubble', 'bubble_before_look'])
          if (_prefs[key] case final value?) (name: key, value: value),
      ],
      custom: custom,
    );
    for (final change in changes) {
      if (change.draw) {
        set(change.name, change.value);
      } else {
        keep(change.name, change.value);
      }
    }
  }

  /// The size of a message's words as it was chosen before there was a slider: small, default, large, larger. Still
  /// read where no percent has been chosen ([textPercent]), so a size chosen in an older version stays as it was.
  String get textSize => choice('text_size', 'default');

  /// The ends of the text size slider, in percent, and [percent] brought to a step of five between them. 150% is
  /// where the dense screens (the list of conversations, a conversation, Settings) still fit a phone.
  static const textSmallest = 80, textLargest = 150;
  static int textStep(num percent) => core.settingsTextStep(percent.toDouble());

  /// The size of all the app's words, in percent of the device's own (GMFB-41: "a text-size slider"): the number
  /// kept under `text_scale`, or, where none has been, what the old four sizes were (90, 100, 115, 130). Laid over
  /// the whole app at its root (lib/ui/common/text_scale.dart), where the old sizes changed a message's words only.
  int get textPercent => _display.percent;

  void setTextPercent(int percent) => set('text_scale', '${textStep(percent)}');

  /// The face everything is drawn in: 'default', each look's own, or 'readable', Atkinson Hyperlegible Next, for
  /// anyone who finds letters hard to tell apart (GMFB-41; lib/appearance/looks.dart stamps it).
  String get font => choice('font', 'default');
  void setFont(String v) => set('font', v);

  /// Interface transitions, separate from the effects attached to a message.
  String get motion => choice('interface_motion', 'subtle');
  void setMotion(String value) => set('interface_motion', value);

  /// Whether messages set off their effects (lib/chat/effects.dart).
  bool get effects => flag('effects');
  void setEffects(bool v) => setFlag('effects', v);

  /// One to three emoji alone are drawn large.
  bool get bigEmoji => flag('big_emoji');

  /// Reaction texts are hung on their messages (lib/chat/reactions.dart); off shows every text as it came.
  bool get foldReactions => flag('fold_reactions');

  /// The keyboard's Enter sends, where it otherwise starts a new line.
  /// Settings › Messages › Enter sends: on a computer unless turned off, as every desktop messenger has it; on a phone
  /// off unless turned on.
  bool get enterSends => _flag('enter_sends', null);

  /// Picture and group messages ask the other phone to say when they are read.
  bool get readReports => flag('read_reports');
  void setReadReports(bool v) => setFlag('read_reports', v);

  /// The app's choices from anywhere under [AppScope]; whatever asks is built again when one changes.
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_AppScope>()!.state;
  static AppState? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_AppScope>()?.state;
}

/// Puts [state] over the app, for [AppState.of], and rebuilds what reads it each time the state says it changed.
class AppScope extends StatefulWidget {
  const AppScope({super.key, required this.state, required this.child});
  final AppState state;
  final Widget child;

  @override
  State<AppScope> createState() => _AppScopeState();
}

class _AppScopeState extends State<AppScope> with WidgetsBindingObserver {
  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state._systemBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }

  @override
  void didUpdateWidget(AppScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != state) state._systemBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }

  @override
  void didChangePlatformBrightness() {
    final previous = state.look;
    state._systemBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (previous != state.look) state.changed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final scope = _AppScope(state: state, version: Object(), child: widget.child);
          // Keep media changes (e.g. keyboard insets) out of the preference
          // listener, and preserve the navigator when motion is toggled.
          return Builder(builder: (context) {
            final media = MediaQuery.maybeOf(context);
            if (media == null) return scope;
            return MediaQuery(data: state.motion == 'off' ? media.copyWith(disableAnimations: true) : media, child: scope);
          });
        },
      );
}

/// The inherited half of [AppScope].
class _AppScope extends InheritedWidget {
  const _AppScope({required this.state, required this.version, required super.child});
  final AppState state;

  /// A new object each time the state changed: the state itself is the same one, so it cannot show the change.
  final Object version;

  @override
  bool updateShouldNotify(_AppScope old) => old.version != version;
}
