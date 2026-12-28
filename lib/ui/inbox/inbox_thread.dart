/// A thread of a chat on another network: the replies Slack or Google Chat keeps under one message, off the chat here
/// as they are there
/// (lib/inbox/threads.dart), shown where a space's thread is (lib/ui/chat/thread_aside.dart): in the aside at the window's
/// end in a wide window, a page of its own on a phone. Each message is the line the chat draws (InboxLine), with its
/// files, reactions and edits; what is written in its box goes into the thread on the network itself.
library;

import '../../chat/hidden_chats.dart';
import '../chat/hidden_chats.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../../topics/chat_map_data.dart';
import '../../inbox/account_helper.dart';
import '../../inbox/alerts.dart';
import '../../app/app_seen.dart';
import '../workspace/workspace_pages.dart' show workspaceCanWrite, WorkspaceButton;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';

import '../../analytics/analytics.dart' show UsagePage;
import '../../claude/claude_network.dart';
import '../../inbox/inbox.dart';
import '../../inbox/threads.dart';
import '../common/common.dart';
import '../chat/composer_box.dart' show KeyboardFoot;
import '../chat/skeleton.dart' show SkeletonChat;
import 'inbox_ui.dart';
import '../chat/thread_aside.dart';
import '../calls/watched.dart' show DrawnFor;

/// What the thread of [chatId] on [network] that hangs from [root] is called in the shell's aside (ShellAside.id).
/// With '' for [root], what every thread of the chat's starts with.
String inboxThreadAsideId(InboxNetwork network, String chatId, String root) => 'inbox:${network.id}:$chatId:$root';

/// Opens the thread that hangs from [root] as a page of its own. [chat] is the chat's name, said under "Thread".
Future<void> openInboxThread(
  BuildContext context,
  InboxNetwork network,
  String chatId,
  InboxMessage root, {
  required String chat,
  bool write = false,
  String? target,
  String? draft,
}) => push(
  context,
  (_) => InboxThreadScreen(network: network, chatId: chatId, root: root, chat: chat, write: write, target: target, draft: draft),
);

/// A network thread's page, on a phone ([InboxThreadView]).
class InboxThreadScreen extends StatelessWidget implements UsagePage {
  const InboxThreadScreen({
    super.key,
    required this.network,
    required this.chatId,
    required this.root,
    required this.chat,
    this.write = false,
    this.target,
    this.draft,
  });
  final String? target, draft;
  final InboxNetwork network;
  final String chatId;
  final InboxMessage root;
  final String chat;
  final bool write;

  /// What usage events call this page (lib/analytics): its chat's own name, and that it is a thread.
  @override
  String get usagePage => 'conversation/${network.id}/thread';

  @override
  Widget build(BuildContext context) => HiddenChatGuard(
    chat: HiddenChats.network(network.id, chatId),
    builder: (_) => _content(),
  );

  Widget _content() => GhostPage(
    title: 'Thread',
    subtitle: chat,
    body: InboxThreadView(network: network, chatId: chatId, root: root, write: write, target: target, draft: draft),
  );
}

/// A network thread beside its chat: the thread's frame ([ThreadAside]) over what its page has ([InboxThreadView]).
class InboxThreadPanel extends StatelessWidget {
  const InboxThreadPanel({
    super.key,
    required this.network,
    required this.chatId,
    required this.root,
    required this.chat,
    required this.onClose,
    this.write = false,
    this.target,
    this.draft,
  });
  final String? target, draft;
  final InboxNetwork network;
  final String chatId;
  final InboxMessage root;
  final String chat;
  final VoidCallback onClose;
  final bool write;

  @override
  Widget build(BuildContext context) => HiddenChatGuard(
    chat: HiddenChats.network(network.id, chatId),
    builder: (_) => _content(),
  );

  Widget _content() => ThreadAside(
    chat: chat,
    onClose: onClose,
    child: InboxThreadView(
      key: ValueKey('thread-${root.id}'),
      network: network,
      chatId: chatId,
      root: root,
      write: write,
      target: target,
      draft: draft,
    ),
  );
}

/// What a network's thread shows: the message it hangs from, its replies, and the chat's own composer to reply in
/// ([InboxComposer]).
class InboxThreadView extends StatefulWidget {
  const InboxThreadView({
    super.key,
    required this.network,
    required this.chatId,
    required this.root,
    this.write = false,
    this.target,
    this.draft,
  });
  final String? target, draft;
  final InboxNetwork network;
  final String chatId;

  /// The message the thread hangs from, as it was when the thread was opened: shown as the network holds it now
  /// where it still does.
  final InboxMessage root;

  /// Opened to reply in ("Reply in thread"): the box has the keys at once.
  final bool write;

  @override
  State<InboxThreadView> createState() => _InboxThreadViewState();
}

