/// A workspace's pages beside its list (lib/ui/workspace/workspace_screen.dart; lib/inbox/workspaces.dart): every
/// channel to browse and join, a new one, its people and each one's profile, search across it, a channel's pins and
/// members, its own emoji; and what a workspace's chat has over the network's chat page: its topic, who is in it, its
/// pins, Join where this account is not in it, who is typing, and plugins' buttons and lines (Slots.workspaceHeader,
/// Slots.workspaceAboveComposer, Slots.workspaceMessage).
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../look/interaction_motion.dart';
import '../../kit/graphite.dart';
import '../common/boned.dart';
import '../chat/skeleton.dart' show SkeletonPicture;
import '../../kit/picture_decode.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../chat/typing.dart' show typingWords;
import '../../analytics/analytics.dart' show UsagePage;
import '../../kit/semantic_colors.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/inbox.dart';
import '../../inbox/workspaces.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../plugins/plugin.dart';
import '../../plugins/registry.dart';
import '../../sms.dart' show Person, Sms;
import '../circles/new_circle.dart' show askCircleWords;
import '../common/common.dart';
import '../shell/shell.dart';
import 'workspace_screen.dart';
import 'workspace_tools.dart' show matchWorkspaceSource, sourceChoices;
import '../../plugins/workspace_access.dart';
import '../inbox/inbox_ui.dart' show InboxChatScreen;

part 'discord_thread_actions.dart';

/// Copies [text] and says [said].
Future<void> copyText(BuildContext context, String text, String said) => copyWithFeedback(context, text, said);

/// Opens one of a workspace's pages in the pane beside the list, or over it on a phone.
void openWorkspacePage(BuildContext context, Widget page, String key) {
  final shell = AppShell.maybeOf(context);
  if (shell != null) {
    shell.show(page, showing: 'workspace:$key');
  } else {
    push<void>(context, (_) => page);
  }
}

/// Asks for a new channel's name (Slack's rules: lower case, no spaces, 80 at most), makes it, and opens it.
void askNewChannel(BuildContext context, InboxNetwork n, String workspace, {bool private = false}) {
  final w = workspacesOf(n);
  if (w == null) return;
  askCircleWords(context, title: private ? 'New private channel'.t : 'New channel'.t, then: (words) async {
    final name = slackChannelName(words);
    if (name.isEmpty) return;
    try {
      final id = await w.createChannel(workspace, name, private: private);
      if (context.mounted) openWorkspaceChat(context, n, id, title: '#$name');
    } catch (e) {
      if (context.mounted) toast(context, 'Couldn\'t make #$name: ${plainError(e)}', tone: GlacierToastTone.danger);
    }
  });
}

/// [words] as Slack takes a channel's name: lower case, words joined by dashes, nothing but letters, digits, - and _.
String slackChannelName(String words) => core.workspaceChannelName(words);

core.LinkedChannel linkedWorkspaceChannel(WorkspaceChannel c) => (
  chat: c.chatId, name: c.name, topic: c.topic, purpose: c.purpose, private: c.private,
  archived: c.archived, member: c.member, members: c.members, unread: c.unread, mentions: c.mentions,
  at: c.last?.millisecondsSinceEpoch, category: c.category, categoryId: c.categoryId,
  categoryPosition: c.categoryPosition, position: c.position, canSend: c.canSend,
  canStartThread: c.canStartThread, canStartPrivateThread: c.canStartPrivateThread,
  canBrowseThreads: c.canBrowseThreads, slowmode: c.slowmode, nsfw: c.nsfw, announce: c.announce,
  muted: c.muted, thread: c.thread, parent: c.parent, parentName: c.parentName,
);

/// A channel's menu, from its row or its name: its details, members and pins, its topic and purpose, leaving it.
/// [more]: the list's own lines for it (Move to, lib/ui/workspace/workspace_screen.dart).
void showWorkspaceChannelMenu(BuildContext context, InboxNetwork n, String chatId, {Offset? anchor, List<Choice> more = const []}) {
  final w = workspacesOf(n);
  final ch = w?.channelOf(chatId);
  if (w == null || ch == null) return;
  final ws = w.workspaceOf(chatId);
  final actions = core.workspaceMenu(
    network: n.id, channel: linkedWorkspaceChannel(ch),
    features: [for (final feature in WorkspaceFeature.values) if (w.offers(feature)) feature.name],
    threads: n is AccountHelper && n.discordThreadActions, connected: ws?.connected ?? false,
  );
  showChoices(context, anchor: anchor, title: '#${ch.name}', choices: [
    if (n is AccountHelper && actions.contains('read'))
      Choice('Mark as read', Lucide.checkCheck, () => n.markSlackChatRead(chatId)),
    if (n is AccountHelper) ...[
      if (actions.contains('thread') && n.canStartThread(chatId))
        Choice('Start thread', Lucide.messageSquare, () => _askDiscordThread(context, n, chatId)),
      if (actions.contains('privateThread') && n.canStartThread(chatId, private: true))
        Choice('Start private thread', Lucide.lock, () => _askDiscordThread(context, n, chatId, private: true)),
      if (actions.contains('archives'))
        Choice('Archived threads', Lucide.archive, () => openWorkspacePage(context,
          DiscordArchivePage(network: n, parent: chatId, title: ch.name, includePrivate: !ch.announce), 'archives:$chatId')),
    ],
    if (actions.contains('people')) Choice('Members', Lucide.users, () => openWorkspacePage(context, WorkspaceMembersPage(network: n, workspace: ws?.id ?? '', channel: chatId), 'members:$chatId')),
    if (actions.contains('pins')) Choice('Pinned messages', Lucide.pin, () => openWorkspacePage(context, WorkspacePinsPage(network: n, chatId: chatId), 'pins:$chatId')),
    if (actions.contains('topic')) Choice('Change the topic', Lucide.pencil, () => askCircleWords(context, title: 'Topic of #${ch.name}', initial: ch.topic, hint: 'No topic', then: (topic) => w.setTopic(chatId, topic).catchError((Object e) {
          if (context.mounted) toast(context, plainError(e), tone: GlacierToastTone.danger);
        }))),
    if (actions.contains('purpose')) Choice('Change what it\'s for', Lucide.info, () => askCircleWords(context, title: 'What #${ch.name} is for', initial: ch.purpose, hint: 'Nothing said', then: (purpose) => w.setPurpose(chatId, purpose).catchError((Object e) {
          if (context.mounted) toast(context, plainError(e), tone: GlacierToastTone.danger);
        }))),
    // Discord's channels have no joining: a channel is the server's, there to read where it may be seen.
    ...more,
    if (ws != null && ws.url.isNotEmpty && n.id == 'discord') Choice('Open in Discord', Lucide.externalLink, () => Sms.instance.openLink('${ws.url}/${chatId.split(':').last}')),
    if (actions.contains('leave'))
      Choice('Leave #${ch.name}', Lucide.logOut, () async {
        try {
          await w.leave(chatId);
        } catch (e) {
          if (context.mounted) toast(context, plainError(e), tone: GlacierToastTone.danger);
        }
      }, danger: true)
    else if (actions.contains('join'))
      Choice('Join #${ch.name}', Lucide.doorOpen, () => _join(context, n, chatId)),
  ]);
}

Future<void> _join(BuildContext context, InboxNetwork n, String chatId) async {
  try {
    await workspacesOf(n)!.join(chatId);
  } catch (e) {
    if (context.mounted) toast(context, 'Couldn\'t join: ${plainError(e)}', tone: GlacierToastTone.danger);
  }
}

/// A page of a workspace's: its title, a search field where it has one, and its list.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.body, this.subtitle, this.field, this.actions = const []});
  final String title;
  final String? subtitle;
  final Widget? field;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final aside = context.findAncestorWidgetOfExactType<_WorkspaceAside>();
    if (aside != null) {
      return ColoredBox(
        color: t.color('app-graphite-aside'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: GhostPage.barOf(t), child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
            child: Row(children: [
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.textAt(t.lenOf('1rem'), weight: 'bold', color: t.color('app-ink')))),
              ...actions,
              IconTap(key: const ValueKey('workspace-aside-close'), icon: Lucide.x, label: 'Close', onPressed: aside.close, size: 17, box: 36),
            ]),
          )),
          Container(height: t.len('glacier-hairline'), color: t.color('app-rule')),
          if (field != null) Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 4), child: field),
          Expanded(child: body),
        ]),
      );
    }
    return GhostPage(
      title: title,
      subtitle: subtitle,
      actions: actions,
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (field != null) Padding(padding: EdgeInsets.fromLTRB(t.space(4), t.space(2), t.space(4), t.space(2)), child: field),
        Expanded(child: body),
      ]),
    );
  }
}

