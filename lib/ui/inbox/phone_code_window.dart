import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../desktop/platform.dart';
import '../../inbox/code_on_computer.dart';
import '../../inbox/inbox.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import 'sign_in_window.dart';

/// On a computer: the code of a linking under way on the person's own phone, over whatever is on the screen
/// (lib/inbox/code_on_computer.dart). It goes by itself once the phone is linked or has given up; closed here, the phone
/// is told and it isn't opened again.
abstract final class PhoneCodeWindow {
  static GlobalKey<NavigatorState>? _navigator;
  static CodeOnComputer? _codes;
  static bool _open = false;

  /// The navigator the window is opened on, from here on.
  static void navigateWith(GlobalKey<NavigatorState> navigator) {
    _navigator = navigator;
    CodeOnComputer.started = attach;
    attach();
  }

  /// Follows [CodeOnComputer.instance], once there is one.
  static void attach() {
    final codes = CodeOnComputer.instance;
    if (codes == null || identical(codes, _codes)) return;
    _codes?.shown.removeListener(_changed);
    (_codes = codes).shown.addListener(_changed);
    _changed();
  }

  static void _changed() {
    if (!_open && _codes?.shown.value != null) unawaited(_raise(_codes!));
  }

  static Future<void> _raise(CodeOnComputer codes) async {
    final context = _navigator?.currentContext;
    if (context == null || !context.mounted) return;
    _open = true;
    // Asked for on the phone, to be looked at here: Uplink comes out from behind what covers it.
    unawaited(MacPlatform.returnFromSignIn());
    try {
      await SignInWindow.open(context, _PhoneCode(codes: codes));
    } finally {
      _open = false;
    }
    // Still one to draw: the person closed the window.
    codes.putAway();
  }
}

class _PhoneCode extends StatefulWidget {
  const _PhoneCode({required this.codes});
  final CodeOnComputer codes;

  @override
  State<_PhoneCode> createState() => _PhoneCodeState();
}

class _PhoneCodeState extends State<_PhoneCode> {
  /// The code as it was last, while the window goes.
  late PhoneCode _now = widget.codes.shown.value!;

  @override
  void initState() {
    super.initState();
    widget.codes.shown.addListener(_changed);
  }

  @override
  void dispose() {
    widget.codes.shown.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    final now = widget.codes.shown.value;
    if (now == null) return SignInWindow.leave(context);
    setState(() => _now = now);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final network = Inbox.instance.networks.where((n) => n.id == _now.service).firstOrNull;
    final who = {'name': network?.name ?? (_now.service == 'signal' ? 'Signal' : 'WhatsApp')};
    final from = _now.from.isEmpty ? 'Your phone'.t : _now.from;
    return SignInWindow(
      network: network,
      mark: network == null ? const AppIcon(Lucide.smartphone, size: 22) : null,
      title: 'Link {name} on your phone'.tf(who),
      children: [
        PaneSection(
          title: 'Scan this with {name}'.tf(who),
          description: Text('On your phone, open {name}, then Settings, then Linked devices. Choose to link a device, and point the phone at this code. This window closes by itself.'.tf(who)),
          children: [SignInCode(data: _now.code, waiting: '', label: 'The code to scan with {name}'.tf(who))],
        ),
        SizedBox(height: t.space(4)),
        // A code scanned lets whoever made it in: it is made on the person's phone, or it isn't theirs.
        SettingsFootnote(child: Text('{device} asked for this. If you didn\'t just ask for it there, close this window and don\'t scan the code: it would let someone else read your {name} messages.'.tf({'device': from, ...who}))),
      ],
    );
  }
}
