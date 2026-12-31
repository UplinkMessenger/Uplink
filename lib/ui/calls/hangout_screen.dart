import '../../topics/chat_map_data.dart';
import '../../vault/host.dart' show vaultPlugin;
import '../../vault/vault_screen.dart' show openVault;
import '../../chat/composer_handoff.dart';
import '../../circles/circles.dart' show Circles, CirclePerm, CircleSystemNote, SystemNoteKind, slowModeLabel, slowModeLeft, spaceChatRules, spaceMayAttach, spaceMayWrite;
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'dart:async';
import 'dart:convert' show jsonEncode;
import '../assistant/mcp_image_panel.dart';
import 'dart:io' show File, FileSystemException;
import 'dart:math' as math;
import '../command_palette/command_palette.dart' show ChatSearch;
import '../../app/app_seen.dart';

import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback, HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey, TextCapitalization;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../motion/motion.dart';

import '../../kit/graphite.dart';
import '../../sms.dart' show Sms;
import '../../art/app_icon.dart';
import '../chat/chat_rail.dart';
import '../chat/chat_rows.dart';
import '../../agents/agents.dart' show AgentAttribution, SpaceAgentMode;
import '../../claude/assistant.dart';
import '../../circles/claude.dart' show AssistantCircle;
import '../assistant/claude_ui.dart' show ClaudeFace, ClaudeTag, assistantColor;
import '../common/agent_badge.dart' show AgentDelegationChip, AgentFace, AgentTag, AgentsOnlyFoot, SpaceAgentModePill, agentColor, showAgentAttributionSheet;
import '../chat/link_cards.dart';
import '../work/work_source.dart' show circleNotion;
import '../../kit/settings_kit.dart';
import '../../kit/semantic_colors.dart';
import '../../voice/channels.dart';
import '../../files/chat_uploads.dart' show ChatUploads;
import '../../voice/hangout.dart';
import '../../voice/mention_alerts.dart';
import '../../voice/roles.dart';
import '../../voice/open_space.dart';
import '../../voice/voice.dart';
import '../../voice/voice_changer.dart';
import '../../voice/voice_shape.dart';
import 'call_float.dart' show CallPageMark;
import '../common/boned.dart';
import '../spaces/held_space.dart';
import '../common/common.dart';
import '../plugins_page/torrent_actions.dart';
import '../chat/followed_topics.dart';
import '../chat/synced_draft.dart';
import '../spaces/automod_screens.dart';
import '../network/connecting_banner.dart';
import '../chat/emoji_picker.dart';
import '../chat/emoji_suggestions.dart';
import '../chat/message_card_view.dart';
import '../spaces/plugin_note_card.dart';
import '../people/profile_card.dart';
import '../chat/report_sheet.dart' show reportSpaceMessage;
import '../../app/finding.dart' show Writing;
import '../../app_state.dart';
import '../../appearance/backgrounds.dart';
import '../../sms.dart' show Person;
import '../circles/circle_face.dart' show SpaceKindBadge, TitleBarMark, spaceKindIcon;
import '../circles/blend_ui.dart' show BlendBadge, BlendCircleHeading, BlendOutFoot, BlendWritingAs, CircleTagChip, blendPeopleByCircle, shownTag, withBlendStrip;
import '../../circles/blend.dart' show BlendTag;
import '../../chat/reaction_usage.dart';
import '../../chat/reactions.dart' show reactionChoices;
import '../chat/reaction_stickers.dart' show ReactionPickRow;
import '../circles/circle_welcome.dart' show CircleGreetLine, CircleSystemLine, CircleWelcomeCard, greetWords, waveWords, ReadOnlyAdminLine, ReadOnlyFoot;
import '../circles/new_circle.dart' show circleNameInk, circlePeople, circleMemberActions;
import '../circles/access_commands.dart';
import '../circles/members_drawer.dart' show CircleMemberFace, showMembersDrawer;
import '../circles/circle_paid.dart' show CircleChatAccess;
import '../shell/drawer_head.dart';
import '../chat/composer_box.dart';
import '../dialup/bevel.dart';
import '../dialup/parts.dart' show DialupPanel;
import '../dialup/retro_button.dart';
import '../chat/message_emoji.dart';
import '../chat/message_line.dart';
import '../chat/translated_card.dart';
import '../../plugins/plugin.dart' show MessageFacts;
import '../chat/poof.dart';
import '../shell/nav_bar.dart';
import '../spaces/open_space_view.dart';
import '../look/ripple_avatar.dart';
import '../shell/shell.dart';
import '../../chat/snooze.dart';
import '../shell/window_title.dart';
import '../chat/skeleton.dart';
import '../space_designs/space_design.dart';
import '../shell/split_handle.dart';
import '../inbox/sms_space_ui.dart';
import 'recording_ui.dart' show RecordingBanner, RecordingStudio;
import '../space_designs/call_plugins.dart' show CallPlugins;
import '../../voice/recorder.dart' show CallRecorder;
import '../spaces/space_invite.dart';
import '../chat/snooze_ui.dart';
import '../spaces/space_thread.dart';
import '../chat/thread_aside.dart';
import '../settings/export_ui.dart';
import '../inbox/discord_archive_view.dart' show DiscordArchiveBar;
import '../chat/day_chapter.dart';
import '../chat/flat_line.dart';
import 'voice_screen.dart';
import '../chat/jump_to_latest.dart';
import '../spaces/space_chat_files.dart';
import '../people/photo_stack.dart';
import '../chat/sticker_picker.dart';
import 'voice.dart' show VoiceRecorder, VoiceRoom, micRefusedWords, voiceProblem;
import '../../files/file_platform.dart';
import '../../files/files_store.dart' show FilesStore;
import '../../chat/stickers.dart' show stickerName;
import '../../chat/mentions.dart';
import '../../chat/open_chat.dart' show ChatControls;
import 'package:uplink_core/uplink_core.dart' as core;
import '../../chat/message_format.dart';
import '../../me/cosmetics.dart' show Cosmetics;
import '../../me/me.dart' show Me;
import '../../friends/buddies.dart' show Buddies;
import '../../me/pictures.dart';
import '../look/cosmetics_ui.dart' show DressedFace;
import '../chat/message_hover_bar.dart';
import '../chat/mention_field.dart';
import '../chat/poll_card.dart';
import '../people/verified_badge.dart';
import '../people/premium_username_badge.dart';
import '../chat/paste_images.dart';
import '../chat/thread.dart' show LinkedText;
import '../chat/schedule_ui.dart';
import '../../chat/scheduled.dart' show ScheduleTarget;
import '../../l10n/words.dart';
import '../../analytics/analytics.dart';
import '../../chat/typing.dart';
import 'watched.dart';
import '../../stardust/stardust_here.dart';
import '../../stardust/stardust_v2.dart' show StardustV2;
import '../../stardust/tips.dart';
import '../../store_build.dart';
import '../wallet/tips_ui.dart';

/// A hangout: its chat, who is in it, and its call.
///
/// Out of the call it is the chat, with who is here and a way into voice at its top. In the call, a toggle chooses the
/// people or the chat, with the call's dock over either. The shield opens its roles (RolesScreen).
class HangoutScreen extends StatefulWidget implements UsagePage {
  const HangoutScreen({super.key, required this.channel, this.onClose, this.inSidebar = false, this.showMessage});
  final String? showMessage;
  final VoiceChannel channel;

  /// Opened in the list's place, under the pill: the chat's composer and the call's dock leave it room.
  final bool inSidebar;

  /// Leaves the page where it is not a pushed route (the Voice tab showing it): back to the list.
  final VoidCallback? onClose;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => '${channel.circle == null ? '' : 'circle/'}space/${channel.kind.name}';

  @override
  State<HangoutScreen> createState() => _HangoutScreenState();
}

/// A space's chat before its room can be opened (the relay server not reached yet): its messages in bones, and a line
/// over them saying what is being reached, an arc turning beside it. It was a title and
/// a sentence in the middle of an empty page, which looked the same whether the app was at work or stuck.
class _NoRoomYet extends StatelessWidget {
  const _NoRoomYet({required this.channel, this.bottom = 0});
  final VoiceChannel channel;

  /// The room kept clear at the foot (the composer's, the pill's).
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final name = channel.name;
    return Stack(children: [
      Positioned.fill(
        child: channel.circle != null
            ? SkeletonChat.lines(label: 'Connecting to $name', bottom: bottom + t.lenOf('3.5rem'))
            : SkeletonChat(
                label: 'Connecting to $name',
                bottom: bottom + t.lenOf('3.5rem'),
                row: (context, m) => _SpaceRun(
                  mine: m.mine,
                  first: m.first,
                  last: m.last,
                  at: m.at,
                  face: (size) => Avatar(people: [Person(address: '', name: m.name)], size: size),
                  head: [
                    if (m.first && !m.mine)
                      Padding(
                        padding: EdgeInsetsDirectional.only(start: _SpaceRun.faceGap(t, mine: false) + t.space(3), bottom: 2),
                        child: Text(m.name, style: pageText(t, t.fontSize('xs'), weight: 'semibold')),
                      ),
                  ],
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: _SpaceRun.maxWidth(context)),
                    child: _SpaceGround(mine: m.mine, first: m.first, last: m.last, mineBg: t.color('app-paper-3'), child: Text(m.text, style: pageText(t, t.chatTextSize, height: 1.3))),
                  ),
                ),
              ),
      ),
      PositionedDirectional(
        start: t.space(4),
        end: t.space(4),
        top: t.space(3),
        child: Center(heightFactor: 1, child: ConnectingPill(key: const ValueKey('space-connecting'), title: 'Connecting to $name…')),
      ),
    ]);
  }
}

class _HangoutScreenState extends State<HangoutScreen> with HoldsSpace<HangoutScreen> {
  /// The people or the chat, as chosen; null until it is.
  String? _tab;

  /// Read as a chat, nobody being in voice: it stays the chat when somebody joins.
  bool _reading = false;

  @override
  VoiceChannel get spaceToHold => widget.channel;

  /// Joins the space's call (with the camera on for [video]), then shows it where this window shows a call.
  Future<void> _join({bool video = false}) async {
    try {
      await Voice.instance.join(widget.channel, video: video);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t join: ${e is StateError ? e.message : e}', tone: GlacierToastTone.danger);
      return;
    }
    if (!mounted) return;
    // Left while it was connecting (Leave is there from the first moment): there is no call to show.
    if (Voice.instance.session?.channel.room != widget.channel.room) return;
    // Where no shell draws the call: it opens as its page (lib/ui/space_designs).
    if (openSpaceCall(context)) return;
    // An open space stays where it was opened, its floor in this page with the call's controls over its foot: the
    // list beside it (a circle's spaces) is left as it is.
    if (widget.channel.kind == SpaceKind.open) return;
    // Beside the list a circle's space stays where it is, this page turning into the call over its chat (SpaceSplit),
    // the circle's list beside it as it was. A space of one's own goes to the Voice page, which
    // draws this same page for the call.
    if (AppShell.wideOf(context) && widget.channel.circle == null) AppShell.maybeOf(context)?.go('voice');
  }

  /// The call or the chat, on a phone: the people in the call, or the space's messages.
  Widget _callOrChat(Tokens t, String shown) => Padding(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(2)),
        child: GlacierSegmentedControl(
          fullWidth: true,
          size: GlacierSegmentedSize.md,
          ariaLabel: 'People or chat',
          value: shown,
          onValueChange: (x) => setState(() => _tab = x),
          options: [
            GlacierSegmentedOption(value: 'people', label: Semantics(label: 'People', child: AppIcon(Lucide.users, size: 18, wash: false))),
            GlacierSegmentedOption(value: 'chat', label: Semantics(label: 'Chat', child: AppIcon(LucideMore.messageCircle, size: 18, wash: false))),
          ],
        ),
      );

  /// The space's header, as a conversation's is (lib/ui/chat/thread.dart): its kind's mark where a face goes, its name, and
  /// under it its description. It sits in GhostPage's own bar, so it is the same height as theirs. Pressed, it opens the
  /// description for the owner and admins, and does nothing for anyone else.
  GhostPage _page(HangoutRoom? room, {required Widget body, List<Widget> actions = const []}) {
    final t = context.tokens;
    final c = widget.channel;
    final shell = AppShell.maybeOf(context);
    final graphite = t.spaceTree && c.circle != null;
    final line = spaceHeaderLine(c, room);
    final edit = room != null && room.canManage ? () => editSpaceAbout(context, room) : null;
    final VoidCallback? menu = c.circle == null ? () => showHangoutMenu(context, c) : null;
    final live = c.hasVoice && Voice.instance.inChannel(c).isNotEmpty;
    // A blend wears its mark, three circles of light, in place of its kind's (lib/ui/circles/blend_ui.dart): once
    // another circle is in it, not while it is only opened to blend.
    final blend = (room?.channel.blend ?? c.blend) && Circles.instance.blends.blended(c.seed);
    // Who shares it, in a strip under the header that is always there (the header's line gives way to the description
    // and to who is in voice), and the way to the blend's drawer.
    final under = withBlendStrip(room?.channel ?? c, body);
    final showToggle = graphite && shell != null && AppShell.canToggleSideOf(context);
    final name = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
      if (line.isNotEmpty) Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
    ]);
    final hasMenu = t.spaceTree && room != null && !room.outOfBlend;
    final agentMode = c.circle == null ? SpaceAgentMode.mixed : Circles.instance.agentModeOf(c);
    final heading = Row(children: [
      if (showToggle) ...[
        IconTap(icon: Lucide.panelLeft, label: 'Toggle sidebar', box: 36, size: 17, color: t.color('app-ink-2'), onPressed: shell.toggleSide),
        const SizedBox(width: 8),
      ],
      if (blend) BlendBadge(size: t.lenOf('2.1rem'), live: live)
      else Semantics(
        label: line.isEmpty ? (c.kind == SpaceKind.text ? 'Text space'.t : c.kind.label.t) : null,
        child: graphite
            ? AppIcon(spaceKindIcon(c.kind), size: 19, color: live ? t.online : t.spaceIconInk(c.kind, selected: true), wash: false)
            : SpaceKindBadge(kind: c.kind, size: t.lenOf('2.1rem'), live: live),
      ),
      if (hasMenu)
        Flexible(child: ColoredBox(
          color: t.color('glacier-bg'),
          child: ChatTitleMenu(
            key: const ValueKey('space-title-menu'),
            onOpen: (anchor) => showChoices(context, anchor: anchor, title: c.name, choices: [
              ?ChatSearch.space(context, c, (key) => Snoozed.instance.showOnOpen(Snoozed.space(c.room), key)),
              if (c.circle == null) Choice('Space settings', Lucide.settings, () => push(context, (_) => HangoutSettingsScreen(channel: c))),
              if (edit != null) Choice('Edit description', Lucide.penLine, edit),
              if (_circleInvites(c, room)) Choice('Invite people', Lucide.userPlus, () => showSpaceInvite(context, c)),
              Choice('Members', Lucide.users, () => showSpaceMembers(context, room)),
            ]),
            child: name,
          ),
        ))
      else ...[SizedBox(width: t.space(2)), Expanded(child: showToggle ? ColoredBox(color: t.color('glacier-bg'), child: name) : name)],
      if (agentMode != SpaceAgentMode.mixed) ...[
        SizedBox(width: t.space(2)),
        SpaceAgentModePill(mode: agentMode, compact: true),
      ],
    ]);
    return GhostPage(
      title: c.name,
      rule: graphite,
      headerStart: showToggle ? t.space(1) : null,
      actions: actions,
      // Dial-Up draws its own title bar and leaves titleWidget out: the line and the mark go there instead.
      subtitle: line.isEmpty ? null : line,
      onTitle: graphite ? null : edit,
      titleLeading: TitleBarMark(icon: spaceKindIcon(c.kind), child: blend ? BlendBadge(size: 18, live: live) : SpaceKindBadge(kind: c.kind, size: 18, live: live)),
      // Held, or pressed with a mouse's other button, a space of one's own brings up its menu, as its row in the list
      // does and as a conversation's name does its own (lib/ui/chat/thread.dart). A circle's space has its menu in the
      // circle's list, which knows its place there.
      titleWidget: graphite ? heading : GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: menu,
        onSecondaryTap: menu,
        child: hasMenu ? heading : GlacierPressable(onPressed: edit, builder: (context, state) => heading),
      ),
      body: under,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final v = Voice.instance;
    final room = heldSpace;
    // The window is named for the space while it is open, where no circle of its names it first
    // (lib/ui/shell/window_title.dart).
    // In this space's call the page is the call's: nothing floats over it while it is on the screen (GMFB-64).
    return WindowTitle(name: widget.channel.name, child: ListenableBuilder(
      listenable: v.shape,
      builder: (context, page) {
        final on = v.session?.channel.room == widget.channel.room && !widget.inSidebar;
        return CallPageMark(on: on, child: Door(open: on, from: Places.join, into: Places.leave, child: page!));
      },
      child: ListenableBuilder(
      // The recorder too: Record call's icon in the header goes to Stop as it starts.
      // Nothing of the messages, which the chat in it draws by itself: the room's shape, not the room.
      listenable: Listenable.merge([v.shape, ?room?.shape, Circles.instance, CallRecorder.instance, OpenSpaces.instance]),
      builder: (context, _) {
        final s = v.session?.channel.room == widget.channel.room ? v.session : null;
        // In the call on a narrow phone: the call's page is the page (space_design.dart).
        // An open space is its own page, the floor (lib/ui/spaces/open_space_view.dart): the call's page is not drawn in its
        // place (inlineSpaceCall asks OpenSpaces.isCall).
        final open = OpenSpaces.isCall(s);
        final callPage = inlineSpaceCall(context, s);
        if (callPage != null) return callPage;
        final wide = AppShell.wideOf(context);
        // Under the pill in the list's place: what stands at the foot (the composer, the dock) stands above it.
        final pill = widget.inSidebar ? AppShell.pillRoom(context) : 0.0;
        // Asked for only where a call's dock stands: the screen's own foot goes under a keyboard, and whatever has read it
        // is drawn again as one comes up.
        double dockAt() => MediaQuery.paddingOf(context).bottom + (widget.inSidebar ? pill : NavPill.inset(t));
        // The title menu already offers Invite when the space is ready.
        final inviteInMenu = t.spaceTree && room != null && !room.outOfBlend;
        final besideCircle = (wide || inviteInMenu) && widget.channel.circle != null;
        final actions = [
          // Members: in a circle's space where the shield for its settings was, the circle's settings having the
          // space's own; outside a circle beside the shield as before.
          if (room != null && widget.channel.circle == null) _membersButton(context, room),
          if (!besideCircle && _circleInvites(widget.channel, room)) IconTap(icon: Lucide.userPlus, label: 'Invite people', onPressed: () => showSpaceInvite(context, widget.channel)),
          // An SMS space: who is in it by text (lib/ui/inbox/sms_space_ui.dart).
          if (smsSpaceOf(widget.channel) != null) IconTap(icon: Lucide.smartphone, label: 'People by text', onPressed: () => push(context, (_) => TextedPeopleScreen(space: widget.channel))),
          // The plugins' own (Slots.spaceHeader): Record call's record and stop while in its call, Live captions'.
          for (final x in CallPlugins.header(widget.channel))
            IconTap(icon: x.icon, label: x.label, color: x.danger ? RecordingBanner.red : null, onPressed: () => x.run(context)),
          if (room != null && widget.channel.circle != null) _membersButton(context, room),
          if (room != null && widget.channel.circle == null) IconTap(icon: Lucide.shieldCheck, label: 'Space settings', onPressed: () => push(context, (_) => RolesScreen(room: room, settings: true))),
        ];
        if (room?.putOut != null) {
          return _page(
            room,
            body: Padding(padding: EdgeInsets.all(t.space(4)), child: SettingsCallout(child: Text(room!.putOut!))),
          );
        }
        // In a call on a phone the chat is a tab: while it is shown the call's controls are not, and the composer stands at
        // the foot as every conversation's does.
        final bottom = pill + (s != null && (wide || _tab != 'chat') ? NavPill.clearance(t) : 0);
        // Before the relay is reached there is no room yet: say so, rather than a bare title over nothing.
        final circle = Circles.instance.circleOf(widget.channel);
        Widget chatOver(double bottom) => room == null
            ? _NoRoomYet(channel: widget.channel, bottom: bottom)
            : room.waitingForKey && (room.channel.blend || circle == null || !circle.manifest.asksPay ||
                Circles.instance.paidMay(circle.manifest, Circles.instance.signer?.id ?? ''))
                // The circle's key changed and this device hasn't got the new one yet (GMFB-26): what is written waits.
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(1)),
                      child: Text(room.channel.blend ? 'Waiting for the blend\'s key. What you write goes once it arrives.' : 'Waiting for the circle\'s new key. What you write goes once it arrives.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                    ),
                    Expanded(child: HangoutChat(room: room, bottom: bottom, showMessage: widget.showMessage)),
                  ])
                : HangoutChat(room: room, bottom: bottom, showMessage: widget.showMessage);
        // Open to websites (CircleSpace.web): said to everyone in it, over the chat, whoever opened it.
        final said = chatOver(bottom);
        final chat = !(room?.channel ?? widget.channel).webOpen
            ? said
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(
                  key: const ValueKey('space-web-notice'),
                  padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(1)),
                  child: Row(children: [
                    AppIcon(Lucide.globe, size: 14, color: t.color('app-ink-3')),
                    SizedBox(width: t.space(2)),
                    Expanded(child: Tr('This chat is on a website. Anyone can read what you write here, and write back.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))),
                  ]),
                ),
                Expanded(child: said),
              ]);
        // A blend this device's circle is no longer in (lib/circles/blends.dart outOf): what was said while it was, and
        // why nothing more comes, in the composer's place; no call to come into, where it would hear nobody.
        if (room != null && room.outOfBlend) return _page(room, actions: [_membersButton(context, room)], body: chat);
        // A texting or Files space has no call: no Join, no one "in voice", just its chat (SpaceKind). So has every
        // space in a browser, which has no calls yet (Sms.callsHere).
        if (s == null && (!widget.channel.hasVoice || !Sms.callsHere)) {
          return _page(room, actions: actions, body: chat);
        }
        if (s == null) {
          // Out of the call: who is in it, a way in, and the chat.
          final inVoice = v.inChannel(widget.channel);
          final waiting = inVoice.isEmpty && (room == null || room.loadingHistory);
          // Dial-Up: on the window's silver, and who is in voice, as "People Here" under it lists them by name.
          final dialup = isDialup(context);
          final row = Padding(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(2)),
            child: Row(children: [
              // Who is connected: their faces, then their names.
              for (final id in inVoice.take(4))
                Padding(padding: EdgeInsetsDirectional.only(end: t.space(1)), child: RippleAvatar(name: v.nameOf(id), level: 0, size: 30)),
              if (inVoice.isNotEmpty) SizedBox(width: t.space(1)),
              Expanded(
                child: waiting
                    ? BonedText('Nobody in voice'.t, label: null, style: pageText(t, t.fontSize('sm')))
                    : Text(
                  inVoice.isEmpty ? 'Nobody in voice'.t : inVoice.map(v.nameOf).join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')),
                ),
              ),
              SizedBox(width: t.space(2)),
              Leaving(id: Places.join, child: _JoinButton(onPressed: () => _join(), busy: v.joining?.room == widget.channel.room)),
            ]),
          );
          // On a phone, with people talking in it: the call first, who is in it and Join, and the chat a tap away
          // (Matt, 2026-11-17: open "as a normal chat window when there are no people online and chatting", and
          // "switch between the call and chat UI"). Nobody in it: the chat, as any conversation opens, and the chat it
          // stays while it is read.
          final talking = !wide && !dialup && inVoice.isNotEmpty;
          if (inVoice.isEmpty && !waiting) {
            _reading = true;
            _tab = null;
          }
          final tab = _tab ?? (_reading ? 'chat' : 'people');
          return _page(
            room,
            actions: actions,
            body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (talking) _callOrChat(t, tab),
              if (talking && tab == 'people')
                Expanded(child: _WhoIsTalking(ids: inVoice, nameOf: (id) => (room?.present[id]?.name ?? '').isNotEmpty ? room!.present[id]!.name : v.nameOf(id), onJoin: () => _join(), busy: v.joining?.room == widget.channel.room))
              else ...[
                dialup ? ColoredBox(color: DialupColors.of(t).chrome, child: row) : row,
                Expanded(child: chat),
              ],
            ]),
          );
        }
        // In the call beside the list (a computer, a wide phone): this page, in the pane, is the call on top and the
        // space's chat under it, the list beside it left as it is. The call's page draws the call: its own header,
        // its people and its buttons, with no Chat panel of its own.
        if (wide && !open) {
          final callPage = SpaceCallPage(key: ValueKey('split-call-${s.channel.room}'), inline: true, chatBelow: true);
          if ((CallRecorder.supported && CallPlugins.recordingEnabled(s.channel)) || s.recording != null || CallRecorder.instance.finishing) {
            return RecordingStudio(chat: chatOver(pill), child: callPage);
          }
          return ColoredBox(
            color: t.color('glacier-bg'),
            child: SpaceSplit(
              call: callPage,
              chat: chatOver(pill),
            ),
          );
        }
        // An open space's here too is its floor, as on a phone: this page is the pane beside a circle's list.
        if (wide) {
          return _page(
            room,
            actions: actions,
            body: Stack(children: [
              // The call's buttons at the floor's left foot and the chat's box at its right, on one line.
              OpenSpaceFloor(session: s, bottomInset: dockAt() + NavPill.clearance(t), sayBeside: dockAt()),
              PositionedDirectional(start: t.space(3), bottom: dockAt(), child: CallDock(session: s)),
            ]),
          );
        }
        // In an open space's call on a phone (any other space's is the call's page, above): its floor or its chat, and
        // the dock over the floor's foot.
        return _page(
          room,
          actions: actions,
          body: Stack(children: [
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _callOrChat(t, _tab ?? 'people'),
              Expanded(child: _tab == 'chat' ? chat : OpenSpaceFloor(session: s, bottomInset: dockAt() + NavPill.clearance(t))),
            ]),
            if (_tab != 'chat') PositionedDirectional(start: 0, end: 0, bottom: dockAt(), child: Center(child: CallDock(session: s))),
          ]),
        );
      },
    )));
  }
}

