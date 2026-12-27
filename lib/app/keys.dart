import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app_state.dart';
import '../desktop/mini_window.dart' show CallMini;
import '../sms.dart' show Sms;
import '../ui/chat/markdown_field.dart';

/// The app's keyboard commands and push to talk: what each does, the keys it is on unless changed, and the keys the
/// person chose, kept with the app's choices ('keys'). Settings › Keyboard shortcuts lists and changes them
/// (lib/ui/settings/settings_panes.dart); the frame listens for them (lib/ui/shell/shell.dart).
///
/// They are heard while the app is in front, on a computer and on a phone or tablet with a keyboard. A command with
/// Cmd (Ctrl on Windows and a phone), Ctrl or Alt in it works while typing; one on a key alone (push to talk's ` and
/// the like) does not fire while the cursor is in a text field, so it can still be typed.
enum KeyCommand {
  pushToTalk('Push to talk', 'Hold to talk in a call while push to talk is on', group: 'Calls'),
  toggleMute('Mute or unmute', 'In a call', group: 'Calls'),
  toggleDeafen('Deafen or undeafen', 'In a call', group: 'Calls'),
  leaveCall('Leave the call', 'In a call', group: 'Calls'),
  // GMFB-41 ("An always-on-top call overlay for games on desktop"): lib/desktop/mini_window.dart.
  miniWindow('Mini window', 'The call in a small window above every other, and back', group: 'Calls'),
  newChat('Start something new', 'A chat, a group, a space or a circle', group: 'Go to'),
  search('Search', 'The conversations\' search', group: 'Go to'),
  messages('Messages', 'The list of conversations', group: 'Go to'),
  contacts('Contacts', null, group: 'Go to'),
  archive('Archive', null, group: 'Go to'),
  voice('Spaces', 'Spaces and the call you are in', group: 'Go to'),
  settings('Settings', null, group: 'Go to'),
  receiveDrop('Receive Drop', null, group: 'Go to'),
  plugins('Plugins', null, group: 'Go to'),
  closePage('Close the page', 'The conversation or page open beside the list', group: 'Go to'),
  toggleSidebar('Show or hide the list', 'Beside a conversation, on a wide window', group: 'Go to'),
  shortcuts('Keyboard shortcuts', 'This list', group: 'Go to'),
  // The title strip's arrows (lib/ui/shell/nav_history.dart).
  back('Back', 'To where you were before', group: 'Go to'),
  forward('Forward', 'To where you came back from', group: 'Go to'),
  // GMFB-41 (from the Uplink gap review: "Customization: ... keybinds"): moving between conversations and formatting
  // what is written.
  // The command palette since 2026-12-11 (lib/ui/command_palette/command_palette.dart): it was Jump to a
  // conversation, the quick switcher, and is kept under its old name, so the keys
  // someone chose for it are still its keys.
  quickSwitch('Command palette', 'Go to a conversation, a circle or a page by name, or run a command', group: 'Conversations'),
  nextChat('Next conversation', 'The one below in the list', group: 'Conversations'),
  previousChat('Previous conversation', 'The one above in the list', group: 'Conversations'),
  markRead('Mark all as read', 'Every conversation in the tab shown', group: 'Conversations'),
  bold('Bold', 'The words chosen, or what you type next', group: 'Writing'),
  italic('Italic', 'The words chosen, or what you type next', group: 'Writing'),
  code('Code', 'The words chosen, or what you type next', group: 'Writing'),
  // GMFB-35 ("Composer shortcuts"): the rest of what a message can be written with.
  strike('Strikethrough', 'The words chosen, or what you type next', group: 'Writing'),
  spoiler('Spoiler', 'Hidden until pressed: the words chosen, or what you type next', group: 'Writing'),
  quote('Quote', 'The lines chosen, or the line the cursor is on', group: 'Writing');

  const KeyCommand(this.label, this.hint, {required this.group});

  /// What Settings calls it, the line under that where it has one, and the heading it is listed under.
  final String label;
  final String? hint;
  final String group;
}

/// A key and what is held with it. [primary] is Cmd on a Mac and Ctrl elsewhere, as an app's shortcuts are.
@immutable
class KeyBinding {
  const KeyBinding(this.key, {this.primary = false, this.shift = false, this.alt = false, this.control = false});

  final LogicalKeyboardKey key;
  final bool primary;
  final bool shift;
  final bool alt;

  /// Ctrl as itself on a Mac, where [primary] is Cmd; on the others it is [primary].
  final bool control;

  /// Studio runs the desktop shell in Chrome. Follow the host keyboard there
  /// while keeping the browser client's existing Ctrl shortcuts.
  static bool get _mac => kIsWeb ? !Sms.browser && defaultTargetPlatform == TargetPlatform.macOS : PlatformInfo.isMacOS;

  /// Whether it holds a key that is not typed: it works while the cursor is in a field.
  bool get chord => primary || alt || control;

  /// As it is kept: the key's id under 'k', and a 1 under 'p', 's', 'a' or 'c' for each thing held with it.
  Map<String, Object> toJson() => {'k': key.keyId, if (primary) 'p': 1, if (shift) 's': 1, if (alt) 'a': 1, if (control) 'c': 1};

