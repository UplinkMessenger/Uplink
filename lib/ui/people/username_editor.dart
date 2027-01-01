import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import 'premium_username_badge.dart';
import 'premium_mark.dart';
import 'free_username.dart';
import '../../friends/buddies.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../common/common.dart';
import '../common/username_spotlight.dart';
import 'profile.dart' show ProfileModal;

/// Profile and Account share one explicit save, separate from the display name.
SettingRow usernameRow(BuildContext context, {String? suggestion}) {
  final current = originalShownUsername(Me.instance);
  return SettingRow(
    key: const ValueKey('edit-username'),
    icon: AppIcon(Lucide.atSign, size: 18, color: context.tokens.usernameAccent, wash: false),
    label: Me.instance.freeUsername != null ? 'Username' : current == null ? 'Choose a username' : 'Change username',
    value: current != null ? Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text('@$current', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(context.tokens, 14, color: context.tokens.usernameAccent, weight: 'semibold'))),
      PremiumUsernameBadge(id: '', username: current, me: true),
    ]) : suggestion == null ? null : Text('@$suggestion'),
    onPress: () => Me.instance.freeUsername == null ? _editUsername(context, suggestion) : openFreeUsername(context, current ?? ''),
  );
}

/// The authenticated directory supplies the linked aliases. A token found
/// in Wallet alone cannot change which name appears beside a conversation.
class RegisteredUsernames extends StatefulWidget {
  const RegisteredUsernames({super.key, this.register, this.inline = false, required this.original, required this.selected, required this.names, required this.save});
  final Widget? register;
  final bool inline;
  final String? original, selected;
  final List<String> names;
  final Future<bool> Function(String) save;
  @override
  State<RegisteredUsernames> createState() => _RegisteredUsernamesState();
}

class _RegisteredUsernamesState extends State<RegisteredUsernames> {
  String? _saving;

