/// A network's workspace laid out as a circle is (lib/inbox/workspaces.dart): its face and name
/// over a banner of its colour, then its channels and direct messages under their headings, each row as a circle's space
/// is (lib/ui/circles/circle_list.dart CircleSpaceTile), with what plugins put under them (Slots.workspaceSidebar). A
/// press opens the chat in the pane, as a circle's space opens; the name's menu has the rest: browse and join channels,
/// make one, the people, search, sign the workspace out.
library;

import '../motion/fold.dart' show FoldMark;
import '../motion/motion.dart';
import '../../topics/chat_map_warmup.dart';
import '../shell/sidebar_typing.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show SynchronousFuture, listEquals;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_core/uplink_core.dart' show ChannelGroup, PlacedChannel;

import '../../kit/gradient_fill.dart';
import '../../kit/graphite.dart';
import '../common/boned.dart';
import '../chat/skeleton.dart' show SkeletonPicture;
import '../../app_state.dart';
import '../../plugins/workspace_collections.dart';
import 'workspace_collections.dart';
import '../../art/app_icon.dart';
import '../../analytics/analytics.dart' show UsagePage;
import '../../kit/semantic_colors.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/discord_voice.dart' show DiscordVoiceChannel;
import '../../inbox/inbox.dart';
import '../../inbox/workspace_layout.dart';
import '../../inbox/workspaces.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../plugins/plugin.dart';
import '../../plugins/registry.dart';
import '../../sms.dart' show Person, Sms;
import '../circles/circle_drag.dart';
import '../circles/new_circle.dart' show askCircleWords, circleHueInk;
import '../common/common.dart';
import '../spaces/community_dashboard.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import '../inbox/inbox_ui.dart' show inboxMark, openInboxChat, openInboxSignIn;
import '../calls/screen_share.dart' show discordGoLiveChoice;
import '../shell/shell.dart';
import '../shell/sidebar_group_folding.dart';
import '../shell/sidebar_thread.dart';
import '../spaces/sidebar_space.dart';
import '../shell/sidebar_voice.dart' show SidebarVoicePeople;
import '../../voice/channels.dart' show Voice;
import 'arrange_channels.dart';
import 'discord_voice_rows.dart';
import 'workspace_pages.dart';
import 'workspace_tools.dart';

/// A workspace's own colour: its network's, as the network's rows have it (inbox_ui.dart): Slack's purple, Discord's
/// indigo.
String workspaceHue(String network) => network == 'discord' ? 'indigo' : 'purple';

/// [workspaceHue] as a colour in the look shown (a circle's hue is turned into one the same way).
Color workspaceInk(Tokens t, [String network = 'slack']) => circleHueInk(t, workspaceHue(network));

/// Opens [ws]'s chat [chatId] in the pane beside the list, or over it on a phone: the network's own chat page, with the
/// workspace's bar over it (lib/ui/workspace/workspace_pages.dart WorkspaceChatBar).
void openWorkspaceChat(BuildContext context, InboxNetwork n, String chatId, {String? title, String? message, String? root}) {
  final chats = n.chats;
  final index = core.threadIndex([for (final c in chats) c.id], chatId);
  final chat = index != null ? chats[index] :
      InboxChat(network: n.id, id: chatId, title: title ?? chatId, date: DateTime.fromMillisecondsSinceEpoch(0), group: workspacesOf(n)?.kindOf(chatId) != WorkspaceChatKind.dm);
  openInboxChat(context, n, chat, message:message,root:root);
}

/// A workspace's face: its picture where it has one, else its first letters on its colour, in a square with round
/// corners as Slack draws a workspace (a circle's face is round, so the two are told apart on the rail).
class WorkspaceFace extends StatelessWidget {
  const WorkspaceFace({super.key, required this.workspace, required this.size});
  final InboxWorkspace workspace;
  final double size;

  /// "AC" of "Acme Corp", "A" of "acme".
  static String initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    return (words.length == 1 ? words.first.characters.first : '${words[0].characters.first}${words[1].characters.first}').toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final icon = workspace.icon;
    final radius = BorderRadius.circular(size * 0.26);
    Widget letters() => DecoratedBox(
          decoration: GradientBox(
            borderRadius: radius,
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [workspaceInk(t, workspace.network), Color.lerp(workspaceInk(t, workspace.network), const Color(0xFF000000), 0.25)!]),
          ),
          child: Center(child: Text(initials(workspace.name), style: t.textAt(size * 0.38, weight: 'bold', color: const Color(0xFFFFFFFF), height: 1))),
        );
    return SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: radius,
        child: icon != null && icon.isNotEmpty && !Sms.browser && !Boned.within(context)
            ? Image.file(File(icon), frameBuilder: SkeletonPicture.frame, fit: BoxFit.cover, width: size, height: size, cacheWidth: (size * 3).round(), errorBuilder: (_, _, _) => letters())
            : letters(),
      ),
    );
  }
}

/// How many times a workspace's list has been worked out from what its network says, counted in a test
/// (test/ui/workspace/perf_audit6_workspace_test.dart).
@visibleForTesting
int workspaceListsMade = 0;

/// The workspace's page in the list's place: its header, then its channels and direct messages.
class WorkspaceScreen extends StatefulWidget implements UsagePage {
  const WorkspaceScreen({super.key, required this.network, required this.workspace, this.onBack});
  final InboxNetwork network;

  /// The workspace's id on [network].
  final String workspace;
  final VoidCallback? onBack;

  @override
  String get usagePage => 'workspace/${network.id}';

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  InboxNetwork get _n => widget.network;
  InboxWorkspaces get _w => workspacesOf(_n)!;

  /// The channels this account is in, as the service last listed them: those not yet a chat here are rows too.
  List<WorkspaceChannel> _joined = const [];

  /// The service has answered for this workspace's channels (or failed to): until then none is not said of it.
  bool _read = false;
  String? _error;
  int _listRequest = 0;
  Object? _owner;
  WorkspaceLayouts? _layouts;

  @override
  void initState() {
    super.initState();
    _hear();
    _directory();
  }

