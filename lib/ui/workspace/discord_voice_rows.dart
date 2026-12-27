/// A Discord server's voice channels in its workspace (lib/ui/workspace/workspace_screen.dart), with who is in each
/// under it as a circle's voice space has them (circle_list.dart CircleVoicePeople), and a press joining the channel as
/// the person themselves through the Discord helper (lib/inbox/discord_voice.dart). The call is the app's
/// own, on its own call screen.
library;

import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../people/profile_card.dart' show showProfile, ProfileSubject;
import '../../kit/graphite.dart';
import '../../art/app_icon.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/discord_voice.dart';
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../sms.dart' show Person;
import '../../voice/channels.dart' show Voice;
import '../../voice/voice.dart';
import '../circles/circle_face.dart' show SpaceKindBadge, spaceKindIcon;
import '../circles/circle_list.dart' show talkingAlone;
import '../common/common.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../shell/sidebar_voice.dart';
import '../spaces/sidebar_space.dart';
import '../shell/shell.dart';
import '../calls/voice_screen.dart';

/// The call's own channel for Discord's [channel] in [guild] where it is the call this device is in, else null.
VoiceSession? discordCallIn(String guild, String channel) {
  final s = Voice.instance.session;
  return s != null && s.channel.group == 'discord:$guild:$channel' ? s : null;
}

/// Joins Discord's voice [channel] of [guild] through [helper], and opens the call screen, as a voice space's press
/// does (conversations.dart). What stops it is said in a toast.
Future<void> joinDiscordVoice(
  BuildContext context,
  AccountHelper helper,
  String guild,
  DiscordVoiceChannel channel, {
  Future<void> Function(VoiceChannel channel, {required DiscordVoiceRoute via})? join,
}) async {
  final me = helper.myServiceId ?? '';
  void show() {
    final shell = AppShell.maybeOf(context);
    shell != null ? shell.go('voice') : push(context, (_) => const VoiceScreen());
  }

  final c = discordCallChannel(guild: guild, channel: channel.id, name: channel.name);
  final next = core.workspaceVoice(
    here: discordCallIn(guild, channel.id) != null, joining: Voice.instance.joining?.room == c.room,
    connect: channel.canConnect, full: channel.fullFor(me), speak: channel.canSpeak,
  );
  if (next == 'show') return show();
  if (next == 'denied') return toast(context, "You can't join this voice channel.".t, tone: GlacierToastTone.danger);
  if (next == 'full') return toast(context, 'This voice channel is full.'.t, tone: GlacierToastTone.danger);
  if (next == 'wait') return;
  final route = DiscordVoiceRoute(link: helper, channel: c, guild: guild, channelId: channel.id, myUserId: me, stage: channel.stage);
  route.onVideoError = (why) {
    if (context.mounted) toast(context, why, tone: GlacierToastTone.danger);
  };
  route.onEnded = (why) {
    if (context.mounted) toast(context, why.isEmpty ? 'Discord ended the call.'.t : why);
  };
  try {
    await (join ?? Voice.instance.join)(c, via: route);
  } catch (e) {
    unawaited(route.close());
    if (context.mounted) toast(context, 'Couldn\'t join: $e', tone: GlacierToastTone.danger);
    return;
  }
  // Where the person may not speak there (a stage's audience, or a channel's own rule): in with the microphone off.
  final s = discordCallIn(guild, channel.id);
  if (s != null && next == 'listen') s.setMuted(true);
  if (!context.mounted || s == null) return;
  show();
}

