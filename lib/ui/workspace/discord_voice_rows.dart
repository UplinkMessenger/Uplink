/// A Discord server's voice channels in its workspace (lib/ui/workspace/workspace_screen.dart), with who is in each
/// under it as a circle's voice space has them (circle_list.dart CircleVoicePeople), and a press joining the channel as
/// the person themselves through the Discord helper (lib/inbox/discord_voice.dart; Matt, 2026-12-13: "is there a more
/// reliable way we can join voice chats in discord from our app? the bot is kinda combersome"). The call is the app's
/// own, on its own call screen.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../art/app_icon.dart';
import '../../art/lucide.g.dart';
import '../../art/lucide_more.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/discord_voice.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../sms.dart' show Person;
import '../../voice/channels.dart' show Voice;
import '../../voice/voice.dart';
import '../common.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../dialup/parts.dart' show voiceCorner;
import '../ripple_avatar.dart';
import '../shell.dart';
import '../space_designs/space_design.dart' show callLevels;
import '../voice_screen.dart';

/// The call's own channel for Discord's [channel] in [guild] where it is the call this device is in, else null.
VoiceSession? discordCallIn(String guild, String channel) {
  final s = Voice.instance.session;
  return s != null && s.channel.group == 'discord:$guild:$channel' ? s : null;
}

/// Joins Discord's voice [channel] of [guild] through [helper], and opens the call screen, as a voice space's press
/// does (conversations.dart). What stops it is said in a toast.
Future<void> joinDiscordVoice(BuildContext context, AccountHelper helper, String guild, DiscordVoiceChannel channel) async {
  final me = helper.myServiceId ?? '';
  void show() {
    final shell = AppShell.maybeOf(context);
    shell != null ? shell.go('voice') : push(context, (_) => const VoiceScreen());
  }

  if (discordCallIn(guild, channel.id) != null) return show();
  if (!channel.canConnect) return toast(context, 'You can\'t join this voice channel.'.t, tone: GlacierToastTone.danger);
  if (channel.fullFor(me)) return toast(context, 'This voice channel is full.'.t, tone: GlacierToastTone.danger);
  final c = discordCallChannel(guild: guild, channel: channel.id, name: channel.name);
  final route = DiscordVoiceRoute(link: helper, channel: c, guild: guild, channelId: channel.id, myUserId: me);
  route.onEnded = (why) {
    if (context.mounted) toast(context, why.isEmpty ? 'Discord ended the call.'.t : why);
  };
  try {
    await Voice.instance.join(c, via: route);
  } catch (e) {
    unawaited(route.close());
    if (context.mounted) toast(context, 'Couldn\'t join: $e', tone: GlacierToastTone.danger);
    return;
  }
  // Where the person may not speak there (a stage's audience, or a channel's own rule): in with the microphone off.
  final s = discordCallIn(guild, channel.id);
  if (s != null && !channel.canSpeak) s.setMuted(true);
  if (!context.mounted || s == null) return;
  show();
}

/// One voice channel's row: a speaker (a megaphone for a stage), its name, and how many are in it; who they are under
/// it ([DiscordVoicePeople]).
class DiscordVoiceTile extends StatelessWidget {
  const DiscordVoiceTile({super.key, required this.channel, required this.here, required this.onPress});
  final DiscordVoiceChannel channel;