  @override
  void didUpdateWidget(WorkspaceScreen old) {
    super.didUpdateWidget(old);
    if (old.workspace != widget.workspace || old.network != widget.network) {
      _heard.removeListener(_look);
      _hear();
      _directory();
    }
  }

  @override
  void dispose() {
    _heard.removeListener(_look);
    super.dispose();
  }

  /// The network as Discord's helper, where its servers have voice channels (lib/inbox/discord_voice.dart).
  AccountHelper? get _voiceHelper {
    final n = _n;
    return n is AccountHelper && n.hasVoiceChannels ? n : null;
  }

  // The same workspace can be opened by a different account without replacing this widget.
  void _directory() {
    final ws = _ws;
    final owner = ws == null ? null : (_n, _n.account, ws.key, ws.me);
    if (_owner == owner) return;
    _owner = owner;
    _joined = const [];
    _read = false;
    _error = null;
    _listed = null;
    _listedFrom = null;
    // Ignore late replies even if the user has switched back to the same workspace.
    final request = ++_listRequest;
    if (ws != null) unawaited(_list(request, ws.id));
  }

  Future<void> _list(int request, String of) async {
    unawaited(_voiceHelper?.readVoiceChannels(of));
    try {
      final list = await _w.channels(of);
      if (!mounted || request != _listRequest) return;
      ChatMapWarmup.instance.workspace(_n, of, list);
      setState(() {
        _joined = list;
        _read = true;
      });
    } catch (e) {
      if (!mounted || request != _listRequest) return;
      setState(() {
        _error = '$e'.replaceFirst(RegExp(r'^(Bad state|StateError): '), '');
        _read = true;
      });
    }
  }

  InboxWorkspace? get _ws {
    final spaces = _w.workspaces;
    final index = core.threadIndex([for (final w in spaces) w.id], widget.workspace);
    return index == null ? null : spaces[index];
  }

  /// The workspace's chats the network lists.
  List<InboxChat> _chats() {
    final chats = _n.shownChats;
    final rows = core.screenWorkspaceRows([for (final c in chats) _w.workspaceOf(c.id)?.id], widget.workspace);
    return [for (final i in rows) chats[i]];
  }

  /// Everything the network says, and every other one, and with voice channels Uplink's own rooms: its lists of what is
  /// archived, deleted or blocked, and a mute that has run out, show with the next word from any of them.
  late Listenable _heard;
  void _hear() => _heard = Listenable.merge([_n, Inbox.instance.changes, if (_voiceHelper != null) Voice.instance])..addListener(_look);

  /// What the page showed of all that when it was last drawn ([_shown]): none once it is to be drawn again.
  List<Object?>? _drawn;
  void _look() {
    _directory();
    if (_drawn == null || listEquals(_drawn, _shown())) return;
    setState(() => _drawn = null);
    // Ask as the update arrives. A group of simultaneous notifications needs only one projection,
    // and when the answer is in by the next frame the rows never disappear between updates.
    scheduleMicrotask(() {
      if (!mounted || _drawn != null) return;
      final layouts = _layouts, ws = _ws;
      if (layouts != null && ws != null) _listNow(ws, layouts).ignore();
    });
  }

  /// What the page shows of all that, so it is drawn again for this alone: not for someone typing (each row's mark
  /// listens by itself), nor for what is said elsewhere. The count of the network's changes covers its messages, rows
  /// and channels; the rest of it may change without that count moving.
  List<Object?> _shown() {
    final n = _n, ws = _ws, voice = _voiceHelper;
    return [
      n.state,
      _owner,
      if (n is AccountHelper) n.accessEpoch,
      if (ws != null) _w.hidden(ws.id),
      n.changeCount,
      n.heldIds,
      for (final list in const ['archived', 'deleted', 'blocked']) n.localList(list),
      ws,
      ws?.mutedNow,
      ..._mutedChats(),
      PluginRegistry.instance.version,
      if (n is AccountHelper && ws != null) n.sources.forOwner(n.id, ws.me, ws.id).isNotEmpty,
      if (voice != null && ws != null) ...[
        voice.voiceChannels(ws.id),
        for (final c in voice.voiceChannels(ws.id))
          for (final p in c.people.take(SidebarVoicePeople.most)) voice.faceOf(p.id) ?? p.avatar,
      ],
    ];
  }

  /// The chats muted as of the network's last word, for a mute for a while runs out by itself and shows with the next
  /// one, as it does in [_listNow]. Those left out of the chats shown are among them: a channel the service lists is a
  /// row though it is archived in Uplink.
  List<String> _mutedChats() {
    final n = _n, at = (n, n.stamp);
    if (_mutedAt == at) return _muted;
    _mutedAt = at;
    return _muted = [
      for (final c in n.shownChats)
        if (c.muted) c.id,
      for (final left in [n.heldIds, for (final list in const ['archived', 'deleted', 'blocked']) n.localList(list)])
        for (final id in left)
          if (n.chatById(id)?.muted ?? false) id,
    ];
  }

  List<String> _muted = const [];
  (InboxNetwork, int)? _mutedAt;

  @override
  Widget build(BuildContext context) {
    final layouts = WorkspaceLayouts.of(AppState.of(context));
    _layouts = layouts;
    return ListenableBuilder(
      listenable: Listenable.merge([AppShell.paneShown, layouts, if (_voiceHelper != null) Voice.instance.shape]),
      builder: (context, _) {
        _drawn = _shown();
        final ws = _ws;
        if (ws == null) {
          return GhostPage(title: _n.name, onBack: widget.onBack, body: Center(child: Text('Not signed in to this workspace'.t, style: pageText(context.tokens, context.tokens.fontSize('sm'), color: context.tokens.color('app-ink-3')))));
        }
        return _page(ws, layouts);
      },
    );
  }

  /// The list [_page] draws, as last worked out, and what it was worked out from.
  Future<_Listed>? _listed;
  List<Object?>? _listedFrom;