class _InboxThreadViewState extends State<InboxThreadView> with WidgetsBindingObserver {
  final _scroll = ScrollController();
  int _had = 0;

  InboxNetwork get _n => widget.network;
  late final _updates = _n.changesFor(widget.chatId);
  List<InboxMessage> _messages() => switch (_n) {
    ClaudeNetwork n => n.threadMessages(widget.root.id),
    _ => _n.shownMessages(widget.chatId),
  };

  List<core.PanelThread> _records(List<InboxMessage> all) => [
    for (final m in all) (id: m.id, thread: m.thread, time: m.date.microsecondsSinceEpoch, mine: m.mine),
  ];

  /// The thread's replies, oldest first: those the chat keeps under the message ([InboxThreads]), or, where the
  /// message itself is not held (the thread was opened from one of its replies), every message that names it.
  ///
  /// Looked for once for an event, which is heard here ([_changed]) and then drawn: kept with the messages they were
  /// found among (a copy of that list: a network may change its own in place), and looked for again where one of those
  /// is another.
  List<InboxMessage> _replies([List<InboxMessage>? held]) {
    final all = held ?? _messages(), root = widget.root.id;
    if (_found case final had? when had.root == root && listEquals(had.among, all)) return had.replies;
    var replies = InboxThreads.of(all).repliesOf(root);
    if (replies.isEmpty) {
      replies = [for (final i in core.panelThreadFallback(root, _records(all))) all[i]];
    }
    _found = (root: root, among: List.of(all, growable: false), replies: replies);
    return replies;
  }

  ({String root, List<InboxMessage> among, List<InboxMessage> replies})? _found;

  final _composer = GlobalKey<InboxComposerState>();

  /// Slack is asked for a thread's replies as it opens, so they are on their way from the first frame.
  late bool _loading = _asks;
  bool _failed = false;
  bool _showLater = false;
  String _cursor = '', _read = '';
  String get _key => '${_n.id}:${widget.chatId}:${widget.root.id}';

  core.PanelWindow _window(List<InboxMessage> all) => core.panelWindow(
    root: widget.root.id, target: widget.target, later: _showLater, read: _read, messages: _records(all),
  );

  void _showMore() {
    setState(() => _showLater = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _visible());
  }

  bool get _asks => _n is AccountHelper && _queryThread(first: true) != null;

  String? _queryThread({required bool first}) => core.panelThreadQuery(
    service: _n.id, loading: first ? false : _loading, first: first, root: widget.root.id, target: widget.target,
  );