  static KeyBinding? fromJson(Object? j) {
    if (j is! Map || j['k'] is! int) return null;
    final key = LogicalKeyboardKey.findKeyByKeyId(j['k'] as int);
    if (key == null) return null;
    return KeyBinding(key, primary: j['p'] == 1, shift: j['s'] == 1, alt: j['a'] == 1, control: j['c'] == 1);
  }

  /// The binding made by a key pressed now, with what is held: what a person sets in Settings.
  static KeyBinding? pressed(KeyEvent e) {
    final k = e.logicalKey;
    if (_modifier(k)) return null;
    final held = HardwareKeyboard.instance;
    final meta = held.isMetaPressed, ctrl = held.isControlPressed;
    return KeyBinding(
      k,
      primary: _mac ? meta : ctrl,
      control: _mac && ctrl,
      shift: held.isShiftPressed,
      alt: held.isAltPressed,
    );
  }

  /// A key that is only ever held with another: pressed by itself it is no binding.
  static bool _modifier(LogicalKeyboardKey k) => {
        LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, LogicalKeyboardKey.shift,
        LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight, LogicalKeyboardKey.control,
        LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight, LogicalKeyboardKey.alt,
        LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight, LogicalKeyboardKey.meta,
        LogicalKeyboardKey.fn, LogicalKeyboardKey.capsLock,
      }.contains(k);

  /// Whether [e] is this key with exactly what this holds held (Shift and the rest must match, so Cmd+Shift+M is not
  /// Cmd+M).
  bool matches(KeyEvent e) {
    if (!_same(e.logicalKey, key)) return false;
    final held = HardwareKeyboard.instance;
    final meta = held.isMetaPressed, ctrl = held.isControlPressed;
    final wantMeta = _mac && primary, wantCtrl = _mac ? control : primary;
    return meta == wantMeta && ctrl == wantCtrl && held.isShiftPressed == shift && held.isAltPressed == alt;
  }

  /// The same key, either side's for a modifier used alone and the number row's or the keypad's Enter.
  static bool _same(LogicalKeyboardKey a, LogicalKeyboardKey b) {
    if (a == b) return true;
    bool enter(LogicalKeyboardKey k) => k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;
    return enter(a) && enter(b);
  }

  /// How it is written: "Cmd+Shift+M" on a Mac, "Ctrl+Shift+M" elsewhere.
  String get label {
    final name = _keyName(key);
    // In words, not ⌘ and ⇧: the app's own font has no such signs.
    if (_mac) return [if (primary) 'Cmd', if (control) 'Ctrl', if (alt) 'Option', if (shift) 'Shift', name].join('+');
    return [if (primary || control) 'Ctrl', if (alt) 'Alt', if (shift) 'Shift', name].join('+');
  }

  static String _keyName(LogicalKeyboardKey k) {
    if (k == LogicalKeyboardKey.backquote) return '`';
    if (k == LogicalKeyboardKey.space) return 'Space';
    if (k == LogicalKeyboardKey.escape) return 'Esc';
    if (k == LogicalKeyboardKey.comma) return ',';
    if (k == LogicalKeyboardKey.slash) return '/';
    if (k == LogicalKeyboardKey.enter) return 'Enter';
    if (k == LogicalKeyboardKey.backslash) return '\\';
    if (k == LogicalKeyboardKey.arrowUp) return 'Up';
    if (k == LogicalKeyboardKey.arrowDown) return 'Down';
    if (k == LogicalKeyboardKey.arrowLeft) return 'Left';
    if (k == LogicalKeyboardKey.arrowRight) return 'Right';
    final label = k.keyLabel;
    return label.isEmpty ? (k.debugName ?? '?') : (label.length == 1 ? label.toUpperCase() : label);
  }

  @override
  bool operator ==(Object other) => other is KeyBinding && other.key == key && other.primary == primary && other.shift == shift && other.alt == alt && other.control == control;

  @override
  int get hashCode => Object.hash(key, primary, shift, alt, control);
}

/// Which keys each command is on now: its own unless the person chose others. Tells its listeners on any change.
class Keys extends ChangeNotifier {
  Keys._();
  static final Keys instance = Keys._();

  /// A fresh one, for a test.
  @visibleForTesting
  factory Keys.forTest() => Keys._();

  AppState? _app;

  String _kept = '{}';
  core.ShortcutDevice? _device;
  Map<KeyCommand, core.ShortcutRow>? _rows;

  static core.ShortcutDevice get _here => (calls: Sms.callsHere, mini: CallMini.here, browser: Sms.browser);
  static Map<KeyCommand, core.ShortcutRow> _read(core.ShortcutList table) => {
    for (final row in table.rows) KeyCommand.values.byName(row.name): row,
  };
  core.ShortcutRow _row(KeyCommand command) {
    final device = _here;
    if (_device != device || _rows == null) {
      _rows = _read(core.shortcutList(kept: _kept, device: device, name: '', reset: false));
      _device = device;
    }
    return _rows![command]!;
  }