  /// The workspace's channels as they are arranged, and its direct messages: worked out again only where something it
  /// comes from is another, so the chat beside the list chosen, or a call joined, draws the page again from the same
  /// list. A new participant picture raises [InboxNetwork.stamp] and redraws the voice row but changes no channel.
  /// Use [InboxNetwork.changeCount] and the local visibility sets so getting a face never blanks the whole list.
  Future<_Listed> _listNow(InboxWorkspace ws, WorkspaceLayouts layouts) {
    final voiced = _voiceHelper?.voiceChannels(ws.id);
    final n = _n;
    final epoch = n is AccountHelper ? n.accessEpoch : null;
    final from = <Object?>[
      _owner, n.state, epoch, _w.hidden(ws.id), n.changeCount, n.heldIds,
      for (final list in const ['archived', 'deleted', 'blocked']) n.localList(list),
      _joined, voiced, ws.mutedNow, layouts, layouts.version, ..._mutedChats(),
    ];
    if (_listed case final kept? when listEquals(_listedFrom, from)) return kept;
    _listedFrom = from;
    late final Future<_Listed> pending;
    pending = _arranged(ws, layouts, voiced).then((page) {
      // A superseded answer must never replace the current workspace's page.
      if (mounted && identical(_listed, pending)) _listed = SynchronousFuture(page);
      return page;
    });
    return _listed = pending;
  }

  Future<_Listed> _arranged(InboxWorkspace ws, WorkspaceLayouts layouts, List<DiscordVoiceChannel>? voiced) async {
    workspaceListsMade++;
    final network = _n;
    final chats = _chats();

    // Channels: those listed as chats, and those the service says this account is in that are not yet (no message has
    // come since signing in). By name, as Slack's own sidebar has them; Discord's under their categories, in its order.
    final rows = <core.WorkspaceRow>[];
    final candidates = <String, _Chan>{};
    for (final c in chats) {
      final ch = _w.channelOf(c.id);
      final kind = _w.kindOf(c.id);
      final name = ch?.name ?? c.title.replaceFirst('#', '');
      rows.add((
        id: c.id, name: name, at: c.date.millisecondsSinceEpoch, directory: false, revoked: false,
        channel: ch == null ? null : linkedWorkspaceChannel(ch),
        kind: switch (kind) {
          WorkspaceChatKind.dm => core.LinkedKind.direct,
          WorkspaceChatKind.group => core.LinkedKind.group,
          WorkspaceChatKind.private => core.LinkedKind.private,
          _ => core.LinkedKind.channel,
        },
      ));
      candidates[c.id] = (id: c.id, name: name, private: kind == WorkspaceChatKind.private, unread: c.unread, mentions: ch?.mentions ?? 0,
          muted: c.muted || (ch?.muted ?? false), ch: ch);
    }
    for (final ch in _joined) {
      final current = _w.channelOf(ch.chatId) ?? ch;
      rows.add((
        id: ch.chatId, name: current.name, at: current.last?.millisecondsSinceEpoch ?? 0, directory: true,
        revoked: network is AccountHelper && network.accessRevoked(ch.chatId),
        channel: linkedWorkspaceChannel(current), kind: current.private ? core.LinkedKind.private : core.LinkedKind.channel,
      ));
      candidates.putIfAbsent(ch.chatId, () => (id: current.chatId, name: current.name, private: current.private, unread: current.unread,
          mentions: current.mentions, muted: current.muted || ws.mutedNow, ch: current));
    }
    final voice = {for (final v in voiced ?? const <DiscordVoiceChannel>[]) v.id: v};
    final layout = layouts.layoutOf(ws.key);
    final page = await core.workspacePage(
      layout: layout.kept, rows: rows,
      voice: [for (final v in voice.values)
        (id: v.id, name: v.name, category: v.category, categoryId: v.categoryId, categoryPosition: v.categoryPosition, position: v.position)],
    );
    final threads = {for (final entry in page.children) entry.parent: [for (final id in entry.threads) candidates[id]! ]};
    final List<ChannelGroup> drawn = page.groups;
    final arranged = {for (final group in drawn) for (final id in group.channels) id: ?candidates[id]};
    final categorised = WorkspaceChannel.categorised([for (final c in arranged.values) ?c.ch]);
    final items = [
      for (final c in arranged.values)
        (id: c.id, group: categorised ? (c.ch?.categoryId ?? '') : '', groupName: c.ch?.category ?? '', groupPosition: c.ch?.categoryPosition ?? -1, position: c.ch?.position ?? (1 << 30), name: c.name, voice: false),
      for (final v in voice.values) (id: v.id, group: v.categoryId, groupName: v.category, groupPosition: v.categoryPosition, position: v.position, name: v.name, voice: true),
    ];
    final arrange = _Arrangement(
      items: items,
      workspace: ws.key,
      network: network.id,
      layouts: layouts,
      drawn: drawn,
      names: {for (final c in arranged.values) c.id: c.name, for (final v in voice.values) v.id: v.name},
      icons: {
        for (final c in arranged.values) c.id: c.ch?.thread == true ? Lucide.messageSquare : (c.private ? Lucide.lock : (c.ch?.announce == true ? Lucide.megaphone : Lucide.hash)),
        for (final v in voice.values) v.id: v.stage ? Lucide.megaphone : Lucide.volume2,
      },
    );
    final byId = {for (final c in chats) c.id: c};
    final dms = [for (final id in page.direct) ?byId[id]];
    return (arranged: arranged, threads: threads, voice: voice, arrange: arrange, dms: dms);
  }

  Widget _page(InboxWorkspace ws, WorkspaceLayouts layouts) => FutureBuilder<_Listed>(
    key: ValueKey(_owner),
    future: _listNow(ws, layouts),
    builder: (context, result) {
      final listed = result.data;
      if (listed == null || result.connectionState != ConnectionState.done) return const SizedBox.shrink();
      return _workspace(context, ws, listed);
    },
  );