  Future<void> _choose(String name) async {
    if (_saving != null || name == (widget.selected ?? '')) return;
    setState(() => _saving = name);
    var saved = false;
    try {
      saved = await widget.save(name);
    } finally {
      if (mounted) {
        setState(() => _saving = null);
        if (!saved) toast(context, 'Couldn’t verify this username. Try again.'.t);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget row(String name) {
      final active = name == (widget.selected ?? '') || name.isEmpty && widget.selected == widget.original;
      final shown = name.isEmpty ? widget.original : name;
      final linked = widget.names.contains(shown);
      return UsernameTile(
        key: ValueKey('display-as-$name'),
        label: shown == null ? 'Default profile'.t : '@$shown',
        original: name.isEmpty,
        linked: linked,
        current: active,
        mark: linked && active ? PremiumMark(size: 15, color: context.tokens.usernameAccent) : null,
        status: linked ? 'Linked'.t : 'Original username'.t,
        action: _saving == name ? 'Saving…'.t : active ? null : 'Display as'.t,
        onPressed: active || _saving != null ? null : () => _choose(name),
      );
    }
    final aliases = widget.names.toSet()..removeAll(['', ?widget.original]);
    final rows = [row(''), for (final name in aliases) row(name)];
    const key = ValueKey('registered-usernames');
    if (widget.inline) {
      final t = context.tokens;
      return Column(key: key, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(height: 1, color: t.color('app-rule')),
        const SizedBox(height: 16),
        Row(children: [
          Flexible(child: Text('My usernames'.t, style: pageText(t, 14, weight: 'semibold'))),
          const SizedBox(width: 7),
          Text('${aliases.length + (widget.original == null ? 0 : 1)}', style: pageText(t, 12, color: t.color('app-ink-2'))),
        ]),
        const SizedBox(height: 6),
        ...rows,
      ]);
    }
    return PaneSection(
      key: key,
      title: 'Registered usernames',
      description: const Tr('Choose the username people see. Your original username still works.'),
      children: [...rows, ?widget.register],
    );
  }
}

/// Selecting a linked alias never calls the claim, rename or release flows.
SettingRow displayUsernameRow(BuildContext context) {
  final me = Me.instance;
  final original = originalShownUsername(me);
  final selected = me.displayAs;
  final current = selected ?? original;
  return SettingRow(
    key: const ValueKey('display-username'),
    icon: AppIcon(Lucide.eye, size: 18, color: context.tokens.usernameAccent, wash: false),
    label: 'Display as',
    value: current == null ? null : Text('@$current', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(context.tokens, 14, color: context.tokens.usernameAccent, weight: 'semibold')),
    onPress: () => chooseUsername(context, original: original, selected: selected, names: me.linkedNames,
      save: (name) => me.displayUsername(name: name, select: true)),
  );
}

Future<void> chooseUsername(BuildContext context, {required String? original, required String? selected,
    required List<String> names, required Future<bool> Function(String) save}) {
  Future<void> choose(String name) async {
    if (name == (selected ?? '')) return;
    if (!await save(name) && context.mounted) toast(context, 'Couldn’t verify this username. Try again.'.t);
  }
  return showChoices(context, title: 'Display as'.t, choices: [
    Choice(original == null ? 'Default profile'.t : '@$original', Lucide.atSign, () => unawaited(choose('')),
      selected: selected == null, hint: 'Your original username still works.'.t),
    for (final name in names)
      if (name != original)
        Choice('@$name', Lucide.check, () => unawaited(choose(name)), selected: selected == name, mark: const PremiumMark(size: 18)),
  ]);
}

/// A card over the page it was asked for on; in the profile's own window, which stands over the app already, a page of
/// that window.
Future<void> _editUsername(BuildContext context, String? suggestion) async {
  final pages = ProfileModal.pagesOf(context);
  final saved = await (pages != null ? pushOn<String>(pages, context, (_) => _UsernameEditor(suggestion: suggestion, page: true)) : Navigator.of(context, rootNavigator: true).push<String>(
    PageRouteBuilder<String>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: 'Cancel'.t,
      barrierColor: context.tokens.sheetScrim,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => _UsernameEditor(suggestion: suggestion),
    ),
  ));
  if (saved != null && context.mounted) {
    toast(context, 'Your username is now @{name}'.tf({'name': saved}));
  }
}

class _UsernameEditor extends StatefulWidget {
  const _UsernameEditor({this.suggestion, this.page = false});
  final String? suggestion;

  /// A page with its title and way back over it, not a card with its own.
  final bool page;

  @override
  State<_UsernameEditor> createState() => _UsernameEditorState();
}

class _UsernameEditorState extends State<_UsernameEditor> {
  final _me = Me.instance;
  late final _field = TextEditingController(text: _me.username == null ? widget.suggestion : null);
  bool _saving = false;
  String? _error;
  String? _rejected;