  static KeyBinding? _binding(core.ShortcutKey? b) {
    if (b == null) return null;
    final key = LogicalKeyboardKey.findKeyByKeyId(b.key);
    return key == null ? null : KeyBinding(key, primary: b.primary, shift: b.shift, alt: b.alt, control: b.control);
  }
  static core.ShortcutKey _wire(KeyBinding b) => (key: b.key.keyId, primary: b.primary, shift: b.shift, alt: b.alt, control: b.control);

  /// The conversation list's search field, while it is on the screen: what [KeyCommand.search] puts the cursor in.
  static final searchFocus = FocusNode(debugLabel: 'conversations search');

  /// The keys each command is on until changed.
  static final _base = _read(core.shortcutList(kept: '{}', device: _here, name: '', reset: false));
  static final defaults = Map<KeyCommand, KeyBinding>.unmodifiable(_base.map((k, v) => MapEntry(k, _binding(v.usual)!)));
  static final markers = Map<KeyCommand, String>.unmodifiable({
    for (final e in _base.entries) if (e.value.marker != null) e.key: e.value.marker!,
  });

  void start(AppState app) {
    _app = app;
    _kept = app.choice('keys', '{}');
    _rows = null;
    notifyListeners();
  }

  /// Reads the keys again: chosen on another device of the account (lib/account/shared_parts.dart).
  void reread() {
    if (_app case final app?) start(app);
  }

  /// Push to talk: in a call the microphone is off unless its key is held. Off unless switched on.
  bool get pushToTalk => _app?.flag('push_to_talk', fallback: false) ?? false;
  void setPushToTalk(bool on) {
    _app?.setFlag('push_to_talk', on);
    notifyListeners();
  }

  /// The keys [c] is on: the person's, or its own; null where it is on none.
  KeyBinding? of(KeyCommand c) => _binding(_row(c).bound);

  bool changed(KeyCommand c) => _row(c).changed;

  static String? reservedFor(KeyBinding b) => switch (core.shortcutReserved(_wire(b), KeyBinding._mac)) {
    'copy' => 'Copy', 'paste' => 'Paste', 'cut' => 'Cut', 'all' => 'Select all',
    'undo' => 'Undo', 'redo' => 'Redo', 'quit' => 'Quit', _ => null,
  };

  /// The command already on this binding, for the confirmation dialog.
  KeyCommand? usedBy(KeyBinding b, {KeyCommand? except}) =>
      KeyCommand.values.where((c) => c != except && of(c) == b).firstOrNull;

  /// Puts [c] on [b] (null: on no key). Another command on the same keys is taken off them.
  void set(KeyCommand c, KeyBinding? b) => _change(c.name, b, false);
  void reset(KeyCommand c) => _change(c.name, null, true);
  void resetAll() => _change('', null, true);

  void _change(String name, KeyBinding? binding, bool reset) {
    final device = _here;
    final table = core.shortcutList(kept: _kept, device: device, name: name, binding: binding == null ? null : _wire(binding), reset: reset);
    _device = device;
    _kept = table.kept;
    _rows = _read(table);
    _app?.set('keys', _kept);
    notifyListeners();
  }

  static bool offered(KeyCommand c) => instance._row(c).offered;

  /// The command [e] is, given whether the cursor is in a text field ([typing]): one on a key alone is not taken
  /// from someone typing, and one of something this device hasn't got ([offered]) is no command here.
  KeyCommand? commandFor(KeyEvent e, {required bool typing}) {
    for (final c in KeyCommand.values) {
      final row = _row(c);
      if (!row.offered || typing && !row.typing) continue;
      final b = _binding(row.bound);
      if (b == null || !b.matches(e)) continue;
      return c;
    }
    return null;
  }

  /// The field the cursor is in, where it is one that formats its words (the composer of a chat that shows
  /// formatting: not a text, which would show the asterisks as written). Null anywhere else.
  static MarkdownController? get formatting {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return null;
    final field = ctx.widget is EditableText ? ctx.widget as EditableText : ctx.findAncestorWidgetOfExactType<EditableText>();
    final c = field?.controller;
    if (c is! MarkdownController || !(c.dims?.call() ?? true)) return null;
    return c;
  }

  /// Puts [command]'s markers round the words chosen in the field the cursor is in, or for Quote "> " before each of
  /// their lines: false where it is in none that formats, so the key goes on to whatever else wants it.
  static bool format(KeyCommand command) {
    final marker = markers[command];
    final field = formatting;
    if (field == null || (marker == null && command != KeyCommand.quote)) return false;
    if (marker == null) {
      field.quoteSelection();
    } else {
      field.wrapSelection(marker);
    }
    return true;
  }

  /// Where Next and Previous conversation go in a list of [length]: [by] rows on from [at], held at the ends; the first
  /// or the last where [at] is -1 (none of the list's is open).
  static int stepTo(int length, int at, int by) => core.shortcutStep(length: length, at: at, by: by);

  /// Whether the cursor is in a text field now.
  static bool get typing {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }
}