  Widget _workspace(BuildContext context, InboxWorkspace ws, _Listed listed) {
    final t = context.tokens;
    final shown = AppShell.maybeOf(context)?.paneShowing;
    bool selected(String chatId) => shown == 'inbox:${_n.id}:$chatId';
    final app = AppState.of(context);
    final folding = SidebarGroupFolding.workspace(app, ws.key);
    final (:arranged, :threads, :voice, :arrange, :dms) = listed;
    final drawn = arrange.drawn;
    final place = WorkspacePlace(network: _n.id, workspace: ws.id, name: ws.name, url: ws.url, me: ws.me);
    final plugins = PluginRegistry.instance.widgetsIn(Slots.workspaceSidebar, context, place, AppStore(app));
    final foot = AppShell.pillRoom(context) + MediaQuery.paddingOf(context).bottom;
    final channelCount = arranged.length + voice.length;
    final line = [
      if (ws.domain.isNotEmpty && _n.id == 'slack') '${ws.domain}.slack.com' else _n.name,
      '$channelCount ${channelCount == 1 ? 'channel' : 'channels'}',
      // Muted as a whole in the service (a Discord server muted there).
      if (ws.mutedNow) 'Muted'.t,
    ].join(' · ');
    void menu() => showWorkspaceMenu(context, _n, ws, arrange: () => arrange.openPage(context));
    return GhostPage(
      title: ws.name,
      subtitle: line,
      onTitle: menu,
      onBack: widget.onBack,
      titleLeading: WorkspaceFace(workspace: ws, size: 18),
      titleWidget: GlacierPressable(
        key: const ValueKey('workspace-title'),
        onPressed: menu,
        onLongPress: menu,
        semanticLabel: '${ws.name}, $line, options',
        builder: (context, state) => t.spaceTree
            ? TreeTitle(ws.name, ws.mutedNow ? '${_n.name} · ${'Muted'.t}' : _n.name, highlighted: state.pressed)
            : Row(children: [
          Stack(clipBehavior: Clip.none, children: [
            WorkspaceFace(workspace: ws, size: t.lenOf('2.75rem')),
            PositionedDirectional(end: -4, bottom: -4, child: inboxMark(_n, size: 16, badge: true)),
          ]),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Flexible(child: Text(ws.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('lg'), weight: 'bold', color: t.color('app-ink')))),
                SizedBox(width: t.space(1) + 2),
                AppIcon(Lucide.chevronDown, size: 16, color: t.color(state.pressed ? 'app-ink' : 'app-ink-2')),
              ]),
              Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
            ]),
          ),
        ]),
      ),
      headerBackground: t.spaceTree || isBevelChrome(t) ? null : MenuTarget(open: menu, child: _WorkspaceBanner(network: _n.id)),
      headerExtra: t.space(2) * 2,
      body: TravelScope(child: ListView(
          key: PageStorageKey('workspace-${ws.key}'),
          padding: EdgeInsets.only(bottom: foot + t.space(4)),
          children: [
            SizedBox(height: t.space(1)),
            CommunityDashboardRow(scope: TldrScope.workspace(_n, ws)),
            if (!t.spaceTree && _w.offers(WorkspaceFeature.search))
              WorkspaceQuickRow(key: const ValueKey('workspace-search'), icon: Lucide.search, label: 'Search'.t, onPress: () => openWorkspacePage(context, WorkspaceSearchPage(network: _n, workspace: ws.id), 'search:${ws.key}')),
            if (!t.spaceTree && _w.offers(WorkspaceFeature.browse))
              WorkspaceQuickRow(key: const ValueKey('workspace-browse'), icon: Lucide.hash, label: 'Browse channels'.t, onPress: () => openWorkspacePage(context, WorkspaceChannelsPage(network: _n, workspace: ws.id), 'channels:${ws.key}')),
            if (!t.spaceTree && _w.offers(WorkspaceFeature.people))
              WorkspaceQuickRow(key: const ValueKey('workspace-people'), icon: Lucide.users, label: 'People'.t, onPress: () => openWorkspacePage(context, WorkspaceMembersPage(network: _n, workspace: ws.id), 'people:${ws.key}')),
            if (_n case final AccountHelper helper)
              if (helper.sources.forOwner(helper.id, ws.me, ws.id).isNotEmpty)
                WorkspaceQuickRow(icon: Lucide.bookmark, label: 'Saved messages'.t,
                    onPress: () => push<void>(context, (_) => SavedSources(network: helper, team: ws))),
            for (final p in spacePacks(app))
              WorkspaceQuickRow(icon: p.icon, label: p.name, onPress: () {
                final allowed = PluginRegistry.instance.authorize(p, AppStore(app));
                push<void>(context, (_) => SpacesPage(plugin: p, authorized: allowed));
              }),
            ...plugins,
            if (_error != null)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
                child: Text(_error!, style: pageText(t, t.fontSize('xs'), color: t.danger)),
              ),
            CircleDropZone(
              key: const ValueKey('workspace-drop-top'),
              halves: false,
              takes: (d) => d is CircleSpaceDrag && d.grouping == ws.key,
              onDrop: (d, {required after}) {
                final seed = (d as CircleSpaceDrag).seed;
                final index = core.threadIndex([for (final g in drawn) g.id], '');
                arrange.move(seed, '', before: core.workspaceMoveBefore(index == null ? const [] : drawn[index].channels, seed));
              },
              child: SizedBox(height: t.space(1)),
            ),
            // One heading per section, including the ungrouped channels. A
            // category folds both kinds of channel and keeps active rows visible.
            for (final g in drawn.isEmpty ? const [noChannelGroup] : drawn) ...[
              if (g.id.isEmpty)
                _Heading(
                  key: const ValueKey('workspace-heading-channels'),
                  name: 'Channels'.t,
                  folded: folding.isFolded('category:'),
                  onFold: () => folding.toggle('category:'),
                  onAdd: _w.offers(WorkspaceFeature.newChannel) ? () => askNewChannel(context, _n, ws.id) : null,
                  addLabel: 'New channel'.t,
                  onMenu: () => arrange.listMenu(context),
                )
              else
                arrange.heading(context, g, folded: folding.isFolded('category:${g.id}'), onFold: () => folding.toggle('category:${g.id}')),
              for (final id in g.channels)
                if (arranged[id] case final c?)
                  ..._textRows(context, arrange, g, c, threads[id] ?? const [], selected, folded: folding.isFolded('category:${g.id}'))
                else if (voice[id] case final v?)
                  if (!folding.isFolded('category:${g.id}') || v.people.isNotEmpty || discordCallIn(ws.id, id) != null)
                    _voiceRow(context, ws, arrange, g, v),
            ],
            if (channelCount == 0 && !_read)
              BonedList(label: 'Loading', count: 8, row: (context, i) => WorkspaceChatTile(network: _n.id, icon: Lucide.hash, name: boneWords(12, i), onPress: () {}))
            else if (_error == null && channelCount == 0 && !folding.isFolded('category:'))
              Padding(
                padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2)),
                child: Text(_w.offers(WorkspaceFeature.browse) ? 'Not in any channels yet. Browse them to join one.'.t : 'No channels you can read here.'.t, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
              ),
            if (_w.offers(WorkspaceFeature.dms)) ...[
            _Heading(
              key: const ValueKey('workspace-heading-dms'),
              name: 'Direct messages'.t,
              folded: folding.isFolded('dms'),
              onFold: () => folding.toggle('dms'),
              onAdd: () => openWorkspacePage(context, WorkspaceMembersPage(network: _n, workspace: ws.id, toWrite: true), 'people:${ws.key}'),
              addLabel: 'New message'.t,
            ),
            if (!folding.isFolded('dms') && !_read && dms.isEmpty)
              BonedList(label: 'Loading your conversations…', count: 4, row: (context, i) => WorkspaceChatTile(
                network: _n.id, name: boneWords(13, i), line: boneWords(26, i), onPress: () {},
                face: Avatar(people: [Person(address: '', name: boneWords(8, i))], size: t.lenOf('1.875rem'), presence: false),
              )),
              for (final c in dms)
                Unfold(key: ValueKey('workspace-fold-${c.id}'), from: Alignment.topCenter, rise: 0, child: folding.isFolded('dms') ? null : WorkspaceChatTile(
                  key: ValueKey('workspace-chat-${c.id}'),
                  network: _n.id,
                  chatId: c.id,
                  typing: SidebarTyping.workspace(_n, c.id),
                  face: Builder(builder: (context) {
                    final n = _n;
                    if (!c.group && c.avatar == null && n is AccountHelper) n.requestChatFace(c.id);
                    return Avatar(people: [Person(address: '${n.id}:${c.id}', name: c.title, photo: c.avatar)], size: t.lenOf('1.875rem'), presence: false);
                  }),
                  name: c.title,
                  line: c.snippet,
                  unread: c.unread,
                  mentions: c.unread,
                  muted: c.muted,
                  selected: selected(c.id),
                  onPress: () => openWorkspaceChat(context, _n, c.id, title: c.title),
                )),
            ],
          ],
        )),
    );
  }
}