/// Words said in the middle of a page with nothing else on it.
class _Said extends StatelessWidget {
  const _Said(this.words, {this.danger = false});
  final String words;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(t.space(6)),
        child: Text(words, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: danger ? t.danger : t.color('app-ink-3'))),
      ),
    );
  }
}

// --- channels ------------------------------------------------------------------------------------------------------

/// Every channel of the workspace this account can find, joined or not, with how many are in each and what it is for:
/// a press opens one (a channel not joined opens to read, with Join over its box), Join from its row, and New channel.
class WorkspaceChannelsPage extends StatefulWidget implements UsagePage {
  const WorkspaceChannelsPage({super.key, required this.network, required this.workspace});
  final InboxNetwork network;
  final String workspace;

  @override
  String get usagePage => 'workspace/channels';

  @override
  State<WorkspaceChannelsPage> createState() => _WorkspaceChannelsPageState();
}

class _WorkspaceChannelsPageState extends State<WorkspaceChannelsPage> {
  final _query = TextEditingController();
  List<WorkspaceChannel>? _all;
  Object? _browseKey;
  Future<List<String>>? _browse;
  String? _error;
  bool _archived = false;
  final Set<String> _joining = {};

  InboxWorkspaces get _w => workspacesOf(widget.network)!;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
    unawaited(_list());
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _list() async {
    try {
      final all = await _w.channels(widget.workspace, all: true);
      if (mounted) setState(() => _all = all);
    } catch (e) {
      if (mounted) setState(() => _error = plainError(e));
    }
  }

  Future<void> _joinRow(WorkspaceChannel c) async {
    setState(() => _joining.add(c.chatId));
    await _join(context, widget.network, c.chatId);
    if (!mounted) return;
    setState(() => _joining.remove(c.chatId));
    unawaited(_list());
  }