/// A hangout's call beside the list on a wide screen: its chat, and once anyone turns on video, the videos in the top
/// half and the chat in the bottom. The people and the dock are in the list's place (HangoutScreen).
class HangoutStage extends StatefulWidget {
  const HangoutStage({super.key, required this.channel});
  final VoiceChannel channel;

  @override
  State<HangoutStage> createState() => _HangoutStageState();
}

class _HangoutStageState extends State<HangoutStage> with HoldsSpace<HangoutStage> {
  @override
  VoiceChannel get spaceToHold => widget.channel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final v = Voice.instance;
    final room = heldSpace;
    final media = v.media;
    return ListenableBuilder(
      listenable: Listenable.merge([v.shape, ?room?.shape, ?media?.remote, ?media?.localVideo, ?media?.localScreen, ?v.session, OpenSpaces.instance]),
      builder: (context, _) {
        final s = v.session?.channel.room == widget.channel.room ? v.session : null;
        final chat = room == null ? _NoRoomYet(channel: widget.channel) : HangoutChat(room: room);
        final videos = s != null && CallVideos.any(s);
        // In an open space's call: its floor over the chat, as the videos are (lib/ui/spaces/open_space_view.dart).
        final open = OpenSpaces.isCall(s);
        final agentMode = widget.channel.circle == null ? SpaceAgentMode.mixed : Circles.instance.agentModeOf(widget.channel);
        return GhostPage(
          title: 'Chat',
          back: false,
          actions: [
            if (agentMode != SpaceAgentMode.mixed)
              Padding(
                padding: EdgeInsetsDirectional.only(end: t.space(2)),
                child: Center(child: SpaceAgentModePill(mode: agentMode, compact: true)),
              ),
            // Members: in a circle's space where the shield for its settings was (Matt, 2026-11-20: "remove the shield icon for
          // the quick space settings, instead show a members icon there and list the memebers in a given space within the
          // circle"), the circle's settings having the space's own; outside a circle beside the shield as before.
          if (room != null && widget.channel.circle == null) _membersButton(context, room),
            if (_circleInvites(widget.channel, room)) IconTap(icon: Lucide.userPlus, label: 'Invite people', onPressed: () => showSpaceInvite(context, widget.channel)),
            // An SMS space: who is in it by text (lib/ui/inbox/sms_space_ui.dart).
            if (smsSpaceOf(widget.channel) != null) IconTap(icon: Lucide.smartphone, label: 'People by text', onPressed: () => push(context, (_) => TextedPeopleScreen(space: widget.channel))),
            if (room != null && widget.channel.circle != null) _membersButton(context, room),
            if (room != null && widget.channel.circle == null) IconTap(icon: Lucide.shieldCheck, label: 'Space settings', onPressed: () => push(context, (_) => RolesScreen(room: room, settings: true))),
          ],
          body: open
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  // The list beside it is the circle's own, untouched, so the call's buttons stand on the floor here too.
                  Expanded(
                    flex: 3,
                    child: Stack(children: [
                      Positioned.fill(child: OpenSpaceFloor(session: s!, bottomInset: t.space(3) + NavPill.clearance(t), sayBeside: t.space(3))),
                      PositionedDirectional(start: t.space(3), bottom: t.space(3), child: CallDock(session: s)),
                    ]),
                  ),
                  if (videos) ...[
                    Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
                    SizedBox(height: 200, child: Padding(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(2)), child: CallVideos(session: s))),
                  ],
                  Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
                  Expanded(flex: 2, child: chat),
                ])
              : videos
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: Padding(padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(1), t.space(4), t.space(2)), child: CallVideos(session: s))),
                  Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
                  Expanded(child: chat),
                ])
              : chat,
        );
      },
    );
  }
}

/// A space's call in a computer's pane, beside the list: the call on top, two thirds of the pane, and the space's chat
/// under it with its composer. The line between them is dragged up or down, and where it was left is kept
/// with the device's choices; a double click puts it back at two thirds. However short the window, the chat keeps room
/// for its composer and a few lines.
class SpaceSplit extends StatefulWidget {
  const SpaceSplit({super.key, required Widget call, required this.chat, this.studio = false}) : callPage = call;
  final bool studio;
  final Widget callPage, chat;

  /// The call's share of the pane, as dragged, under this name in the device's choices.
  static const pref = 'space_split_call';

  /// Two thirds, as Matt asked.
  static const share = 0.66;

  /// The least the chat keeps (its composer and a few lines) and the least the call does, where the pane has room.
  static const chatLeast = 200.0;
  static const callLeast = 240.0;

  /// The call's height in a pane [high] tall, at [share] of it: no more than leaves the chat [chatLeast], and no less
  /// than [callLeast] (or, in a pane too short for both, a third of it).
  static double callHeight(double high, double share) {
    final most = math.max(high - chatLeast, high / 3);
    final least = math.min(callLeast, most);
    return (high * share).clamp(least, most);
  }

  @override
  State<SpaceSplit> createState() => _SpaceSplitState();
}

class _SpaceSplitState extends State<SpaceSplit> {
  /// The call's share as being dragged; null for what is kept (or two thirds).
  double? _share;

  String get _pref => widget.studio ? 'space_split_studio' : SpaceSplit.pref;
  double _kept(AppState? app) => (double.tryParse(app?.choice(_pref, '') ?? '') ?? (widget.studio ? .54 : SpaceSplit.share)).clamp(0.2, 0.9);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final app = AppState.maybeOf(context);
    return LayoutBuilder(builder: (context, box) {
      final high = box.maxHeight;
      final top = SpaceSplit.callHeight(high, _share ?? _kept(app));
      final grip = SplitHandle.widthOf(context);
      return Stack(children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(key: const ValueKey('space-split-call'), height: top, child: widget.callPage),
          Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
          Expanded(key: const ValueKey('space-split-chat'), child: widget.chat),
        ]),
        PositionedDirectional(
          key: const ValueKey('space-split-handle'),
          start: 0,
          end: 0,
          top: top - grip / 2,
          height: grip,
          child: SplitHandle(
            vertical: true,
            label: 'Resize the call and the chat',
            onDrag: (dy) => setState(() => _share = SpaceSplit.callHeight(high, (_share ?? top / high) + dy / high) / high),
            onDone: () {
              final now = _share;
              if (now != null) app?.set(_pref, now.toStringAsFixed(3));
            },
            onReset: () {
              setState(() => _share = null);
              app?.set(_pref, '');
            },
          ),
        ),
      ]);
    });
  }
}

/// Who is in a space's call, seen from outside it on a phone: each face and name. Tapping them joins the call.
class _WhoIsTalking extends StatelessWidget {
  const _WhoIsTalking({required this.ids, required this.nameOf, required this.onJoin, this.busy = false});
  final List<String> ids;

  /// What each goes by: the name they gave the space's room, or the call's.
  final String Function(String id) nameOf;
  final VoidCallback onJoin;

  /// The call is being come into (Voice.joining): it says so, and takes no second press.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final face = t.lenOf('3rem');
    return GlacierPressable(
      onPressed: busy ? null : onJoin,
      semanticLabel: busy ? 'Joining the call' : 'Join the call with ${ids.length} in it',
      builder: (context, state) => ListView(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(3), t.space(4), MediaQuery.paddingOf(context).bottom + NavPill.clearance(t) + t.space(4)),
      children: [
        Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: t.online)),
          SizedBox(width: t.space(2)),
          Text(ids.length == 1 ? '1 in voice' : '${ids.length} in voice', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.online)),
        ]),
        SizedBox(height: t.space(3)),
        for (final id in ids)
          Padding(
            padding: EdgeInsets.only(bottom: t.space(2)),
            child: Row(children: [
              RippleAvatar(name: nameOf(id), level: 0, size: face),
              SizedBox(width: t.space(3)),
              Expanded(child: Text(nameOf(id), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink')))),
            ]),
          ),
        SizedBox(height: t.space(1)),
        // The whole page is pressed; the call opens out of the button.
        Align(alignment: AlignmentDirectional.centerStart, child: Leaving(id: Places.join, child: ExcludeSemantics(child: ExcludeFocus(child: _JoinButton(onPressed: onJoin, busy: busy))))),
      ],
      ),
    );
  }
}

/// Join voice: a pill filled with ink, the headphones and the words.
class _JoinButton extends StatelessWidget {
  const _JoinButton({required this.onPressed, this.busy = false});
  final VoidCallback onPressed;

  /// The call is being come into (Voice.joining): the button says so and takes no second press. It shows where the
  /// call itself is not on the screen yet, while another call is being left first.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final label = busy ? 'Joining…' : 'Join voice';
    // Dial-Up's is a raised silver button like the rest of its window's (lib/ui/dialup/retro_button.dart).
    if (isDialup(context)) return RetroButton(onPressed: busy ? () {} : onPressed, icon: LucideMore.headphones, label: label);
    final (fill, words) = strongFill(t);
    return GlacierPressable(
      onPressed: busy ? null : onPressed,
      semanticLabel: label,
      builder: (context, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
        decoration: BoxDecoration(color: fill.withValues(alpha: busy ? 0.85 : state.buttonOpacity(.85)), borderRadius: BorderRadius.circular(t.radius('full'))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (busy) const SizedBox.square(dimension: 16, child: GhostSpinner(size: 14)) else AppIcon(LucideMore.headphones, size: 16, wash: false, color: words),
          SizedBox(width: t.space(2)),
          Text(label, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: words)),
        ]),
      ),
    );
  }
}

/// A hangout's chat: its messages, newest at the foot, and the composer, which says why where this device may not
/// write. A message held down offers to delete it where this device may.
class HangoutChat extends StatefulWidget {
  const HangoutChat({super.key, required this.room, this.bottom = 0, this.uploads, this.circles, this.showMessage});
  final String? showMessage;
  final HangoutRoom room;

  /// Room left under the composer (the call's dock).
  final double bottom;

  /// What sends the chat's files up (the app's FilesStore), and the circles whose roles say who may (the app's): a
  /// test's own in a test.
  final ChatUploads? uploads;
  final Circles? circles;

  /// A thread asked to open from outside its chat, by its space's seed and the message it hangs from: one of a space's
  /// threads pressed in its circle's list (GMFB-102). The space's chat opens it as it is drawn, or at once where it is
  /// already open.
  static final threadAsked = ValueNotifier<({String seed, String root, bool write})?>(null);

  /// How many times a chat has gone through everything it holds to list its rows, and to find where each is, for a test
  /// to count (test/circles/perf_audit6_circlechat_test.dart).
  @visibleForTesting
  static int rowPasses = 0;

  @override
  State<HangoutChat> createState() => _HangoutChatState();
}

class _HangoutChatState extends State<HangoutChat> {
  /// The box this chat is written in (its words, files, the message being changed or answered): [SpaceComposer],
  /// which a thread's replies are written in too.
  var _composer = GlobalKey<SpaceComposerState>();

  /// Where this space's chat was left, and its list's controller, which starts there (lib/ui/chat/jump_to_latest.dart).
  /// The page can stay as the room changes
  /// (didUpdateWidget): the arrow then keeps the old room's spot and puts the list at the new one's, and a list made
  /// afresh for the new room (after its "No messages yet") starts at the new room's spot, since the controller asks
  /// which room it is each time a list takes it up.
  String get _spot => 'space:${widget.room.channel.room}';
  late final ScrollController _scroll = ScrollMemory.controllerFor(() => _spot);

  /// What others wrote, newest first, for the arrow to count while the person reads back.
  Iterable<Object> _incoming(HangoutRoom room) {
    final list = room.timeline;
    if (!identical(_source, list) || _reader != room.me) {
      _source = list;
      _reader = room.me;
      _received = [for (final index in core.gatheringIncoming(room.me, [for (final m in list) m.from])) list[index].id];
    }
    return _received;
  }

  String? _reader;
  List<HangoutMessage>? _source;
  List<String> _received = const [];

  List<OutgoingMessage> _going(HangoutRoom room) => room.outgoing.isEmpty ? const [] : [
    for (final index in core.gatheringOutgoing([for (final o in room.outgoing) o.thread], null)) room.outgoing[index],
  ];

  /// Messages going in a puff, deleted once it has gone off (lib/ui/chat/poof.dart).
  final Set<String> _poofing = {};