/// One of the workspace's channels as listed.
typedef _Chan = ({String id, String name, bool private, int unread, int mentions, bool muted, WorkspaceChannel? ch});

/// The workspace's list as worked out from what its network says: its channels but for the threads under them, those
/// threads by their channel, its voice channels, where each stands, and its direct messages.
typedef _Listed = ({Map<String, _Chan> arranged, Map<String, List<_Chan>> threads, Map<String, DiscordVoiceChannel> voice, _Arrangement arrange, List<InboxChat> dms});

extension on _WorkspaceScreenState {
  Iterable<Widget> _textRows(BuildContext context, _Arrangement arrange, ChannelGroup g, _Chan c, List<_Chan> threads, bool Function(String) selected, {required bool folded}) sync* {
    core.WorkspaceFoldRow row(_Chan item) => (unread: item.unread, muted: item.muted, selected: selected(item.id));
    final group = core.workspaceFold(folded: folded, parent: row(c), rows: threads.map(row).toList());
    final children = [for (final i in group.children) threads[i]];
    yield Unfold(
      key: ValueKey('workspace-fold-${c.id}'),
      from: Alignment.topCenter,
      rise: 0,
      child: !group.shown ? null : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: _shownRows(context, arrange, g, c, children, selected).toList()),
    );
  }

  Iterable<Widget> _shownRows(BuildContext context, _Arrangement arrange, ChannelGroup g, _Chan c, List<_Chan> children, bool Function(String) selected) sync* {
    yield arrange.row(g, c.id, WorkspaceChatTile(
      key: ValueKey('workspace-chat-${c.id}'),
      typing: SidebarTyping.workspace(_n, c.id),
      network: _n.id,
      chatId: c.id,
      icon: arrange.icons[c.id],
      name: c.name,
      line: c.ch?.thread == true && c.ch!.parentName.isNotEmpty ? '#${c.ch!.parentName}' : '',
      unread: c.unread,
      mentions: c.mentions,
      muted: c.muted,
      selected: selected(c.id),
      onPress: () => openWorkspaceChat(context, _n, c.id, title: c.ch?.thread == true ? c.name : '#${c.name}'),
      onMenu: () => showWorkspaceChannelMenu(context, _n, c.id, more: [arrange.moveChoice(context, c.id)]),
    ));
    for (final (i, th) in children.indexed) {
      yield SidebarThread(
        key: ValueKey('workspace-chat-${th.id}'),
        workspace: true,
        title: th.name,
        label: [th.name, if (th.unread > 0) '${th.unread} unread', if (th.mentions > 0) '${th.mentions} mentions'].join(', '),
        first: i == 0,
        last: i == children.length - 1,
        unread: th.unread > 0,
        muted: th.muted,
        selected: selected(th.id),
        trailing: _badge(context, th.unread, th.mentions, th.muted),
        onPress: () => openWorkspaceChat(context, _n, th.id, title: th.name),
        onMenu: () => showWorkspaceChannelMenu(context, _n, th.id),
      );
    }
  }

  Widget _voiceRow(BuildContext context, InboxWorkspace ws, _Arrangement arrange, ChannelGroup g, DiscordVoiceChannel c) {
    final session = discordCallIn(ws.id, c.id);
    void open() => joinDiscordVoice(context, _voiceHelper!, ws.id, c);
    void menu() => showChoices(context, title: c.name, choices: [
      if (core.workspaceStream(c.stage, c.canConnect)) discordGoLiveChoice(context, ws.id, c.id),
      arrange.moveChoice(context, c.id),
    ]);
    return arrange.row(g, c.id, Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTap: menu,
        onLongPress: menu,
        child: DiscordVoiceTile(channel: c, here: session != null, onPress: open),
      ),
      Unfold(from: Alignment.topCenter, child: c.people.isEmpty ? null : DiscordVoicePeople(channel: c, helper: _voiceHelper!, session: session, onPress: open)),
    ]));
  }
}