  Widget _row(WorkspaceChannel c) {
    final t = context.tokens;
    final about = c.topic.isNotEmpty ? c.topic : c.purpose;
    return GlacierPressable(
      key: ValueKey('channels-row-${c.chatId}'),
      onPressed: () => openWorkspaceChat(context, widget.network, c.chatId, title: '#${c.name}'),
      semanticLabel: '#${c.name}, ${c.members} members${c.member ? ', joined' : ''}',
      builder: (context, state) => insetRow(t, state, vertical: t.space(2) + 2,
        child: Row(children: [
          AppIcon(c.private ? Lucide.lock : (c.archived ? Lucide.archive : Lucide.hash), size: 18, color: workspaceInk(t, widget.network.id)),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink'))),
              Text(
                [if (c.member) 'Joined'.t, if (c.archived) 'Archived'.t, '${c.members} ${c.members == 1 ? 'member' : 'members'}', if (about.isNotEmpty) about].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')),
              ),
            ]),
          ),
          if (!c.member && !c.archived) ...[
            SizedBox(width: t.space(2)),
            WorkspaceButton(
              key: ValueKey('channels-join-${c.chatId}'),
              small: true,
              
              onPressed: _joining.contains(c.chatId) ? null : () => _joinRow(c),
              child: Text(_joining.contains(c.chatId) ? 'Joining…'.t : 'Join'.t),
            ),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final q = core.panelChannelQuery(_query.text);
    final all = _all;
    final key = (all, q, _archived);
    if (all != null && _browseKey != key) {
      _browseKey = key;
      _browse = core.workspaceBrowse(channels: all.map(linkedWorkspaceChannel).toList(), query: q, archived: _archived);
    }
    return _Page(
      title: 'Channels'.t,
      subtitle: all == null ? null : '${core.workspaceOpenCount([for (final c in all) c.archived])} channels',
      actions: [
        IconTap(key: const ValueKey('channels-archived'), icon: Lucide.archive, label: _archived ? 'Hide archived channels'.t : 'Show archived channels'.t, color: _archived ? t.color('app-accent') : null, onPressed: () => setState(() => _archived = !_archived)),
        IconTap(key: const ValueKey('channels-new'), icon: Lucide.plus, label: 'New channel'.t, onPressed: () => showChoices(context, title: 'New channel'.t, choices: [
              Choice('Public channel', Lucide.hash, () => askNewChannel(context, widget.network, widget.workspace)),
              Choice('Private channel', Lucide.lock, () => askNewChannel(context, widget.network, widget.workspace, private: true)),
            ])),
      ],
      field: GlacierInput(key: const ValueKey('channels-search'), controller: _query, placeholder: 'Find a channel'.t, ariaLabel: 'Find a channel', size: GlacierFieldSize.md),
      body: _error != null && all == null
          ? _Said(_error!, danger: true)
          : all == null
              ? BonedList(label: 'Loading', count: 14, fill: true, row: (context, i) => _row(WorkspaceChannel(chatId: 'bone-$i', name: boneWords(12, i), purpose: boneWords(26, i + 3), members: 10 + i, member: i % 3 != 2)))
              : FutureBuilder<List<String>>(future: _browse, builder: (context, result) {
                if (!result.hasData) return const SizedBox.shrink();
                final byId = {for (final c in all) c.chatId: c};
                final shown = [for (final id in result.data!) ?byId[id]];
                return shown.isEmpty
                  ? _Said(q.isEmpty ? 'No channels'.t : 'No channel has "$q" in it')
                  : ListView.builder(
                      padding: EdgeInsets.only(bottom: t.space(6) + MediaQuery.paddingOf(context).bottom),
                      itemCount: shown.length,
                      itemBuilder: (context, i) => _row(shown[i]),
                    );
              }),
    );
  }
}

// --- people --------------------------------------------------------------------------------------------------------

/// A workspace's people, or a channel's ([channel]): found by name as they are typed, each with whether they are on
/// now and what they say they are doing; a press opens their profile, or ([toWrite]) a direct message with them.
class WorkspaceMembersPage extends StatefulWidget implements UsagePage {
  const WorkspaceMembersPage({super.key, required this.network, required this.workspace, this.channel, this.toWrite = false});
  final InboxNetwork network;
  final String workspace;
  final String? channel;
  final bool toWrite;

  @override
  String get usagePage => channel == null ? 'workspace/people' : 'workspace/channel/members';

  @override
  State<WorkspaceMembersPage> createState() => _WorkspaceMembersPageState();
}

class _WorkspaceMembersPageState extends State<WorkspaceMembersPage> {
  final _query = TextEditingController();
  List<WorkspaceMember>? _people;
  String _next = '';
  String? _error;
  Timer? _typing;
  int _asked = 0;

  InboxWorkspaces get _w => workspacesOf(widget.network)!;

  // The network, and with it the word of who is on, where it tells of that apart
  // (AccountHelper.memberPresenceChanges): made once, not at each build.
  late Listenable _told = _tellers();
  Listenable _tellers() {
    final n = widget.network;
    return n is AccountHelper ? Listenable.merge([n, n.memberPresenceChanges]) : n;
  }

  @override
  void initState() {
    super.initState();
    _query.addListener(_typed);
    unawaited(_find());
  }

  @override
  void didUpdateWidget(WorkspaceMembersPage old) {
    super.didUpdateWidget(old);
    if (!identical(old.network, widget.network)) _told = _tellers();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _query.dispose();
    super.dispose();
  }

  bool _loadingMore = false;
  String _lastQuery = '';

  void _typed() {
    final q = core.screenForm(text: _query.text, busy: false, allowEmpty: true)!;
    if (q == _lastQuery) return;
    _lastQuery = q;
    final delay = core.panelPeopleDelay(widget.channel != null);
    if (delay == null) {
      setState(() {});
      return;
    }
    // Invalidate the previous query immediately, including during debounce.
    _asked++;
    setState(() {
      _error = null;
      _people = null;
    });
    _typing?.cancel();
    _typing = Timer(Duration(milliseconds: delay), () => unawaited(_find()));
  }

  Future<void> _find({bool more = false}) async {
    if (more && _loadingMore) return;
    final ask = ++_asked;
    if (more) setState(() => _loadingMore = true);
    final List<WorkspaceMember> added;
    try {
      if (widget.channel != null) {
        final page = await _w.channelMembers(widget.channel!, cursor: more ? _next : '');
        if (!mounted || ask != _asked) return;
        added = page.members;
        setState(() {
          _people = [...(more ? _people ?? const <WorkspaceMember>[] : const <WorkspaceMember>[]), ...page.members];
          _next = page.next;
        });
      } else {
        final list = await _w.members(widget.workspace, query: core.screenForm(text: _query.text, busy: false, allowEmpty: true)!);
        if (!mounted || ask != _asked) return;
        added = list;
        setState(() => _people = list);
      }
      final ids = core.screenWorkspacePresence([for (final p in added) (id: p.id, known: p.presence.isNotEmpty, bot: p.bot)]);
      if (ids.isNotEmpty) {
        unawaited(_w.presence(widget.workspace, ids).then((_) {
          if (mounted && ask == _asked) setState(() {});
        }, onError: (_) {}));
      }
    } catch (e) {
      if (mounted && ask == _asked) setState(() => _error = plainError(e));
    } finally {
      if (mounted && more && ask == _asked) setState(() => _loadingMore = false);
    }
  }

  Widget _memberBones({bool more = false}) => BonedList(
    label: 'Loading members…',
    count: more ? 3 : 16,
    fill: !more,
    row: (context, i) => WorkspacePersonRow._row(
      context,
      WorkspaceMember(id: 'bone-$i', name: boneWords(13, i), handle: boneWords(9, i), title: boneWords(10, i + 2)),
    ),
  );

  Future<void> _press(WorkspaceMember p) async {
    if (!widget.toWrite) {
      openWorkspacePage(context, WorkspaceProfilePage(network: widget.network, workspace: widget.workspace, member: p), 'profile:${p.id}');
      return;
    }
    await writeTo(context, widget.network, widget.workspace, p);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final source = _people ?? const <WorkspaceMember>[];
    final indexes = core.panelFilterPeople(
      channel: widget.channel != null, query: _query.text,
      people: [for (final p in source) (name: p.name, handle: p.handle)],
    );
    final people = [for (final i in indexes) source[i]];
    final ch = widget.channel == null ? null : _w.channelOf(widget.channel!);
    return ListenableBuilder(
      listenable: _told,
      builder: (context, _) => _Page(
        title: widget.toWrite ? 'New message'.t : (ch != null ? 'Members of #${ch.name}' : 'People'.t),
        subtitle: _people == null ? null : '${people.length}${_next.isNotEmpty ? '+' : ''} ${people.length == 1 ? 'person' : 'people'}',
        field: GlacierInput(key: const ValueKey('people-search'), controller: _query, placeholder: 'Find someone'.t, ariaLabel: 'Find someone', size: GlacierFieldSize.md),
        body: _error != null && _people == null
            ? _Said(_error!, danger: true)
            : _people == null
                ? _memberBones()
                : people.isEmpty
                    ? _Said('Nobody found'.t)
                    : ListView.builder(
                        padding: EdgeInsets.only(bottom: t.space(6) + MediaQuery.paddingOf(context).bottom),
                        itemCount: people.length + (_next.isNotEmpty ? 1 : 0),
                        itemBuilder: (context, i) {
                          if (i == people.length) {
                            if (_loadingMore) return _memberBones(more: true);
                            return Padding(
                              padding: EdgeInsets.all(t.space(3)),
                              child: Center(child: WorkspaceButton(key: const ValueKey('people-more'), small: true, onPressed: () => _find(more: true), child: Text('Show more'.t))),
                            );
                          }
                          final p = people[i];
                          final n = widget.network;
                          if (p.avatar == null && n is AccountHelper) n.requestFace(p.id, workspace: widget.workspace);
                          return WorkspacePersonRow(network: n, key: ValueKey('people-row-${p.id}'), member: p, presence: _w.memberPresence(p.id), onPress: () => _press(p),
                            onMenu: () => showChoices(context, title: p.name, choices: [
                              Choice('View profile', Lucide.userRound, () => openWorkspacePage(context,
                                  WorkspaceProfilePage(network: n, workspace: widget.workspace, member: p), 'profile:${p.id}')),
                              if (!p.bot) Choice('Message', Lucide.messageSquare, () => writeTo(context, n, widget.workspace, p)),
                              if (p.handle.isNotEmpty) copyChoice('Copy username', p.handle),
                              copyChoice('Copy name', p.name),
                            ]));
                        },
                      ),
      ),
    );
  }
}

/// Opens the direct message with [p], making it where there is none yet.
Future<void> writeTo(BuildContext context, InboxNetwork n, String workspace, WorkspaceMember p) async {
  try {
    final chat = await workspacesOf(n)!.directWith(workspace, p.id);
    if (!context.mounted) return;
    if (chat == null) {
      toast(context, 'Couldn\'t open a message with ${p.name}', tone: GlacierToastTone.danger);
      return;
    }
    openWorkspaceChat(context, n, chat, title: p.name);
  } catch (e) {
    if (context.mounted) toast(context, plainError(e), tone: GlacierToastTone.danger);
  }
}

/// Someone's row: their face with a dot while they are on, their name, username and what they say they are doing.
class WorkspacePersonRow extends StatelessWidget {
  const WorkspacePersonRow({super.key, this.network, required this.member, required this.onPress, this.onMenu, this.presence = ''});
  final VoidCallback? onMenu;
  final WorkspaceMember member;
  final InboxNetwork? network;
  final String presence;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) => _row(context, member, network: network, presence: presence, onPress: onPress, onMenu: onMenu);

  // The loading list uses the same layout without creating actionable rows.
  static Widget _row(BuildContext context, WorkspaceMember p, {InboxNetwork? network, String presence = '', VoidCallback? onPress, VoidCallback? onMenu}) {
    final t = context.tokens;
    final on = (presence.isNotEmpty ? presence : p.presence) == 'active';
    final status = [if (p.statusEmoji.isNotEmpty) slackEmoji(p.statusEmoji), if (p.statusText.isNotEmpty) p.statusText].join(' ');
    final under = [if (p.handle.isNotEmpty) '@${p.handle}', if (p.title.isNotEmpty) p.title, if (status.isNotEmpty) status].join(' · ');
    return GlacierPressable(
      onPressed: onPress,
      onLongPress: onMenu,
      semanticLabel: [p.name, if (on) 'active', if (under.isNotEmpty) under].join(', '),
      builder: (context, state) => insetRow(t, state, vertical: t.space(2),
        child: Row(children: [
          WorkspacePersonFace(network: network, member: p, size: t.graphite ? 28 : 36, active: on),
          SizedBox(width: t.space(3)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Flexible(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold', color: t.color('app-ink')))),
                if (p.bot) ...[SizedBox(width: t.space(1) + 2), _Tag('App'.t)],
                if (p.owner || p.admin) ...[SizedBox(width: t.space(1) + 2), _Tag(p.owner ? 'Owner'.t : 'Admin'.t)],
              ]),
              if (under.isNotEmpty) Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.words);
  final String words;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(color: t.color('app-paper-3'), borderRadius: BorderRadius.circular(4)),
      child: Text(words, style: pageText(t, t.fontSize('xs') - 1, weight: 'semibold', color: t.color('app-ink-2'))),
    );
  }
}

/// Someone's face, with a green dot at its corner while they are on.
class WorkspacePersonFace extends StatelessWidget {
  const WorkspacePersonFace({super.key, this.network, required this.member, required this.size, this.active = false});
  final WorkspaceMember member;
  final InboxNetwork? network;
  final double size;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dot = size * 0.3;
    return SizedBox.square(
      dimension: size,
      child: Stack(clipBehavior: Clip.none, children: [
        Avatar(people: [Person(address: '${network?.id ?? 'slack'}:${member.id}', name: member.name, photo: network?.faceOf(member.id) ?? member.avatar)], size: size, presence: false),
        if (active)
          PositionedDirectional(
            end: -1,
            bottom: -1,
            child: Container(width: dot, height: dot, decoration: BoxDecoration(color: t.online, shape: BoxShape.circle, border: Border.all(color: t.color('glacier-bg'), width: 2))),
          ),
      ]),
    );
  }
}

/// A few of Slack's own names for a status's emoji, as the emoji; others as they are written (":palm_tree:").
String slackEmoji(String code) {
  const known = {
    ':palm_tree:': '🌴', ':spiral_calendar_pad:': '🗓️', ':calendar:': '📆', ':house_with_garden:': '🏡', ':house:': '🏠', ':car:': '🚗',
    ':bus:': '🚌', ':face_with_thermometer:': '🤒', ':headphones:': '🎧', ':coffee:': '☕', ':hamburger:': '🍔', ':airplane:': '✈️',
    ':speech_balloon:': '💬', ':no_entry:': '⛔', ':zzz:': '💤', ':computer:': '💻', ':thumbsup:': '👍', ':wave:': '👋',
    ':tada:': '🎉', ':eyes:': '👀', ':white_check_mark:': '✅', ':red_circle:': '🔴', ':large_green_circle:': '🟢',
  };
  return known[code] ?? code;
}

/// Someone's whole profile: their face and name, what they do, what they say they are doing, the time where they are,
/// how to reach them, and Message.
class WorkspaceProfilePage extends StatefulWidget implements UsagePage {
  const WorkspaceProfilePage({super.key, required this.network, required this.workspace, required this.member});
  final InboxNetwork network;
  final String workspace;
  final WorkspaceMember member;

  @override
  String get usagePage => 'workspace/profile';

  @override
  State<WorkspaceProfilePage> createState() => _WorkspaceProfilePageState();
}

class _WorkspaceProfilePageState extends State<WorkspaceProfilePage> {
  late WorkspaceMember _p = widget.member;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    final workspace = workspacesOf(widget.network);
    if (workspace == null) return;
    _reading = true;
    void finish(WorkspaceMember? member) {
      if (!mounted) return;
      setState(() {
        _p = member ?? widget.member;
        _reading = false;
      });
    }
    unawaited(workspace.profile(widget.workspace, widget.member.id).then(finish, onError: (_) => finish(null)));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final p = _p;
    final w = workspacesOf(widget.network);
    final presence = w?.memberPresence(p.id) ?? '';
    final on = (presence.isNotEmpty ? presence : p.presence) == 'active';
    Widget fact(LucideIcon icon, String label, String value, {VoidCallback? onPress}) => GlacierPressable(
          onPressed: onPress,
          semanticLabel: '$label, $value',
          builder: (context, state) => insetRow(t, state, vertical: t.space(2) + 2,
            child: Row(children: [
              AppIcon(icon, size: 18, color: t.color('app-ink-3')),
              SizedBox(width: t.space(3)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                  Text(value, style: pageText(t, t.fontSize('md'), color: t.color('app-ink'))),
                ]),
              ),
            ]),
          ),
        );
    final status = [if (p.statusEmoji.isNotEmpty) slackEmoji(p.statusEmoji), if (p.statusText.isNotEmpty) p.statusText].join(' ');
    final local = localTimeIn(p.tz);
    return GhostPage(
      title: 'Profile'.t,
      body: ListView(
        padding: EdgeInsets.only(bottom: t.space(8) + MediaQuery.paddingOf(context).bottom),
        children: [
          SizedBox(height: t.space(4)),
          Center(child: WorkspacePersonFace(network: widget.network, key: const ValueKey('profile-face'), member: p, size: 96, active: on)),
          SizedBox(height: t.space(3)),
          Center(child: Text(p.name, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xl'), weight: 'bold', color: t.color('app-ink')))),
          if (p.title.isNotEmpty) Center(child: Text(p.title, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
          SizedBox(height: t.space(1)),
          Center(
            child: Text(
              [if (p.handle.isNotEmpty) '@${p.handle}', if (on) 'Active'.t].join(' · '),
              style: pageText(t, t.fontSize('xs'), color: on ? t.online : t.color('app-ink-3')),
            ),
          ),
          SizedBox(height: t.space(4)),
          if (!p.bot)
            Center(
              child: WorkspaceButton(
                key: const ValueKey('profile-message'),
                filled: true,
                onPressed: () => writeTo(context, widget.network, widget.workspace, p),
                leading: const AppIcon(Lucide.messageSquare, size: 16),
                child: Text('Message'.t),
              ),
            ),
          SizedBox(height: t.space(4)),
          if (_reading && status.isEmpty && local == null && p.email.isEmpty && p.phone.isEmpty)
            BonedList(label: 'Loading…', count: 3, row: (context, i) => fact(Lucide.userRound, boneWords(8, i), boneWords(18, i))),
          if (status.isNotEmpty) fact(LucideMore.smile, 'Status'.t, status),
          if (local != null) fact(Lucide.clock, 'Local time'.t, local),
          if (p.email.isNotEmpty) fact(Lucide.mail, 'Email'.t, p.email, onPress: () => copyText(context, p.email, 'Email copied')),
          if (p.phone.isNotEmpty) fact(Lucide.phone, 'Phone'.t, p.phone, onPress: () => copyText(context, p.phone, 'Number copied')),
        ],
      ),
    );
  }
}

/// The time now where [tz] is ("14:05, Europe/London"), from the zone's name alone: Dart knows only this device's zone,
/// so a handful of the common ones are kept here by their offset in winter; null for one not known.
String? localTimeIn(String tz) {
  if (tz.isEmpty) return null;
  const winter = {
    'Europe/London': 0, 'Europe/Dublin': 0, 'Europe/Lisbon': 0, 'Europe/Paris': 1, 'Europe/Berlin': 1, 'Europe/Madrid': 1, 'Europe/Rome': 1,
    'Europe/Amsterdam': 1, 'Europe/Stockholm': 1, 'Europe/Warsaw': 1, 'Europe/Athens': 2, 'Europe/Kiev': 2, 'Europe/Kyiv': 2, 'Europe/Istanbul': 3,
    'Europe/Moscow': 3, 'Asia/Dubai': 4, 'Asia/Kolkata': 5, 'Asia/Calcutta': 5, 'Asia/Singapore': 8, 'Asia/Shanghai': 8, 'Asia/Hong_Kong': 8,
    'Asia/Tokyo': 9, 'Asia/Seoul': 9, 'Australia/Sydney': 11, 'Pacific/Auckland': 13, 'America/New_York': -5, 'America/Toronto': -5,
    'America/Chicago': -6, 'America/Denver': -7, 'America/Phoenix': -7, 'America/Los_Angeles': -8, 'America/Sao_Paulo': -3,
    'America/Mexico_City': -6, 'UTC': 0,
  };
  final hours = winter[tz];
  if (hours == null) return null;
  final at = DateTime.now().toUtc().add(Duration(hours: hours));
  return '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}, ${tz.split('/').last.replaceAll('_', ' ')}';
}

// --- search, pins, emoji -------------------------------------------------------------------------------------------

/// Entries come from this server's visible gateway state. Actions that
/// reopen a thread or create a forum post are reviewed in Discord.
class DiscordThreadDirectory extends StatefulWidget {
  const DiscordThreadDirectory({super.key, required this.network, required this.team});
  final AccountHelper network;
  final InboxWorkspace team;

  @override
  State<DiscordThreadDirectory> createState() => _DiscordThreadDirectoryState();
}

bool _panelAvailable(AccountHelper n, InboxWorkspace team, {required bool current, required bool activity}) => core.panelAccess(
  (team: team.id, me: team.me, ready: n.state == InboxState.ready, current: current,
   synced: n.synced(team.id), hidden: n.hidden(team.id), activity: activity),
  [for (final w in n.workspaces) (id: w.id, me: w.me, connected: w.connected, muted: w.mutedNow)],
);

class _DiscordThreadDirectoryState extends State<DiscordThreadDirectory> {
  late final epoch = widget.network.accessEpoch;
  late var data = widget.network.threadDirectory(widget.team.id);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.network,
    builder: (context, _) {
      final n = widget.network;
      final team = widget.team;
      bool current() => _panelAvailable(n, team, current: n.accessEpoch == epoch, activity: false);
      return GhostPage(
        title: 'Threads & forums',
        subtitle: team.name,
        body: FutureBuilder(
          future: data,
          builder: (context, snap) {
            if (!current() || snap.hasError) return const Center(child: Text('Server unavailable.'));
            final entries = snap.data;
            final rows = <Widget>[];
            for (final e in entries ?? const <Map<String, Object?>>[]) {
              final id = '${e['id']}';
              final archived = e['archived'] == true;
              final locked = e['locked'] == true;
              final plan = core.panelDirectory(team: team.id, id: id, parent: "${e['parent']}", flags: (
                actions: n.discordThreadActions, archived: archived, forum: e['kind'] == 'forum', locked: locked,
                canReopen: e['can_reopen'] == true, browse: e['can_browse_threads'] == true,
              ));
              if (plan == null) continue;
              final chat = plan.chat, parent = plan.parent, reopen = plan.reopen;
              final title = '${e['name']}';
              final line = switch (e['kind']) {
                'forum' => e['can_post'] == true ? 'New post in Discord'.t : 'Forum in Discord'.t,
                _ when reopen => locked ? 'Reopen locked thread'.t : 'Reopen'.t,
                _ when locked => 'Locked'.t,
                _ when archived => 'Archived'.t,
                _ => '',
              };
              rows.add(
                WorkspaceChatTile(
                  key: ValueKey('directory-$id'),
                  network: n.id,
                  icon: Lucide.messageSquare,
                  name: title,
                  line: line,
                  onPress: plan.disabled
                      ? null
                      : () async {
                          if (!current()) return;
                          if (reopen) {
                            final opened = await _askDiscordThread(context, n, parent, archived: e);
                            if (mounted && opened != null && current()) {
                              final updated = n.threadDirectory(team.id);
                              setState(() {
                                data = updated;
                              });
                            }
                            return;
                          }
                          if (plan.local && n.channelOf(chat)?.member == true) {
                            openWorkspaceChat(context, n, chat, title: title);
                            return;
                          }
                          Sms.instance.openLink(plan.url);
                        },
                ),
              );
              if (plan.archives) {
                rows.add(
                  WorkspaceChatTile(
                    network: n.id,
                    icon: Lucide.archive,
                    name: 'Archived posts in {title}'.tf({'title': title}),
                    onPress: () => openWorkspacePage(
                      context,
                      DiscordArchivePage(network: n, parent: chat, title: title, includePrivate: false),
                      'archives:$chat',
                    ),
                  ),
                );
              }
            }
            Widget said(String words) => Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(words));
            return ListView(
              padding: const EdgeInsets.symmetric(vertical: 16),
              children: [
                said(
                  n.discordThreadActions
                      ? 'For older threads, choose Archived threads in the channel menu.'
                      : 'Known threads and forums in this server. Replying in Discord can reopen an archived thread.',
                ),
                const SizedBox(height: 12),
                if (entries == null)
                  BonedList(count: 8, row: (context, i) => WorkspaceChatTile(network: n.id, icon: Lucide.messageSquare, name: boneWords(12, i), onPress: () {}))
                else if (rows.isEmpty)
                  said('No threads or forums available.'.t),
                ...rows,
              ],
            );
          },
        ),
      );
    },
  );
}

/// Activity uses the already visible local conversations. It grants no extra
/// access to a plugin or to content beyond the selected workspace.
class WorkspaceActivity extends StatefulWidget {
  const WorkspaceActivity({super.key, required this.network, required this.team});
  final AccountHelper network;
  final InboxWorkspace team;
  @override
  State<WorkspaceActivity> createState() => _WorkspaceActivityState();
}

class _WorkspaceActivityState extends State<WorkspaceActivity> {
  int filter = 0;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.network,
    builder: (context, _) {
      final n = widget.network;
      final team = widget.team;
      final available = _panelAvailable(n, team, current: true, activity: true);
      final followed = {
        for (final source in n.sources.forOwner(n.id, team.me, team.id))
          if (source.watching && source.ref.check(n, WorkspaceEffect.openSource) == WorkspaceResult.completed)
            (source.ref.chat, source.ref.message),
      };
      final rows = <Widget>[];
      if (available) {
        for (final chat in n.shownChats) {
          final ch = n.channelOf(chat.id);
          if (!core.panelActivity(
            team: team.id, workspace: n.workspaceOf(chat.id)?.id, quiet: chat.muted, member: ch?.member,
            archived: ch?.archived, muted: ch?.muted,
          )) {
            continue;
          }
          final all = n.shownMessages(chat.id);
          final origin = n.threadOrigin(chat.id);
          final hits = core.workspaceMentions(
            messages: [for (final m in all) (
              id: m.id, mine: m.mine, event: m.event, blocked: n.isBlocked(m.senderId),
              thread: m.thread, reply: m.replyTo, author: m.replyAuthor, mentioned: m.mentioned, unread: m.unreadReply,
            )],
            me: team.me, filter: filter, followed: [for (final f in followed) if (f.$1 == chat.id) f.$2],
            mineAtOrigin: origin != null && core.workspaceOriginMine(origin.$2, [for (final m in n.shownMessages(origin.$1)) (id: m.id, mine: m.mine)]),
            watchOrigin: origin != null && followed.contains(origin),
          );
          final messages = {for (final m in all) m.id: m};
          for (final id in hits) {
            final m = messages[id]!;
            rows.add(_FoundRow(key: ValueKey((chat.id, m.id)), network: n, chatId: chat.id, message: m));
          }
        }
      }
      return GhostPage(
        title: 'Mentions & replies',
        subtitle: team.name,
        body: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (i, name) in const ['All', 'Mentions', 'Replies to me', 'Following'].indexed)
                    WorkspaceButton(small: true, filled: filter == i, onPressed: () => setState(() => filter = i), child: Text(name)),
                ],
              ),
            ),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(available ? 'No matching activity in loaded messages.' : 'Workspace unavailable or muted.'),
              ),
            ...rows,
          ],
        ),
      );
    },
  );
}