  // A delete is confirmed before its animation starts. If the pane goes away
  // first, finish it on the original room after the current build.
  void _finishDeletes(HangoutRoom room) {
    if (_poofing.isEmpty) return;
    final pending = [for (final i in core.pageKeep([for (final m in room.messages) m.id], _poofing.toList())) room.messages[i]];
    _poofing.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final m in pending) {
        room.delete(m);
      }
    });
  }

  /// Who came into the room and who left while it was open here, for Dial-Up's Host lines ("Riley has entered the
  /// room."): kept by this page alone, as the era's transcripts were, so they start empty each time it is opened.
  core.GatheringHistory? _history;
  List<core.GatheringChange> get _comings => _history?.events ?? const [];

  /// Names used when saying who left.
  final Map<String, String> _names = {};

  /// Dial-Up's "People Here" opened out under its strip, on a phone.
  bool _peopleOpen = false;

  /// The thread open beside the chat in a wide window (GMFB-36): the message it hangs from, or null.
  HangoutMessage? _threadRoot;

  /// The message a snooze's reminder asked to be shown, and the key its row is built under while it is looked for.
  String? _shownId;
  final _shownKey = GlobalKey();

  /// This chat's key among snoozes (lib/chat/snooze.dart): a space's chat in Messages is snoozed under the same.
  String get _snoozeKey => Snoozed.space(widget.room.channel.room);

  /// The shell whose aside holds a thread this chat opened (lib/ui/chat/thread_aside.dart), kept to put it away as the
  /// chat goes or shows another room: the shell cannot be looked for by then.
  AppShellState? _asideShell;

  /// A thread of this room in the shell's aside, by the message it hangs from.
  String _asideId(String root) => spaceThreadAsideId(widget.room, root);

  /// Opens [m]'s thread (lib/ui/chat/thread_aside.dart): in the aside at the window's end in a wide window, in a panel
  /// beside the chat where there is no shell to hold one, as its page on a phone. [write]: asked for to reply in, so
  /// its box has the keys.
  void _openThread(HangoutMessage m, {bool write = false}) {
    final room = widget.room;
    switch (threadPlaceOf(context)) {
      case ThreadPlace.aside:
        final shell = _asideShell = AppShell.maybeOf(context);
        final taken = shell?.openAside(ShellAside(
              id: _asideId(m.id),
              builder: (context, close) => ThreadAside(
                key: const ValueKey('thread-panel'),
                chat: room.channel.name,
                onClose: close,
                child: SpaceThreadView(key: ValueKey('thread-${m.id}'), room: room, root: m, write: write, uploads: widget.uploads, circles: widget.circles),
              ),
            )) ??
            false;
        // The shell has nothing to put it beside: in this chat's own panel.
        if (!taken) _besideThread(m, write);
      case ThreadPlace.beside:
        _besideThread(m, write);
      case ThreadPlace.page:
        openThread(context, room, m, write: write, uploads: widget.uploads, circles: widget.circles);
    }
  }

  void _besideThread(HangoutMessage m, bool write) => setState(() {
        _threadRoot = m;
        _threadWrite = write;
      });

  /// Whether the thread beside the chat (with no shell) was opened to reply in.
  bool _threadWrite = false;

  /// Puts away the thread this chat opened in the shell's aside: any of [room]'s.
  void _closeAside(HangoutRoom room) {
    final shell = _asideShell;
    final open = shell?.asideOpen;
    if (shell != null && open != null && core.gatheringThread(open, spaceThreadAsideId(room, '')) != null) shell.closeAside(open);
  }

  void _revealRequested() {
    if (ModalRoute.isCurrentOf(context) == false) return;
    final id = Snoozed.instance.takeShow(_snoozeKey);
    if (id != null) _showMessage(id);
  }

  /// Shows message [id], a snooze's reminder pressed: a reply in a thread opens its thread; any other is scrolled to.
  void _showMessage(String id) {
    final room = widget.room;
    final m = room.messageById(id);
    if (m == null) {
      toast(context, 'That message isn\'t here any more');
      return;
    }
    final root = room.messageById(m.thread);
    if (root != null) return _openThread(root);
    ChatRail.revealMessage(_scroll, id);
    setState(() => _shownId = id);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final found = await scrollToShown(_scroll, _shownKey);
      if (!found && mounted) toast(context, 'That message is too far back to find');
    });
  }

  /// What is shown here is read: its unread mark in the list goes (Voice.markRead), and a mention in it is not
  /// notified while it is on the screen. At once where a message has just come ([now]), so it is never counted as unread
  /// and then not: the rail and the lists were drawn twice for each. After the frame from a build, where nothing may
  /// tell the screens anything.
  void _read({bool now = false}) {
    MentionAlerts.showing = widget.room.channel.seed;
    void read() {
      // Only in front of the person (lib/app/app_seen.dart): left open behind another window, what comes is unread until
      // they are back ([_frontChanged]).
      if (mounted && AppSeen.inFront && !widget.room.loadingHistory) Voice.instance.markRead(widget.room.channel);
    }

    now && SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks ? read() : WidgetsBinding.instance.addPostFrameCallback((_) => read());
  }

  /// Back in front with the chat still open: what came meanwhile is read now. At once, not after the next frame as
  /// [_read] does from a build: nothing may draw as the app comes back, and it would wait for whatever next did.
  void _frontChanged() {
    if (!mounted || !AppSeen.front.value) return;
    MentionAlerts.showing = widget.room.channel.seed;
    if (!widget.room.loadingHistory) Voice.instance.markRead(widget.room.channel);
  }

  // Presence and voice changes leave the immutable transcript intact.
  List<HangoutMessage>? _formatted;

  /// The room changed: what shows is read, the names people gave are kept, and who came and who left since the last
  /// change are noted (the newest 200). [first] is the call made as the page takes the room up.
  void _roomChanged({bool first = false}) {
    _read(now: !first);
    final room = widget.room;
    final messages = room.messages;
    if (!identical(messages, _formatted)) {
      MessageFormat.prepare<HangoutMessage>(messages, (m) => m.text, (m) => m.mentions);
      _formatted = messages;
    }
    for (final p in room.present.values) {
      if (p.name.isNotEmpty) _names[p.id] = p.name;
    }
    _history = core.gatheringHistory(
      previous: _history,
      people: room.opened ? _present(room) : const [],
      opened: room.opened,
      first: first,
      now: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// The call's people changed: in a space with a call they are who "People Here" lists, and who comes and goes. What else
  /// this device's calls are to the rows and the box is counted with the rest that is round them ([_around]).
  void _voiceChanged() {
    _around++;
    if (mounted && _callSpace(widget.room)) _roomChanged();
  }

  /// Whether [room] is a space with a call, where "People Here" is the call's people: not a texting or Files space,
  /// and not in a browser, which has no calls yet (Sms.callsHere).
  static bool _callSpace(HangoutRoom room) => room.channel.hasVoice && Sms.callsHere;

  static List<core.GatheringPerson> _present(HangoutRoom room) {
    final v = Voice.instance;
    return core.gatheringPeople(
      me: room.me,
      otherMe: v.me,
      call: _callSpace(room),
      joined: v.session?.channel.room == room.channel.room,
      voice: v.inChannel(room.channel),
      present: [for (final p in room.present.values) (id: p.id, voice: p.inVoice, own: false)],
    );
  }

  /// A person's name for a coming or a going: as they say it now, else as they last said it here, else as Voice
  /// knows them.
  String _nameOf(String id) {
    final said = widget.room.present[id]?.name ?? '';
    return said.isNotEmpty ? said : (_names[id] ?? Voice.instance.nameOf(id));
  }

  /// How many times anything but the room may have changed a message's row: the page round this, the theme and the rest
  /// of what it stands in, this page's own state, the circles (whose roles colour the names). With [HangoutRoom.changes]
  /// it is what a row is the same for, so a message that comes draws itself and the one beside it, and not every message
  /// on the screen (docs/reports/performance-audit-2.md, finding 2).
  int _around = 0;
  void _aroundChanged() => _around++;

  /// Moves as someone is blocked, or no longer: the map's marks go by that ([_marksFor]) and no message's row does, so it
  /// is no change [_around] them.
  final _blocksMoved = ValueNotifier<int>(0);
  late final Look _blocks;

  @override
  void setState(VoidCallback fn) {
    _around++;
    super.setState(fn);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _around++;
  }

  @override
  void didUpdateWidget(HangoutChat old) {
    super.didUpdateWidget(old);
    // Not for the same chat again: the page round it is drawn for whoever comes and goes.
    if (old.room != widget.room || old.uploads != widget.uploads || old.circles != widget.circles || old.showMessage != widget.showMessage) _around++;
    if (old.circles != widget.circles) {
      old.circles?.removeListener(_aroundChanged);
      widget.circles?.addListener(_aroundChanged);
    }
    if (old.room != widget.room) {
      old.room.removeListener(_roomChanged);
      _finishDeletes(old.room);
      _names.clear();
      // The chat can be reused across spaces. Never carry its pending files,
      // recording, draft or quote over to a different recipient.
      if (old.room.channel.chatRoom != widget.room.channel.chatRoom || old.room.me != widget.room.me) {
        _composer = GlobalKey<SpaceComposerState>();
      }
      _history = null;
      _threadRoot = null;
      // The room left's thread in the aside goes with it.
      _closeAside(old.room);
      _shownId = null;
      widget.room.addListener(_roomChanged);
      _roomChanged(first: true);
      _openRequested();
    } else if (widget.showMessage != null && widget.showMessage != old.showMessage) {
      _openRequested();
    }
  }

  @override
  void initState() {
    super.initState();
    widget.room.addListener(_roomChanged);
    // Before the list listens to them itself (build), so a change there is counted when it draws.
    Circles.instance.addListener(_aroundChanged);
    widget.circles?.addListener(_aroundChanged);
    Voice.instance.shape.addListener(_voiceChanged);
    _blocks = Look(Buddies.instance, () => core.windowIds(ChatMapData.blockedIds().toList()), () => _blocksMoved.value++);
    AppSeen.follow();
    AppSeen.front.addListener(_frontChanged);
    _roomChanged(first: true);
    Snoozed.instance.showRequests.addListener(_revealRequested);
    HangoutChat.threadAsked.addListener(_threadAsked);
    _openRequested();
  }

  // The pane can switch spaces without being remounted. Resolve incoming
  // search, reminder and thread requests against the room they came from.
  void _openRequested() {
    final room = widget.room;
    final show = widget.showMessage ?? Snoozed.instance.takeShow(_snoozeKey);
    if (show != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.room == room) _showMessage(show);
      });
    }
    _threadAsked();
  }

  /// Opens the thread asked for from the circle's list ([HangoutChat.threadAsked]), where it is this space's.
  void _threadAsked() {
    final asked = HangoutChat.threadAsked.value;
    if (asked == null || asked.seed != widget.room.channel.seed) return;
    HangoutChat.threadAsked.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.room.channel.seed != asked.seed) return;
      final root = widget.room.messageById(asked.root);
      if (root == null) {
        toast(context, 'That thread isn\'t here any more');
        return;
      }
      _openThread(root, write: asked.write && widget.room.mayWriteIn(root.id));
    });
    // An external request can arrive while the chat is completely idle.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _finishDeletes(widget.room);
    Snoozed.instance.showRequests.removeListener(_revealRequested);
    HangoutChat.threadAsked.removeListener(_threadAsked);
    AppSeen.front.removeListener(_frontChanged);
    if (MentionAlerts.showing == widget.room.channel.seed) MentionAlerts.showing = null;
    widget.room.removeListener(_roomChanged);
    Circles.instance.removeListener(_aroundChanged);
    widget.circles?.removeListener(_aroundChanged);
    Voice.instance.shape.removeListener(_voiceChanged);
    _blocks.dispose();
    _blocksMoved.dispose();
    _scroll.dispose();
    super.dispose();
  }

  ChatUploads get _uploads => widget.uploads ?? FilesStore.instance;

  /// Makes the next message an answer to [m], or puts [m]'s words in the box to be changed.
  void _startReply(HangoutMessage m) => _composer.currentState?.reply(m);
  void _startEdit(HangoutMessage m) => _composer.currentState?.edit(m);

  /// Whom this person has waved to here, by id, since the chat was opened: Wave is offered once for each.
  final Set<String> _waved = {};

  /// Wave beside a newcomer's line in the circle's greeting space: sends them a welcome (circle_welcome.dart).
  Future<void> _wave(CircleSystemNote note) async {
    if (spaceSlowLeft(widget.room, circles: widget.circles) > Duration.zero) return;
    if (await widget.room.send(waveWords(note)) && mounted) setState(() => _waved.add(note.id));
  }

  /// A mention pressed in a message: who it is, with a way to mention them back and the space's members.
  /// Their profile card: here, mention them back and the space's members too.
  void _mentionPressed(Mention m) => _openPerson(m.id);

  /// [id]'s profile card, from their mention, their face or their name in a message: here, mention them back and the
  /// space's members too.
  void _openPerson(String id) {
    final room = widget.room;
    showProfile(
      context,
      ProfileSubject.ghost(
        id: id,
        name: spaceNameOf(room, id),
        room: room,
        onMention: id == room.me || !room.mayWrite
            ? null
            : () {
                _composer.currentState?.mention(MentionPerson(id: id, name: spaceNameOf(room, id)));
              },
      ),
      more: [Choice('Members', Lucide.users, () => showSpaceMembers(context, room))],
    );
  }

  /// Pressed and held under Dial-Up: what a bubble's press offers ([_Message]), copy, or delete at once with a puff.
  void _menu(HangoutMessage m) {
    HapticFeedback.mediumImpact();
    showMessageChoices(context, sections: [
      [
        if (widget.room.mayWrite) Choice('Reply', LucideMore.reply, () => _startReply(m)),
        if (m.thread == null && widget.room.mayWriteIn(m.id)) Choice('Reply in thread', Lucide.messageSquare, () => _openThread(m, write: true)),
        if (widget.room.canEdit(m)) Choice('Edit', Lucide.penLine, () => _startEdit(m)),
        if (m.text.isNotEmpty) Choice('Copy', Lucide.copy, () => Clipboard.setData(ClipboardData(text: m.text))),
      ],
      [
        ...pinChoice(widget.room, m),
        // Snooze one message (GMFB-36): back pinned at the top of this chat at its time.
        snoozeMessageChoice(context, chat: _snoozeKey, id: m.id, title: widget.room.channel.name, words: m.text.isEmpty ? m.summary : m.text),
        ?followSpaceChoice(context, widget.room.channel, m),
      ],
      translateChoices(context, spaceFacts(m, mine: m.from == widget.room.me)),
      [
        // Report (GMFB-40): someone else's message.
        if (m.from != widget.room.me) Choice('Report', Lucide.flag, () => reportSpaceMessage(context, widget.room, m)),
        if (widget.room.canDelete(m)) Choice('Delete for everyone', Lucide.trash2, () => setState(() => _poofing.add(m.id)), danger: true),
      ],
    ]);
  }

  /// Who "People Here" lists: you first, then the others. In a space with a call it is who is in the call, and nobody
  /// who only has the space open; in a texting or Files space, which has no call, and in a browser,
  /// which has none yet, it is who has the space open.
  List<({String id, String name, bool voice, bool me})> _people(HangoutRoom room) => [
    for (final p in _present(room)) (id: p.id, name: p.own ? 'You' : _nameOf(p.id), voice: p.voice, me: p.own),
  ];

  /// The space as Dial-Up's chat room: one
  /// transcript of "Name: words" lines with Host saying who came and went, and "People Here" with who is in it. On a
  /// wide window the people stand beside the transcript, one name to a row, a speaker by each one in voice, filled
  /// while they talk; on a phone they are a strip over it that opens out.
  Widget _chatRoom(HangoutRoom room) {
    final c = DialupColors.of(context.tokens);
    final people = _people(room);
    final inCircle = (widget.circles ?? Circles.instance).circleOf(room.channel);
    final greetIn = inCircle != null && inCircle.manifest.greetSpace == room.channel.seed ? inCircle : null;
    final entries = <({int at, HangoutMessage? m, ({int at, String id, bool came})? e, CircleSystemNote? n})>[
      for (final m in room.timeline) (at: m.at, m: m, e: null, n: null),
      for (final e in _comings) (at: e.at, m: null, e: e, n: null),
      // A blend's circles coming and going, said by Host as people's are (lib/circles/blends.dart notesIn).
      if (room.channel.blend)
        for (final n in (widget.circles ?? Circles.instance).blends.notesIn(room.channel.seed)) (at: n.at, m: null, e: null, n: n),
      // A newcomer to the circle, in its greeting space (lib/circles/welcome.dart greetSpace).
      if (greetIn != null)
        for (final n in (widget.circles ?? Circles.instance).greetingsIn(greetIn)) (at: n.at, m: null, e: null, n: n),
    ];
    final list = [for (final index in core.gatheringRows([for (final e in entries) e.at], true)) entries[index]];
    final going = _going(room);
    // Where each message is now: its line keeps its place in the tree, and what it holds, as others come in under it.
    late final places = {for (final (i, x) in list.indexed) if (x.m case final m?) m.id: going.length + i};
    // Who is blocked, asked of the friends once for all the map's marks and not for each message.
    final blocked = _incoming(room).isNotEmpty ? ChatMapData.blockedIds() : null;
    bool sameDay(int a, int b) {
      final x = DateTime.fromMillisecondsSinceEpoch(a), y = DateTime.fromMillisecondsSinceEpoch(b);
      return x.year == y.year && x.month == y.month && x.day == y.day;
    }

    final transcript = room.loadingHistory && going.isEmpty
        ? const Transcript(child: SkeletonChat.lines(label: 'Loading messages…', padding: EdgeInsets.all(6)))
        : JumpToLatest(
      controller: _scroll,
      chat: _spot,
      incoming: _incoming(room),
      inset: EdgeInsets.only(right: ChatRail.gutterFor(list.length, context: context, small: 14), bottom: 12),
      child: Transcript(
      child: ChatRail.timeline(
        controller: _scroll, chat: _spot, lead: going.length,
        marks: [
          for (final entry in list)
            if (entry.m case final m?) ChatMapData.space(m, room.me, blocked: blocked)
            else RailMark(at: entry.at, who: '', mine: false, quiet: true),
        ],
        itemCount: going.length + list.length + 1,
        findChildIndexCallback: (key) => key is ValueKey<String> && key.value.startsWith('row-') ? places[key.value.substring(4)] : null,
        itemBuilder: (context, at) {
          // The well's own colours (a look may write its chat on another ground than its pages': `.parchment`).
          final c = DialupColors.of(context.tokens);
          // Messages with files on their way, at the foot (the era drew none: the same as the other looks').
          if (at < going.length) {
            final o = going[at];
            return Padding(
              key: ValueKey('going-${o.id}'),
              padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 4),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: ListenableBuilder(listenable: o, builder: (context, _) => SpaceOutgoing(message: o, maxWidth: PhotoStack.maxAcross(context), ground: c.paper, ink: c.ink, rim: Border.all(color: c.shadow), onRetry: () => room.retry(o, _uploads), onDiscard: () => room.discard(o, _uploads))),
              ),
            );
          }
          final i = at - going.length;
          // The oldest end: where the room starts, and that what is said in it is sealed (each space's own key).
          if (i == list.length) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              HostLine('*** You are in "${room.channel.name}". ***'),
              const HostLine('Messages here are sealed end to end.'),
            ]);
          }
          final x = list[i];
          final older = i + 1 < list.length ? list[i + 1] : null;
          final newer = i > 0 ? list[i - 1] : null;
          final newDay = older == null || !sameDay(older.at, x.at);
          final Widget line;
          final e = x.e, m = x.m, note = x.n;
          if (note != null) {
            line = HostLine(note.kind == SystemNoteKind.joined ? greetWords(note) : '${note.line}.');
          } else if (e != null) {
            line = HostLine('${lineName(_nameOf(e.id))} has ${e.came ? 'entered' : 'left'} the room.');
          } else {
            final mine = m!.from == room.me;
            final name = mine ? 'You' : (m.name.isEmpty ? Voice.instance.nameOf(m.from) : m.name);
            final lastOfRun = newer == null || newer.m == null || newer.m!.from != m.from || !sameDay(newer.at, m.at);
            line = Poof(
              key: ValueKey((room, m.id)),
              gone: _poofing.contains(m.id),
              side: AxisDirection.left,
              onDone: () {
                _poofing.remove(m.id);
                room.delete(m);
              },
              child: ShownWords(
                key: ValueKey(m.id),
                facts: spaceFacts(m, mine: mine),
                builder: (_, shown) => MessageLine(
                name: name,
                // Each person keeps one of the room's six colours, by their id, and yours is your own.
                nameColor: mine ? c.nameMine : c.nameFor(m.from),
                mine: mine,
                // A poll's question is on its card, and a plugin's note is its card (lib/ui/spaces/plugin_note_card.dart).
                body: m.poll != null || pluginCardOf(m, mine: mine) != null ? '' : (shown?.bubble ?? m.text),
                // A translation's words are not the words the mentions are counted in.
                mentions: shown == null ? m.mentions : const [],
                mentionStyle: mentionStyle(context.tokens, on: c.ink),
                onMention: _mentionPressed,
                // Their name opens their profile card.
                onNameTap: () => _openPerson(m.from),
                translation: shown,
                // What went with it under the words, square, as the era's lines carry pictures.
                media: [
                  if (pluginCardOf(m, mine: mine) case final pc?) PluginChatCardView(card: pc.card, plugin: pc.plugin, maxWidth: 320, ground: c.paper, ink: c.ink),
                  if (m.poll != null) PollCard(room: room, message: m, maxWidth: 320),
                  if (m.sticker != null) SpaceSticker(name: m.sticker!, side: 120),
                  if (m.files.isNotEmpty) SpaceChatFiles(channel: room.channel, message: m, maxWidth: PhotoStack.maxAcross(context), ground: c.paper, ink: c.ink, rim: Border.all(color: c.shadow)),
                  // An app's cards (lib/ui/chat/message_card_view.dart).
                  ...messageCardsUnder(context, m, maxWidth: 320, ground: c.paper, ink: c.ink),
                ],
                status: lastOfRun || m.edited != null || room.heldOwn.contains(m.id) ? [if (lastOfRun) messageWhen(DateTime.fromMillisecondsSinceEpoch(m.at)), if (m.edited != null) 'edited', if (room.heldOwn.contains(m.id)) 'held for review'.t].join(' · ') : null,
                onLongPress: (_) => _menu(m),
              )),
            );
          }
          final row = !newDay ? line : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [HostLine.day(DateTime.fromMillisecondsSinceEpoch(x.at)), line]);
          return m == null ? row : KeyedSubtree(key: ValueKey('row-${m.id}'), child: row);
        },
      ),
    ));
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= 560) {
        return ColoredBox(
          color: c.chrome,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: transcript),
            SizedBox(width: 200, child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(0, 4, 6, 4), child: _DialupPeople(people: people, panel: true, onPerson: (p) => _openPerson(p.me ? widget.room.me : p.id)))),
          ]),
        );
      }
      return ColoredBox(
        color: c.chrome,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _DialupPeopleStrip(people: people, open: _peopleOpen, onToggle: () => setState(() => _peopleOpen = !_peopleOpen)),
          if (_peopleOpen) Padding(padding: const EdgeInsetsDirectional.fromSTEB(6, 0, 6, 2), child: SizedBox(height: math.min(people.length, 4) * 44.0 + 8, child: _DialupPeople(people: people, onPerson: (p) => _openPerson(p.me ? widget.room.me : p.id)))),
          Expanded(child: transcript),
        ]),
      );
    });
  }

  /// The chat's rows, newest first, and where each message is among them, kept from one build to the next (performance
  /// audit 6, circles4). Making either goes through all the room holds, 5,000 messages where a month is kept, and most
  /// of what the chat is built again for changes none of them: someone coming in, a reaction, the circles' news. Kept
  /// while they would come out the same: the room's timeline is the list they were made of ([_rowsOf]; one list until a
  /// message changes, HangoutRoom.timeline), so is each of the circle's lines among them ([_rowsNotes], put in with
  /// the messages by their time where [_rowsSorted]), and the welcome card is there or not ([_rowsWelcome]).
  List<Object> _rows = const [];
  Map<String, int> _places = const {};
  List<HangoutMessage>? _rowsOf;
  List<CircleSystemNote> _rowsNotes = const [];
  bool _rowsSorted = false, _rowsWelcome = false;

  /// The rows for the messages [said] and the circle's [notes], with [_places] theirs.
  List<Object> _rowsFor(List<HangoutMessage> said, List<CircleSystemNote> notes, {required bool sorted, required bool welcome}) {
    // The same lines, not equal ones: a line's name is no part of what makes two of them equal.
    bool sameNotes() => notes.length == _rowsNotes.length && notes.indexed.every((n) => identical(n.$2, _rowsNotes[n.$1]));
    if (identical(_rowsOf, said) && _rowsSorted == sorted && _rowsWelcome == welcome && sameNotes()) return _rows;
    final list = <Object>[...said, ...notes];
    final order = core.gatheringRows([for (final item in list) _atOf(item)], sorted);
    final rows = [for (final i in order) list[i], if (welcome) _welcomeRow];
    _places = {for (final (i, row) in rows.indexed) if (row is HangoutMessage) row.id: i};
    HangoutChat.rowPasses += 2;
    _rowsOf = said;
    _rowsNotes = notes;
    _rowsSorted = sorted;
    _rowsWelcome = welcome;
    return _rows = rows;
  }

  /// The map's marks (lib/ui/chat/chat_rail.dart) for the rows [_marksOf], kept while they would come out the same: handed
  /// the list it has, the map sees at once that nothing changed (rail2), and compares every mark of any other. What
  /// they were made with besides the rows: who this is, who was blocked (null where nobody else wrote any of them), and
  /// what the writer of each message with no name on it was called, by id.
  List<RailMark> _marks = const [];
  List<Object>? _marksOf;
  String? _marksMe;
  Set<String>? _marksBlocked;
  Map<String, String> _marksNames = const {};

  /// The map's marks for [rows], in their order. Who is blocked, and who the nameless are, is asked again each time, as
  /// it was for every message: this page is told of the first changing ([_blocks]) and not of the second, which it shows
  /// when it is next built.
  List<RailMark> _marksFor(List<Object> rows, String me) {
    Set<String>? blocked;
    Set<String> blockedNow() => blocked ??= ChatMapData.blockedIds();
    if (identical(_marksOf, rows) && _marksMe == me && (_marksBlocked == null || setEquals(_marksBlocked, blockedNow())) && _marksNames.entries.every((e) => Voice.instance.nameOf(e.key) == e.value)) {
      return _marks;
    }
    final marks = <RailMark>[], names = <String, String>{};
    for (final row in rows) {
      if (row is HangoutMessage) {
        final theirs = row.from != me;
        final mark = ChatMapData.space(row, me, blocked: theirs ? blockedNow() : null);
        if (theirs && row.name.isEmpty) names[row.from] = mark.name;
        marks.add(mark);
      } else if (row is CircleSystemNote) {
        marks.add(RailMark(at: row.at, who: '', mine: false, quiet: true));
      }
    }
    _marksOf = rows;
    _marksMe = me;
    _marksBlocked = blocked;
    _marksNames = names;
    return _marks = marks;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final room = widget.room;
    // Listened to, not asked of the frame (AppShell.asideOf): that is a change round every message ([_around]).
    final asideShown = AppShell.maybeOf(context)?.asideShown;
    return ListenableBuilder(
      // The circle's roles colour names. The beveled transcript also lists
      // callers, whose arrival and departure need not change the chat.
      listenable: Listenable.merge([room, Circles.instance, _blocksMoved, ?asideShown, if (isDialup(context)) Voice.instance.shape]),
      builder: (context, _) {
        final circles = widget.circles ?? Circles.instance;
        final circle = circles.circleOf(room.channel);
        // A circle's welcome space starts with its welcome, and its system space has the circle's comings and goings
        // among its messages (lib/circles/welcome.dart): newest first, as the list runs.
        final going = _going(room);
        final blendNotes = room.channel.blend ? circles.blends.notesIn(room.channel.seed) : const <CircleSystemNote>[];
        final feed = core.gatheringFeed(
          seed: room.channel.seed, welcome: circle?.manifest.welcomeSpace, system: circle?.manifest.systemSpace, greet: circle?.manifest.greetSpace,
          blendNotes: blendNotes.isNotEmpty, loading: room.loadingHistory, outgoing: going.isNotEmpty,
        );
        void backgroundMenu() => showChoices(context, title: room.channel.name, choices: [
          ?ChatSearch.space(context, room.channel, _showMessage),
          ?jumpToLatest(_scroll),
          Choice('Members', Lucide.users, () => showSpaceMembers(context, room)),
          if (room.channel.circle == null) Choice('Space settings', Lucide.settings, () => push(context, (_) => HangoutSettingsScreen(channel: room.channel))),
        ]);
        final loading = feed.loading;
        // Don't index and lay out a partial transcript on every packet.
        final threads = loading ? null : room.threads;
        // The thread open beside the chat, by the message it hangs from: in the shell's aside, or in this chat's own
        // panel where there is no shell.
        final inAside = asideShown?.value;
        final openThreadId = (inAside == null ? null : core.gatheringThread(inAside, _asideId(''))) ?? _threadRoot?.id;
        // A blend's chat is told of its circles coming and going the same way (lib/circles/blends.dart notesIn).
        final notes = [
          if (feed.system) ...circles.systemNotesIn(circle!) else if (feed.greet) ...circles.greetingsIn(circle!),
          ...blendNotes,
        ];
        final rows = _rowsFor(loading ? const [] : room.timeline, notes, sorted: feed.sorted, welcome: feed.welcome);
        // The space's own roles, and in a circle its roles too (lib/circles: CirclePerm.write; spaceMayWrite).
        final rules = spaceChatRules(room, circles: circles);
        // Whether reactions can be made here is common to the whole list. Resolve
        // installed image providers once and refresh kept rows when access changes.
        final createReaction = rows.isNotEmpty && rules.attach && mcpImagesEnabled(context);
        // Where each message is now: a row keeps its place in the tree, and what it holds, as others come in under it.
        final places = _places;
        final now = SpaceLine.rulesNow(room);
        // The day over its first row, told of every message of it as they come. That row is no part of it, and is not
        // drawn again for them.
        Widget dayOver(int i) {
          final day = dayHeading(DateTime.fromMillisecondsSinceEpoch(_atOf(rows[i])));
          final talk = DayTalk.of(i, (k) => _atOf(rows[k]), quiet: (k) => rows[k] is! HangoutMessage);
          return DrawnFor(of: [day, talk, _spot], builder: (_) => DayOver(chat: _spot, talk: talk, quiet: DayTurn(day)));
        }
        // Dial-Up writes the space as a chat room: its transcript, and who is here beside it or over it.
        final dialup = isDialup(context);
        Widget bones() => DrawnFor(of: [room, t], builder: (context) => SkeletonChat(
              label: 'Loading messages…',
              row: (context, b) => _Message(
                room: room,
                message: HangoutMessage(id: b.id, from: b.mine ? room.me : 'bone-${b.who}', name: b.mine ? '' : b.name, text: b.text, at: b.at.millisecondsSinceEpoch),
                first: b.first,
              ),
            ));
        final chat = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // The message the owner or an admin pinned, over everything (GMFB-134).
          _PinnedBar(room: room, onShow: _showMessage),
          // For a moderator, while the automod holds something here: how many, and the way to them.
          AutomodHeldBar(room: room),
          // A cloned Discord server's messages from before (lib/ui/inbox/discord_archive_view.dart), where this space has them.
          if (circle != null) DiscordArchiveBar(channel: room.channel, circles: circles),
          // Messages back from a snooze, pinned at the top until shown (GMFB-36).
          SnoozedReminders(chat: _snoozeKey, onShow: _showMessage),
          Expanded(
            child: rows.isEmpty && going.isEmpty && room.historyUnavailable
                // Not reached, and nothing kept here: the chat as it stands while it loads, and a line over it saying so.
                ? Stack(children: [
                    Positioned.fill(child: dialup ? _chatRoom(room) : bones()),
                    PositionedDirectional(start: t.space(4), end: t.space(4), top: t.space(3), child: Center(heightFactor: 1, child: ConnectingPill(title: 'Waiting for the relay server…'.t))),
                  ])
                : dialup
                ? _chatRoom(room)
                : loading || (rows.isEmpty && going.isEmpty && !room.opened)
                ? bones()
                : rows.isEmpty && going.isEmpty
                ? MenuTarget(open: backgroundMenu, child: Center(child: Text('No messages yet', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))))
                // The down arrow over the list's foot, back to the newest message.
                : JumpToLatest(
                  controller: _scroll,
                  chat: _spot,
                  incoming: _incoming(room),
                  // Left of the map's gutter, level with the bubbles' edge: at the list's own edge it stood over the
                  // map's foot and took the presses meant for its lowest lines.
                  inset: EdgeInsets.only(right: ChatRail.gutterFor(rows.length, context: context), bottom: t.space(3)),
                  // The chat's map in the gutter at its right (lib/ui/chat/chat_rail.dart).
                  child: ChatRail(
                    controller: _scroll,
                    chat: _spot,
                    follow: (id) => followSpaceChoice(context, room.channel, room.messageById(id)),
                    marks: _marksFor(rows, room.me),
                    photos: () => {
                      for (final (i, row) in rows.indexed)
                        if (row is HangoutMessage && row.files.isNotEmpty)
                          if (core.pageFirst([for (final f in row.files) f.thumb != null]) case final file?) i: () async => row.files[file].thumb,
                    },
                    face: (who, name, mine, size) => SpaceFace(room: room, id: mine ? room.me : who, name: name, size: size),
                    lead: going.length,
                    // The list that can go straight to a row (lib/ui/chat/chat_rows.dart).
                    child: ChatListView.builder(
                    onMenu: backgroundMenu,
                    controller: _scroll,
                    sentAt: switch (rows.firstOrNull) {
                      HangoutMessage m when going.isEmpty && m.from == room.me => DateTime.fromMillisecondsSinceEpoch(m.at),
                      _ => null,
                    },
                    reverse: true,
                    padding: ChatRail.listPadding(t, rows.length),
                    chat: _spot,
                    // A message by its id, a note by what it says of whom and when, one still going up by itself.
                    idOf: (i) {
                      if (i < going.length) return going[i];
                      final row = rows[i - going.length];
                      return row is HangoutMessage ? row.id : (row is CircleSystemNote ? (row.kind, row.id, row.at) : row);
                    },
                    findChildIndexCallback: (key) {
                      final at = key is ValueKey<String> && key.value.startsWith('row-') ? places[key.value.substring(4)] : null;
                      return at == null ? null : going.length + at;
                    },
                    itemCount: going.length + rows.length,
                    itemBuilder: (context, i) {
                      if (i < going.length) return SpaceGoing(key: ValueKey('going-${going[i].id}'), room: room, message: going[i], uploads: _uploads);
                      i -= going.length;
                      final row = rows[i];
                      if (identical(row, _welcomeRow)) return CircleWelcomeCard(circle: circle!, name: room.name);
                      final before = i == rows.length - 1 || rows[i + 1] is! HangoutMessage ? null : rows[i + 1] as HangoutMessage;
                      if (row is CircleSystemNote) {
                        final prev = i == rows.length - 1 ? null : rows[i + 1];
                        final newDay = prev == null || !_sameDay(_atOf(prev), row.at);
                        // Wave while they are new: the general chat greets by itself now, so its lines
                        // go back to everyone who came in since this device did, and a welcome weeks late is no welcome.
                        final Widget line = feed.greet && row.kind == SystemNoteKind.joined
                            ? CircleGreetLine(note: row, onWave: core.gatheringWave(
                                now: DateTime.now().millisecondsSinceEpoch, at: row.at,
                                write: rules.write, waved: _waved.contains(row.id), post: circles.mayPostIn(room.channel, room.me),
                              ) ? () => _wave(row) : null)
                            : CircleSystemLine(note: row);
                        if (!newDay) return line;
                        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          dayOver(i),
                          line,
                        ]);
                      }
                      final m = row as HangoutMessage;
                      // The list runs newest first: [i + 1] is the message before, [i - 1] the one after.
                      final at = DateTime.fromMillisecondsSinceEpoch(m.at);
                      bool sameDay(HangoutMessage? o) {
                        if (o == null) return false;
                        final d = DateTime.fromMillisecondsSinceEpoch(o.at);
                        return d.year == at.year && d.month == at.month && d.day == at.day;
                      }
                      // A system line just before starts the day too where the day turned there.
                      final prev = i == rows.length - 1 ? null : rows[i + 1];
                      final newDay = prev == null || prev is HangoutMessage ? !sameDay(before) : !_sameDay(_atOf(prev), m.at);
                      // A pause of five minutes starts a new run, its name and time shown again,
                      // as Slack and Discord do (lib/ui/chat/flat_line.dart).
                      bool apart(HangoutMessage a, HangoutMessage b) => FlatLine.apart(DateTime.fromMillisecondsSinceEpoch(a.at), DateTime.fromMillisecondsSinceEpoch(b.at));
                      // A system line beside it (lib/circles/welcome.dart) ends the run as a day's turn does.
                      final first = newDay || before == null || before.from != m.from || apart(m, before);
                      // Its thread's line under it, where it has one (GMFB-36): on the left under the words.
                      final thread = threads?[m.id];
                      final open = openThreadId == m.id, sought = m.id == _shownId, puffing = _poofing.contains(m.id);
                      // Drawn again only where something of its own changed: the message and what is told of it, its place in
                      // its run, its thread, its day; or anything told round the messages ([_around], HangoutRoom.changes).
                      final bubble = DrawnFor(
                        of: [
                          ...SpaceLine.drawnFrom(room, m), now, first, open, sought, puffing, t, _around, createReaction,
                          if (thread != null) ...[thread.count, thread.last, thread.last.name.isEmpty ? Voice.instance.nameOf(thread.last.from) : null, ago(DateTime.fromMillisecondsSinceEpoch(thread.last.at))],
                        ],
                        builder: (context) {
                          final message = Poof(
                            key: ValueKey((room, m.id)),
                            gone: puffing,
                            side: AxisDirection.left,
                            onDone: () {
                              _poofing.remove(m.id);
                              room.delete(m);
                            },
                            child: _Message(key: ValueKey(m.id), room: room, message: m, first: first, onDelete: () => setState(() => _poofing.add(m.id)), onEdit: () => _startEdit(m), onReply: () => _startReply(m),
                              onCreateReaction: createReaction
                                  ? () => _composer.currentState?._createImage(McpImageKind.reaction, m) : null,
                              onThread: () => _openThread(m, write: true), onMention: _mentionPressed, onPerson: _openPerson),
                          );
                          // Its first reply opens the line under it.
                          final shown = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                  message,
                                  Unfold(from: Alignment.topCenter, child: thread == null ? null : ThreadLine(
                                    count: thread.count,
                                    who: thread.last.name.isEmpty ? Voice.instance.nameOf(thread.last.from) : thread.last.name,
                                    words: thread.last.text.isEmpty ? thread.last.summary : thread.last.text,
                                    face: (size) => SpaceFace(room: room, id: thread.last.from, name: thread.last.name.isEmpty ? Voice.instance.nameOf(thread.last.from) : thread.last.name, size: size),
                                    at: DateTime.fromMillisecondsSinceEpoch(thread.last.at),
                                    indent: t.lenOf('2rem') + t.space(2) + t.space(3),
                                    // The thread open beside the chat: its line held down.
                                    open: open,
                                    onOpen: () => _openThread(m),
                                    onJump: () => _showMessage(m.id),
                                    onWrite: room.mayWriteIn(m.id) ? () => _openThread(m, write: true) : null,
                                  )),
                                ]);
                          // A snooze's reminder asked for it: its row is found under this key (scrollToShown).
                          return sought ? KeyedSubtree(key: _shownKey, child: LightPass(value: m.id, onInsert: true, color: t.chosen, strength: .22, hold: .7, ms: 1200, child: shown)) : shown;
                        },
                      );
                      return SendBubble(key: ValueKey('row-${m.id}'), newest: i == 0 && going.isEmpty, child: !newDay ? bubble : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [dayOver(i), bubble]));
                    },
                  ),
                  ),
                ),
          ),
          _DialupFoot(
            child: KeyboardFoot(
              // Laid out as every other conversation's foot is.
              // The screen's foot always, as a conversation of texts leaves it, and the call's dock on top where there is one.
              // Over the keyboard while it is up, as a conversation's foot is in GhostPage's footer: the list above,
              // being the rest of the column, shrinks to make room and keeps its newest messages in view.
              bottom: widget.bottom,
              // The box is its own to draw (it follows the room's shape): a message that comes is nothing of it.
              child: DrawnFor(
                of: [room, widget.uploads, widget.circles, t, _around],
                builder: (context) => SpaceComposer(key: _composer, jump: _showMessage, room: room, uploads: widget.uploads, circles: widget.circles, nameOf: _nameOf),
              ),
            ),
          ),
        ]);
        // A thread open beside the chat where there is no shell to hold it in its aside (GMFB-36; the web's own frame,
        // a test): its panel at the right, or in the chat's place where the chat is too narrow for both, with its
        // cross back. Not on a phone, where threads open as their page.
        final root = _threadRoot;
        if (root == null || threadPlaceOf(this.context) == ThreadPlace.page) return chat;
        return BesideThread(
          chat: chat,
          panel: SpaceThreadPanel(key: const ValueKey('thread-panel'), room: room, root: root, write: _threadWrite, uploads: widget.uploads, circles: widget.circles, onClose: () => setState(() => _threadRoot = null)),
        );
      },
    );
  }
}