/// Channels drag within the same workspace, including across media types.
class _Arrangement {
  _Arrangement({required this.items, required this.workspace, required this.network, required this.layouts, required this.drawn, required this.names, required this.icons});
  final String workspace;
  final String network;
  final WorkspaceLayouts layouts;
  final List<ChannelGroup> drawn;

  /// The channels as the service places them, which [drawn] is arranged from.
  final List<PlacedChannel> items;
  final Map<String, String> names;
  final Map<String, LucideIcon> icons;

  WorkspaceLayout get _layout => layouts.layoutOf(workspace);

  /// What a group is called here: none ('') is "No category" in Discord, "No section" in Slack.
  String nameOf(ChannelGroup g) => g.id.isEmpty ? (network == 'discord' ? 'No category'.t : 'No section'.t) : g.name;

  void move(String id, String group, {String? before}) {
    _layout.move(drawn, id, group, before: before);
    layouts.save(workspace);
  }

  void moveGroup(String group, int index) {
    _layout.moveGroup(drawn, group, index);
    layouts.save(workspace);
  }

  /// Channel [id]'s row in group [g] of the workspace ([child]), dragged and dropped on with a mouse.
  Widget row(ChannelGroup g, String id, Widget child) => CircleDraggable(
        data: CircleSpaceDrag(id, workspace),
        label: names[id] ?? id,
        child: CircleDropZone(
          takes: (d) => d is CircleSpaceDrag && d.grouping == workspace && d.seed != id,
          onDrop: (d, {required after}) {
            final moved = (d as CircleSpaceDrag).seed;
            final target = core.threadIndex(g.channels, id);
            move(moved, g.id, before: core.circleSpaceDrop(rows: g.channels, source: moved, target: target, after: after));
          },
          child: child,
        ),
      );

  /// Group [g]'s heading in the workspace: dragged with a mouse it moves the group; a channel dropped on it goes in
  /// at its top; a group dropped on it goes above or below it.
  Widget heading(BuildContext context, ChannelGroup g, {required bool folded, required VoidCallback onFold}) => CircleDraggable(
        data: CircleGroupingDrag(g.id),
        label: nameOf(g),
        child: CircleDropZone(
          takes: (d) => (d is CircleSpaceDrag && d.grouping == workspace) || (d is CircleGroupingDrag && d.name != g.id),
          afterFor: (d, lower) => d is CircleSpaceDrag || lower,
          onDrop: (d, {required after}) {
            switch (d) {
              case CircleSpaceDrag():
                move(d.seed, g.id, before: core.workspaceMoveBefore(g.channels, d.seed));
              case CircleGroupingDrag():
                final at = core.circleGroupDrop(groups: [for (final x in drawn) x.id], source: d.name, target: g.id, after: after);
                if (at != null) moveGroup(d.name, at);
            }
          },
          child: _Heading(
            key: ValueKey('workspace-category-${g.id}'),
            name: nameOf(g),
            folded: folded,
            onFold: onFold,
            onMenu: () => groupMenu(context, g),
          ),
        ),
      );

  /// Move to: the groups it may go into, and a new section for it.
  Choice moveChoice(BuildContext context, String id) => Choice('Move to…'.t, Lucide.folderInput, () {
        final targets = core.workspaceMoves(drawn, id);
        final groups = [for (final i in targets.groups) drawn[i]];
        showChoices(context, title: 'Move {name} to'.tf({'name': names[id] ?? id}), choices: [
          for (final g in groups)
            Choice(nameOf(g), g.own ? Lucide.folder : Lucide.listTree, () => move(id, g.id)),
          if (targets.ungrouped) Choice(nameOf(noChannelGroup), Lucide.listTree, () => move(id, '')),
          Choice('New section…'.t, Lucide.plus, () => newSection(context, then: (g) => move(id, g))),
        ]);
      });

  /// Makes a section of the person's own, then [then] with its id.
  void newSection(BuildContext context, {void Function(String group)? then}) => askCircleWords(context, title: 'New section'.t, hint: 'Its name'.t, then: (name) {
        if (name.trim().isEmpty) return;
        final id = _layout.addGroup(drawn, name.trim());
        layouts.save(workspace);
        then?.call(id);
      });

  void groupMenu(BuildContext context, ChannelGroup g) => showChoices(context, title: nameOf(g), choices: [
        if (g.own) Choice('Rename'.t, Lucide.pencil, () => askCircleWords(context, title: 'Rename {name}'.tf({'name': g.name}), initial: g.name, then: (name) {
              if (name.trim().isEmpty) return;
              _layout.renameGroup(g.id, name.trim());
              layouts.save(workspace);
            })),
        if (g.own) Choice('Remove section'.t, Lucide.trash2, () {
          _layout.removeGroup(g.id);
          layouts.save(workspace);
        }, danger: true),
        ...listChoices(context),
      ]);

  /// The list's own choices: arrange it, a new section, back to the service's order.
  List<Choice> listChoices(BuildContext context) => [
        Choice('Arrange channels'.t, Lucide.gripVertical, () => openPage(context)),
        Choice('New section'.t, Lucide.plus, () => newSection(context)),
        if (!_layout.isEmpty)
          Choice(network == 'discord' ? 'Use Discord\'s order'.t : 'Use Slack\'s order'.t, Lucide.rotateCcw, () {
            _layout.reset();
            layouts.save(workspace);
          }),
      ];

  void listMenu(BuildContext context) => showChoices(context, title: 'Channels'.t, choices: listChoices(context));