/// One voice channel's row, drawn as a circle's voice space is in its list (circle_list.dart CircleSpaceTile): the
/// voice kind's mark (lit while anyone is in it), its name, who is talking in green under it, and a speaker and how
/// many after it. Who they are is
/// under it ([DiscordVoicePeople]).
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
    final live = count > 0;
    final ink = t.color(here ? 'app-ink' : 'app-ink-2');
    final mark = bevel ? 28.0 : t.lenOf(t.spaceTree ? '1.0625rem' : '1.875rem');
    // As a circle's space says it: who talks where one is in it, how many where more are listed under it.
    final talking = [
      for (final p in channel.people)
        if (p.speaking) p.name,
    ];
    final sub = !live
        ? (channel.limit > 0 ? '0/${channel.limit}' : null)
        : talking.length == 1
        ? talkingAlone(talking.single)
        : channel.stage
        ? 'Stage · $count in it'
        : '$count in voice';
    final limit = channel.limit > 0 ? '$count/${channel.limit}' : '$count';
    return SidebarSpaceRow(child: GlacierPressable(
      key: ValueKey('workspace-voice-${channel.id}'),
      onPressed: onPress,
      semanticLabel: [channel.name, channel.stage ? 'Stage channel'.t : 'Voice channel'.t, if (count > 0) '$count in it', if (here) 'You are in this call'.t].join(', '),
      builder: (context, state) => Container(
        constraints: t.spaceTree ? BoxConstraints(minHeight: t.treeRowHeight - t.treeRowMargin.vertical) : null,
        margin: t.spaceTree ? t.treeRowMargin : bevel ? EdgeInsets.zero : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 2),
        padding: t.spaceTree ? t.treeRowPadding : EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        decoration: BoxDecoration(
          color: here ? (t.spaceTree ? t.selection : t.color('app-paper-3')) : state.pressed ? t.color('app-paper-2') : null,
          borderRadius: bevel ? null : BorderRadius.circular(t.radius('md')),
        ),
        child: Row(
          children: [
            if (t.spaceTree)
              AppIcon(channel.stage ? Lucide.megaphone : spaceKindIcon(SpaceKind.voice), size: mark, color: live ? t.online : t.color('app-ink-3'), wash: false)
            else if (channel.stage)
              SizedBox.square(
                dimension: mark,
                child: Center(
                  child: AppIcon(Lucide.megaphone, size: mark * 0.56, color: live ? t.online : t.color('app-ink-3'), wash: false),
                ),
              )
            else
              SpaceKindBadge(kind: SpaceKind.voice, live: live, size: mark),
            SizedBox(width: t.spaceTree ? 10 : t.space(3) + 2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SpaceLabel(
                    channel.name,
                    style: pageText(t, t.spaceTree ? t.treeLabel.fontSize! : t.fontSize('md'), weight: here ? 'semibold' : 'medium', color: ink),
                  ),
                  if (sub != null && (!t.spaceTree || !live))
                    Row(
                      children: [
                        if (live) ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(color: t.online, shape: bevel ? BoxShape.rectangle : BoxShape.circle),
                          ),
                          SizedBox(width: t.space(1) + 2),
                        ],
                        Flexible(
                          child: Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: pageText(t, t.fontSize('xs'), color: live ? t.online : t.color('app-ink-3')),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            if (live && t.spaceTree && channel.limit == 0)
              AppIcon(Lucide.audioLines, size: 15, color: t.online)
            else if (live) ...[
              SizedBox(width: t.space(2)),
              AppIcon(spaceKindIcon(SpaceKind.voice), size: 14, color: t.online, wash: false),
              SizedBox(width: t.space(1)),
              Text(
                limit,
                style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.online),
              ),
            ],
          ],
        ),
      ),
    ));
  }
}

/// Who is in a voice channel, under its row: their face and name, muted or deafened marked after it; while this device
/// is in the call, rings out from whoever talks, as everywhere in the app.
class DiscordVoicePeople extends StatelessWidget {
  const DiscordVoicePeople({super.key, required this.channel, required this.helper, this.session, required this.onPress});
  final DiscordVoiceChannel channel;
  final AccountHelper helper;

  /// The call, where this device is in it: how loud each one is comes from it.
  final VoiceSession? session;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final route = session?.route;
    final me = helper.myServiceId;
    Widget rows(Set<String>? speaking) => SidebarVoicePeople(
      prefix: 'workspace-voice-${channel.id}',
      session: session,
      total: channel.people.length,
      people: [
        for (final p in channel.people.take(SidebarVoicePeople.most))
          SidebarVoicePerson(
            id: p.id,
            onProfile: p.id == me || !helper.hasProfiles ? null : () => showProfile(context, ProfileSubject.on(helper, id: p.id, name: p.name)),
            levelId: p.id == me ? 'me' : discordMember(p.id),
            name: p.name,
            picture: Avatar(
              people: [Person(address: discordMember(p.id), name: p.name, photo: helper.faceOf(p.id) ?? p.avatar)],
              size: SidebarVoicePeople.faceOf(context.tokens),
              presence: false,
            ),
            speaking: speaking?.contains(discordMember(p.id)) ?? p.speaking,
            muted: p.muted,
            deafened: p.deafened,
            screen: p.streaming || (p.id == me && session?.screen == true),
            camera: p.video,
          ),
      ],
    );
    return GlacierPressable(
      key: ValueKey('workspace-voice-people-${channel.id}'),
      onPressed: onPress,
      semanticLabel: 'In ${channel.name}: ${channel.people.map((p) => p.name).join(', ')}',
      builder: (context, state) => SidebarVoicePeople.surface(
        context.tokens, state,
        route is DiscordVoiceRoute
            ? ValueListenableBuilder<Set<String>>(valueListenable: route.speaking, builder: (context, ids, _) => rows(ids))
            : rows(null),
      ),
    );
  }
}
