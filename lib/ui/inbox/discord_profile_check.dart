import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../art/app_icon.dart';
import '../../desktop/platform.dart';
import '../../inbox/discord_oauth.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_kit.dart';
import '../../me/me.dart' show networks;
import '../../net/net.dart';
import '../../platform_info.dart';
import '../../sms.dart';
import '../people/me.dart' show NetworkMark;

/// A separate profile check in Settings > Connections. Neither starting nor
/// completing it enables the message helper or changes the public profile.
class DiscordProfileCheck extends StatefulWidget {
  const DiscordProfileCheck({super.key, this.attempt, this.openBrowser});

  final DiscordOAuth Function()? attempt;
  final Future<bool> Function(String)? openBrowser;

  static bool get available => core.profileAvailable(
    configured: DiscordOAuth.configured,
    desktop: PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux,
    standalone: Sms.standalone,
  );

  @override
  State<DiscordProfileCheck> createState() => _DiscordProfileCheckState();
}

class _DiscordProfileCheckState extends State<DiscordProfileCheck> {
  DiscordOAuth? _attempt;
  String? _name;
  String? _problem;
  bool _storing = false;
  bool _nameChanged = false;

  // Standalone's local store forgets this non-secret label on account wipe.
  // Never write an authorization code, grant, or browser URL to it.
  final _owner = Net.instance.id;
  String get _key => 'discord_profile_check_$_owner';

  @override
  void initState() {
    super.initState();
    if (_owner != null && Sms.standalone) _restore();
  }

  Future<void> _restore() async {
    try {
      final name = await Sms.instance.secretRead(_key);
      // A delayed read belongs to the original owner and predates any
      // verification or removal completed while the store was busy.
      if (mounted && core.profileRestore(owner: _owner, current: Net.instance.id, changed: _nameChanged, busy: _attempt != null, name: name)) {
        setState(() => _name = name);
      }
    } catch (_) {
      // An unavailable local store must not block a one-time profile check.
    }
  }

  @override
  void dispose() {
    _attempt?.cancel();
    super.dispose();
  }

  void _cancel() {
    _attempt?.cancel();
    setState(() => _attempt = null);
  }

  Future<void> _remember(String? name) async {
    setState(() {
      _nameChanged = true;
      _storing = true;
      _problem = null;
    });
    try {
      if (_owner != null && Net.instance.id == _owner && Sms.standalone) {
        await Sms.instance.secretKeep(_key, name ?? '');
      }
      if (mounted && Net.instance.id == _owner) setState(() => _name = name);
    } catch (_) {
      if (!mounted || Net.instance.id != _owner) return;
      setState(() {
        if (name != null) _name = name;
        _problem = name == null
            ? 'Couldn’t remove the saved name. Try again.'
            : 'Verified for this session. Uplink couldn’t save the name.';
      });
    } finally {
      if (mounted) setState(() => _storing = false);
    }
  }

  Future<void> _start() async {
    if (_attempt != null || _storing) return;
    final attempt = widget.attempt?.call() ?? DiscordOAuth();
    setState(() {
      _problem = null;
      _attempt = attempt;
    });
    try {
      final label = await attempt.authorize(widget.openBrowser ?? MacPlatform.openLink);
      if (!mounted || _attempt != attempt || Net.instance.id != _owner) return;
      unawaited(MacPlatform.returnFromSignIn());
      setState(() => _attempt = null);
      await _remember(label);
    } on DiscordSignInProblem catch (problem) {
      if (!mounted || _attempt != attempt || Net.instance.id != _owner) return;
      if (core.profileReturn(problem.name)) {
        unawaited(MacPlatform.returnFromSignIn());
      }
      setState(() {
        _problem = switch (problem) {
          DiscordSignInProblem.configuration => 'Check the Discord client ID for this build.',
          DiscordSignInProblem.portInUse =>
            'Couldn’t open the local sign-in port. Close other sign-in windows and try again.',
          DiscordSignInProblem.browser =>
            'Couldn’t open the default browser. Check your browser settings and try again.',
          DiscordSignInProblem.denied => 'Discord didn’t grant access. You can try again.',
          DiscordSignInProblem.expired => 'Sign-in timed out. Start again to get a new link.',
          DiscordSignInProblem.verification =>
            'Couldn’t verify your Discord profile. Check your connection and try again.',
          DiscordSignInProblem.cancelled => null,
        };
      });
    } finally {
      if (mounted && _attempt == attempt) setState(() => _attempt = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _attempt != null;
    final saved = _name != null;
    final t = context.tokens;
    return PaneSection(
      title: 'Discord profile',
      description: const Text(
        'Verify your username on this computer. This won’t connect your chats or change your Uplink profile.',
      ),
      footer: _problem == null
          ? null
          : Semantics(
              liveRegion: true,
              child: Text(_problem!, style: TextStyle(color: t.danger)),
            ),
      children: [
        SettingRow(
          key: const ValueKey('discord-profile-verify'),
          icon: NetworkMark(networks.firstWhere((n) => n.id == 'discord')),
          label: waiting
              ? 'Waiting for Discord…'
              : saved
              ? 'Verify again'
              : 'Verify with Discord',
          hint: Semantics(
            liveRegion: true,
            child: Text(
              waiting
                  ? 'Approve the request in your browser, then return here.'
                  : saved
                  ? 'Last verified as $_name'
                  : 'Opens your browser. No extension needed.',
            ),
          ),
          onPress: waiting || _storing ? null : _start,
        ),
        if (waiting)
          SettingRow(icon: AppIcon(Lucide.x, size: 18), label: 'Cancel', onPress: _cancel)
        else if (saved)
          SettingRow(
            icon: AppIcon(Lucide.trash2, size: 18),
            label: 'Forget verified name',
            onPress: _storing ? null : () => _remember(null),
          ),
      ],
    );
  }
}
