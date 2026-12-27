/// Sealed abuse reports retain their own sign-in. Plugin review uses Team Uplink.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../app_state.dart';
import '../../market/team_uplink.dart';
import '../../plugins/pack/installed.dart';
import '../../art/app_icon.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../l10n/words.dart';
import '../../me/me.dart';

/// No developer flag, username or local address allowlist grants review access.
bool adminOfferedFor(AppState app) {
  final address = reviewWallet();
  return core.reviewAdmin(address, InstalledPlugins.instance.team.admins);
}

/// The separate hub sign-in for sealed reports. Plugin review access is
/// checked through the wallet and never granted by this form.
class AdminSignIn extends StatefulWidget {
  const AdminSignIn({super.key, required this.onDone, this.ask});

  /// Signed in: what follows (the queue read again, a decision sent again). What it throws is said under the fields.
  final Future<void> Function() onDone;

  /// For a test: the relay's answers, in place of Me.admin.
  final Future<Map<String, dynamic>> Function(Map<String, Object?> what)? ask;

  @override
  State<AdminSignIn> createState() => _AdminSignInState();
}

class _AdminSignInState extends State<AdminSignIn> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  /// Sends the admin username and password; once the relay says yes the password is cleared and [onDone] runs.
  Future<void> _signIn() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final request = core.reviewLogin(_user.text);
      final got = await (widget.ask ?? Me.instance.admin)({'dir': request.direction, 'user': request.user, 'pass': _pass.text});
      final problem = core.reviewLoginError(got['ok'] == true, got['err']?.toString());
      if (problem != null) throw MeError(problem);
      _pass.clear();
      await widget.onDone();
    } catch (e) {
      if (mounted) setState(() => _problem = e is MeError ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PaneSection(
      title: 'Admin sign-in',
      description: const Tr('The admin username and password. Only your account (@matt) can sign in, and only while this device is connected.'),
      footer: _problem == null ? null : Text(_problem!, style: TextStyle(color: t.danger)),
      children: [
        SettingRowBox(
          child: GlacierInput(key: const ValueKey('admin-user'), controller: _user, placeholder: 'Admin username'.t, ariaLabel: 'Admin username', autoCorrect: false, autoCapitalize: TextCapitalization.none, size: GlacierFieldSize.md),
        ),
        SettingRowBox(
          child: GlacierInput(
            key: const ValueKey('admin-pass'),
            controller: _pass,
            placeholder: 'Password'.t,
            ariaLabel: 'Admin password',
            type: GlacierInputType.password,
            autoCorrect: false,
            size: GlacierFieldSize.md,
            onSubmitted: (_) => _signIn(),
          ),
        ),
        SettingRow(key: const ValueKey('admin-sign-in'), icon: AppIcon(Lucide.keyRound, size: 18), label: _busy ? 'Signing in…' : 'Sign in', disabled: _busy, onPress: _signIn),
      ],
    );
  }
}