/// A message found or pinned: who wrote it, where, when, and what it says; a press opens its chat.
class _FoundRow extends StatelessWidget {
  const _FoundRow({super.key, required this.network, required this.chatId, required this.message, this.onMenu, this.pinned = false});
  final bool pinned;
  final InboxNetwork network;
  final String chatId;
  final InboxMessage message;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final m = message;
    final w = workspacesOf(network);
    final ch = w?.channelOf(chatId);
    final where = chatId.isEmpty ? '' : ch != null ? '#${ch.name}' : (network.chatById(chatId)?.title ?? '');
    final when = m.date.millisecondsSinceEpoch > 0 ? shortWhen(m.date) : '';
    final pin = t.graphite && pinned;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTap: onMenu,
      child: GlacierPressable(
        onPressed: chatId.isEmpty ? null : () => openWorkspaceChat(context, network, chatId, title: where, message: m.id, root: m.thread),
        onLongPress: onMenu,
        semanticLabel: '${m.sender}, $where, ${m.text}',
        builder: (context, state) => Container(
          margin: pin ? const EdgeInsets.fromLTRB(12, 12, 12, 0) : null,
          decoration: BoxDecoration(
            color: state.pressed ? t.color(pin ? 'app-paper-3' : 'app-paper-2') : pin ? t.color('app-paper-2') : null,
            borderRadius: pin ? BorderRadius.circular(9) : null,
            border: pin ? Border.all(color: t.color('app-rule')) : null,
          ),
          padding: pin ? const EdgeInsets.all(13) : EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(2) + 2),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text([if (m.sender.isNotEmpty) m.sender else (m.mine ? 'You'.t : ''), where, when].where((s) => s.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'))),
            SizedBox(height: t.space(1) - 2),
            Text(m.text.isNotEmpty ? m.text : (m.media.isNotEmpty ? 'A picture or file'.t : ''), maxLines: 4, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink'), height: 1.4)),
          ]),
        ),
      ),
    );
  }
}