  void openPage(BuildContext context) => push<void>(context, (_) => ArrangeChannelsScreen(workspace: workspace, network: network, layouts: layouts, items: items, names: names, icons: icons, nameOf: nameOf));
}

/// The banner behind the workspace's header: its colour, washed, set in from the edges as a circle's is.
class _WorkspaceBanner extends StatelessWidget {
  const _WorkspaceBanner({required this.network});
  final String network;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hue = workspaceInk(t, network);
    return Padding(
      key: const ValueKey('workspace-banner'),
      padding: EdgeInsets.all(t.space(2)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(t.radius('lg')),
        child: GradientFill(LinearGradient(begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd, colors: [hue.withValues(alpha: 0.42), hue.withValues(alpha: 0.1)])),
      ),
    );
  }
}

/// A heading of the workspace's list: a press folds what is under it; a + makes something new there.
class _Heading extends StatelessWidget {
  const _Heading({super.key, required this.name, required this.folded, required this.onFold, this.onAdd, this.addLabel = '', this.onMenu});
  final String name;

  /// Its menu, from the mouse's other button or a held press.
  final VoidCallback? onMenu;

  final bool folded;
  final VoidCallback onFold;
  final VoidCallback? onAdd;
  final String addLabel;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final row = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(2), t.space(2), t.space(2), t.space(1)),
      child: Row(children: [
        Expanded(
          child: GlacierPressable(
            onPressed: onFold,
            onLongPress: onMenu,
            semanticLabel: '$name, ${folded ? 'folded' : 'open'}',
            builder: (context, state) => Container(
              decoration: BoxDecoration(
                color: state.pressed ? t.color('glacier-hover') : null,
                borderRadius: BorderRadius.circular(t.radius('sm')),
              ),
              padding: EdgeInsets.symmetric(horizontal: t.spaceTree ? 13 : t.space(2), vertical: t.space(1)),
              child: Row(children: [
                Expanded(child: Text(name.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: t.spaceTree ? t.sectionLabel : pageText(t, t.fontSize('xs'), weight: 'bold', color: t.color('app-ink-3'), tracking: 0.6))),
                SizedBox(width: t.space(1)),
                SizedBox.square(
                  dimension: 14,
                  child: !t.spaceTree || folded || state.hovered || state.focused
                      ? FoldMark(folded: folded, size: 14, color: t.color('app-ink-3'))
                      : null,
                ),
              ]),
            ),
          ),
        ),
        if (onAdd != null) ...[
          const SizedBox(width: 4),
          IconTap(icon: Lucide.plus, label: addLabel, size: 16, box: t.spaceTree && !t.touchLayout ? 27 : null, onPressed: onAdd!),
        ],
      ]),
    );
    return onMenu == null ? row : GestureDetector(behavior: HitTestBehavior.translucent, onSecondaryTap: onMenu, child: row);
  }
}

/// One of the rows at the list's top: Search, Browse channels, People.
class WorkspaceQuickRow extends StatelessWidget {
  const WorkspaceQuickRow({super.key, required this.icon, required this.label, required this.onPress});
  final LucideIcon icon;
  final String label;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GlacierPressable(
      onPressed: onPress,
      semanticLabel: label,
      builder: (context, state) => Container(
        margin: EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
        padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
        decoration: BoxDecoration(color: state.pressed ? t.color('app-paper-2') : null, borderRadius: BorderRadius.circular(t.radius('md'))),
        child: Row(children: [
          AppIcon(icon, size: 18, color: t.color('app-ink-2')),
          SizedBox(width: t.space(3)),
          Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'medium', color: t.color('app-ink-2')))),
        ]),
      ),
    );
  }
}

Widget? _badge(BuildContext context, int unread, int mentions, bool muted) {
  if (muted || unread == 0) return null;
  final t = context.tokens;
  if (t.spaceTree) return UnreadBadge(count: mentions > 0 ? mentions : unread, mentioned: mentions > 0, compact: true, color: t.color('app-graphite-count'));
  return UnreadBadge(count: mentions > 0 ? mentions : null, mentioned: mentions > 0, color: mentions > 0 ? t.danger : t.color('app-accent'), ink: mentions > 0 ? const Color(0xFFFFFFFF) : t.color('app-on-accent'));
}

/// A channel's or a direct message's row: its mark (# or a lock, or the person's face), its name (bold while unread),
/// a line under it for a direct message, then its count.
class WorkspaceChatTile extends StatelessWidget {
  const WorkspaceChatTile({super.key, this.network = 'slack', this.chatId, this.icon, this.face, this.typing, required this.name, this.line = '', this.unread = 0, this.mentions = 0, this.muted = false, this.selected = false, required this.onPress, this.onMenu});
  final String? chatId;
  /// The network it is of, whose colour its mark takes.
  final String network;
  final LucideIcon? icon;
  final Widget? face;
  final Widget? typing;
  final String name;
  final String line;
  final int unread;
  final int mentions;
  final bool muted;
  final bool selected;
  final VoidCallback? onPress, onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (!muted && chatId != null) ChatMapWarmup.instance.inboxInView(network, chatId!);
    final bold = (unread > 0 && !muted) || selected;
    final ink = t.color(bold ? 'app-ink' : (muted ? 'app-ink-3' : 'app-ink-2'));
    final mark = t.lenOf(t.spaceTree ? (face == null ? '1.0625rem' : '1.5rem') : '1.875rem');
    final label = pageText(t, t.spaceTree ? t.treeLabel.fontSize! : t.fontSize('md'), weight: bold ? 'semibold' : 'medium', color: ink);
    final row = GlacierPressable(
      onPressed: onPress,
      onLongPress: onMenu,
      semanticLabel: [name, if (unread > 0) '$unread unread', if (mentions > 0) '$mentions mentions'].join(', '),
      builder: (context, state) => Padding(
        padding: t.spaceTree ? t.treeRowMargin : EdgeInsets.symmetric(horizontal: t.space(2), vertical: 1),
        child: TravelMark(on: selected, color: t.spaceTree ? t.selection : t.color('app-paper-3'), radius: t.radius('md'), child: Container(
        constraints: t.spaceTree ? BoxConstraints(minHeight: t.treeRowHeight - t.treeRowMargin.vertical) : null,
        padding: t.spaceTree ? t.treeRowPadding : EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1) + 3),
        decoration: BoxDecoration(
          color: !selected && state.pressed ? t.color('app-paper-2') : null,
          borderRadius: BorderRadius.circular(t.radius('md')),
        ),
        child: Row(children: [
          SizedBox.square(
            dimension: mark,
            child: face ?? (t.spaceTree
                ? AppIcon(icon ?? Lucide.hash, size: mark, color: t.color(selected ? 'app-ink' : 'app-ink-3'), wash: false)
                : DecoratedBox(
                  decoration: BoxDecoration(color: workspaceInk(t, network).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(t.radius('md'))),
                  child: Center(child: AppIcon(icon ?? Lucide.hash, size: mark * 0.5, color: workspaceInk(t, network), wash: false)),
                )),
          ),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (face == null) SpaceLabel(name, style: label)
              else Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: label),
              if (line.isNotEmpty) Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color(unread > 0 ? 'app-ink-2' : 'app-ink-3'))),
            ]),
          ),
          ?typing,
          if (_badge(context, unread, mentions, muted) case final badge?) ...[
            SizedBox(width: t.space(2)),
            badge,
          ],
        ]),
      ))),
    );
    final tile = face == null ? SidebarSpaceRow(child: row) : row;
    return onMenu == null ? tile : GestureDetector(behavior: HitTestBehavior.translucent, onSecondaryTap: onMenu, child: tile);
  }
}