  /// This device is in its call.
  final bool here;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bevel = isBevelChrome(t);
    final count = channel.people.length;
    final ink = t.color(here ? 'app-ink' : 'app-ink-2');
    final limit = channel.limit > 0 ? '$count/${channel.limit}' : '$count';
    return GlacierPressable(
      key: ValueKey('workspace-voice-${channel.id}'),
      onPressed: onPress,
      semanticLabel: [channel.name, channel.stage ? 'Stage channel'.t : 'Voice channel'.t, if (count > 0) '$count in it', if (here) 'You are in this call'.t].join(', '),
      builder: (context, state) => Container(
        margin: bevel ? EdgeInsets.zero : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1) + 2),
        decoration: BoxDecoration(
          color: here ? t.color('app-paper-3') : (state.pressed || state.hovered ? t.color('app-paper-2') : null),
          borderRadius: bevel ? null : BorderRadius.circular(t.radius('md')),
        ),
        child: Row(
          children: [
            AppIcon(channel.stage ? Lucide.megaphone : Lucide.volume2, size: 16, color: count > 0 ? t.online : t.color('app-ink-3'), wash: false),
            SizedBox(width: t.space(2)),
            Expanded(
              child: Text(
                channel.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('md'), weight: here ? 'semibold' : 'medium', color: ink),
              ),
            ),
            if (count > 0 || channel.limit > 0) ...[
              SizedBox(width: t.space(2)),
              Text(
                limit,
                style: pageText(t, t.fontSize('xs'), weight: 'bold', color: count > 0 ? t.online : t.color('app-ink-3')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Who is in a voice channel, under its row: their face and name, muted or deafened marked after it; while this device
/// is in the call, rings out from whoever talks, as everywhere in the app.
class DiscordVoicePeople extends StatelessWidget {
  const DiscordVoicePeople({super.key, required this.channel, required this.network, this.session, required this.onPress});
  final DiscordVoiceChannel channel;
  final String network;

  /// The call, where this device is in it: how loud each one is comes from it.
  final VoiceSession? session;
  final VoidCallback onPress;

  static const most = 12;
  static const _face = 26.0, _ring = 3.0;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final corner = voiceCorner(t, _face);
    final shown = channel.people.take(most).toList();
    final rest = channel.people.length - shown.length;
    final indent = t.space(2) + t.space(3) + 16 + t.space(2) - _ring;
    Widget rows(Map<String, double> levels) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final p in shown)
          () {
            final level = levels[discordMember(p.id)] ?? (p.speaking ? 1.0 : 0.0);
            final talking = level > RippleAvatar.talking;
            final picture = Avatar(
              people: [Person(address: '$network:${p.id}', name: p.name, photo: p.avatar)],
              size: _face,
              presence: false,
            );
            return Padding(
              key: ValueKey('workspace-voice-${channel.id}-${p.id}'),
              padding: EdgeInsetsDirectional.fromSTEB(indent, 2, t.space(4), 2),
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(_ring),
                    child: VoiceRipples(
                      level: level,
                      reach: 8,
                      corner: corner,
                      builder: (context, strength) {
                        if (strength <= 0.05) return picture;
                        final line = t.online.withValues(alpha: (0.4 + strength * 0.6).clamp(0, 1));
                        if (corner != null) return TalkingLine(corner: corner, color: line, width: 2, child: picture);
                        return DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: line, width: 2),
                          ),
                          child: picture,
                        );
                      },
                    ),
                  ),
                  SizedBox(width: t.space(2)),
                  Expanded(
                    child: Text(
                      p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: pageText(t, t.fontSize('sm'), weight: talking ? 'medium' : 'regular', color: t.color(talking ? 'app-ink' : 'app-ink-2')),
                    ),
                  ),
                  if (p.deafened || p.muted) ...[
                    SizedBox(width: t.space(1)),
                    Semantics(
                      label: p.deafened ? 'Deafened'.t : 'Muted'.t,
                      child: AppIcon(
                        p.deafened ? LucideMore.headphoneOff : LucideMore.micOff,
                        key: ValueKey('workspace-voice-${channel.id}-${p.id}-${p.deafened ? 'deaf' : 'muted'}'),
                        size: 13,
                        color: t.color('app-ink-3'),
                        wash: false,
                      ),
                    ),
                  ],
                  if (p.streaming || p.video) ...[SizedBox(width: t.space(1)), AppIcon(Lucide.video, size: 13, color: t.color('app-ink-3'), wash: false)],
                ],
              ),
            );
          }(),
        if (rest > 0)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(indent + _ring, 2, t.space(4), 2),
            child: Text('and $rest more', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ),
        SizedBox(height: t.space(1)),
      ],
    );
    final s = session;
    return GlacierPressable(
      key: ValueKey('workspace-voice-people-${channel.id}'),
      onPressed: onPress,
      semanticLabel: 'In ${channel.name}: ${channel.people.map((p) => p.name).join(', ')}',
      builder: (context, _) => s == null ? rows(const {}) : ValueListenableBuilder<Map<String, double>>(valueListenable: callLevels(s), builder: (context, l, _) => rows(l)),
    );
  }
}