/// The welcome card's place in a chat's list (circle_welcome.dart CircleWelcomeCard): at its top, the oldest end.
const Object _welcomeRow = Object();

/// When a row of a space's chat was said: a message's, or a system line's (lib/circles/welcome.dart).
int _atOf(Object row) => switch (row) {
      HangoutMessage m => m.at,
      CircleSystemNote n => n.at,
      _ => 0,
    };

/// Whether two times (milliseconds since the epoch) fall on one day by this device's clock: a new day gets a divider.
bool _sameDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a), y = DateTime.fromMillisecondsSinceEpoch(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// Over the box while a message's words are being changed: what is being edited, and the way to stop.
/// Over the box while answering a message (GMFB-13): who wrote it and its start, and a way to stop.
class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.reply, required this.me, required this.onClose});
  final SpaceReply reply;
  final String me;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final who = reply.from == me ? 'yourself' : (reply.name.isEmpty ? Voice.instance.nameOf(reply.from) : reply.name);
    return Padding(
      key: const ValueKey('space-replying'),
      padding: EdgeInsets.only(bottom: t.space(2)),
      child: Row(children: [
        AppIcon(LucideMore.reply, size: 16, color: t.color('app-accent')),
        SizedBox(width: t.space(2)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Replying to $who', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent'))),
            // Record call's line with its icon, not its emoji (GMFB-43).
            if (reply.text.isNotEmpty) NoteWords(reply.text, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
          ]),
        ),
        IconTap(key: const ValueKey('space-replying-stop'), icon: Lucide.x, label: 'Stop replying', size: 18, onPressed: onClose),
      ]),
    );
  }
}

/// The message a message answers, quoted at its head (GMFB-13): a bar in the accent, the writer, and the start of their
/// words.
class SpaceQuote extends StatelessWidget {
  const SpaceQuote({super.key, required this.reply, required this.me, required this.ink});
  final SpaceReply reply;
  final String me;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final who = reply.from == me ? 'You' : (reply.name.isEmpty ? Voice.instance.nameOf(reply.from) : reply.name);
    return FlatQuote(key: ValueKey('space-quote-${reply.id}'), who: who, text: reply.text, ink: ink);
  }
}

class _EditingBar extends StatelessWidget {
  const _EditingBar({required this.words, required this.onClose});
  final String words;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      key: const ValueKey('space-editing'),
      padding: EdgeInsets.only(bottom: t.space(2)),
      child: Row(children: [
        AppIcon(Lucide.penLine, size: 16, color: t.color('app-accent')),
        SizedBox(width: t.space(2)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Editing message', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent'))),
            if (words.isNotEmpty) Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
          ]),
        ),
        IconTap(key: const ValueKey('space-editing-stop'), icon: Lucide.x, label: 'Stop editing', size: 18, onPressed: onClose),
      ]),
    );
  }
}

/// The chat's foot under Dial-Up: the silver panel every other conversation's composer stands in (GhostPage's), with
/// its light top edge, where the page's white showed through (the review of the looks, 2026-11-16). Elsewhere as it was.
class _DialupFoot extends StatelessWidget {
  const _DialupFoot({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isDialup(context)) return child;
    final c = DialupColors.of(context.tokens);
    return DialupPanel(
      child: DecoratedBox(decoration: BoxDecoration(color: c.chrome, border: Border(top: BorderSide(color: c.hi, width: Bevel.ringOf(context)))), child: child),
    );
  }
}

/// Someone in the room, for Dial-Up's "People Here": their name, whether they are in its call, and whether it is you.
typedef _Here = ({String id, String name, bool voice, bool me});