  @override
  void initState() {
    super.initState();
    // The profile can also be opened from the rail before visiting Settings.
    if (!_me.ready) _me.wake();
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  core.ScreenUsername get _plan => core.screenUsername(
    typed: _field.text, current: _me.username, ready: _me.ready, saving: _saving, rejected: _rejected,
  );
  String get _candidate => _plan.candidate;
  bool get _canSave => _plan.save;

  Future<void> _save() async {
    if (!_canSave) return;
    final name = _candidate;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // The relay swaps names in one claim. Never release the old one first.
      await _me.claimUsername(name);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          if (e is MeError && (e.code == 'taken' || e.code == 'unfit')) _rejected = name;
          _error = e is MeError ? e.message : 'Couldn’t save your username. Try again.'.t;
        });
      }
      return;
    }
    if (Buddies.instance.started) unawaited(Buddies.instance.shareProfile());
    if (mounted) Navigator.of(context).pop(name);
  }

  void _cancel() {
    if (!_saving) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _me,
    builder: (context, _) {
      final t = context.tokens;
      final current = _me.username;
      final plan = _plan;
      final name = plan.candidate;
      final label = current == null ? 'Username'.t : 'New username'.t;
      final invalid = plan.invalid;
      final message = _error ?? switch (plan.reason) {
        'offline' => 'You’re offline. Reconnect to save your username.'.t,
        'current' => 'This is already your username.'.t,
        'long' => 'Use 20 characters or fewer.'.t,
        'start' => 'Start with a letter or number.'.t,
        'dots' => 'Use only one dot in a row.'.t,
        'invalid' => 'Use 3–20 letters, numbers, dots or underscores.'.t,
        _ => 'You’ll be @{name}'.tf({'name': name}),
      };
      final muted = t.color('app-ink-2');
      final error = invalid || _error != null;
      final title = current == null ? 'Choose a username'.t : 'Change username'.t;
      Widget framed(Widget form) => widget.page ? GhostPage(title: title, body: form) : form;
      return PopScope<String>(
        canPop: !_saving,
        child: Focus(
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
            _cancel();
            return KeyEventResult.handled;
          },
          child: framed(SafeArea(
            child: Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: Align(
                alignment: widget.page ? Alignment.topCenter : Alignment.center,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Container(
                    key: const ValueKey('username-editor'),
                    constraints: const BoxConstraints(maxWidth: 440),
                    padding: widget.page ? EdgeInsets.zero : const EdgeInsets.all(22),
                    decoration: widget.page ? null : BoxDecoration(
                      color: t.color('app-paper'),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: t.color('app-rule')),
                      boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 32, offset: Offset(0, 12))],
                    ),
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (!widget.page) ...[
                        Semantics(header: true, child: Text(title, style: pageText(t, t.lenOf('1.125rem'), weight: 'semibold', tracking: -.4))),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        current == null ? 'Friends can find you on Uplink by this name.'.t
                            : 'Your current username is @{name}'.tf({'name': current}),
                        style: pageText(t, 14, color: muted, height: 1.4),
                      ),
                      const SizedBox(height: 20),
                      UsernameField(
                        key: const ValueKey('username-field'),
                        controller: _field,
                        label: label,
                        placeholder: 'maya.chen'.t,
                        invalid: error && _field.text.isNotEmpty,
                        autofocus: true,
                        readOnly: _saving,
                        onChanged: (_) => setState(() {
                          if (_candidate != _rejected) {
                            _error = null;
                            _rejected = null;
                          }
                        }),
                        onSubmitted: (_) => _save(),
                      ),
                      const SizedBox(height: 7),
                      Semantics(liveRegion: true, child: Text(message,
                        style: pageText(t, 13, height: 1.4, color: error ? Color.lerp(t.danger, t.color('app-ink'), .24) : muted),
                      )),
                      if (current != null) ...[
                        const SizedBox(height: 18),
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          AppIcon(Lucide.info, size: 16, color: muted, wash: false),
                          const SizedBox(width: 9),
                          Expanded(child: Text(
                            'Anyone can claim @{name} after you change it. You’ll keep your friends and chats.'.tf({'name': current}),
                            style: pageText(t, 13, height: 1.4, color: muted),
                          )),
                        ]),
                      ],
                      const SizedBox(height: 22),
                      Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
                        _button('username-cancel', 'Cancel'.t, _saving ? null : _cancel),
                        _button('username-save', _saving ? 'Saving…'.t : 'Save username'.t, _canSave ? _save : null, primary: true),
                      ]),
                    ]),
                  ),
                ),
              ),
            ),
          )),
        ),
      );
    },
  );

  Widget _button(String key, String label, VoidCallback? press, {bool primary = false}) {
    final t = context.tokens;
    return GlacierPressable(
      key: ValueKey(key),
      onPressed: press,
      builder: (_, state) => GlacierFocusRing(
        visible: state.focused, radius: 8,
        child: Opacity(
          opacity: state.disabled ? .45 : primary && state.pressed ? .88 : 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
            decoration: BoxDecoration(
              color: primary ? t.usernameAccent : t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(label, style: pageText(t, 14, weight: 'semibold', color: t.color(primary ? 'app-paper' : 'app-ink'))),
          ),
        ),
      ),
    );
  }
}