/// Messages being looked for, or a channel's pins being read: [_FoundRow]s in bones.
Widget _foundBones(InboxNetwork network, {bool pinned = false}) => BonedList(
      label: 'Loading',
      count: 10,
      fill: true,
      row: (context, i) => _FoundRow(
        network: network,
        chatId: '',
        pinned: pinned,
        message: InboxMessage(id: 'bone-$i', mine: false, sender: boneWords(11, i), text: boneWords(90, i + 2), date: DateTime.now().subtract(Duration(days: i + 1))),
      ),
    );

/// "14:05" today, "3 Dec" this year, "3 Dec 2025" before.
String shortWhen(DateTime d) {
  final now = DateTime.now();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  if (d.year == now.year && d.month == now.month && d.day == now.day) return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  return '${d.day} ${months[d.month - 1]}${d.year == now.year ? '' : ' ${d.year}'}';
}

/// Messages across the workspace with the words typed in them, as Slack's search finds them (its modifiers too:
/// "in:#general", "from:@maya").
class WorkspaceSearchPage extends StatefulWidget implements UsagePage {
  const WorkspaceSearchPage({super.key, required this.network, required this.workspace, this.initial = ''});
  final InboxNetwork network;
  final String workspace;
  final String initial;

  @override
  String get usagePage => 'workspace/search';

  @override
  State<WorkspaceSearchPage> createState() => _WorkspaceSearchPageState();
}