  Future<void> _fetch({bool first = false}) async {
    final n = _n;
    if (n is! AccountHelper) return;
    final around = _queryThread(first: first);
    if (around == null) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      _cursor = await n.loadThread(
        widget.chatId,
        widget.root.id,
        cursor: _cursor,
        around: around,
      );
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _visible() {
    final n = _n;
    if (!mounted || n is! AccountHelper) return;
    if (!core.panelThreadRead(
      service: n.id, foreground: AppSeen.inFront, foot: ThreadList.atFoot(_scroll), showing: InboxAlerts.showingThread == _key,
    )) {
      return;
    }
    final read = _window(_replies()).read;
    if (read == null) return;
    _read = read;
    n.readThread(widget.chatId, widget.root.id, _read);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    InboxAlerts.showingThread = _key;
    final replies = _replies();
    prepareInboxWords(_n, [widget.root, ...replies]);
    _had = replies.length;
    _scroll.addListener(_visible);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _visible();
        _fetch(first: true);
      }
    });
    // Its newest reply first: drawn from its foot up (ThreadList), a thread opens at what was said last.
    _updates.addListener(_changed);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _visible();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (InboxAlerts.showingThread == _key) InboxAlerts.showingThread = null;
    _updates.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  /// A reply came: the list goes to its foot where it was there already, or where the reply is this account's own.
  void _changed() {
    final replies = _replies();
    prepareInboxWords(_n, [widget.root, ...replies]);
    final more = replies.length > _had;
    final mine = more && replies.last.mine;
    // Opening at an older reply normally hides later ones. A new local send
    // should appear immediately at the foot, where we are about to scroll.
    if (mine && replies.last.state == 'sending') _showLater = true;
    _had = replies.length;
    if (!more || !_scroll.hasClients) return;
    if (!ThreadList.atFoot(_scroll) && !mine) return;
    ThreadList.follow(_scroll, this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _visible());
  }

  void _menu(InboxMessage m) => showInboxMessageMenu(
    context,
    _n,
    widget.chatId,
    m,
    onEdit: () => _composer.currentState?.edit(m),
    // In the thread a reply is what its box sends: no line for it here.
    onDelete: (forEveryone) => deleteInboxMessage(context, _n, widget.chatId, m.id, forEveryone: forEveryone),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: _updates,
      builder: (context, _) {
        final all = _messages();
        // The message as the network holds it now (edited since, reacted to), or as the thread was opened.
        final root = all.where((m) => m.id == widget.root.id).firstOrNull ?? widget.root;
        final full = _replies(all);
        final replies = full.take(_window(full).count).toList();
        final deleted = _n is AccountHelper && (_n as AccountHelper).messageDeleted(widget.chatId, widget.root.id);
        final myId =
            (_n is AccountHelper ? (_n as AccountHelper).selfFor(widget.chatId) : null) ??
            core.panelSelf([for (final m in all) (id: m.senderId, mine: m.mine)]);
        // With one person, the one the network gives no name is the chat's.
        final chat = _n.chatById(widget.chatId);
        final unnamed = chat == null || chat.group ? null : chat.title;
        Widget line(InboxMessage m, {required bool first}) => ColoredBox(
          key: ValueKey(('thread-row', m.rowId)),
          color: widget.target == m.id ? t.color('app-accent').withValues(alpha: .12) : const Color(0x00000000),
          child: MessageMenuScope(
            open: () => _menu(m),
            child: MenuTarget(
              focusable: true,
              mouse: false,
              open: () => _menu(m),
              // Drawn again only where it says something else, as in the chat.
              child: DrawnFor(
                of: [
                  _n,
                  widget.chatId,
                  InboxSaid(m, _n.stampFor(widget.chatId)),
                  first,
                  myId,
                  unnamed,
                  t,
                  _n.account,
                  _n.canReact,
                  _n.hasProfiles,
                  if (first) ...inboxRunOf(_n, widget.chatId, m, myId),
                ],
                builder: (_) => InboxLine(
                  key: ValueKey(m.rowId),
                  network: _n,
                  chatId: widget.chatId,
                  message: m,
                  first: first,
                  myId: myId,
                  inThread: true,
                  unnamed: unnamed,
                  onMenu: () => _menu(m),
                  onReact: (emoji) => inboxReact(context, _n, widget.chatId, m, emoji),
                  onEditedTap: () => showInboxOriginal(context, _n, m),
                ),
              ),
            ),
          ),
        );
        String who(InboxMessage m) => m.mine ? 'me' : (m.senderId.isNotEmpty ? m.senderId : m.sender);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ThreadList(
                chat: ChatMapData.threadKey(ChatMapData.inboxKey(_n.id, widget.chatId), root.id),
                marks: [for (final m in replies.reversed) ChatMapData.inbox(m, _n, chat?.title ?? '')],
                controller: _scroll,
                padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(3), t.space(3), t.space(3)),
                children: [
                  if (deleted) const Text('The original message was deleted.') else line(root, first: true),
                  ThreadCount(root.replyCount > full.length ? root.replyCount : full.length),
                  for (final (i, m) in replies.indexed)
                    // A run from one person within five minutes is under one face and name, as in the chat.
                    line(
                      m,
                      first:
                          i == 0 ||
                          replies[i - 1].via != m.via ||
                          who(replies[i - 1]) != who(m) ||
                          m.date.difference(replies[i - 1].date).inMinutes >= 5,
                    ),
                  // Those it is said to have, where none is held yet.
                  if (_loading && replies.isEmpty && root.replyCount > 0)
                    SkeletonChat(
                      label: 'Loading replies…',
                      shrink: true,
                      most: root.replyCount.clamp(1, 3),
                      row: (context, b) => InboxLine.skeleton(
                        network: _n,
                        chatId: widget.chatId,
                        message: InboxMessage(id: b.id, text: b.text, date: b.at, mine: b.mine, sender: b.mine ? '' : b.name),
                        first: b.first,
                        inThread: true,
                      ),
                    ),
                ],
              ),
            ),
            if (replies.length < full.length)
              Center(
                child: WorkspaceButton(small: true, onPressed: _showMore, child: const Text('Show newer replies')),
              ),
            if (_failed || _cursor.isNotEmpty)
              Center(
                child: WorkspaceButton(
                  small: true,
                  onPressed: _loading ? null : _fetch,
                  child: Text(_failed ? 'Could not load replies · Retry' : 'Load more replies'),
                ),
              ),
            if (_n.state == InboxState.ready && workspaceCanWrite(_n, widget.chatId))
              KeyboardFoot(
                // The chat's own foot, over the keyboard while it is up: on a phone the thread is a page's body, which
                // the page leaves under the keyboard.
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Who is at work on an answer in the thread: Claude, while it works on the task.
                    InboxBusyLine(network: _n, chatId: widget.chatId, thread: root.id),
                    InboxComposer(
                      key: _composer,
                      draft: widget.draft,
                      network: _n,
                      chatId: widget.chatId,
                      title: chat?.title ?? _n.name,
                      thread: root.id,
                      write: widget.write,
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