/// Dial-Up's "People Here: N" on a phone: a strip over the transcript with the count and the first names, which a press
/// opens out into the list ([_DialupPeople]) and closes again.
class _DialupPeopleStrip extends StatelessWidget {
  const _DialupPeopleStrip({required this.people, required this.open, required this.onToggle});
  final List<_Here> people;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = DialupColors.of(t);
    return GlacierPressable(
      onPressed: onToggle,
      semanticLabel: 'People Here: ${people.length}. ${open ? 'Hide' : 'Show'} who is here',
      builder: (context, state) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Container(
          margin: const EdgeInsets.all(2),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          color: state.pressed ? c.highlight.withValues(alpha: .12) : null,
          child: Row(children: [
            CustomPaint(size: const Size(10, 10), painter: _Triangle(color: c.onChrome, open: open)),
            const SizedBox(width: 8),
            Text('People Here: ${people.length}', style: pageText(t, lineSize(15), weight: 'bold', color: c.onChrome)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                people.map((p) => p.name).join(', '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, lineSize(14), color: c.inkSoft),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Dial-Up's list of who is in a space: one name to a 44px row in a white well, a speaker by each one in its voice,
/// filled while they talk (from the call's levels, as the faces ripple with them elsewhere). [panel] puts the count
/// over it, for the wide window where it stands beside the transcript.
class _DialupPeople extends StatelessWidget {
  const _DialupPeople({required this.people, this.panel = false, this.onPerson});
  final List<_Here> people;
  final bool panel;

  /// A name pressed, held, or pressed with a mouse's other button: their profile card and what can be done with them
  /// here, as their name in the transcript opens it.
  final ValueChanged<_Here>? onPerson;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = DialupColors.of(t);
    final v = Voice.instance;
    final levels = v.media?.levels ?? v.session?.media.levels;
    Widget rows(Map<String, double> loud) => Sunken(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              for (final p in people)
                GlacierPressable(
                  onPressed: onPerson == null ? null : () => onPerson!(p),
                  onLongPress: onPerson == null ? null : () => onPerson!(p),
                  semanticLabel: '${p.name}${p.voice ? ', in voice' : ''}',
                  builder: (context, state) => ExcludeSemantics(
                    child: SizedBox(
                      height: 44,
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        color: state.pressed ? c.highlight.withValues(alpha: .12) : null,
                        child: Row(children: [
                          SizedBox(
                            width: 18,
                            child: p.voice
                                ? VoiceRipples(
                                    level: loud[p.me ? 'me' : p.id] ?? 0,
                                    reach: 8,
                                    isolate: true,
                                    child: CustomPaint(size: const Size(16, 14), painter: _Speaker(color: c.ink, talking: (loud[p.me ? 'me' : p.id] ?? 0) > RippleAvatar.talking)),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              lineName(p.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: pageText(t, lineSize(), weight: p.me ? 'bold' : 'regular', color: p.me ? c.nameMine : c.ink),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
    final list = levels == null ? rows(const {}) : ValueListenableBuilder<Map<String, double>>(valueListenable: levels, builder: (context, loud, _) => rows(loud));
    if (!panel) return list;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 32,
        child: Align(alignment: AlignmentDirectional.centerStart, child: Text('People Here: ${people.length}', style: pageText(t, lineSize(15), weight: 'bold', color: c.onChrome))),
      ),
      Expanded(child: list),
    ]);
  }
}

/// A face in a list of a space's people who is in its call: rippling as they talk where this device is in that call too,
/// with the ring that says they are in it.
class _LiveFace extends StatelessWidget {
  const _LiveFace({required this.channel, required this.id, required this.name, required this.size});
  final VoiceChannel channel;
  final String id;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = Voice.instance.session;
    if (s == null || s.channel.room != channel.room) return RippleAvatar(name: name, level: 0, size: size, ringed: true);
    return ValueListenableBuilder<Map<String, double>>(
      valueListenable: callLevels(s),
      builder: (context, loud, _) => RippleAvatar(name: name, level: loud[id] ?? 0, muted: id == 'me' ? s.muted : (s.members[id]?.muted ?? false), size: size, ringed: true, isolate: true),
    );
  }
}

/// A disclosure triangle drawn as a path: pointing right while closed, down while open.
class _Triangle extends CustomPainter {
  const _Triangle({required this.color, required this.open});
  final Color color;
  final bool open;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = open ? (Path()..moveTo(0, h * 0.2)..lineTo(w, h * 0.2)..lineTo(w / 2, h * 0.85)) : (Path()..moveTo(w * 0.2, 0)..lineTo(w * 0.85, h / 2)..lineTo(w * 0.2, h));
    canvas.drawPath(path..close(), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Triangle old) => old.color != color || old.open != open;
}

/// A loudspeaker drawn as a path, in the era's flat way: an outline while someone is in voice and quiet, filled with
/// its sound waves while they talk.
class _Speaker extends CustomPainter {
  const _Speaker({required this.color, required this.talking});
  final Color color;
  final bool talking;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final body = Path()
      ..moveTo(0, h * 0.35)
      ..lineTo(w * 0.22, h * 0.35)
      ..lineTo(w * 0.5, h * 0.08)
      ..lineTo(w * 0.5, h * 0.92)
      ..lineTo(w * 0.22, h * 0.65)
      ..lineTo(0, h * 0.65)
      ..close();
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawPath(body, talking ? (Paint()..color = color) : stroke);
    if (talking) {
      canvas.drawArc(Rect.fromCenter(center: Offset(w * 0.5, h / 2), width: w * 0.5, height: h * 0.5), -0.9, 1.8, false, stroke);
      canvas.drawArc(Rect.fromCenter(center: Offset(w * 0.5, h / 2), width: w * 0.95, height: h * 0.95), -0.9, 1.8, false, stroke);
    }
  }

  @override
  bool shouldRepaint(_Speaker old) => old.color != color || old.talking != talking;
}


/// The facts a plugin that shows a message's words otherwise is asked by (the Translate plugin): none for your own.
MessageFacts? spaceFacts(HangoutMessage m, {required bool mine}) =>
    !core.pageTranslate(mine, m.text) ? null : MessageFacts(thread: -1, senders: [m.from], text: m.text, contact: false, outgoing: false, date: DateTime.fromMillisecondsSinceEpoch(m.at), id: 'space:${m.id}', network: 'space');

/// One message of [room] as a channel's line, for a thread's view (lib/ui/spaces/space_thread.dart): drawn as the chat
/// draws it (its files, sticker, poll, reactions, mentions and edit mark), so a reply in a thread is everything it
/// would be in the chat. The thread's view drew only a
/// message's words. [onDelete] and [onEdit] where the view offers them; a face or a mention pressed opens their card.
class SpaceLine extends StatelessWidget {
  const SpaceLine({super.key, required this.room, required this.message, this.first = true, this.onDelete, this.onEdit});
  final HangoutRoom room;
  final HangoutMessage message;

  /// The first of a run from one person: with the face, the name and the time over it.
  final bool first;
  final VoidCallback? onDelete;
  final VoidCallback? onEdit;

  /// What [m]'s line in [room] is drawn from and may come to say otherwise, for the list that keeps the line while this
  /// is the same ([DrawnFor]): the chat's, and a thread's beside it. The room counts what any line may be drawn with
  /// ([HangoutRoom.changes]) and what is told of one message alone, a reaction, a vote or a tip
  /// ([HangoutRoom.changesOf]); what it tells of as a message comes, and what is told elsewhere or not at all, is looked
  /// at here.
  static List<Object?> drawnFrom(HangoutRoom room, HangoutMessage m) => [
        room, m, room.changes, room.changesOf(m.id),
        room.heldOwn.contains(m.id), room.fromCircle(m), room.username,
        if (m.from == room.me) ...[room.name, Me.instance.shownName, Me.instance.cosmetics]
        else if (m.name.isEmpty) Voice.instance.nameOf(m.from),
        if (m.reply case final r? when r.name.isEmpty) Voice.instance.nameOf(r.from),
        if (m.agent case final a?) room.present[a.principalId]?.name,
        if (room.channel.blend) m.circle ?? room.blendTags[m.from],
      ];

  /// What every line in [room] goes by besides: what this person may do here, as the circle and what was paid for say,
  /// and today, which their times are written for.
  static Object rulesNow(HangoutRoom room) {
    final now = DateTime.now();
    return (room.mayReact, room.mayWrite, room.mayComment, now.year, now.month, now.day);
  }

  @override
  Widget build(BuildContext context) {
    void person(String id) => showProfile(context, ProfileSubject.ghost(id: id, name: spaceNameOf(room, id), room: room));
    return _Message(
      room: room,
      message: message,
      first: first,
      inThread: true,
      onDelete: onDelete,
      onEdit: onEdit,
      onMention: (m) => person(m.id),
      onPerson: person,
    );
  }
}

/// The loading placeholders in [_NoRoomYet] show a name, face and timestamp for each run.
class _SpaceRun extends StatelessWidget {
  const _SpaceRun({required this.mine, required this.first, required this.last, required this.at, required this.face, this.head = const [], required this.child});
  final bool mine, first, last;
  final DateTime at;
  final Widget Function(double size) face;
  final List<Widget> head;
  final Widget child;

  // A little larger than it was at 1.75rem.
  static double faceSize(Tokens t) => t.lenOf('2rem');

  /// Where a bubble starts, past the face beside it: none beside your own.
  static double faceGap(Tokens t, {required bool mine}) => mine ? 0.0 : faceSize(t) + t.space(2);

  static double maxWidth(BuildContext context) => context.tokens.chatBubbleWidth(MediaQuery.sizeOf(context).width, 0.72);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final size = faceSize(t);
    return Padding(
      padding: EdgeInsets.only(top: first ? t.space(2) : 2),
      child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        ...head,
        Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          // Their face by the run's last bubble, as in a group of texts.
          if (!mine) ...[SizedBox(width: size, child: last ? face(size) : null), SizedBox(width: t.space(2))],
          Flexible(child: child),
        ]),
        if (last)
          Padding(
            padding: EdgeInsetsDirectional.only(top: 2, start: faceGap(t, mine: mine) + t.space(2), end: t.space(2)),
            child: Text(messageWhen(at), style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ),
      ]),
    );
  }
}

/// A loading placeholder for a message in [_NoRoomYet].
class _SpaceGround extends StatelessWidget {
  const _SpaceGround({required this.mine, required this.first, required this.last, required this.mineBg, required this.child});
  final bool mine, first, last;
  final Color mineBg;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final round = Radius.circular(lookCorner(t, '1.125rem', most: 1));
    final tight = Radius.circular(lookCorner(t, '0.375rem', most: 1));
    return BoneWhole(
      child: Container(
        padding: t.chatBubblePadding,
        decoration: BoxDecoration(
          color: mine ? mineBg : theirBubble(t, onBackground: false),
          border: chatBubbleRim(t, mine, mineBg),
          borderRadius: BorderRadius.only(
            topLeft: !mine && !first ? tight : round,
            bottomLeft: !mine && !last ? tight : round,
            topRight: mine && !first ? tight : round,
            bottomRight: mine && !last ? tight : round,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// One line of a space's chat or a thread in it.
class _Message extends StatelessWidget {
  const _Message({super.key, required this.room, required this.message, required this.first, this.onDelete, this.onEdit, this.onReply, this.onCreateReaction, this.onThread, this.onMention, this.onPerson, this.inThread = false});
  final HangoutRoom room;
  final HangoutMessage message;

  /// Drawn in its thread's own view ([SpaceLine]): the quote of the message the thread hangs from, which every reply
  /// in a thread carries for a build that knows no threads, is left out, the message being at the view's top.
  final bool inThread;

  /// A run's first message shows the face, name and time.
  final bool first;

  /// Deletes it, with its puff.
  final VoidCallback? onDelete;

  /// Its words put in the box to change, where it is this person's (HangoutRoom.canEdit).
  final VoidCallback? onEdit;

  /// Answered: the next message quotes it (GMFB-13).
  final VoidCallback? onReply;
  final VoidCallback? onCreateReaction;

  /// Its thread opened: beside the chat in a wide window (GMFB-36). Its page where not given.
  final VoidCallback? onThread;

  /// A mention in it pressed.
  final ValueChanged<Mention>? onMention;

  /// Their face or name pressed: their profile card.
  final ValueChanged<String>? onPerson;

  core.PageMessage _actions(core.SpaceActions allowed) => core.pageMessage(
    edit: allowed.edit, editor: onEdit != null, remove: allowed.delete, remover: onDelete != null,
    inThread: inThread, root: message.thread == null, write: room.mayWriteIn(message.id),
  );

  /// A circle member's actions, or the writer's profile if they are no longer listed.
  void _personMenu(BuildContext context) {
    final circles = Circles.instance;
    final circle = circles.circleOf(room.channel);
    if (circle != null && !room.channel.blend) {
      final who = circles.sameAs(message.from);
      final people = circlePeople(circle);
      final i = core.pageItem([for (final p in people) p.id], who);
      final person = i == null ? null : people[i];
      if (person != null) return circleMemberActions(context, circle, person);
    }
    onPerson?.call(message.from);
  }

  /// Claude's answer, written by the install its circle names (lib/circles/claude.dart): drawn with Claude's face.
  Assistant? get _author {
    if (room.channel.circle == null) return null;
    const hosted = Assistant.hosted;
    final i = core.pageFirst([for (final a in hosted) AssistantCircle(a).isAnswer(message, room.channel)]);
    return i == null ? null : hosted[i];
  }

  /// Delegated agent attribution (lib/agents/agent.dart), verified for this space and bound to this message.
  AgentAttribution? get _agent {
    final ag = message.agent;
    if (ag == null) return null;
    final circle = room.channel.circle ?? '';
    return ag.verifiedFor(
      message.from,
      circleSeed: circle,
      spaceSeed: room.channel.seed,
      at: message.at,
      chatRoom: room.channel.chatRoom,
      messageId: message.id,
    )
        ? ag
        : null;
  }

  /// Someone else's message that mentions you: drawn so it stands out, as other chat apps draw one.
  bool get mentionsMe => message.mentions.isNotEmpty && message.from != room.me && room.mentionsMe(message);

  @override
  Widget build(BuildContext context) {
    final facts = spaceFacts(message, mine: message.from == room.me);
    // Own and textless rows have no translation to listen for.
    return facts == null ? _build(context, null) : ShownWords(facts: facts, builder: _build);
  }

  /// The message, saying [shown]'s words where a plugin shows them otherwise, with the words as they came over it.
  Widget _build(BuildContext context, ShownView? shown) {
    final m = message;
    final mine = m.from == room.me;
    late final name = m.name.isEmpty ? Voice.instance.nameOf(m.from) : m.name;
    // Pressed and held: copy it, or delete it at once with a puff.
    // Reactions: the row over the menu, as in a
    // conversation of texts; in a read-only space too, where only posting is the admins'.
    final reacted = room.reactionsOn(m);
    void react(String emoji) {
      HapticFeedback.selectionClick();
      // Counted, so the reactions given most are offered first (GMFB-175); taking one off is not.
      if (core.pageReact([for (final r in reacted) if (r.mine) r.emoji], emoji)) ReactionUsage.note(AppState.of(context), emoji);
      room.react(m, emoji);
    }

    void more() => pickReaction(context, onPick: react, onCreate: onCreateReaction);

    void menu() {
      HapticFeedback.mediumImpact();
      final allowed = room.actionsFor(m);
      final actions = _actions(allowed);
      final mineSet = {for (final r in reacted) if (r.mine) r.emoji};
      final offers = core.messageMenu(core.ChatKind.space, (
        stage: core.Stage.sent,
        facts: [
          if (mine) core.MessageFact.mine,
          if (inThread) core.MessageFact.inThread,
          if (room.mayReact) core.MessageFact.react,
          if (!room.mayWrite) core.MessageFact.readOnly,
          if (onReply != null) core.MessageFact.reply,
          if (actions.thread) core.MessageFact.thread,
          if (actions.edit) core.MessageFact.edit,
          if (m.text.isNotEmpty) core.MessageFact.visible,
          if (_canTip(allowed)) core.MessageFact.tip,
          core.MessageFact.pin,
          if (actions.remove) core.MessageFact.deleteEveryone,
        ],
      )).contains;
      showMessageChoices(context, header: offers(core.MessageAction.react) ? ReactionPickRow(emojis: ReactionUsage.ordered(AppState.of(context), reactionChoices), mine: mineSet, onPick: (emoji) {
        Navigator.of(context, rootNavigator: true).pop();
        react(emoji);
      }, onMore: () {
        Navigator.of(context, rootNavigator: true).pop();
        more();
      }) : null, sections: [
        [
          if (offers(core.MessageAction.reply)) Choice('Reply', LucideMore.reply, () => onReply!.call()),
          // Not in the thread's own view, where the message it hangs from is at the top and the box below is the reply.
          if (offers(core.MessageAction.thread)) Choice('Reply in thread', Lucide.messageSquare, () => onThread != null ? onThread!() : openThread(context, room, m)),
          if (offers(core.MessageAction.edit)) Choice('Edit', Lucide.penLine, () => onEdit!.call()),
          if (offers(core.MessageAction.copy)) Choice('Copy', Lucide.copy, () => Clipboard.setData(ClipboardData(text: m.text))),
          if (offers(core.MessageAction.copy)) ?torrentMessageChoice(context, m.text),
        ],
        [
          // Beside the reactions, a Stardust tip (GMFB-161).
          if (offers(core.MessageAction.tip)) StardustTipChoice(() => _tip(context, m, name)),
          if (offers(core.MessageAction.pin)) ...pinChoice(room, m),
          // Snooze one message (GMFB-36): back pinned at the top of this chat at its time.
          snoozeMessageChoice(context, chat: Snoozed.space(room.channel.room), id: m.id, title: room.channel.name, words: m.text.isEmpty ? m.summary : m.text),
          ?followSpaceChoice(context, room.channel, m),
        ],
        translateChoices(context, spaceFacts(m, mine: mine)),
        [
          // Report (GMFB-40): someone else's message.
          if (offers(core.MessageAction.report)) Choice('Report', Lucide.flag, () => reportSpaceMessage(context, room, m)),
          // In a thread's view only where the view deletes it: not the message the thread hangs from.
          if (offers(core.MessageAction.deleteEveryone)) Choice('Delete for everyone', Lucide.trash2, () => onDelete?.call(), danger: true),
        ],
      ]);
    }

    return _hover(context, menu, react, more, _flat(context, shown, menu, reacted, react));
  }
}

extension on _Message {
  /// [child] with the bar a computer's mouse brings up at its top corner (GMFB-127; lib/ui/chat/message_hover_bar.dart): three
  /// quick reactions, Reply, Reply in thread, and … for [menu].
  Widget _hover(BuildContext context, VoidCallback menu, ValueChanged<String> react, VoidCallback more, Widget child) {
    final actions = _actions(room.actionsFor(message));
    final app = room.mayReact ? AppState.of(context) : null;
    return MessageHoverBar(
      onMore: menu,
      quickNow: app == null ? null : () => ReactionUsage.quick(app, reactionChoices),
      onReact: room.mayReact ? react : null,
      onMoreReactions: room.mayReact ? more : null,
      onReply: room.mayWrite ? onReply : null,
      onEdit: actions.edit ? onEdit : null,
      onThread: actions.hoverThread ? () => onThread != null ? onThread!() : openThread(context, room, message) : null,
      child: child,
    );
  }

  /// The circle its writer wrote from, in a blend, as the blend's list names it; null elsewhere.
  BlendTag? get _tag => room.channel.blend ? shownTag(room.channel.seed, message.circle ?? room.blendTags[message.from]) : null;

  /// The words, with their links and mentions pressable; a translation's as they are (the mentions are counted in the
  /// words as they came).
  Widget _words(BuildContext context, ShownView? shown, TextStyle style, Color ink) {
    final t = context.tokens;
    // Record call's line that came with no card to draw (from a build before its notes): its icon where the emoji was
    // (GMFB-43). Such a line has no mentions to count again.
    final mark = shown == null && message.mentions.isEmpty ? recordingWordsOf(message.text) : null;
    final text = mark?.words ?? shown?.bubble ?? message.text;
    final after = <InlineSpan>[
      if (message.edited != null) editedMark(style, ink),
      if (shown != null) translationMark(shown, ink),
      if (room.heldOwn.contains(message.id)) heldMark(style, ink),
    ];
    final jumbo = mark == null && message.files.isEmpty && message.cards.isEmpty
        ? largeMessageEmoji(context, text, after: after)
        : null;
    // Changed under your eyes: light passes over the words once, so what is different does not go unseen.
    return wordsLanding(shown, also: message.edited, ink: ink, child: jumbo ?? LinkedText(
        text,
        source: message,
        ink: ink,
        style: style,
        before: [if (mark != null) noteIconSpan(t, mark, style)],
        after: after,
        mentions: shown == null ? message.mentions : const [],
        mentionStyle: mentionStyle(t),
        onMention: onMention,
      ));
  }

  /// Who gave [emoji], by name, "You" first where it's yours: for the popover the reaction rested on opens, asked as it
  /// does. A name may be looked for through every message held ([_nameOf]).
  List<String> _whoReacted(String emoji) => [
        for (final r in room.reactionsOn(message))
          if (r.emoji == emoji) ...[
            if (r.mine) 'You',
            for (final id in r.who)
              if (id != room.me && !HangoutRoom.samePerson(id, room.me)) _nameOf(room, id),
          ],
      ];

  Widget _flat(BuildContext context, ShownView? shown, VoidCallback menu, List<ReactionTally> reacted, ValueChanged<String> react) {
    final t = context.tokens;
    final m = message;
    final mine = m.from == room.me;
    // Your own line is under the name the others read, in the name effect you wear, as theirs are in theirs. It said You.
    final own = room.name.isNotEmpty ? room.name : Me.instance.shownName;
    final agent = _agent;
    // The name, badge and face should describe the same author. Resolving
    // one involves reading the circle's configuration for each assistant.
    final author = agent == null ? _author : null;
    final name = agent != null ? agent.agentName : (mine ? (own.isEmpty ? 'You' : own) : (m.name.isEmpty ? Voice.instance.nameOf(m.from) : m.name));
    final agentInk = agent == null ? null : agentColor(t, agent.hue, kind: agent.kind);
    void openAgent() {
      if (agent != null) showAgentAttributionSheet(context, agent: agent, room: room, messageAt: m.at, messageId: m.id, onPerson: onPerson);
    }

    return FlatLine(
      name: name,
      hasPhotos: m.files.isNotEmpty && core.pageFirst([for (final f in m.files) drawsPicture(f)]) != null,
      nameEffect: agent != null ? '' : (mine ? Me.instance.cosmetics.name : room.wornBy(m.from).name),
      nameplate: author != null || agent != null ? '' : (mine ? Me.instance.cosmetics.nameplate : room.wornBy(m.from).nameplate),
      at: DateTime.fromMillisecondsSinceEpoch(m.at),
      first: first,
      face: (size) => agent != null
          ? AgentFace(agent: agent, room: room, size: size)
          : (author != null ? ClaudeFace(size: size, assistant: author) : ChatFace(room: room, id: m.from, name: name, size: size)),
      nameInk: agentInk ?? (author != null ? assistantColor(author) : spaceNameInk(t, room, m.from)),
      accentTint: agentInk,
      badgeFlex: agent == null ? 0 : 2,
      badge: (size) => Row(mainAxisSize: MainAxisSize.min, children: [
        if (agent != null) ...[
          AgentTag(agent: agent),
          Flexible(child: AgentDelegationChip(agent: agent, room: room, onTap: openAgent)),
        ] else if (author != null)
          ClaudeTag(assistant: author)
        else
          VerifiedBadge(id: m.from, username: room.usernames[m.from], me: m.from == room.me, size: size),
        // In a blend, the circle they write from (lib/circles/blend.dart).
        if (_tag case final tag?) ...[SizedBox(width: t.space(2)), CircleTagChip(tag: tag, small: true)],
        if (!room.fromCircle(m)) ...[SizedBox(width: t.space(2)), _FromWebsite(id: m.id)],
      ]),
      mentionsMe: mentionsMe,
      onMenu: menu,
      onPerson: agent != null ? openAgent : (onPerson == null || author != null ? null : () => onPerson!(m.from)),
      onPersonMenu: agent != null || onPerson == null || author != null || room.channel.circle == null ? null : () => _personMenu(context),
      reactions: [for (final r in reacted) (emoji: r.emoji, count: r.who.length, mine: r.mine)],
      reactionsKey: ValueKey('reactions-${m.id}'),
      reactionWhoOf: _whoReacted,
      onReact: room.mayReact ? react : null,
      onAddReaction: room.mayReact ? menu : null,
      body: (context, maxWidth) {
        final tipped = _tipBadge(context, m);
        final flat = _flatBody(context, shown, maxWidth);
        return tipped == null ? flat : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [flat, tipped]);
      },
    );
  }

  /// Whether the message may be tipped from here, where Stardust is spent on the chain from this device.
  bool _canTip(core.SpaceActions allowed) => core.pageTip(
    assistant: _author != null, store: StoreBuild.on, spends: StardustHere.spends, on: StardustV2.instance.on, allowed: allowed.tip,
  );

  /// Opens the tip page for [m] (lib/ui/wallet/tips_ui.dart); once paid, the space is told.
  void _tip(BuildContext context, HangoutMessage m, String name) {
    unawaited(push<void>(
      context,
      (_) => TipScreen(
        message: m.id,
        to: m.from,
        name: name,
        hashFor: (_) => tipHashInSpace(room.channel.chatRoom, m.id),
        said: (n, tip) async {
          room.saidTip(m, n, tip);
          return true;
        },
      ),
    ));
  }

  /// [m]'s tip badge, where any tip on it was paid: as the relay says them, so it redraws as they are known.
  Widget? _tipBadge(BuildContext context, HangoutMessage m) {
    if (room.tipsSaidOn(m.id).isEmpty) return null;
    return ListenableBuilder(
      listenable: TipBook.instance,
      builder: (context, _) {
        final tally = room.tipsOn(m);
        return TipBadge(
          key: ValueKey('tips-${m.id}'),
          message: m.id,
          tally: tally,
          onTap: () => showTippers(
            context,
            said: room.tipsSaidOn(m.id),
            author: m.from,
            hashOf: (_) => tipHashInSpace(room.channel.chatRoom, m.id),
            same: HangoutRoom.samePerson,
            nameOf: (id) => id == room.me ? 'You'.t : Voice.instance.nameOf(id),
          ),
        );
      },
    );
  }

  /// What a channel's line says: a plugin's card, a poll, a sticker, or the message it answers, its files, its words and
  /// the cards of their links.
  Widget _flatBody(BuildContext context, ShownView? shown, double maxWidth) {
    final t = context.tokens;
    final m = message;
    final ink = t.color('app-ink');
    final plugin = pluginCardOf(m, mine: m.from == room.me);
    if (plugin != null) return PluginChatCardView(card: plugin.card, plugin: plugin.plugin, maxWidth: math.min(maxWidth, t.lenOf('26rem')));
    if (m.poll != null) return PollCard(room: room, message: m, maxWidth: maxWidth);
    if (m.sticker != null) return SpaceSticker(name: m.sticker!, side: math.min(t.lenOf('8rem'), maxWidth));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (m.reply != null && !(inThread && m.reply!.id == m.thread)) Padding(padding: EdgeInsets.only(bottom: t.space(1)), child: SpaceQuote(reply: m.reply!, me: room.me, ink: ink)),
      if (m.files.isNotEmpty) ...[
        SpaceChatFiles(channel: room.channel, room: room, message: m, mine: false, maxWidth: maxWidth, ground: theirBubble(t, onBackground: false), ink: ink, rim: t.messageStroke(false) ?? theirRim(t)),
        if (m.text.isNotEmpty) SizedBox(height: FlatLine.captionGap(context)),
      ],
      if (m.text.isNotEmpty) _words(context, shown, pageText(t, t.chatTextSize, color: ink, height: 1.4), ink),
      // Every link's card, a Notion one read with the circle's own Notion where it has that, and a GIF's or a picture's
      // link as the picture (lib/ui/chat/link_cards.dart).
      ...linkCardsUnder(context, m.text, work: (link) => circleNotion(context, room.channel, link)),
      // An app's cards (lib/ui/chat/message_card_view.dart).
      if (m.cards.isNotEmpty) ...messageCardsUnder(context, m, maxWidth: math.min(maxWidth, t.lenOf('30rem'))),
    ]);
  }
}

/// A role's name in a small pill: the owner's says Owner.
/// The button in a space's header that opens its members in a drawer. It had put the
/// members in the chat's place, and the chat back.
Widget _membersButton(BuildContext context, HangoutRoom room) {
  final t = context.tokens;
  final compact = t.spaceTree && room.channel.circle != null;
  final button = IconTap(key: const ValueKey('space-members'), icon: Lucide.users, label: 'Members', box: compact && !t.touchLayout ? 36 : null, onPressed: () => showSpaceMembers(context, room));
  if (!compact) return button;
  return ListenableBuilder(
    listenable: Listenable.merge([Circles.instance, Voice.instance.people]),
    builder: (context, _) {
      // Asked in here, where a new width makes the button again and not the page it is on, every message with it.
      final narrow = MediaQuery.sizeOf(context).width < 500;
      final stride = narrow ? 13.0 : 16.0;
      final circle = Circles.instance.circleOf(room.channel);
      if (circle == null) return button;
      if (Circles.instance.loadingPeople(circle)) {
        return GlacierPressable(
          key: const ValueKey('space-members'),
          semanticLabel: 'Members'.t,
          onPressed: () => showSpaceMembers(context, room),
          builder: (_, state) => Container(
            key: const ValueKey('space-members-loading'),
            decoration: BoxDecoration(
              color: state.pressed ? t.color('app-paper-3') : null,
              borderRadius: BorderRadius.circular(8),
            ),
            width: (narrow ? 12 : 22) + 24 + 2 * stride + 22,
            height: t.touchLayout ? 44 : 36,
            child: Center(child: Boned(
              label: 'Loading members…',
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < 3; i++) BoneWhole.round(child: SizedBox.square(dimension: stride)),
                const SizedBox(width: 6),
                const BoneWhole(child: SizedBox(width: 16, height: 12)),
              ]),
            )),
          ),
        );
      }
      final people = circlePeople(circle);
      if (people.isEmpty) return button;
      final faces = people.take(3).toList();
      // Drawn again for these faces and the count, not for whoever else comes or goes.
      return DrawnFor(of: [t, narrow, room, people.length, for (final p in faces) ...CircleMemberFace.drawnFrom(p)], builder: (_) => HoverTip(
        message: 'Members'.t,
        below: true,
        child: GlacierPressable(
          key: const ValueKey('space-members'),
          onPressed: () => showSpaceMembers(context, room),
          semanticLabel: '${people.length} members',
          builder: (context, state) => GlacierFocusRing(
            visible: state.focused,
            radius: 8,
            child: Container(
              height: t.touchLayout ? 44 : 36,
              padding: EdgeInsets.symmetric(horizontal: narrow ? 6 : 11),
              decoration: BoxDecoration(
                color: state.pressed ? t.color('app-paper-3') : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: ExcludeSemantics(child: Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(width: 24 + (faces.length - 1) * stride, height: 24, child: Stack(children: [
                  for (final (i, p) in faces.indexed)
                    PositionedDirectional(start: i * stride, child: Container(
                      padding: const EdgeInsets.all(1),
                      decoration: BoxDecoration(shape: BoxShape.circle, color: t.color('app-paper')),
                      child: CircleMemberFace(person: p, size: 22),
                    )),
                ])),
                const SizedBox(width: 6),
                Text('${people.length}', style: t.textAt(12, color: t.color('app-ink-3'))),
              ])),
            ),
          ),
        ),
      ));
    },
  );
}

/// [room]'s members in the drawer (lib/ui/circles/members_drawer.dart), with Add people at its top opening the space's
/// invite drawer; greyed for someone the space does not let invite, and left out for a group's space, which nobody is
/// invited into.
///
/// In a circle's space, inside the app's frame, Members is the circle's own aside at the window's end, as the dock's
/// Members is: every Members button opens and closes the one list.
Future<void> showSpaceMembers(BuildContext context, HangoutRoom room) {
  final circle = Circles.instance.circleOf(room.channel);
  final live = AppShellState.live;
  final shell = AppShell.maybeOf(context) ?? (live != null && live.mounted ? live : null);
  if (circle != null && shell != null) {
    shell.toggleCircleMembers(circle);
    return Future.value();
  }
  return showMembersDrawer(
    context,
    title: 'Members',
    subtitle: room.channel.name,
    list: (_) => SpaceMembers(room: room, shrinkWrap: true),
    onAddPeople: room.channel.group != null ? null : () => showSpaceInvite(context, room.channel),
    mayAdd: _circleInvites(room.channel, room),
  );
}

/// Whether a circle's space lets this install invite people (its roles, then the space's own overrides: Deny, As the
/// circle says or Allow). Always outside a circle.
bool _circleInvites(VoiceChannel channel, HangoutRoom? room) => core.gatheringInvite(room?.can(Perm.invite), Circles.instance.allows(channel, CirclePerm.invite));

/// Beside the name of someone who wrote from a website, in a space open to them (CircleSpace.web): the name is whatever
/// they typed, a member's too if they liked.
class _FromWebsite extends StatelessWidget {
  const _FromWebsite({required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(key: ValueKey('space-from-website-$id'), mainAxisSize: MainAxisSize.min, children: [
      AppIcon(Lucide.globe, size: 12, color: t.color('app-ink-3')),
      SizedBox(width: t.space(1)),
      Tr('From the website', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
    ]);
  }
}

/// Everyone a space knows, for its member list and its settings: the owner, whoever is here now, whoever has been given
/// a role, and you; not the banned.
///
/// [withCircle]: in a circle's space, its circle's members too, whether or not they have been in the space yet (its
/// members list).
Map<String, List<String>> spacePeopleByRole(HangoutRoom room, {bool withCircle = false}) {
  final r = room.roster;
  final groups = core.gatheringMembers(jsonEncode(r.toJson()), [
    r.ownerId, ...room.present.keys, ...r.assigned.keys, room.me, if (withCircle) ...spaceCircleMembers(room),
  ]);
  final byRole = {for (final group in groups) group.role: group.ids};
  return byRole;
}

/// A space's members (now in a drawer,
/// showSpaceMembers), as a chat app's member list is: by role, highest first, each with their face, whether they are
/// here now or in voice, and their role. Pressing someone you outrank changes their role, where you may.
class SpaceMembers extends StatelessWidget {
  const SpaceMembers({super.key, required this.room, this.bottom = 0, this.shrinkWrap = false});
  final HangoutRoom room;

  /// What stands over the list's foot (the pill, the dock): room is left for it.
  final double bottom;

  /// As tall as its rows and no taller, for the drawer, which is as tall as what it holds.
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: Listenable.merge([room.shape, Voice.instance.people]),
      builder: (context, _) {
        final r = room.roster;
        final byRole = spacePeopleByRole(room, withCircle: true);
        final inVoice = Voice.instance.inChannel(room.channel).toSet();
        List<core.GatheringAttendance> ordered(List<String> ids, {String? omit}) => core.gatheringOrder([
          for (final id in ids) (id: id, name: _nameOf(room, id), voice: inVoice.contains(id), here: room.present.containsKey(id)),
        ], omit);

        // The owner under an Owner heading of their own, as a circle's members list has it, so the heading and the
        // pill beside them say the same; then each role, highest first.
        final groups = <(String, List<core.GatheringAttendance>)>[
          if (byRole[Role.admin]?.contains(r.ownerId) ?? false) ('Owner', ordered([r.ownerId])),
          for (final role in r.ranked)
            if (ordered(byRole[role.id] ?? const <String>[], omit: r.ownerId) case final ids when ids.isNotEmpty) (role.name, ids),
        ];
        // A blend's people by the circle each is in it from (lib/ui/circles/blend_ui.dart): whose they
        // are says more there than a role in a circle the reader may not be in.
        final sections = <(Widget, List<core.GatheringAttendance>)>[
          if (room.channel.blend && Circles.instance.blends.blended(room.channel.seed))
            for (final g in blendPeopleByCircle(room, byRole.values.expand((l) => l), mine: spaceCircleMembers(room).toSet())) (BlendCircleHeading(tag: g.tag, count: g.ids.length), ordered(g.ids))
          else
            for (final (heading, ids) in groups) (DrawerHeading('$heading · ${ids.length}'), ids),
        ];
        // The headings on the drawer's gutter, where its head and Add people start.
        return ListView(
          shrinkWrap: shrinkWrap,
          padding: EdgeInsetsDirectional.fromSTEB(DrawerHead.gutter(t), t.space(3), DrawerHead.gutter(t), t.space(4) + bottom),
          children: [
            for (final (heading, ids) in sections) ...[
              heading,
              PaneSection(
                children: [
                  for (final (:id, :away) in ids)
                    SettingRow(
                      // Your face from your own name, as a circle's members list draws it; a little larger than the 30 it
                      // was.
                      icon: Semantics(
                        label: away ? 'Away'.t : null,
                        child: Opacity(
                          opacity: away ? 0.5 : 1,
                          // Their picture where they have one; in the call, the ring that says so round their initials.
                          child: inVoice.contains(id)
                              ? _LiveFace(channel: room.channel, id: id == room.me ? 'me' : id, name: id == room.me ? youFaceName() : _nameOf(room, id), size: 34)
                              : SpaceFace(room: room, id: id, name: id == room.me ? youFaceName() : _nameOf(room, id), size: 34),
                        ),
                      ),
                      label: id == room.me ? 'You' : _nameOf(room, id),
                      labelAfter: VerifiedBadge(id: id, username: room.usernames[id], me: id == room.me, size: 14),
                      // In voice, and what they show the call (GMFB-66).
                      hint: inVoice.contains(id) ? Text(switch (Voice.instance.pictureOf(room.channel, id == room.me ? 'me' : id)) { (camera: _, screen: true) => 'In voice · sharing a screen', (camera: true, screen: _) => 'In voice · camera on', _ => 'In voice' }) : null,
                      labelColor: _roleNameInk(t, r, id),
                      // Their profile card, with Change role where this device may.
                      pressIsMenu: true,
                      onPress: () => showProfile(context, ProfileSubject.ghost(id: id, name: _nameOf(room, id), room: room), more: [
                        if (core.pageCanRole(room.canManage, r.outranks(room.me, id))) Choice('Change role', Lucide.shieldCheck, () => pickRole(context, room, id, _nameOf(room, id))),
                      ]),
                    ),
                ],
              ),
              SizedBox(height: t.space(5)),
            ],
          ],
        );
      },
    );
  }
}

/// Each part of a space's settings in a colour of its own, as Settings' sections are: the rows' icons sit on a wash
/// of it.
Widget _hued(String hue, Widget section) => GlacierScope(attrs: {'hue': hue}, child: section);

/// A role in words, where a row asks which: its name in its colour (the crown that marked the owner went on 2026-11-18:
/// "Remove the crown icon just use role colors for members and such").
class RoleTag extends StatelessWidget {
  const RoleTag({super.key, required this.role, this.owner = false});
  final Role role;
  final bool owner;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(role.name, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: roleInk(t, role) ?? t.color('app-ink-2'))),
    ]);
  }
}