class _WorkspaceSearchPageState extends State<WorkspaceSearchPage> {
  late final _query = TextEditingController(text: widget.initial);
  List<WorkspaceFound>? _found;
  String? _foundFor;
  String? _error;
  bool _busy = false;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initial.isNotEmpty) unawaited(_search());
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = core.screenForm(text: _query.text, busy: false, allowEmpty: false);
    if (q == null) return;
    final ask = ++_asked;
    setState(() {
      if (_foundFor != q) _found = null;
      _busy = true;
      _error = null;
    });
    try {
      final found = await workspacesOf(widget.network)!.search(widget.workspace, q);
      if (mounted && ask == _asked) {
        setState(() {
          _foundFor = q;
          _found = found;
        });
      }
    } catch (e) {
      if (mounted && ask == _asked) setState(() => _error = plainError(e));
    } finally {
      if (mounted && ask == _asked) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final found = _found;
    return _Page(
      title: 'Search'.t,
      field: GlacierInput(key: const ValueKey('workspace-search-field'), controller: _query, placeholder: 'Search messages'.t, ariaLabel: 'Search messages', size: GlacierFieldSize.md, onSubmitted: (_) => _search()),
      body: _busy && found == null
          ? _foundBones(widget.network)
          : _error != null
              ? _Said(_error!, danger: true)
              : found == null
                  ? _Said('Search every channel and message you can see. "in:#channel" and "from:@someone" narrow it.'.t)
                  : found.isEmpty
                      ? _Said('Nothing found'.t)
                      : ListView.builder(
                          padding: EdgeInsets.only(bottom: t.space(6) + MediaQuery.paddingOf(context).bottom),
                          itemCount: found.length,
                          itemBuilder: (context, i) => _FoundRow(key: ValueKey('found-$i'), network: widget.network, chatId: found[i].chatId, message: found[i].message),
                        ),
    );
  }
}

/// A channel's pinned messages; each one's menu takes it off.
class WorkspacePinsPage extends StatefulWidget implements UsagePage {
  const WorkspacePinsPage({super.key, required this.network, required this.chatId});
  final InboxNetwork network;
  final String chatId;

  @override
  String get usagePage => 'workspace/pins';

  @override
  State<WorkspacePinsPage> createState() => _WorkspacePinsPageState();
}

class _WorkspacePinsPageState extends State<WorkspacePinsPage> {
  List<InboxMessage>? _pins;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_list());
  }

  Future<void> _list() async {
    try {
      final pins = await workspacesOf(widget.network)!.pins(widget.chatId);
      if (mounted) setState(() => _pins = pins);
    } catch (e) {
      if (mounted) setState(() => _error = plainError(e));
    }
  }

  void _menu(InboxMessage m) => showChoices(context, choices: [
        if (m.text.isNotEmpty) Choice('Copy', Lucide.copy, () => copyText(context, m.text, 'Copied')),
        Choice('Unpin', Lucide.pinOff, () async {
          try {
            await workspacesOf(widget.network)!.pinMessage(widget.chatId, m.id, remove: true);
            await _list();
          } catch (e) {
            if (mounted) toast(context, plainError(e), tone: GlacierToastTone.danger);
          }
        }, danger: true),
      ]);

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ch = workspacesOf(widget.network)?.channelOf(widget.chatId);
    final pins = _pins;
    return _Page(
      title: 'Pinned'.t,
      subtitle: ch == null ? null : '#${ch.name}',
      body: _error != null && pins == null
          ? _Said(_error!, danger: true)
          : pins == null
              ? _foundBones(widget.network, pinned: true)
              : pins.isEmpty
                  ? _Said('Nothing is pinned here. Pin a message from its menu.'.t)
                  : ListView.builder(
                      padding: EdgeInsets.only(bottom: t.space(6) + MediaQuery.paddingOf(context).bottom),
                      itemCount: pins.length,
                      itemBuilder: (context, i) => _FoundRow(key: ValueKey('pin-${pins[i].id}'), network: widget.network, chatId: widget.chatId, message: pins[i], pinned: true, onMenu: () => _menu(pins[i])).controlMotion(context, ControlEffect.pins, order: i, value: pins[i].id, onInsert: i < 3),
                    ),
    );
  }
}

/// The workspace's own emoji, each with its name to copy and write in a message (":partyparrot:").
class WorkspaceEmojiPage extends StatefulWidget implements UsagePage {
  const WorkspaceEmojiPage({super.key, required this.network, required this.workspace});
  final InboxNetwork network;
  final String workspace;

  @override
  String get usagePage => 'workspace/emoji';

  @override
  State<WorkspaceEmojiPage> createState() => _WorkspaceEmojiPageState();
}

class _WorkspaceEmojiPageState extends State<WorkspaceEmojiPage> {
  final _query = TextEditingController();
  List<WorkspaceEmoji>? _all;
  String? _error;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
    workspacesOf(widget.network)!.emoji(widget.workspace).then((all) {
      if (mounted) setState(() => _all = all);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = plainError(e));
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Widget _grid(List<WorkspaceEmoji> of) {
    final t = context.tokens;
    return GridView.builder(
                      padding: EdgeInsets.all(t.space(3)),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 96, mainAxisExtent: 88),
                      itemCount: of.length,
                      itemBuilder: (context, i) {
                        final e = of[i];
                        Widget fallback() => AppIcon(LucideMore.smile, size: 24, color: t.color('app-ink-3'));
                        final px = fillDecodeWidth(context, 36);
                        return GlacierPressable(
                          key: ValueKey('emoji-${e.name}'),
                          onPressed: () => copyText(context, ':${e.name}:', ':${e.name}: copied'),
                          semanticLabel: e.name,
                          builder: (context, state) => Container(
                            decoration: BoxDecoration(color: state.pressed ? t.color('app-paper-2') : null, borderRadius: BorderRadius.circular(t.radius('md'))),
                            padding: EdgeInsets.all(t.space(1)),
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              SizedBox.square(
                                dimension: 36,
                                child: e.url.startsWith('http')
                                    ? Image.network(e.url, fit: BoxFit.contain, cacheWidth: px, frameBuilder: SkeletonPicture.frame, errorBuilder: (_, _, _) => fallback())
                                    : e.url.isNotEmpty && !Sms.browser
                                        ? Image.file(File(e.url), fit: BoxFit.contain, cacheWidth: px, frameBuilder: SkeletonPicture.frame, errorBuilder: (_, _, _) => fallback())
                                        : fallback(),
                              ),
                              SizedBox(height: t.space(1)),
                              Text(':${e.name}:', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                            ]),
                          ),
                        );
                      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = _all ?? const <WorkspaceEmoji>[];
    final shown = [for (final i in core.workspaceEmoji(_query.text, [for (final e in all) e.name])) all[i]];
    return _Page(
      title: 'Custom emoji'.t,
      subtitle: _all == null ? null : '${_all!.length}',
      field: GlacierInput(key: const ValueKey('emoji-search'), controller: _query, placeholder: 'Find an emoji'.t, ariaLabel: 'Find an emoji', size: GlacierFieldSize.md),
      body: _error != null && _all == null
          ? _Said(_error!, danger: true)
          : _all == null
              ? Boned(label: 'Loading', child: _grid([for (var i = 0; i < 60; i++) (name: boneWords(8, i), url: '', alias: '')]))
              : shown.isEmpty
                  ? _Said('No custom emoji'.t)
                  : _grid(shown),
    );
  }
}

// --- a workspace's chat --------------------------------------------------------------------------------------------

/// The buttons a workspace's chat has in its header beside the network's own: Members with how many, Pins, and the
/// plugins' (Slots.workspaceHeader). None for a chat of no workspace.
List<Widget> workspaceChatActions(BuildContext context, InboxNetwork n, String chatId,
    {String? Function()? draft, bool Function(String, String)? insert}) {
  final w = workspacesOf(n);
  final ws = w?.workspaceOf(chatId);
  if (w == null || ws == null) return const [];
  final kind = w.kindOf(chatId);
  final ch = w.channelOf(chatId);
  final channel = kind == WorkspaceChatKind.channel || kind == WorkspaceChatKind.private || ch != null;
  final place = workspaceChatPlace(n, chatId);
  final reg = PluginRegistry.instance;
  return [
    if (channel && w.offers(WorkspaceFeature.people))
      IconTap(
        key: const ValueKey('workspace-chat-members'),
        icon: Lucide.users,
        label: ch != null && ch.members > 0 ? '${ch.members} members' : 'Members',
        onPressed: () => openWorkspaceAside(context, WorkspaceMembersPage(network: n, workspace: ws.id, channel: chatId), 'members:$chatId'),
      ),
    if (channel && w.offers(WorkspaceFeature.pins)) IconTap(key: const ValueKey('workspace-chat-pins'), icon: Lucide.pin, label: 'Pinned messages', onPressed: () => openWorkspaceAside(context, WorkspacePinsPage(network: n, chatId: chatId), 'pins:$chatId')),
    if (place != null)
      for (final b in reg.actionsIn(Slots.workspaceHeader, place, AppStore(AppState.of(context))))
        IconTap(icon: b.action.icon, label: b.action.label, onPressed: () => b.action.run(WorkspacePluginHost(reg, b.plugin, context,
          network: n, selected: WorkspaceRef.capture(n, chatId), draft: draft, insert: insert))),
  ];
}

/// The shell handles resizing and restores the chat when an overlay closes.
void openWorkspaceAside(BuildContext context, Widget page, String key) {
  final shell = AppShell.maybeOf(context);
  if (context.tokens.graphite && shell != null && AppShell.wideOf(context)) {
    if (shell.asideOpen == key) {
      shell.closeAside(key);
      return;
    }
    if (shell.openAside(ShellAside(id: key, builder: (_, close) => _WorkspaceAside(close: close, child: page)))) return;
  }
  push<void>(context, (_) => page);
}

class _WorkspaceAside extends StatelessWidget {
  const _WorkspaceAside({required this.close, required this.child});
  final VoidCallback close;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// What plugins are told of a workspace's chat.
WorkspaceChatPlace? workspaceChatPlace(InboxNetwork n, String chatId) {
  final w = workspacesOf(n);
  final ws = w?.workspaceOf(chatId);
  if (w == null || ws == null) return null;
  final ch = w.channelOf(chatId);
  final chats = n.chats;
  final index = core.threadIndex([for (final c in chats) c.id], chatId);
  final title = index == null ? (ch == null ? chatId : '#${ch.name}') : chats[index].title;
  return WorkspaceChatPlace(
    network: n.id,
    workspace: ws.id,
    chat: chatId,
    name: title,
    kind: (w.kindOf(chatId) ?? (ch?.private == true ? WorkspaceChatKind.private : WorkspaceChatKind.channel)).name,
    topic: ch?.topic ?? '',
    member: ch?.member ?? true,
    members: ch?.members ?? 0,
  );
}

/// What a workspace's chat has under its header and over its box: the channel's topic, Join where this account is not
/// in it, who is typing, and plugins' lines (Slots.workspaceAboveComposer).
class WorkspaceChatBar extends StatelessWidget {
  const WorkspaceChatBar({super.key, required this.network, required this.chatId, this.top = true});
  final InboxNetwork network;
  final String chatId;

