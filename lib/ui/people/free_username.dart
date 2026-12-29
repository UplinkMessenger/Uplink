import 'dart:async';

import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';
import '../common/common.dart';
import 'profile.dart' show ProfileModal;

Future<void> openFreeUsername(BuildContext context, String initial) async {
  final navigator = ProfileModal.pagesOf(context) ?? Navigator.of(context);
  await pushOn<void>(navigator, context, (_) => FreeUsernamePage(initial: initial));
}

Widget freeUsernameSection(BuildContext context, {required String initial, required bool disabled}) => PaneSection(
  title: 'Free username',
  children: [
    SettingRow(
      key: const ValueKey('open-free-username'),
      icon: const AppIcon(Lucide.atSign, size: 18),
      label: Me.instance.freeUsername == null ? 'Choose a free username' : 'View free username',
      hint: Text('Get a unique four-digit number. No wallet needed.'.t),
      disabled: disabled,
      onPress: () => openFreeUsername(context, initial),
    ),
  ],
);

/// A separate path from checkout. A numbered name is never a paid
/// reservation or a trusted bare name, even when it has the same base.
class FreeUsernamePage extends StatefulWidget {
  const FreeUsernamePage({super.key, this.initial = ''});
  final String initial;

  @override
  State<FreeUsernamePage> createState() => _FreeUsernamePageState();
}

class _FreeUsernamePageState extends State<FreeUsernamePage> {
  final _me = Me.instance;
  late final _field = TextEditingController(text: core.directoryName(widget.initial)?.base ?? '');
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _load({bool save = false}) async {
    if (save && _busy) return;
    if (save) {
      setState(() {
        _busy = true;
        _error = null;
      });
    }
    String? error;
    try {
      final name = await _me.freeName(claim: save ? _field.text : null);
      if (save && name == null) error = 'Couldn’t assign this name. Check your connection and try another name.'.t;
    } catch (_) {
      error = 'Couldn’t reach the username directory. Try again.'.t;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _me,
    builder: (context, _) {
      final name = _me.freeUsername;
      final t = context.tokens;
      return GhostPage(
        title: 'Free username'.t,
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (name == null) ...[
                  GlacierInput(
                    key: const ValueKey('free-name-field'),
                    controller: _field,
                    placeholder: 'maya',
                    ariaLabel: 'Username'.t,
                    readOnly: _busy,
                    autoCorrect: false,
                    spellCheck: false,
                    autoCapitalize: TextCapitalization.none,
                    onChange: (_) => setState(() => _error = null),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Uplink adds a four-digit number, like @maya#1023. Your free username stays with your account and can’t be transferred.'.t,
                    style: pageText(t, 14, height: 1.4, color: t.color('app-ink-2')),
                  ),
                  const SizedBox(height: 16),
                  PaneSection(
                    children: [
                      SettingRow(
                        label: _busy ? 'Please wait…'.t : 'Save free username'.t,
                        disabled: _busy || core.directoryRequest(_field.text, 'claim') == null,
                        onPress: () => _load(save: true),
                      ),
                    ],
                  ),
                ] else ...[
                  PaneSection(
                    footer: Text('Friends can find you by entering the full username, including the number.'.t),
                    children: [SettingRow(label: '@$name', icon: const AppIcon(Lucide.atSign, size: 18))],
                  ),
                ],
                if (_error != null) ...[const SizedBox(height: 14), Semantics(liveRegion: true, child: Text(_error!, style: pageText(t, 14)))],
              ],
            ),
          ),
        ),
      );
    },
  );
}