/// The colour [id]'s name is drawn in, in [room]'s chat: in a circle's space, their highest role's in the circle, as
/// the members list colours a name ([circleNameInk]); elsewhere, the space's own roles. The circle's roles had been
/// ignored here: names kept the space's.
Color? spaceNameInk(Tokens t, HangoutRoom room, String id) {
  final c = Circles.instance.circleOf(room.channel);
  if (c == null) return _roleNameInk(t, room.roster, id);
  final m = c.manifest;
  final who = Circles.instance.sameAs(id);
  return circleNameInk(t, admin: m.canSign(who) || m.canSign(id), hue: m.nameHueOf(who) ?? m.nameHueOf(id));
}

/// The colour of [p]'s name in [call]: in a circle's space as its chat has it ([spaceNameInk]); elsewhere their role's,
/// where it is one worth showing ([SpacePerson.roleLabel]). Null for the text's own.
Color? callNameInk(Tokens t, SpaceCall call, SpacePerson p) {
  final room = call.room;
  if (room != null && Circles.instance.circleOf(room.channel) != null) return spaceNameInk(t, room, p.me ? room.me : p.id);
  return p.roleLabel(room?.roster) != null ? roleInk(t, p.role ?? Role.defaults.first) : null;
}

/// The colour a role's people's names are written in; null where the role has none and they are in the text's own.
Color? roleInk(Tokens t, Role role) => _nameInk(t, role.shownColor);

Color? _roleNameInk(Tokens t, Roster roster, String id) => _nameInk(t, roster.nameColorOf(id));

Color? _nameInk(Tokens t, String? color) => color == null ? null : t.colorOf(color);


/// The line under a space's name in its header: its description, or else, in a voice space, how many are here or what
/// kind it is. Empty for a chat or files: the mark beside the name says which.
String spaceHeaderLine(VoiceChannel c, HangoutRoom? room) {
  final about = room?.about;
  if (about != null) return core.gatheringAbout(about);
  final here = room?.present.length ?? 0;
  if (c.hasVoice && here > 0) return '$here here';
  // A blend says so; its circles are in the strip under the header (lib/ui/circles/blend_ui.dart BlendStrip).
  if ((room?.channel.blend ?? c.blend) && Circles.instance.blends.blended(c.seed)) return 'Blend · ${c.kind.label}';
  return c.hasVoice ? c.kind.label : '';
}

/// Opens the space's description to write, for the owner and admins (HangoutRoom.setAbout).
void editSpaceAbout(BuildContext context, HangoutRoom room) {
  if (!room.canManage) return;
  unawaited(push<void>(context, (_) => _AboutPage(room: room)));
}

/// The page a space's description is written on.
class _AboutPage extends StatefulWidget implements UsagePage {
  const _AboutPage({required this.room});
  final HangoutRoom room;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'space/about';

  @override
  State<_AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<_AboutPage> {
  late final _words = TextEditingController(text: widget.room.about ?? '');

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ok = await widget.room.setAbout(_words.text);
    if (!mounted) return;
    if (!ok) {
      toast(context, 'Only the owner and admins can change the description.', tone: GlacierToastTone.danger);
      return;
    }
    unawaited(Navigator.of(context).maybePop());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GhostPage(
      title: 'Description',
      body: ListView(
        padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
        children: [
          PaneSection(
            description: const Tr('Shown under the space\'s name, to everyone in it. Leave it empty to show none.'),
            children: [
              SettingRowBox(
                child: GlacierInput(
                  key: const ValueKey('about-words'),
                  controller: _words,
                  ariaLabel: 'Description',
                  placeholder: 'What this space is for'.t,
                  autoFocus: true,
                  autoCapitalize: TextCapitalization.sentences,
                  maxLength: HangoutRoom.aboutMost,
                  size: GlacierFieldSize.md,
                  onSubmitted: (_) => _save(),
                ),
              ),
            ],
          ),
          SizedBox(height: t.space(4)),
          PaneSection(children: [SettingRow(key: const ValueKey('about-save'), icon: AppIcon(Lucide.check, size: 18), label: 'Save', onPress: _save)]),
        ],
      ),
    );
  }
}

/// A hangout's roles: who has which, what each may do, and the role newcomers get. Anyone can read it; the owner and
/// admins change it.
class RolesScreen extends StatelessWidget {
  const RolesScreen({super.key, required this.room, this.settings = false});
  final HangoutRoom room;

  /// As the hangout's settings: its link, sharing it and deleting it around the roles.
  final bool settings;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        final r = room.roster;
        final manage = room.canManage;
        final gap = SizedBox(height: t.space(6));
        // Everyone known: here now, or given a role.
        final byRole = spacePeopleByRole(room);
        final c = room.channel;
        return GhostPage(
          title: settings ? c.name : 'Roles and permissions',
          // As a Settings page: each row's icon on its section's colour.
          body: SettingsPaneScope(
            finder: SettingsFinder(),
            child: ListView(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
            children: [
              if (settings) ...[
                _hued('blue', PaneSection(title: 'Space', children: [
                  if (_circleInvites(c, room)) SettingRow(icon: AppIcon(Lucide.userPlus, size: 18), label: 'Invite people', hint: const Tr('Friends in the app, anyone by a text, or the link.'), onPress: () => showSpaceInvite(context, c)),
                  // Export (GMFB-36): the chat and its threads as a Markdown or JSON file, with its files if asked.
                  SettingRow(icon: AppIcon(Lucide.download, size: 18), label: 'Export chat', hint: const Tr('Every message here, threads too, as Markdown or JSON, with its files if you like.'), onPress: () => exportSpace(context, room)),
                  SettingRow(icon: AppIcon(Lucide.users, size: 18), label: 'Owner', value: Text(r.isOwner(room.me) ? 'You' : (r.hasOwner ? _nameOf(room, r.ownerId) : 'None'))),
                  // What the space is for, under its name in the header; the owner and admins write it.
                  SettingRow(
                    icon: AppIcon(Lucide.fileText, size: 18),
                    label: 'Description',
                    hint: Text(room.about ?? (manage ? 'None yet. Shown under the space\'s name.' : 'None'), maxLines: 2, overflow: TextOverflow.ellipsis),
                    onPress: manage ? () => editSpaceAbout(context, room) : null,
                  ),
                  // What the automod holds and blocks here (lib/ui/spaces/automod_screens.dart); a circle's space follows the circle's.
                  SettingRow(
                    key: const ValueKey('space-automod'),
                    icon: AppIcon(Lucide.shield, size: 18),
                    label: 'Automod',
                    hint: Text(room.channel.circle != null ? 'Set for the whole circle in its settings.'.t : automodLevelLabel(room.automod.level)),
                    value: room.mayReview && room.reviewable.isNotEmpty ? Text('{n} held'.tf({'n': '${room.reviewable.length}'})) : null,
                    onPress: () => push<void>(context, (_) => SpaceAutomodScreen(room: room)),
                  ),
                ])),
                gap,
              ],
              if (!r.hasOwner)
                SettingsCallout(child: const Tr('This space was made before roles, so it has no owner: everyone in it is a member, and no one can change that.'))
              else if (!manage)
                SettingsCallout(child: Text('You\'re ${r.isOwner(room.me) ? 'the owner' : 'a ${r.roleOf(room.me).name.toLowerCase()}'}. The owner and admins change roles.')),
              if (r.hasOwner) ...[
                _hued('green', PaneSection(
                  title: 'People',
                  description: const Tr('Press someone to change their role. Admins are made by the owner alone.'),
                  children: [
                    for (final role in r.ranked)
                      for (final id in byRole[role.id] ?? const <String>[])
                        SettingRow(
                          icon: AppIcon(Lucide.users, size: 18),
                          label: id == room.me ? 'You' : _nameOf(room, id),
                          labelColor: roleInk(t, role),
                              value: Text(role.name),
                          onPress: core.pageCanRole(manage, r.outranks(room.me, id)) ? () => pickRole(context, room, id, _nameOf(room, id)) : null,
                        ),
                  ],
                )),
                gap,
                _hued('purple', PaneSection(
                  title: 'Roles',
                  description: const Tr('Highest first. A role can act on the ones below it: mute, remove, delete their messages.'),
                  children: [
                    for (final role in r.ranked)
                      SettingRow(
                        icon: AppIcon(role.id == Role.admin ? Lucide.crown : Lucide.shieldCheck, size: 18),
                        label: role.name,
                        hint: Text(role.id == Role.admin ? 'Everything' : (role.perms.isEmpty ? 'Nothing' : role.perms.map((p) => p.label).join(', ')), maxLines: 2, overflow: TextOverflow.ellipsis),
                        value: Text(role.id == r.newcomer ? 'New people' : ''),
                        onPress: () => push(context, (_) => RoleScreen(room: room, roleId: role.id)),
                      ),
                    if (manage)
                      SettingRow(
                        icon: AppIcon(Lucide.plus, size: 18),
                        label: 'Add a role',
                        onPress: () async {
                          final draft = core.gatheringNewRole(DateTime.now().millisecondsSinceEpoch);
                          final id = draft.id;
                          final ok = await room.saveRole(Role(id: id, name: 'New role', rank: draft.rank, perms: {...Role.defaults.last.perms}));
                          if (ok && context.mounted) unawaited(push(context, (_) => RoleScreen(room: room, roleId: id)));
                        },
                      ),
                  ],
                )),
                gap,
                _hued('mint', PaneSection(
                  title: 'New people',
                  children: [
                    SettingRow(
                      icon: AppIcon(Lucide.userPlus, size: 18),
                      label: 'Join as',
                      value: Text(r.roleById(r.newcomer)?.name ?? 'Member'),
                      onPress: manage
                          ? () => showChoices(context, title: 'New people join as', choices: [
                                for (final role in _assignable(room, joining: true))
                                  Choice('${role.id == r.newcomer ? '✓  ' : ''}${role.name}', Lucide.shieldCheck, () => room.setNewcomer(role.id)),
                              ])
                          : null,
                    ),
                  ],
                )),
                if (settings) ...[
                  gap,
                  _hued('red', PaneSection(title: '', children: [
                    SettingRow(icon: AppIcon(Lucide.trash2, size: 18), label: 'Delete space', hint: const Tr('From this phone and your computer.'), onPress: () => confirmDeleteHangout(context, c)),
                  ])),
                ],
                if (r.banned.isNotEmpty) ...[
                  gap,
                  _hued('coral', PaneSection(
                    title: 'Banned',
                    children: [
                      for (final id in r.banned)
                        SettingRow(
                          icon: AppIcon(Lucide.ban, size: 18),
                          label: _nameOf(room, id),
                          value: manage ? const Tr('Unban') : null,
                          onPress: manage ? () => room.ban(id, on: false) : null,
                        ),
                    ],
                  )),
                ],
              ],
            ],
          ),
          ),
        );
      },
    );
  }
}

/// The name [id] goes by in [room]: what they said here, what they last wrote under, a friend's or a group's name.
/// [wrote], [seen]: read once by whoever names many at once ([_nameOf]).
String spaceNameOf(HangoutRoom room, String id, {Map<String, String>? wrote, Map<String, String>? seen}) => _nameOf(room, id, wrote: wrote, seen: seen);

/// The members a circle's space has through its circle (they need not have been in the space); none outside a circle.
/// [seen]: everyone the circle saw ([Circles.seenIn]), where it has been read already.
Iterable<String> spaceCircleMembers(HangoutRoom room, {Map<String, String>? seen}) {
  final circle = Circles.instance.circleOf(room.channel);
  if (circle == null) return const [];
  return core.gatheringCircleMembers((seen ?? Circles.instance.seenIn(circle)).keys.toList(), Circles.instance.presentIn(circle).toList());
}

/// How many messages have been looked at for a person's name ([_nameOf]), for a test to count
/// (test/circles/perf_audit6_circlechat_test.dart).
@visibleForTesting
int spaceNameVisits = 0;

// A room publishes a new message list on each patch. Cache only the display
// names for that snapshot so rendering the members drawer scans it once.
final _writerNames = Expando<Map<String, String>>();
Map<String, String> _writers(List<HangoutMessage> messages) => _writerNames[messages] ??= () {
  spaceNameVisits += messages.length;
  final rows = core.gatheringWritten([for (final m in messages) (id: m.from, name: m.name)]);
  return {for (final row in rows) row.id: row.name};
}();

/// The display name supplied by the room, transcript, circle or voice service.
String _nameOf(HangoutRoom room, String id, {Map<String, String>? wrote, Map<String, String>? seen}) {
  final alias = core.gatheringAlias(room.present[id]?.name, wrote?[id]);
  if (alias != null) return alias;
  if (wrote == null) {
    if (_writers(room.messages)[id] case final name?) return name;
  }
  final circle = seen == null ? Circles.instance.circleOf(room.channel) : null;
  final known = seen?[id] ?? (circle == null ? null : Circles.instance.seenNameIn(circle, id));
  return core.gatheringAlias(known, null) ?? core.gatheringFallback(id, Voice.instance.nameOf(id));
}

/// One role: its name, and a switch for each thing it may do. Admin may do everything; it can't be changed.
class RoleScreen extends StatefulWidget {
  const RoleScreen({super.key, required this.room, required this.roleId});
  final HangoutRoom room;
  final String roleId;

  @override
  State<RoleScreen> createState() => _RoleScreenState();
}

class _RoleScreenState extends State<RoleScreen> {
  late final _name = TextEditingController(text: widget.room.roster.roleById(widget.roleId)?.name ?? '');

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final room = widget.room;
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        final role = room.roster.roleById(widget.roleId);
        if (role == null) return const GhostPage(title: 'Role', body: SizedBox.shrink());
        final actions = core.gatheringRole(id: role.id, manage: room.canManage, newcomer: room.roster.newcomer);
        final admin = actions.admin, edit = actions.edit;
        final rank = core.windowRank(role.rank);
        final chosen = [for (final p in role.perms) p.name];
        final permissions = core.windowPermissions(files: room.channel.kind == SpaceKind.files, admin: admin, chosen: chosen);
        void change(Perm p, bool on) {
          final names = core.windowPermission(chosen: chosen, name: p.name, on: on);
          room.saveRole(role.copyWith(perms: names.map(Perm.values.byName).toSet()));
        }
        return GhostPage(
          title: role.name,
          body: ListView(
            padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(2), t.space(4), t.space(8) + MediaQuery.paddingOf(context).bottom),
            children: [
              if (admin) SettingsCallout(child: const Tr('Admins may do everything, and give out every role but admin. The owner makes admins.')),
              if (actions.rename)
                PaneSection(title: 'Name', children: [
                  SettingRowBox(
                    child: GlacierInput(
                      controller: _name,
                      placeholder: 'Role name'.t,
                      ariaLabel: 'Role name',
                      autoCapitalize: TextCapitalization.words,
                      size: GlacierFieldSize.md,
                      onSubmitted: (x) {
                        if (core.spaceNonempty(x) case final name?) room.saveRole(role.copyWith(name: name));
                      },
                    ),
                  ),
                ]),
              if (actions.rename)
                PaneSection(title: 'Place', description: const Tr('Above Member to act on members; below Moderator to be acted on by moderators.'), children: [
                  SettingRow(
                    icon: AppIcon(Lucide.shieldCheck, size: 18),
                    label: 'Ranks',
                    value: Text(rank.selected == rank.high ? 'Above Moderator' : rank.selected == rank.middle ? 'Between Member and Moderator' : 'Below Member'),
                    onPress: () => showChoices(context, title: 'Where ${role.name} ranks', choices: [
                      Choice('Above Moderator', Lucide.arrowUp, () => room.saveRole(role.copyWith(rank: rank.high))),
                      Choice('Between Member and Moderator', Lucide.minus, () => room.saveRole(role.copyWith(rank: rank.middle))),
                      Choice('Below Member', Lucide.arrowDown, () => room.saveRole(role.copyWith(rank: rank.low))),
                    ]),
                  ),
                ]),
              // The colour its people's names are drawn in, as a Discord role's: any role's, the admins' too, by
              // whoever manages the space.
              PaneSection(title: 'Colour', description: const Tr('Names of people with this role are drawn in it, in the chat and the member list.'), children: [
                SettingRowBox(child: _RoleColours(role: role, enabled: room.canManage, onPick: (c) => room.saveRole(c == null ? role.copyWith(noColor: true) : role.copyWith(color: c)))),
              ]),
              PaneSection(
                title: 'What ${role.name.toLowerCase()}s may do',
                children: [
                  // A Files space's permissions only in a Files space (Perm.files).
                  for (final (p, permission) in permissions.map((entry) => (Perm.values.byName(entry.name), entry)))
                    // Comment is on, and fixed, where Send messages is: it covers commenting (Roster.can). In
                    // English, as the permissions' own words are.
                    if (permission.covered)
                      SettingRow(
                        key: const ValueKey('role-perm-comment'),
                        label: p.label,
                        hint: const Text('Covered by Send messages'),
                        disabled: true,
                        control: GlacierSwitch(checked: true, disabled: true, ariaLabel: p.label),
                      )
                    else
                      SettingRow(
                        key: ValueKey('role-perm-${p.name}'),
                        label: p.label,
                        hint: Text(p.hint),
                        disabled: !edit,
                        control: GlacierSwitch(
                          checked: permission.checked,
                          disabled: !edit,
                          ariaLabel: p.label,
                          onCheckedChange: (on) => change(p, on),
                        ),
                      ),
                ],
              ),
              if (actions.delete)
                PaneSection(title: '', children: [
                  SettingRow(
                    icon: AppIcon(Lucide.trash2, size: 18),
                    label: 'Delete ${role.name}',
                    hint: const Tr('Whoever has it goes back to the role new people get.'),
                    onPress: () async {
                      if (await room.deleteRole(role.id) && context.mounted) Navigator.of(context).maybePop();
                    },
                  ),
                ]),
            ],
          ),
        );
      },
    );
  }
}

/// A role's colour to choose: its own default (Admin red, Moderator blue, the text's own for the rest) and Discord's
/// role colours, the chosen one ringed.
class _RoleColours extends StatelessWidget {
  const _RoleColours({required this.role, required this.enabled, required this.onPick});
  final Role role;
  final bool enabled;
  final ValueChanged<String?> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final size = t.lenOf('2rem');
    Widget swatch(String? hex, String label) {
      final shown = hex ?? Role.defaultColor(role.id);
      final chosen = role.color == hex;
      return Semantics(
        button: true,
        selected: chosen,
        label: label,
        child: HoverTarget(enabled: enabled, child: GestureDetector(
          onTap: enabled ? () => onPick(hex) : null,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: shown == null ? t.color('app-paper-3') : t.colorOf(shown),
              border: Border.all(color: chosen ? t.color('app-ink') : const Color(0x00000000), width: 2.5),
            ),
            alignment: Alignment.center,
            child: hex == null ? AppIcon(chosen ? Lucide.check : Lucide.minus, size: 14, wash: false, color: shown == null ? t.color('app-ink-2') : const Color(0xFFFFFFFF)) : (chosen ? const AppIcon(Lucide.check, size: 14, wash: false, color: Color(0xFFFFFFFF)) : null),
          ),
        )),
      );
    }

    return Opacity(
      opacity: enabled ? 1 : 0.6,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: t.space(1)),
        child: Wrap(spacing: t.space(2), runSpacing: t.space(2), children: [
          swatch(null, 'Default colour'),
          for (final c in Role.palette) swatch(c, 'Colour $c'),
        ]),
      ),
    );
  }
}

List<Role> _assignable(HangoutRoom room, {bool joining = false}) {
  final r = room.roster;
  final roles = r.ranked;
  final order = core.gatheringAssign(owner: r.isOwner(room.me), mine: r.roleOf(room.me).rank, ranks: [for (final role in roles) role.rank], ids: [for (final role in roles) role.id], joining: joining);
  return [for (final i in order) roles[i]];
}

/// Chooses [id]'s role: the roles below this device's own (the owner can give admin).
void pickRole(BuildContext context, HangoutRoom room, String id, String name) {
  final r = room.roster;
  showChoices(context, title: '$name\'s role', choices: [
    for (final role in _assignable(room))
        Choice('${r.roleOf(id).id == role.id ? '✓  ' : ''}${role.name}', role.id == Role.admin ? Lucide.crown : Lucide.shieldCheck, () async {
          final ok = await room.setRole(id, role.id);
          if (!ok && context.mounted) toast(context, 'Couldn\'t change their role', tone: GlacierToastTone.danger);
        }),
  ]);
}

/// What can be done about [id] in the hangout from this device, by its role: their role, muting them for everyone,
/// removing them, banning them. In the call's press-and-hold sheet (voice_screen.dart).
class HangoutModeration extends StatelessWidget {
  const HangoutModeration({super.key, required this.room, required this.id, required this.name});
  final HangoutRoom room;
  final String id;
  final String name;

  /// Closes the sheet this is in, for what is asked next to open in its place and not over it.
  static BuildContext _closed(BuildContext context) => (Navigator.of(context, rootNavigator: true)..pop()).context;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: room,
      builder: (context, _) {
        final r = room.roster;
        final above = r.outranks(room.me, id);
        final mutedAll = room.mutedForAll(id);
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SettingRow(
            icon: AppIcon(Lucide.shieldCheck, size: 18),
            label: 'Role',
            value: RoleTag(role: r.roleOf(id), owner: r.isOwner(id)),
            onPress: core.pageCanRole(room.canManage, above) ? () => pickRole(_closed(context), room, id, name) : null,
          ),
          if (above && room.can(Perm.muteOthers))
            SettingRow(
              icon: AppIcon(Lucide.lock, size: 18),
              label: 'Mute for everyone',
              // What sets it apart from Mute for me, above it in the sheet (GMFB-49).
              hint: const Tr('No one in the space hears them, and they can\'t unmute themselves.'),
              control: GlacierSwitch(checked: mutedAll, onCheckedChange: (on) => room.muteForAll(id, on), ariaLabel: 'Mute $name for everyone'),
            ),
          if (above && room.can(Perm.removeMembers))
            SettingRow(
              icon: AppIcon(Lucide.userMinus, size: 18),
              label: 'Remove from space',
              hint: const Tr('They can come back with the link.'),
              onPress: () {
                room.remove(id);
                Navigator.of(context).maybePop();
              },
            ),
          if (above && room.can(Perm.ban) && room.canManage)
            SettingRow(
              icon: AppIcon(Lucide.ban, size: 18),
              label: 'Ban',
              hint: const Tr('Kept out for good, even with the link.'),
              onPress: () => showChoices(_closed(context), title: 'Ban $name? They\'re removed now and can\'t come back.', choices: [
                Choice('Ban', Lucide.ban, () => room.ban(id), danger: true),
              ]),
            ),
        ]);
      },
    );
  }
}

/// A hangout's menu, held or pressed with the other button on its row: open
/// it, its settings and roles, invite people into it (space_invite.dart), delete it.
void showHangoutMenu(BuildContext context, VoiceChannel channel, {VoidCallback? onOpen, List<Choice> more = const []}) {
  final v = Voice.instance;
  final room = v.hangoutFor(channel);
  showChoices(context, title: channel.name, choices: [
    if (onOpen != null) Choice('Open', LucideMore.messageCircle, onOpen),
    // Whatever the list it was pressed in has for it: Messages' Snooze (GMFB-36).
    ...more,
    Choice('Settings and permissions', Lucide.shieldCheck, () => push(context, (_) => HangoutSettingsScreen(channel: channel))),
    if (room != null) Choice('Export chat', Lucide.download, () => exportSpace(context, room)),
    if (_circleInvites(channel, room)) Choice('Invite people', Lucide.userPlus, () => showSpaceInvite(context, channel)),
    Choice('Delete space', Lucide.trash2, () => confirmDeleteHangout(context, channel), danger: true),
  ]);
}

/// Asks first, then leaves [channel]: its call if this phone is in it, and the space itself, off this phone and its
/// computer (Voice.forget), from its row's menu in Messages. Its link brings it back.
void confirmLeaveHangout(BuildContext context, VoiceChannel channel) {
  showChoices(context, title: 'Leave ${channel.name}? It goes from your list; its link brings you back.', choices: [
    Choice('Leave space', Lucide.logOut, () async {
      final v = Voice.instance;
      if (v.viewing?.seed == channel.seed) v.view(null);
      await v.forget(channel);
      if (context.mounted) toast(context, 'Left ${channel.name}');
    }, danger: true),
  ]);
}