  /// The topic's line under the header; else what goes over the composer.
  final bool top;

  @override
  Widget build(BuildContext context) {
    final w = workspacesOf(network);
    if (w == null || w.workspaceOf(chatId) == null) return const SizedBox.shrink();
    return ListenableBuilder(listenable: network, builder: (context, _) => top ? _top(context, w) : _above(context, w));
  }

  Widget _top(BuildContext context, InboxWorkspaces w) {
    final t = context.tokens;
    final ch = w.channelOf(chatId);
    final about = ch == null ? '' : (ch.topic.isNotEmpty ? ch.topic : ch.purpose);
    if (about.isEmpty) return const SizedBox.shrink();
    return GlacierPressable(
      key: const ValueKey('workspace-chat-topic'),
      onPressed: () => showWorkspaceChannelMenu(context, network, chatId),
      semanticLabel: 'Topic: $about',
      builder: (context, state) => Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: t.space(4), vertical: t.space(1) + 2),
        decoration: BoxDecoration(color: state.pressed ? t.color('glacier-hover') : null, border: Border(bottom: BorderSide(color: t.color('app-rule'), width: t.len('app-line')))),
        child: Text(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
      ),
    );
  }

  Widget _above(BuildContext context, InboxWorkspaces w) {
    final t = context.tokens;
    final ch = w.channelOf(chatId);
    final typing = w.typingIn(chatId);
    final place = workspaceChatPlace(network, chatId);
    final plugins = place == null ? const <Widget>[] : PluginRegistry.instance.widgetsIn(Slots.workspaceAboveComposer, context, place, AppStore(AppState.of(context)));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ...plugins,
      // Its line is there while nobody types too, so the chat over it stays where it is as they begin and stop.
      if (workspaceCanWrite(network, chatId))
        Padding(
          padding: EdgeInsetsDirectional.only(bottom: t.space(1), start: t.space(1)),
          child: ExcludeSemantics(
            excluding: typing.isEmpty,
            child: Text(typing.isEmpty ? '\u00a0' : typingWords(typing), key: const ValueKey('workspace-typing'), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
          ),
        ),
      if (ch != null && !ch.member && !ch.archived)
        Container(
          key: const ValueKey('workspace-join-bar'),
          margin: EdgeInsets.only(bottom: t.space(2)),
          padding: EdgeInsets.all(t.space(3)),
          decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg'))),
          child: Row(children: [
            Expanded(child: Text('You\'re reading #${ch.name}. Join it to write here.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-2')))),
            SizedBox(width: t.space(2)),
            WorkspaceButton(key: const ValueKey('workspace-join'), small: true, filled: true, onPressed: () => _join(context, network, chatId), child: Text('Join'.t)),
          ]),
        )
      else if (ch != null && ch.archived)
        Padding(
          padding: EdgeInsets.only(bottom: t.space(2)),
          child: Text('#${ch.name} is archived: nothing more can be written in it.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
        )
      // A Discord channel this account may read but not write in (an announcement channel, or one its roles keep it out
      // of), and one where each person waits between messages.
      else if (ch != null && !ch.canSend)
        Padding(
          key: const ValueKey('workspace-read-only'),
          padding: EdgeInsets.only(bottom: t.space(2)),
          child: Text('You can read #${ch.name} but not write in it.', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
        )
      else if (ch != null && ch.slowmode > 0)
        Padding(
          key: const ValueKey('workspace-slowmode'),
          padding: EdgeInsetsDirectional.only(bottom: t.space(1), start: t.space(1)),
          child: Text('Slowmode: one message every ${slowmodeWords(ch.slowmode)}', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
        ),
    ]);
  }
}

/// Whether the composer of [chatId] can be written in: not a channel this account is not in, nor an archived one, nor
/// one it may only read.
bool workspaceCanWrite(InboxNetwork n, String chatId) {
  final ch = workspacesOf(n)?.channelOf(chatId);
  return core.workspaceWrite(ch == null ? null : linkedWorkspaceChannel(ch));
}

/// A slowmode's wait in words: "10 seconds", "5 minutes", "1 hour".
String slowmodeWords(int seconds) {
  String of(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
  if (seconds < 60 || (seconds < 3600 && seconds % 60 != 0)) return of(seconds, 'second');
  if (seconds < 3600) return of(seconds ~/ 60, 'minute');
  return seconds % 3600 == 0 ? of(seconds ~/ 3600, 'hour') : of(seconds ~/ 60, 'minute');
}

/// The lines a workspace's message has in its menu: Pin, and plugins' (Slots.workspaceMessage). None for a message of
/// a chat of no workspace.
List<Choice> workspaceMessageChoices(BuildContext context, InboxNetwork n, String chatId, InboxMessage m) {
  final w = workspacesOf(n);
  final ws = w?.workspaceOf(chatId);
  final url=n is AccountHelper?n.originalUrl(chatId,m.id):null;
  final original=url==null?null:Choice('Open in ${n.name}',Lucide.externalLink,()=>Sms.instance.openLink(url));
  if (w == null || ws == null || m.state == 'sending') return [?original];
  final place = WorkspaceMessagePlace(network: n.id, workspace: ws.id, chat: chatId, message: m.id, text: m.text, from: m.senderId, mine: m.mine, thread: m.thread);
  final reg = PluginRegistry.instance;
  final thread = n is AccountHelper
      ? core.screenSourceThread(canStart: n.canStartThread(chatId), url: url != null, child: n.childThread(chatId, m.id) != null, local: n.discordThreadActions)
      : core.SourceThread.none;
  return [
    if (thread == core.SourceThread.local && n is AccountHelper)
      Choice('Start thread', Lucide.messageSquare, () => _askDiscordThread(context, n, chatId, message: m))
    else if (thread == core.SourceThread.external && url != null)
      Choice('Start thread in Discord', Lucide.messageSquare, () => Sms.instance.openLink(url), hint: 'Opens this message to finish in Discord.'),
    ?original,
    ...sourceChoices(context, n, chatId, m),
    if (w.offers(WorkspaceFeature.pins))
    Choice('Pin to the channel', Lucide.pin, () async {
      try {
        await w.pinMessage(chatId, m.id);
        if (context.mounted) toast(context, 'Pinned');
      } catch (e) {
        if (context.mounted) toast(context, plainError(e), tone: GlacierToastTone.danger);
      }
    }),
    for (final b in reg.actionsIn(Slots.workspaceMessage, place, AppStore(AppState.of(context))))
      Choice(b.action.label, b.action.icon, () => b.action.run(WorkspacePluginHost(reg, b.plugin, context,
          network: n, selected: WorkspaceRef.capture(n, chatId, message: m))), danger: b.action.danger),
  ];
}

/// What a plugin's action in a workspace is handed: it can say, copy and show a page; a workspace has none of the
/// app's own conversations to open.
class WorkspacePluginHost implements PluginHost, WorkspaceActions {
  WorkspacePluginHost(this.registry, this.plugin, this.context, {InboxNetwork? network, this.selected, this.draft, this.insert})
      : _helper = network is AccountHelper ? network : null,
        _epoch = network is AccountHelper ? network.accessEpoch : null,
        _authorized = registry.authorize(plugin,AppStore(AppState.of(context)));
  final bool Function() _authorized;
  final AccountHelper? _helper;
  final int? _epoch;
  final WorkspaceRef? selected;
  final String? Function()? draft;
  final bool Function(String, String)? insert;

  // The tool can finish work after it has been disabled, or after switching
  // accounts. Check host effects even for tools with no message selection.
  bool get _available => core.workspaceTools(
    mounted: context.mounted, current: identical(registry, PluginRegistry.instance),
    authorized: _authorized(), fresh: _helper?.accessEpoch == _epoch,
  );

  bool get _active => _available && _helper != null &&
      selected?.check(_helper, WorkspaceEffect.openSource) == WorkspaceResult.completed;

  @override
  String? get selectedHandle => _active ? selected?.handle : null;

  List<SavedSource> get _items {
    final ref = selected;
    if (ref == null || !_active) return const [];
    return _helper!.sources.list(plugin.id, ref.provider, ref.account, ref.team);
  }

  @override
  List<WorkspaceItem> get savedSources => [
    for (final s in _items) (handle:s.ref.handle, label:s.label, change:s.change),
  ];

  @override
  WorkspaceResult removeSource(String handle) {
    final items = _items;
    final index = matchWorkspaceSource(items, handle).previous;
    if (index == null) return WorkspaceResult.denied;
    _helper!.sources.remove(items[index]);
    return WorkspaceResult.completed;
  }

  Future<WorkspaceResult> _confirm(WorkspaceRef ref, WorkspaceEffect effect, String action, bool Function() apply,
      {String? preview}) async {
    if (!_active) return WorkspaceResult.denied;
    final n = _helper!;
    final ws = n.workspaceOf(ref.chat);
    final channel = n.channelOf(ref.chat);
    if (ws == null || channel == null) return WorkspaceResult.denied;
    final status = ref.check(n, effect);
    if (status != WorkspaceResult.completed) return status;
    final grant = WorkspaceGrant(plugin:plugin.id,target:ref,effect:effect,active:()=>_active);
    var result = WorkspaceResult.cancelled;
    await showChoices(context, title: '${plugin.name} · ${n.name} · ${ws.name} · ${ws.me} · #${channel.name}',
      header: preview == null ? null : ConstrainedBox(constraints: const BoxConstraints(maxHeight:220),
        child: SingleChildScrollView(child:Text(preview))),
      choices:[
        Choice(action,Lucide.check,(){
          result = grant.use(n,plugin.id,effect,ref,apply);
        }),
      ]);
    grant.revoke();
    return result;
  }

  @override
  Future<WorkspaceResult> saveSelected(String label, {bool follow = false}) async {
    final ref = selected;
    if (ref == null || !core.screenCanSaveSource(ref.message, label)) return WorkspaceResult.denied;
    var saved = WorkspaceResult.cancelled;
    final result = await _confirm(ref,follow ? WorkspaceEffect.follow : WorkspaceEffect.save,
        follow ? 'Save and follow changes on this device' : 'Save on this device',(){
      saved = _helper!.sources.save(plugin.id,ref,label,watch:follow);
      return saved==WorkspaceResult.completed;
    },preview:label);
    return result == WorkspaceResult.cancelled ? saved : result;
  }

  @override
  Future<WorkspaceResult> openSource(String handle) async {
    final items = _items;
    final match = matchWorkspaceSource(items, handle, selected: selectedHandle);
    final index = match.previous;
    final item = index == null ? null : items[index];
    final ref = match.selected ? selected : item?.ref;
    if (ref == null || !match.open) return WorkspaceResult.stale;
    return _confirm(ref,WorkspaceEffect.openSource,'Open original'.t,(){
      if (item!=null && !_items.contains(item)) return false;
      push<void>(context,(_)=>InboxChatScreen(network:_helper!,chatId:ref.chat,source:ref.message.isEmpty ? null : ref));
      return true;
    });
  }

  @override
  Future<WorkspaceResult> previewDraft(String text) async {
    final ref = selected;
    final before = draft?.call();
    if (ref==null || before==null || insert==null || !core.workspaceDraft(text, true)) return WorkspaceResult.denied;
    final next = core.screenWorkspacePreview(before, text);
    return _confirm(ref,WorkspaceEffect.draft,'Insert draft',()=>insert!(before,next),preview:next);
  }
  final PluginRegistry registry;
  final GhostPlugin plugin;
  final BuildContext context;

  @override
  PluginPrefs get prefs => _available ? registry.prefsOf(plugin, AppStore(AppState.of(context))) : PluginPrefs.none;

  @override
  void say(String words) {
    if (_available) toast(context, words);
  }

  @override
  void copy(String text, {String? say}) {
    if (!_available) return;
    unawaited(copyWithFeedback(context, text, say));
  }

  @override
  void present(WidgetBuilder page) {
    if (_available) push(context, page);
  }

  @override
  void open(int thread) => say('Select a workspace source to open it.');
  @override
  Future<void> markRead(int thread) async {}
  @override
  void move(int thread, String? section) {}
  @override
  void write(String text) => unawaited(previewDraft(text).then((r) {
    if (r == WorkspaceResult.denied) say('Open the channel composer to prepare a draft.');
  }));
  @override
  Future<void> deleteThread(int thread) async {}
  @override
  Future<void> reload() async {}
}

/// A button of a workspace's pages: a pill with its words, filled in the ink for the one main thing (Message, Join).
class WorkspaceButton extends StatelessWidget {
  const WorkspaceButton({super.key, required this.onPressed, required this.child, this.filled = false, this.small = false, this.leading});
  final VoidCallback? onPressed;
  final Widget child;
  final bool filled;
  final bool small;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = filled ? t.color('app-paper') : t.color('app-ink');
    return GlacierPressable(
      onPressed: onPressed,
      builder: (context, state) => Container(
        padding: EdgeInsets.symmetric(horizontal: t.space(small ? 3 : 4), vertical: small ? t.space(1) + 1 : t.space(2)),
        decoration: BoxDecoration(
          color: filled ? t.color('app-ink').withValues(alpha: onPressed == null ? 0.4 : state.buttonOpacity(.85)) : (state.pressed ? t.color('app-paper-3') : const Color(0x00000000)),
          borderRadius: BorderRadius.circular(t.radius('full')),
          border: filled ? null : Border.all(color: t.color('app-ink-3')),
        ),
        child: IconTheme.merge(
          data: IconThemeData(color: ink),
          child: DefaultTextStyle.merge(
            style: pageText(t, small ? t.fontSize('xs') : t.fontSize('sm'), weight: 'semibold', color: onPressed == null && !filled ? t.color('app-ink-3') : ink),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (leading != null) ...[leading!, SizedBox(width: t.space(2))],
              // Some directory rows already provide their own flex constraints.
              child is Flexible ? child : Flexible(child: child),
            ]),
          ),
        ),
      ),
    );
  }
}