/// The workspace's own menu, from its name or its face on the rail: its pages, a new channel, its address, plugins'
/// lines (Slots.workspaceMenu), another workspace, and signing this one out.
/// [folders]: asked for on the rail, what moves it into a folder there or out of one.
/// [arrange]: asked for from the workspace's own page, what opens Arrange channels.
void showWorkspaceMenu(BuildContext context, InboxNetwork n, InboxWorkspace ws, {List<Choice> folders = const [], VoidCallback? arrange}) {
  final w = workspacesOf(n);
  if (w == null) return;
  final app = AppState.of(context);
  final place = WorkspacePlace(network: n.id, workspace: ws.id, name: ws.name, url: ws.url, me: ws.me);
  final reg = PluginRegistry.instance;
  final shell = AppShell.maybeOf(context);
  final actions = core.workspaceActions(
    provider: n is AccountHelper ? n.id : null, threads: n is AccountHelper && n.conversationV2,
    allowsHide: w.offers(WorkspaceFeature.chooseSynced), hidden: w.hidden(ws.id), url: ws.url,
  );
  showChoices(context, title: ws.name, choices: [
    if (n is AccountHelper && actions.read)
      Choice('Mark all as read', Lucide.checkCheck, () => n.markWorkspaceRead(ws.id)),
    ?dashboardChoice(context, TldrScope.workspace(n, ws)),
    if (w.offers(WorkspaceFeature.browse)) Choice('Browse channels', Lucide.hash, () => openWorkspacePage(context, WorkspaceChannelsPage(network: n, workspace: ws.id), 'channels:${ws.key}')),
    if (w.offers(WorkspaceFeature.newChannel)) Choice('New channel', Lucide.plus, () => askNewChannel(context, n, ws.id)),
    if (w.offers(WorkspaceFeature.people)) Choice('People', Lucide.users, () => openWorkspacePage(context, WorkspaceMembersPage(network: n, workspace: ws.id), 'people:${ws.key}')),
    if (n is AccountHelper && actions.directory)
      Choice('Threads & forums', Lucide.messageSquare, ()=>openWorkspacePage(context,DiscordThreadDirectory(network:n,team:ws),'directory:${ws.key}')),
    if (w.offers(WorkspaceFeature.search)) Choice('Search', Lucide.search, () => openWorkspacePage(context, WorkspaceSearchPage(network: n, workspace: ws.id), 'search:${ws.key}')),
    if (arrange != null) Choice('Arrange channels', Lucide.gripVertical, arrange),
    if (w.offers(WorkspaceFeature.emoji)) Choice('Custom emoji', LucideMore.smile, () => openWorkspacePage(context, WorkspaceEmojiPage(network: n, workspace: ws.id), 'emoji:${ws.key}')),
    ...folders,
    if (actions.address) Choice('Open in the browser', Lucide.externalLink, () => Sms.instance.openLink(ws.url)),
    if (actions.address) Choice('Copy its address', Lucide.link, () => copyText(context, ws.url, 'Address copied')),
    for (final b in reg.actionsIn(Slots.workspaceMenu, place, AppStore(app)))
      Choice(b.action.label, b.action.icon, () => b.action.run(WorkspacePluginHost(reg, b.plugin, context)), danger: b.action.danger),
    // Off the rail and nothing else, where the network's settings list its workspaces to bring it back from
    // (workspacesSyncSection, lib/ui/inbox/inbox_ui.dart): Discord's servers, not Slack's (GMFB-171).
    if (actions.hide)
      Choice('Hide server', Lucide.eyeOff, () {
        w.setHidden(ws.id, true);
        toast(context, '{name} is hidden. Show it again in {network}\'s settings.'.tf({'name': ws.name, 'network': n.name}),
            action: GlacierToastAction(label: 'Undo'.t, onPress: () => w.setHidden(ws.id, false)));
        shell?.closeWorkspace(ws.key);
      }),
    if (w.offers(WorkspaceFeature.signInEach)) ...[
      Choice('Add another workspace', LucideMore.circlePlus, () => unawaited(openInboxSignIn(context, n))),
      Choice('Sign out of ${ws.name}', Lucide.logOut, () async {
        try {
          await w.removeWorkspace(ws.id);
          shell?.closeWorkspace(ws.key);
        } catch (e) {
          if (context.mounted) toast(context, '$e', tone: GlacierToastTone.danger);
        }
      }, danger: true),
    ],
  ]);
}