/// Asks first, then takes [channel] off this phone and its computer (Voice.forget). Others keep their copy.
void confirmDeleteHangout(BuildContext context, VoiceChannel channel) {
  showChoices(context, title: 'Delete ${channel.name}? It goes from this phone and your computer; people who have the link keep it.', choices: [
    Choice('Delete space', Lucide.trash2, () async {
      final v = Voice.instance;
      if (v.viewing?.seed == channel.seed) v.view(null);
      await v.forget(channel);
      if (context.mounted) toast(context, 'Deleted ${channel.name}');
    }, danger: true),
  ]);
}

/// A hangout's settings: its link and sharing, its roles and permissions, deleting it. Holds the hangout's room open
/// while shown, so changes reach the others.
class HangoutSettingsScreen extends StatefulWidget {
  const HangoutSettingsScreen({super.key, required this.channel});
  final VoiceChannel channel;

  @override
  State<HangoutSettingsScreen> createState() => _HangoutSettingsScreenState();
}

class _HangoutSettingsScreenState extends State<HangoutSettingsScreen> {
  HangoutRoom? _room;
  bool _opening = true;

  @override
  void initState() {
    super.initState();
    _room = Voice.instance.hangoutFor(widget.channel);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final room = await Voice.instance.hold(widget.channel);
      if (mounted) _room = room;
    } catch (_) {
      // A room already in memory can still be displayed offline.
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  void dispose() {
    unawaited(Voice.instance.release(widget.channel));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = _room;
    if (room == null && _opening) {
      final t = context.tokens;
      return GhostPage(
        title: widget.channel.name,
        loadingLabel: 'Loading…',
        body: ListView(padding: EdgeInsets.all(t.space(4)), children: [
          PaneSection(title: 'Space', children: BonedRow.many(5, icon: const AppIcon(Lucide.users, size: 18), hint: 40, press: true)),
          SizedBox(height: t.space(6)),
          PaneSection(title: 'Roles and permissions', children: BonedRow.many(3, face: 18, value: 8, press: true)),
        ]),
      );
    }
    if (room == null) {
      return GhostPage(title: widget.channel.name, body: Padding(padding: EdgeInsets.all(context.tokens.space(4)), child: SettingsCallout(child: const Tr('The relay server isn\'t connected, so this space\'s settings can\'t be reached right now.'))));
    }
    return RolesScreen(room: room, settings: true);
  }
}

/// Someone's face by their messages in a space's chat: [SpaceFace], in the decoration they wear round their picture
/// (Matt, 2026-12-01, of the shader decorations: "the profile picture effect should remain indefinitely, also show it on
/// chats"). Yours from your own look; anyone else's from their greeting (HangoutPerson.cosmetics). It reaches past the
/// face a little, over the gutter round it, as it does on the profile card.
///
/// Shown always, unless Settings ›
/// Appearance › Profile picture borders in chats is off ([framesKey]); then only while the pointer
/// is over the face, as GMFB-83 had it: laid over the
/// face, which is drawn as it is either way, so nothing of a busy chat's rings runs until one is hovered.
class ChatFace extends StatefulWidget {
  const ChatFace({super.key, required this.room, required this.id, required this.name, required this.size});

  /// The app's choice that shows frames round faces in a chat all the time (on where never chosen).
  static const framesKey = 'chat_picture_frames';

  final HangoutRoom room;
  final String id;
  final String name;
  final double size;

  @override
  State<ChatFace> createState() => _ChatFaceState();
}

class _ChatFaceState extends State<ChatFace> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final face = SpaceFace(room: w.room, id: w.id, name: w.name, size: w.size);
    final worn = w.id == w.room.me ? Me.instance.cosmetics.decoration : w.room.wornBy(w.id).decoration;
    if (AppState.maybeOf(context)?.flag(ChatFace.framesKey) ?? true) {
      if (worn.isEmpty) return face;
      return DressedFace(key: ValueKey('chat-face-dressed-${w.id}'), size: w.size, cosmetics: Cosmetics(decoration: worn), face: face);
    }
    if (worn.isEmpty) return face;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox.square(
        dimension: w.size,
        child: Stack(clipBehavior: Clip.none, children: [
          face,
          if (_hovered)
            Positioned.fill(
              child: IgnorePointer(
                child: DressedFace(key: ValueKey('chat-face-dressed-${w.id}'), size: w.size, cosmetics: Cosmetics(decoration: worn), face: SizedBox.square(dimension: w.size)),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Someone's face in a space: their profile picture where they have one, else their initials on their colour as
/// before. Yours from your profile; anyone else's
/// from the pictures kept here (lib/me/pictures.dart), asked of them once ([HangoutRoom.pictureOf]) where their
/// greeting says they have one this device hasn't got. It was their initials always: the picture was only ever
/// fetched for their profile card.
class SpaceFace extends StatelessWidget {
  const SpaceFace({super.key, required this.room, required this.id, required this.name, required this.size});
  final HangoutRoom room;
  final String id;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => SpacePicture(
        room: room,
        id: id,
        builder: (context, picture) => faceOfPicture(context, picture, size) ?? Avatar(people: [Person(address: 'space:$id', name: name)], size: size),
      );
}

/// Someone in a space's picture as it is kept on this device, given to [builder] (null where they have none, or none
/// has come yet) and again as it changes: what [SpaceFace] frames as a face, and a call's faces and the sidebar's draw
/// in their own shape ([pictureOfSpace]).
class SpacePicture extends StatefulWidget {
  const SpacePicture({super.key, required this.room, required this.id, required this.builder});
  final HangoutRoom room;
  final String id;
  final Widget Function(BuildContext context, String? picture) builder;

  @override
  State<SpacePicture> createState() => _SpacePictureState();
}

class _SpacePictureState extends State<SpacePicture> {
  /// Who has been asked for their picture, by room, so a chat full of their messages asks once.
  static final Map<String, Set<String>> _asked = {};

  @override
  void initState() {
    super.initState();
    ProfilePictures.instance.addListener(_changed);
    Me.instance.addListener(_changed);
    Buddies.instance.addListener(_changed);
    // Who comes and goes, and says they have one: no message's line is drawn again for that.
    widget.room.shape.addListener(_changed);
  }

  @override
  void didUpdateWidget(SpacePicture old) {
    super.didUpdateWidget(old);
    if (old.room == widget.room) return;
    old.room.shape.removeListener(_changed);
    widget.room.shape.addListener(_changed);
  }

  @override
  void dispose() {
    ProfilePictures.instance.removeListener(_changed);
    Me.instance.removeListener(_changed);
    Buddies.instance.removeListener(_changed);
    widget.room.shape.removeListener(_changed);
    super.dispose();
  }

  // The picture last given to the builder: one face is built again only where its own has changed, not for every
  // picture that arrives or every notice from the friends list or this person's profile.
  String? _given;

  void _changed() {
    if (!mounted) return;
    // Looked for each time, as a build looks: one asked for and not answered is asked for again here. Out of sight,
    // where no frame is drawn, the look waits for the build when the window is seen again: nobody is asked meanwhile.
    if (!SchedulerBinding.instance.framesEnabled || _picture() != _given) setState(() {});
  }

  /// Their picture as it is kept on this device (your own for you), or null; one they say they have that is not
  /// kept yet is asked of them, once for the room. A friend's not kept here (away, or not come yet) is theirs as they
  /// sent it, as the circle's members list draws it: until 2026-12-03 a friend who was away was their initial.
  String? _picture() {
    final room = widget.room, id = widget.id;
    if (id == room.me) return Me.instance.pictureSharp;
    final hash = room.present[id]?.pictureHash ?? '';
    // Here and saying they have none: none. Who has only just come has said nothing yet.
    if (hash.isEmpty && room.present[id]?.heard == true) return null;
    final kept = ProfilePictures.instance.of(id, hash: hash.isEmpty ? null : hash);
    if (kept == null && hash.isNotEmpty && (_asked[room.channel.room] ??= {}).add(id)) {
      // The answer is kept (ProfilePictures), which redraws every face of theirs; no answer, and the next look asks again.
      unawaited(room.pictureOf(id).then((p) {
        if (p == null) _asked[room.channel.room]?.remove(id);
      }));
    }
    if (kept != null) return kept;
    final friend = Buddies.instance.byId(id)?.picture ?? '';
    return friend.isEmpty ? null : friend;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _given = _picture());
}

/// Over a space's box where it has slow mode: how long each person waits, and while this one waits, how long is left.
class _SlowModeLine extends StatelessWidget {
  const _SlowModeLine({required this.seconds, required this.left});
  final int seconds;
  final Duration left;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final waiting = left > Duration.zero;
    return Padding(
      key: ValueKey(waiting ? 'slow-mode-wait' : 'slow-mode-on'),
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), t.space(1)),
      child: Row(children: [
        AppIcon(Lucide.hourglass, size: 13, color: t.color('app-ink-3')),
        SizedBox(width: t.space(1) + 2),
        Expanded(
          child: Text(
            waiting ? 'Slow mode: you can write again in ${slowModeLeft(left)}' : 'Slow mode: one message every ${slowModeLabel(seconds)}',
            style: pageText(t, t.fontSize('xs'), weight: waiting ? 'semibold' : 'regular', color: t.color(waiting ? 'app-ink-2' : 'app-ink-3')),
          ),
        ),
      ]),
    );
  }
}

/// A space's composer: the box its chat is written in, with every conversation's buttons in their places
/// (lib/ui/chat/composer_box.dart): files, stickers, emoji, voice messages, mentions, a message being changed or answered,
/// slow mode's wait. A thread's replies are written in the same one ([thread]; lib/ui/spaces/space_thread.dart): what is sent
/// there goes into the thread, and what is the space's alone (a poll, a message for later) is not offered.
///
/// In the box's place where this person may not write: why not (a read-only space, a role, a circle out of its blend).
class SpaceComposer extends StatefulWidget {
  const SpaceComposer({super.key, required this.room, this.thread, this.uploads, this.circles, this.nameOf, this.jump, this.write = false, this.pickFiles = FilePlatform.pick});

  final Future<List<PickedFile>> Function({int most}) pickFiles;
  final ValueChanged<String>? jump;
  final HangoutRoom room;

  /// The message whose thread this writes in, by its id; null for the space's own chat.
  final String? thread;

  /// What sends its files up, and the circles whose roles say who may: the app's, or a test's own ([HangoutChat]).
  final ChatUploads? uploads;
  final Circles? circles;

  /// A person's name for "… is typing", where the page keeps names of its own; the room's and Voice's otherwise.
  final String Function(String id)? nameOf;

  /// Opened to write in: the box takes the typing at once.
  final bool write;

  @override
  State<SpaceComposer> createState() => SpaceComposerState();
}

class SpaceComposerState extends State<SpaceComposer> {
  /// The words being written, and who the "@Name"s in them mean (lib/ui/chat/mention_field.dart).
  final _text = MentionController();
  // An empty editor can also mean a newer draft was sent or erased.
  int _draftRevision = 0;
  bool _restoringDraft = false;
  late final _focus = FocusNode(onKeyEvent: _mentionKeys);

  /// The emoji a ":jo" being written finds, over the box, and a whole ":joy:" put in as 😂 (lib/ui/chat/emoji_suggestions.dart;
  /// GMFB-22, Matt, Mac 0.12.6: "typing :joy: or something should expand the emoji to the joy emoji and auto suggest
  /// with a popup").
  late final EmojiShortcodeSuggester _shortcodes;

  /// The "@…" being written and the people it finds, while the list over the composer is open; which of them is
  /// chosen for Enter; and the query Escape closed it on, which keeps it closed until the query changes.
  Writing? _query;
  List<MentionPerson> _found = const [];
  int _chosen = 0;
  Writing? _closedOn;

  bool _typing = false;
  int _commandIndex = 0;
  final _commandScroll = ScrollController();
  core.PageInput get _input => core.pageInput(
    text: _text.text, editing: _editing != null, circle: widget.room.channel.circle != null, blend: widget.room.channel.blend,
  );
  bool get _command => _input.command;
  String? _lastCommand;

  List<CommandItem> get _commands {
    final circles = widget.circles ?? Circles.instance;
    final input = _text.text;
    return accessCommands(context, circles, circles.circleOf(widget.room.channel), input, (next) {
      _text.load(next, const []);
      _focus.requestFocus();
    }, () { if (mounted && input == _text.text) _text.clear(); });
  }

  void _pickCommand() {
    if (_text.value.composing.isValid) return;
    final items = _commands;
    if (_commandIndex < items.length) items[_commandIndex].choose();
  }

  KeyEventResult _commandKey(KeyEvent event) {
    if (event is! KeyDownEvent || _text.value.composing.isValid) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _text.clear();
    } else if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      final count = _commands.length;
      if (count > 0) {
        setState(() => _commandIndex = (_commandIndex + (key == LogicalKeyboardKey.arrowUp ? -1 : 1)) % count);
        if (_commandScroll.hasClients) {
          final p = _commandScroll.position;
          final top = _commandIndex * AccessSuggestions.extent;
          final bottom = top + AccessSuggestions.extent - p.viewportDimension;
          _commandScroll.jumpTo(p.pixels.clamp(bottom, top).clamp(0.0, p.maxScrollExtent));
        }
      }
    } else if (key == LogicalKeyboardKey.tab || key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      _pickCommand();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void initState() {
    super.initState();
    // A reply pressed on a TL;DR card (lib/chat/composer_handoff.dart): written in, to send or change.
    final handed = ComposerHandoff.take('space:${widget.room.channel.seed}', focused: widget.thread != null);
    if (handed != null) {
      _text.value = TextEditingValue(text: handed, selection: TextSelection.collapsed(offset: handed.length));
      _typing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
    // Install the listener after loading the draft. It reads AppState when
    // the text changes and inherited widgets aren't available in initState.
    _shortcodes = EmojiShortcodeSuggester(_text, app: () => mounted ? AppState.maybeOf(context) : null);
    // The composer lays itself out by whether there are words (lib/ui/chat/composer_box.dart).
    _text.addListener(() {
      final typing = _text.text.isNotEmpty;
      if (typing) _draftRevision++;
      if (typing != _typing && mounted) setState(() => _typing = typing);
      final command = _command ? _text.text : null;
      if (mounted && command != _lastCommand) {
        if (_commandScroll.hasClients) _commandScroll.jumpTo(0);
        setState(() {
          _lastCommand = command;
          _commandIndex = 0;
          _query = null;
        });
      }
      if (!_command) _findMentions();
      // Told to the room as typing (lib/chat/typing.dart), but not while a message already sent is being changed.
      if (!_restoringDraft) _typingOut.changed(_editing == null && !_command ? _text.text : '');
    });
    if (widget.write) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && spaceMayWrite(widget.room, circles: widget.circles, thread: widget.thread)) _focus.requestFocus();
      });
    }
  }

  /// This device's typing, told to the room.
  late final _typingOut = TypingOut((on) => widget.room.sayTyping(on));

  @override
  void dispose() {
    if (_recording != null) Sms.instance.cancelVoice().catchError((_) {});
    _releaseCopies(_picked);
    _commandScroll.dispose();
    _typingOut.dispose();
    _slowTimer?.cancel();
    _shortcodes.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  // --- what the page around it asks of it ---------------------------------------------------------------------------

  /// Makes the next message an answer to [m], shown over the box.
  void reply(HangoutMessage m) => _startReply(m);

  /// Puts [m]'s words in the box to be changed.
  void edit(HangoutMessage m) => _startEdit(m);

  /// The message whose words are in the box to be changed, or null; and the box given back to a new message.
  HangoutMessage? get editing => _editing;
  void stopEditing() {
    if (_editing != null) _stopEditing();
  }

  /// Mentions [p] where the cursor is, and takes the typing.
  void mention(MentionPerson p) {
    _text.mention(p);
    _focus.requestFocus();
  }

  String _nameOf(String id) {
    final said = widget.nameOf?.call(id) ?? widget.room.present[id]?.name ?? '';
    return said.isNotEmpty ? said : Voice.instance.nameOf(id);
  }

  /// Files chosen to go with the next message, and a voice message being recorded: its most seconds.
  final List<PickedFile> _picked = [];
  int? _recording;

  // Native pickers can leave private copies in the outbox. The uploader
  // takes ownership only when a message is queued. Never delete an original.
  void _releaseCopies(Iterable<PickedFile> discarded, {Iterable<PickedFile> kept = const []}) {
    final copies = discarded.toList(growable: false);
    if (copies.isEmpty) return;
    for (final i in core.draftRelease(copies, [for (final file in kept) file.path])) {
      try {
        File(copies[i].path).deleteSync();
      } on FileSystemException {
        // The picker may already have removed its temporary copy.
      }
    }
  }

  void _unpick(PickedFile file) {
    if (!mounted || !_picked.contains(file)) return;
    setState(() => _picked.remove(file));
    _releaseCopies([file], kept: _picked);
  }

  ChatUploads get _uploads => widget.uploads ?? FilesStore.instance;
  bool get _mayAttach => spaceMayAttach(widget.room, circles: widget.circles, thread: widget.thread);

  /// The message whose words are in the box to be changed, or null.
  HangoutMessage? _editing;
  TextEditingValue? _draft;
  List<Mention> _draftMentions = const [];

  /// The message the next one answers, shown over the box (GMFB-13), or null.
  SpaceReply? _replying;

  /// Makes the next message an answer to [m], in place of any edit under way, and puts the cursor in the box.
  void _startReply(HangoutMessage m) {
    if (!widget.room.mayWriteIn(widget.thread)) return;
    if (_editing != null) _stopEditing();
    setState(() {
      _replying = SpaceReply.of(m);
      _editing = null;
    });
    _focus.requestFocus();
  }

  void _stopReplying() => setState(() => _replying = null);

  void _startEdit(HangoutMessage m) {
    if (!widget.room.canEdit(m)) return;
    if (_editing == null) {
      _draft = _text.value;
      _draftMentions = _text.mentions;
    }
    setState(() {
      _editing = m;
      _replying = null;
    });
    _text.load(m.text, m.mentions);
    _focus.requestFocus();
  }

  void _stopEditing() {
    setState(() => _editing = null);
    final draft = _draft;
    _draft = null;
    _text.load(draft?.text ?? '', _draftMentions);
    if (draft != null && draft.selection.isValid) _text.selection = draft.selection;
    _draftMentions = const [];
  }

  /// Send: saves the message being edited, else sends the files picked with the words, else the words alone. Nothing
  /// goes while slow mode's wait is still running; the box is cleared only once the room has taken it.
  Future<void> _send() async {
    if (_command) return _pickCommand();
    _shortcodes.finishFaces();
    final input = _input;
    final escaped = input.escaped;
    final words = escaped ? _text.text.substring(1) : _text.text;
    final mentions = escaped ? [for (final m in _text.mentions) m.moved(-1)] : _text.mentions;
    final room = widget.room;
    final editing = _editing;
    // What the automod would block here isn't sent or saved: said why, and the words kept to change.
    final refused = input.blank ? null : room.automodRefuses(words);
    if (refused != null) {
      toast(context, automodRefusalWords(refused), tone: GlacierToastTone.danger);
      return;
    }
    if (editing != null) {
      // Saved; unchanged words just stop the editing.
      room.edit(editing, _text.text, mentions: _text.mentions);
      _stopEditing();
      return;
    }
    final rules = spaceChatRules(room, circles: widget.circles, thread: widget.thread);
    final plan = core.draftSend(
      chat: _facts(rules, _leftFor(room, rules.slow)), from: core.Sender.own, text: words,
      quote: null, effect: null, named: Mention.names(mentions),
    );
    if (plan.going.why case final why?) {
      if (why == core.NoWay.noFiles) {
        toast(context, "Your role here can't send files.", tone: GlacierToastTone.danger);
      }
      return;
    }
    final revision = _draftRevision;
    final written = _text.text, named = _text.mentions, reply = _replying, thread = widget.thread;
    final files = List.of(_picked);
    final withFiles = plan.going.step == core.SendStep.spaceFiles;
    final sent = _queueMessage(
      () => withFiles
          ? room.sendFiles(files, _uploads, text: plan.body, mentions: mentions, reply: reply, thread: thread) != null
          : room.send(plan.body, mentions: mentions, reply: reply, thread: thread),
      files: files.length,
    );
    void clear() {
      _text.clear();
      if (reply != null || files.isNotEmpty) {
        setState(() {
          _picked.clear();
          _replying = null;
        });
      }
    }
    if (plan.clear == core.ClearDraft.now) clear();
    // A file batch transfers ownership synchronously. Take those files out of
    // the composer before disposal or the next edit can act on them again.
    final went = sent is bool ? sent : await sent;
    if (!mounted) return;
    final same = identical(room, widget.room) && thread == widget.thread;
    final result = core.draftReturn(written: written, left: _text.text, outcome: (
      clear: plan.clear, why: went ? null : core.NoWay.refused, files: files.length, accepted: 0,
      linked: false, samePlace: same,
      untouched: _editing == null && (withFiles
          ? _replying == reply && _text.text == written && listEquals(_text.mentions, named) && listEquals(_picked, files)
          : _draftRevision == revision && _replying == null && _picked.isEmpty),
    ));
    if (result.clear) clear();
    if (result.back == core.GiveBack.all || result.back == core.GiveBack.words) {
      _text.load(written, named);
      setState(() => _replying = reply);
    } else if (result.back == core.GiveBack.offer) {
      toast(context, "Couldn't send the message.", tone: GlacierToastTone.danger,
        action: GlacierToastAction(label: 'Copy unsent text', onPress: () => Clipboard.setData(ClipboardData(text: written))),
      );
    } else if (core.gatheringHeld(same: same, sent: went, files: withFiles, held: room.heldOwn.contains(room.messages.lastOrNull?.id))) {
      toast(context, 'Sent, and held for a moderator: others see it once they let it through.'.t);
    }
  }

  FutureOr<bool> _queueMessage(FutureOr<bool> Function() send, {int files = 0, String? kind}) {
    final props = {
      'chat': widget.thread != null ? 'space_thread' : 'space', 'reply': _replying != null,
      'files': files, 'kind': ?kind, 'acceptance': 'local_queue',
    };
    Analytics.instance.capture(UsageEvent.messageAttempted, props);
    bool finish(bool queued) {
      Analytics.instance.capture(queued ? UsageEvent.messageSent : UsageEvent.messageFailed, props);
      return queued;
    }
    final FutureOr<bool> result;
    try {
      result = send();
    } catch (_) {
      return finish(false);
    }
    // Both kinds of transport failure use the core's draft restoration plan.
    return result is bool ? finish(result) : result.then(finish, onError: (Object _) => finish(false));
  }

  // --- mentions

  /// Who can be mentioned here: everyone the space knows (its members list's people), whoever has written in it, and
  /// in a circle its members; not you, not the banned.
  List<MentionPerson> _mentionable() {
    final room = widget.room;
    final circle = Circles.instance.circleOf(room.channel);
    final seen = circle == null ? const <String, String>{} : Circles.instance.seenIn(circle);
    core.GatheringAssistant assistant(Assistant a) {
      final config = AssistantCircle(a);
      final circle = config.answeringIn(room.channel);
      return (id: circle == null ? a.name : config.idOf(circle) ?? a.name, answers: circle != null, allowed: Circles.instance.allows(room.channel, config.permission));
    }
    core.GatheringWriter writer(HangoutMessage message) {
      spaceNameVisits++;
      return (id: message.from, name: message.name, at: message.at);
    }

    final people = core.gatheringMentions((
      me: room.me, username: room.username, members: spacePeopleByRole(room).values.expand((l) => l).toList(),
      writers: room.messages.map(writer).toList(), circle: spaceCircleMembers(room, seen: seen).toList(),
      banned: room.roster.banned.toList(),
      installs: [
        for (final e in room.usernames.entries) (id: e.key, username: e.value, here: false),
        for (final e in room.present.entries) (id: e.key, username: e.value.username, here: true),
      ],
      assistants: Assistant.hosted.map(assistant).toList(),
    ));
    return [
      for (final person in people)
        if (person.assistant case final i?)
          MentionPerson(id: person.id, name: Assistant.hosted[i].label, username: Assistant.hosted[i].name)
        else
          MentionPerson(id: person.id, name: spaceNameOf(room, person.id, wrote: {person.id: ?person.written}, seen: seen),
              username: person.username, here: person.here, last: person.last, role: room.roster.roleOf(person.id)),
    ];
  }

  /// Who "@" offers here now, for a test to compare (test/circles/perf_audit6_circlechat_test.dart).
  @visibleForTesting
  List<MentionPerson> get mentionableForTest => _mentionable();

  /// The list over the composer, as the words and the cursor are now.
  void _findMentions() {
    final q = _text.query;
    final found = q == null || q == _closedOn ? const <MentionPerson>[] : matchMentions(q.text, _mentionable());
    if (q != _closedOn) _closedOn = null;
    if (q == _query && listEquals(found.map((p) => p.id).toList(), _found.map((p) => p.id).toList())) return;
    if (!mounted) return;
    setState(() {
      _query = found.isEmpty ? null : q;
      _found = found;
      if (_chosen >= found.length || q?.start != _query?.start) _chosen = 0;
    });
  }

  /// Someone chosen from the list over the composer: their mention takes the place of the "@…" being written.
  void _pickMention(MentionPerson p) {
    final q = _query;
    if (q == null) return;
    _text.pick(q, p);
    _focus.requestFocus();
  }

  /// The app's own emoji picker (lib/ui/chat/emoji_picker.dart): each
  /// emoji picked goes in where the cursor is, and the box has the typing again once it is put away. Before it, the
  /// computer's own panel, which opened on nothing where the box had no focus yet.
  Future<void> _emoji() async {
    await showEmojiPicker(context, onPick: (e) => insertEmoji(_text, e));
    if (mounted) _focus.requestFocus();
  }

  /// The box's keys: Escape out of editing, the mention list's own keys while it is open, and Enter otherwise.
  KeyEventResult _mentionKeys(FocusNode node, KeyEvent e) {
    if (_command) return _commandKey(e);
    // Escape stops editing a message, its words given back.
    if (_editing != null && _query == null && !_shortcodes.open && e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      _stopEditing();
      return KeyEventResult.handled;
    }
    // Up in an empty box: this person's last message here put in it to change (GMFB-137), in the chat or, in a
    // thread's pane, their last reply in the thread.
    if (_editing == null && _query == null && !_shortcodes.open && _picked.isEmpty && e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowUp && upEditsLast(_text.text)) {
      final messages = widget.room.messages;
      final i = core.pageLastEdit([for (final m in messages) (thread: m.thread, edit: widget.room.canEdit(m))], widget.thread);
      final last = i == null ? null : messages[i];
      if (last != null) {
        _startEdit(last);
        return KeyEventResult.handled;
      }
    }
    // The emoji list over the box has the keys while it is open: Enter there picks, it does not send.
    if (_query == null) return _shortcodes.key(e) ?? _enterKey(e);
    return mentionKey(
          e,
          count: _found.length,
          chosen: _chosen,
          choose: (i) => setState(() => _chosen = i),
          pick: () => _pickMention(_found[_chosen]),
          close: () {
            _closedOn = _text.query;
            setState(() {
              _query = null;
              _found = const [];
            });
          },
        ) ??
        _enterKey(e);
  }

  /// Enter sends on a keyboard where Settings › Messages › Enter sends is on, Shift+Enter starting a new line. Taken
  /// here rather than left to the platform's text input, which turned Enter into a new line in a space's box on a
  /// computer. Not while a word is
  /// still being composed (an input method's Enter chooses it).
  KeyEventResult _enterKey(KeyEvent e) {
    if (e is! KeyDownEvent || (e.logicalKey != LogicalKeyboardKey.enter && e.logicalKey != LogicalKeyboardKey.numpadEnter)) return KeyEventResult.ignored;
    if (!core.pageCanEnter(
      shift: HardwareKeyboard.instance.isShiftPressed, sends: AppState.of(context).enterSends, composing: _text.value.composing.isValid,
    )) {
      return KeyEventResult.ignored;
    }
    _send();
    return KeyEventResult.handled;
  }

  // --- slow mode (lib/circles/slow_mode.dart)

  /// How long until this person may write here again ([spaceSlowLeft]).
  Duration get _slowLeft => spaceSlowLeft(widget.room, circles: widget.circles);

  /// Redraws the countdown each second while there is one.
  Timer? _slowTimer;
  void _tickSlowMode() {
    _slowTimer ??= Timer.periodic(Duration(milliseconds: core.pageTimers().slow), (timer) {
      if (!mounted) return timer.cancel();
      setState(() {});
      if (_slowLeft <= Duration.zero) {
        timer.cancel();
        _slowTimer = null;
      }
    });
  }

  /// The +: files and pictures where they may go, and a poll
  /// where this device may write; a choice between them where both may. Null where neither. An iPhone or iPad picks
  /// pictures from Photos alone ([FilePlatform.canPickPictures]), so it offers Photos.
  Future<void> Function()? _plusAction(bool files, {required bool polls, required bool images}) {
    final plus = core.gatheringPlus(files: files, polls: polls, write: widget.room.mayWrite, picked: _picked.length, images: images);
    if (!plus.enabled) return null;
    if (plus.direct) return _attach;
    return () => showChoices(context, stagger: true, choices: [
          if (files) Choice(FilePlatform.canPick ? 'Photos and files'.t : 'Photos'.t, Lucide.imagePlus, () => unawaited(_attach())),
          if (plus.create) createImageChoice(context, () => _createImage(McpImageKind.image)),
          if (plus.polls) Choice('Poll', LucideMore.chartColumn, () => push(context, (_) => NewPollScreen(room: widget.room))),
        ]);
  }

  /// The +'s files: any files, pictures, videos and GIFs among them, chosen with the device's own picker (a phone's
  /// copied into the app's folder first, as a Files space's are). They wait over the box to go with the next message,
  /// up to the most one takes ([HangoutMessage.mostFiles]).
  Future<void> _attach() async {
    // The choices sheet may still be open after the room or the member's role changes.
    if (!mounted) return;
    final available = FilePlatform.canPickPictures;
    final permission = core.gatheringAttach(available, _mayAttach);
    if (permission != core.GatheringAttach.ok) {
      toast(context, permission == core.GatheringAttach.files ? 'Your role here can\'t send files.' : 'Files can\'t be chosen on this device yet.', tone: GlacierToastTone.danger);
      return;
    }
    try {
      final picked = await widget.pickFiles(most: core.gatheringFiles(_picked.length));
      if (!mounted) {
        _releaseCopies(picked);
        return;
      }
      if (picked.isEmpty) return;
      final remaining = core.gatheringFiles(_picked.length);
      setState(() => _picked.addAll(picked.take(remaining)));
      if (picked.length > remaining) {
        _releaseCopies(picked.skip(remaining), kept: _picked);
        toast(context, 'Up to ${HangoutMessage.mostFiles} files go with one message.');
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t add that: $e', tone: GlacierToastTone.danger);
    }
  }

  Future<void> _createImage(McpImageKind initial, [HangoutMessage? reaction]) async {
    if (!mounted || !core.gatheringImage(attach: _mayAttach, editing: _editing != null, picked: _picked.length, outside: false, reaction: false, react: false)) return;
    final room = widget.room;
    final thread = widget.thread;
    final reply = _replying;
    await attachMcpImage(context, initial: initial, attach: (path, kind) {
      if (!mounted || room != widget.room || thread != widget.thread || _replying != reply) return false;
      if (!core.gatheringImage(attach: _mayAttach, editing: _editing != null, picked: _picked.length, outside: room.outOfBlend, reaction: reaction != null, react: room.mayReact)) return false;
      setState(() {
        if (reaction != null) _replying = SpaceReply.of(reaction);
        _picked.add((path: path, owned: true));
      });
      return true;
    });
  }

  /// The stickers' sheet; the one tapped is sent straight away, by its name: every app carries the stickers, so nothing
  /// goes up, and it is sealed as any message here is.
  Future<void> _sticker() async {
    if (_slowLeft > Duration.zero) return;
    final asset = await pickSticker(context, onCreate: _mayAttach && mcpImagesEnabled(context) ? () => _createImage(McpImageKind.sticker) : null);
    if (asset == null || !mounted) return;
    HapticFeedback.lightImpact();
    if (!await _queueMessage(() => widget.room.sendWith(sticker: stickerName(asset), thread: widget.thread), files: 1, kind: 'sticker') && mounted) toast(context, 'Couldn\'t send the sticker.', tone: GlacierToastTone.danger);
  }

  /// The microphone, on the phone (android/.../Voice.kt, as a Telegram chat records) or a computer's own
  /// (lib/desktop/desk_voice.dart, GMFB-32): recorded, then sent up as a file and its message, as any other file here.
  Future<void> _record() async {
    try {
      final limit = await Sms.instance.startVoice(file: true);
      if (!mounted) {
        if (limit != null) Sms.instance.cancelVoice().catchError((_) {});
        return;
      }
      if (limit == null) {
        toast(context, micRefusedWords(), tone: GlacierToastTone.danger);
        return;
      }
      HapticFeedback.lightImpact();
      setState(() => _recording = limit);
    } catch (e) {
      if (mounted) toast(context, voiceProblem(e), tone: GlacierToastTone.danger);
    }
  }

  /// How loud the recording being sent was from start to end, as its recorder heard it.
  VoiceShape? _voiceShape;

  /// Stops the recording and sends it as a voice message.
  Future<void> _sendVoice() async {
    final room = widget.room;
    final thread = widget.thread;
    final shape = _voiceShape;
    _voiceShape = null;
    setState(() => _recording = null);
    // Both finishing the recording and changing its voice can outlast the
    // composer or a change to the circle's file permissions.
    bool allowed() {
      if (!mounted || !identical(room, widget.room) || thread != widget.thread) return false;
      if (core.gatheringVoice(attach: _mayAttach, outside: room.outOfBlend, waiting: _slowLeft > Duration.zero)) return true;
      toast(context, _mayAttach ? 'Couldn\'t send the voice message.' : 'Your role here can\'t send files.', tone: GlacierToastTone.danger);
      return false;
    }

    String? temporary;
    try {
      final recording = temporary = await Sms.instance.finishVoice();
      if (!allowed()) return;
      if (VoiceChanger.instance.active && mounted) toast(context, 'Changing your voice…');
      final path = temporary = await VoiceChanger.instance.forSending(recording);
      if (!allowed()) return;
      if (await _queueMessage(() => room.sendFiles([(path: path, owned: true)], _uploads, voice: true, shape: shape, thread: thread) != null, files: 1, kind: 'voice')) {
        temporary = null; // The upload owns it now.
      } else if (mounted) {
        toast(context, 'Couldn\'t send the voice message.', tone: GlacierToastTone.danger);
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the voice message: ${voiceProblem(e)}', tone: GlacierToastTone.danger);
    } finally {
      if (temporary != null) {
        try {
          File(temporary).deleteSync();
        } on FileSystemException {
          // The voice changer also releases the original file on failure.
        }
      }
    }
  }

  void _discardVoice() {
    Sms.instance.cancelVoice().catchError((_) {});
    setState(() => _recording = null);
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final circles = widget.circles ?? Circles.instance;
    return ListenableBuilder(
      // The room's shape: what others write changes nothing in the box. What this person writes does, for slow mode's
      // wait.
      listenable: Listenable.merge([room.shape, room.ownSaid, Circles.instance, if (widget.circles != null) widget.circles!]),
      builder: (context, _) {
        if (core.screenCircleCharge(room.channel.blend, circles.circleOf(room.channel)?.manifest.asksPay ?? false)) {
          return CircleChatAccess(circles: circles, channel: room.channel, composer: _compose);
        }
        return _compose(context);
      },
    );
  }

  final _controls = ChatControls();

  core.ChatFacts _facts(core.CircleChannelRules rules, Duration left) {
    final room = widget.room;
    return (kind: core.ChatKind.space, to: const [], files: _picked.length, facts: [
      if (room.outOfBlend) core.ChatFact.outsideBlend,
      if (!rules.write) core.ChatFact.readOnly,
      if (rules.writers == core.SpaceWriters.agents) core.ChatFact.agentOnly,
      if (room.mayComment && CirclePerm.ofBits(rules.allowed).contains(CirclePerm.write)) core.ChatFact.comments,
      if (widget.thread != null) core.ChatFact.inThread,
      if (_editing != null) core.ChatFact.editing,
      if (_replying != null) core.ChatFact.replying,
      if (rules.attach) core.ChatFact.files,
      if (Sms.canRecordVoice) core.ChatFact.voice,
      if (left > Duration.zero) core.ChatFact.waiting,
      if (vaultPlugin(AppState.of(context)) != null) core.ChatFact.vault,
      if (_command) core.ChatFact.command,
    ]);
  }

  Widget _compose(BuildContext context) {
    final t = context.tokens;
    final room = widget.room;
    final circles = widget.circles ?? Circles.instance;
    // Its circle taken out of the blend: said in the box's place (lib/ui/circles/blend_ui.dart).
    final rules = spaceChatRules(room, circles: circles, thread: widget.thread);
    final left = _leftFor(room, rules.slow);
    final view = _controls(_facts(rules, left));
    final offers = view.buttons.contains;
    if (view.closed == core.ChatClosed.outsideBlend) return BlendOutFoot(channel: room.channel, circles: widget.circles);
    // The space's own roles, and in a circle its roles too (lib/circles: CirclePerm.write; spaceMayWrite).
    if (view.closed != null) {
      final circle = circles.circleOf(room.channel);
      if (view.closed == core.ChatClosed.agentOnly) return AgentsOnlyFoot(space: room.channel);
      if (rules.readOnly) return ReadOnlyFoot(space: room.channel, system: circle != null && circle.manifest.systemSpace == room.channel.seed);
      final style = pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'));
      // A feed's member: they comment, in a post's thread, and only its leaders post (Perm.comment; the SDK's
      // <uplink-chat> says it the same way).
      if (view.closed == core.ChatClosed.comments) {
        return Tr('You can reply in threads here, not post.', key: const ValueKey('space-comment-only'), textAlign: TextAlign.center, style: style);
      }
      return Text('Your role can\'t send messages here.', textAlign: TextAlign.center, style: style);
    }
    if (_recording != null) return VoiceRoom(recorder: VoiceRecorder(limit: _recording!, onDiscard: _discardVoice, onSend: _sendVoice, onShape: (shape) => _voiceShape = shape, note: VoiceChanger.instance.note, carrier: false), child: const SizedBox());
    // The same buttons in the same places as every other conversation (lib/ui/chat/composer_box.dart): files,
    // stickers and, on the phone itself, voice messages, as in other chats. Files
    // only where the circle's roles let this person share them (spaceMayAttach).
    // Slow mode: how long until this person may write again here.
    final slow = rules.slow;
    final waiting = view.waiting;
    if (waiting) _tickSlowMode();
    final ScheduleTarget schedule = (kind: 'space', target: room.channel.seed, who: room.channel.name);
    final canPick = offers(core.ChatButton.attach) && FilePlatform.canPickPictures;
    final polls = offers(core.ChatButton.poll);
    final images = canPick && mcpImagesEnabled(context);
    final add = _editing == null ? _plusAction(canPick, polls: polls, images: images) : null;
    final actions = core.pageComposer((
      text: _text.text, editing: _editing != null, files: _editing?.files.isNotEmpty ?? false, picked: _picked.isNotEmpty,
      waiting: waiting, command: _command, later: offers(core.ChatButton.later), polls: polls, pick: canPick,
      images: images,
    ));
    final buttons = composerButtons(
      t,
      onVault: offers(core.ChatButton.vault) ? () {
        final thread = widget.thread;
        openVault(context, chat: (
          destination: 'everyone in ${room.channel.name}',
          unencrypted: false,
          send: (value) async {
            if (!mounted || !identical(widget.room, room) || widget.thread != thread ||
                !core.pageCanVault(
                  outside: room.outOfBlend, waiting: _slowLeft > Duration.zero,
                  write: spaceMayWrite(room, circles: widget.circles, thread: thread), refused: room.automodRefuses(value) != null,
                ) || !await room.send(value, thread: thread)) {
              throw StateError('Cannot send to space');
            }
          },
        ));
      } : null,
      hasSomething: actions.something,
      onAttach: add,
      attachmentMenu: actions.menu,
      onSticker: offers(core.ChatButton.sticker) ? _sticker : null,
      onRecord: offers(core.ChatButton.voice) ? _record : null,
      // An edit is saved whenever, slow mode or not: it is no new message.
      onSend: actions.send ? _send : null,
      emoji: Sms.remote,
      onEmoji: _emoji,
      // Send later (lib/ui/chat/schedule_ui.dart): words alone; mentions go as plain words then. To the space's own
      // chat only: a message kept for later is sent as one of the space's, in no thread.
      onSendMenu: !actions.later
          ? null
          : () {
              openSendMenu(context, to: schedule, text: _text.text, onScheduled: _text.clear);
            },
      // Saving an edit: a tick, as a text being edited has (lib/ui/chat/thread.dart).
      send: _editing == null
          ? null
          : IconTap(
              key: const ValueKey('composer-send'),
              icon: Lucide.check,
              label: 'Save edit',
              filled: true,
              size: 16,
              box: composerButtonSize(t),
              onPressed: actions.send ? _send : null,
            ),
    );
    _text.style = mentionStyle(t);
    return VoiceRoom(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Who an "@…" being written finds, over the box.
      Unfold(ms: Pace.small, child: _command
          ? AccessSuggestions(items: _commands, index: _commandIndex, close: _text.clear, controller: _commandScroll)
          : _query != null && _found.isNotEmpty
              ? MentionSuggestions(
                  people: _found, chosen: _chosen, onPick: _pickMention, inkOf: (p) => spaceNameInk(t, widget.room, p.id),
                  usernameBadge: (p) {
                    final room = widget.room;
                    final me = p.id == room.me;
                    final username = me ? room.username : room.present[p.id]?.username ?? room.usernames[p.id];
                    if (p.id.isEmpty || username == null || username != p.username) return null;
                    return PremiumUsernameBadge(id: p.id, username: username, me: me, size: 14);
                  },
                )
              : null),
      if (!_command) EmojiSuggestions(suggester: _shortcodes),
      SyncedDraft(chat: 'space:${widget.room.channel.chatRoom}:${widget.thread ?? ''}', controller: _text,
        editing: () => _editing != null || _command, restore: (text) {
          _restoringDraft = true;
          try {
            _text.load(text, const []);
          } finally {
            _restoringDraft = false;
          }
        }),
      // Out from behind the box, and back the way it came.
      Unfold(child: _editing != null ? draftBar(context, editing: true, cancel: _stopEditing,
        jump: widget.jump == null ? null : () => widget.jump!(_editing!.id),
        child: _EditingBar(words: _editing!.text, onClose: _stopEditing)) : _replying != null ? draftBar(context,
        cancel: _stopReplying, jump: widget.jump == null ? null : () => widget.jump!(_replying!.id),
        child: _ReplyBar(reply: _replying!, me: widget.room.me, onClose: _stopReplying)) : null),
      // Who is typing (lib/chat/typing.dart); and in more than one of a blend's circles, which is written as
      // and a press to change it, slid to the line's end while someone types and back after.
      if (_editing == null) TypingLine(chat: room.typingChat, nameOf: _nameOf, me: room.me, trailing: room.channel.blend ? BlendWritingAs(room: room, circles: widget.circles) : null),
      if (slow > 0 && _editing == null) _SlowModeLine(seconds: slow, left: left),
      if (rules.readOnly && _editing == null) const ReadOnlyAdminLine(),
      Unfold(child: _editing != null || _picked.isEmpty ? null : SpacePickedStrip(files: [..._picked], onRemove: _unpick)),
      if (_editing == null && widget.thread == null) ScheduledStrip(to: schedule),
      ComposerBox(
        draft: (_text, _focus),
        // Feedback is asked for over the chat's own box, once (FeedbackTab), not over its thread's beside it.
        asksFeedback: widget.thread == null,
        typing: _typing,
        plus: buttons.plus,
        ends: buttons.ends,
        below: buttons.below,
        // A picture pasted on a computer goes with the message (lib/ui/chat/paste_images.dart).
        field: PasteImages(
          focusNode: _focus,
          enabled: offers(core.ChatButton.attach),
          onImage: (path) => setState(() => _picked.add((path: path, owned: false))),
          child: ComposerField(
            onAttach: add,
            onEmoji: _emoji,
            controller: _text,
            focusNode: _focus,
            hint: widget.thread != null ? 'Reply in thread' : 'Message ${room.channel.name}',
            onSubmitted: _send,
            enterSends: AppState.of(context).enterSends,
          ),
        ),
      ),
    ]));
  }
}

/// A space's wait between this person's messages, in seconds (slow mode; lib/circles/slow_mode.dart): 0 where there
/// is none for them.
int spaceSlowSeconds(HangoutRoom room, {Circles? circles}) => (circles ?? Circles.instance).slowModeFor(room.channel);

/// How long until this person may write in [room] again: none where slow mode is off or they wrote long enough ago.
Duration spaceSlowLeft(HangoutRoom room, {Circles? circles}) => _leftFor(room, spaceSlowSeconds(room, circles: circles));

Duration _leftFor(HangoutRoom room, int secs) {
  if (secs == 0) return Duration.zero;
  final index = core.windowLast([for (final m in room.messages) m.from == room.me]);
  final last = index == null ? 0 : room.messages[index].at;
  return Duration(milliseconds: core.spaceSlowLeft(seconds: secs, last: last, now: DateTime.now().millisecondsSinceEpoch));
}

/// A message with files on its way ([SpaceOutgoing]): at the right as your own are, or on the left under the
/// messages' column where everyone's are there ([flat]: a circle's channel, and any thread).
class SpaceGoing extends StatelessWidget {
  const SpaceGoing({super.key, required this.room, required this.message, required this.uploads, this.flat = true});
  final HangoutRoom room;
  final OutgoingMessage message;
  final ChatUploads uploads;

  /// Align pending uploads with posted messages.
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final (mineBg, mineInk) = myBubble(t, AppState.of(context));
    final start = flat ? FlatLine.wordsLeft(t) : 0.0;
    return Padding(
      padding: EdgeInsetsDirectional.only(top: t.space(2), start: start),
      child: Align(
        alignment: flat ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
        child: LayoutBuilder(
          // No wider than there is room for: beside a chat a thread's column is a narrow one.
          builder: (context, box) => ListenableBuilder(listenable: message, builder: (context, _) => SpaceOutgoing(
            message: message,
            maxWidth: math.min(PhotoStack.maxAcross(context), box.maxWidth),
            ground: flat ? theirBubble(t, onBackground: false) : mineBg,
            ink: flat ? t.color('app-ink') : mineInk,
            rim: chatBubbleRim(t, !flat, mineBg),
            onRetry: () => room.retry(message, uploads),
            onDiscard: () => room.discard(message, uploads),
          )),
        ),
      ),
    );
  }
}

/// Pin to top or Unpin, for the owner and admins (GMFB-134): one message per space, a new pin in place of the old.
List<Choice> pinChoice(HangoutRoom room, HangoutMessage m) => [
      if (room.canManage && m.thread == null)
        room.pinned == m.id ? Choice('Unpin', Lucide.pinOff, () => room.setPin('')) : Choice('Pin to top', Lucide.pin, () => room.setPin(m.id)),
    ];

/// The message pinned over a space's messages (GMFB-134): who wrote it and its first line,
/// a press bringing the message itself into sight, and for the owner and admins a way to unpin it. Nothing where none
/// is pinned, or the message pinned isn't here (deleted, or older than this device has).
class _PinnedBar extends StatelessWidget {
  const _PinnedBar({required this.room, required this.onShow});
  final HangoutRoom room;
  final ValueChanged<String> onShow;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final id = room.pinned;
    final m = room.messageById(id);
    // One that was pinned before the space was opened is simply there: only a pin put up or taken down here moves.
    return Unfold(key: ValueKey(room.messages.isEmpty), from: Alignment.topCenter, child: m == null ? null : _bar(context, t, m));
  }

  Widget _bar(BuildContext context, Tokens t, HangoutMessage m) {
    final words = m.text.isEmpty ? m.summary : m.text.replaceAll('\n', ' ');
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), 0),
      child: GlacierPressable(
        key: const ValueKey('space-pinned'),
        onPressed: () => onShow(m.id),
        semanticLabel: 'Pinned message from ${m.name}: $words',
        builder: (context, state) => Container(
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(1), t.space(2)),
          decoration: BoxDecoration(
            color: t.color(state.pressed ? 'app-paper-3' : 'app-paper-2'),
            borderRadius: BorderRadius.circular(t.radius('md')),
            border: Border.all(color: t.color('app-rule'), width: t.len('glacier-hairline')),
          ),
          child: Row(children: [
            AppIcon(Lucide.pin, size: 16, color: t.color('app-accent')),
            SizedBox(width: t.space(2)),
            Expanded(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.name.isEmpty ? 'Pinned' : 'Pinned · ${m.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-accent'))),
                Text(words.isEmpty ? 'A message' : words, key: const ValueKey('space-pinned-words'), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'))),
              ]),
            ),
            if (room.canManage) IconTap(key: const ValueKey('space-unpin'), icon: Lucide.x, label: 'Unpin', size: 16, box: t.lenOf('2rem'), onPressed: () => room.setPin('')),
          ]),
        ),
      ),
    );
  }
}
