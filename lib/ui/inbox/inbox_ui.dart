import '../../chat/hidden_chats.dart';
import '../chat/hidden_chats.dart';
import '../../topics/chat_map_data.dart';
import '../network/network_warning.dart';
import '../shell/sidebar_typing.dart';
import '../../vault/host.dart' show vaultPlugin;
import '../../vault/vault_screen.dart' show openVault;
import 'dart:async';
import 'dart:convert' show jsonEncode;
import '../../chat/open_chat.dart' show ChatControls, ChatMenus;
import '../assistant/mcp_image_panel.dart';
import '../command_palette/command_palette.dart' show ChatSearch;
import '../chat/media_menu.dart';
import '../../files/file_kinds.dart' show FileKind;
import '../../files/file_platform.dart' show FilePlatform;
import '../../inbox/chat_links.dart' show ChatLinks;
import '../people/blocking.dart';
import '../account/verification_code.dart';
import '../../chat/composer_handoff.dart';
import '../../analytics/analytics.dart';
import '../../app/app_seen.dart';
import 'dart:io';

import 'package:flutter/services.dart' show HapticFeedback, TextCapitalization, TextInputAction, TextInputType, rootBundle;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import '../motion/motion.dart';

import '../../voice/voice_changer.dart';
import '../../app/finding.dart' show Writing;
import '../../app_state.dart';
import '../../chat/reaction_usage.dart';
import '../../art/app_icon.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_plugin_sdk/plugin_icon.dart';
import '../../appearance/backgrounds.dart';
import '../../gm/connection.dart';
import '../../inbox/bluesky.dart';
import '../../inbox/alerts.dart';
import '../../claude/claude_network.dart' show ClaudeNetwork;
import '../../work/work_from_card.dart' show workLinkOf;
import '../../inbox/helper_store.dart';
import '../../inbox/inbox.dart';
import '../../inbox/workspaces.dart' show WorkspaceFeature, WorkspaceMember, workspacesOf;
import '../../inbox/mastodon.dart';
import '../../inbox/signal.dart';
import '../../inbox/office_flutter.dart' show TeamsConnection;
import '../../inbox/office_flutter.dart' show GoogleChatConnection;
import '../../inbox/whatsapp.dart';
import '../../inbox/matrix.dart';
import '../../net/pair_room.dart';
import '../../inbox/telegram.dart';
import '../../inbox/threads.dart';
import '../../kit/settings_kit.dart';
import '../../kit/graphite.dart';
import '../../me/me.dart' as me;
import '../../me/me.dart' show Me;
import '../../chat/message_format.dart';
import '../../chat/mentions.dart' show Mention, MentionPerson, matchMentions;
import '../../sms.dart';
import '../chat/link_cards.dart';
import '../assistant/claude_ui.dart' show ClaudeFace;
import '../assistant/assistant_tasks.dart';
import '../assistant/local_picker.dart';
import 'connection_status.dart';
import 'gm_web_screen.dart';
import 'google_messages_mark.dart';
import 'inbox_cards.dart';
import '../../plugins/plugin.dart' show MessageFacts;
import '../../friends/presence.dart' show Presence;
import '../chat/chat_rail.dart';
import '../chat/chat_rows.dart';
import '../calls/watched.dart' show DrawnFor, Told;
import '../common/boned.dart';
import '../chat/chat_text_file.dart';
import '../common/common.dart';
import 'inbox_link_code.dart';
import '../chat/followed_topics.dart';
import '../../app/keep_running.dart';
import '../../app/native_client.dart';
import 'sign_in_window.dart';
import '../chat/skeleton.dart';
import '../shell/window_title.dart';
import '../chat/picture_overlay.dart';
import '../people/photo_stack.dart';
import '../chat/emoji_picker.dart';
import '../chat/emoji_suggestions.dart';
import '../chat/message_hover_bar.dart';
import '../chat/mention_field.dart' show mentionStyle, MentionController, MentionSuggestions, mentionKey;
import '../people/profile_card.dart';
import '../chat/received_file_ui.dart';
import '../chat/composer_box.dart';
import '../chat/composer_effects.dart';
import '../chat/poof.dart';
import '../chat/sticker_picker.dart' show pickSticker;
import '../chat/reaction_stickers.dart';
import '../calls/video_screen.dart';
import '../calls/voice.dart' show VoiceRecorder, VoiceRoom, micRefusedWords, voiceProblem;
import '../chat/conversations.dart' show ConversationRow;
import 'group_drawer.dart' show showGroupDrawer;
import 'group_members.dart' show showGroupMembers;
import '../chat/merged_chat_ui.dart';
import '../chat/link_prompts.dart';
import '../../inbox/merged_chats.dart';
import '../chat/day_chapter.dart';
import '../chat/flat_line.dart';
import '../chat/thread.dart' show LinkedText;
import '../people/me.dart' show NetworkMark;
import '../../inbox/account_helper.dart';
import '../../inbox/curl_sync.dart';
import '../../plugins/workspace_access.dart';
import '../workspace/workspace_tools.dart';
import 'inbox_signin_helper.dart';
import 'discord_profile_check.dart';
import 'inbox_thread.dart';
import '../chat/thread_aside.dart';
import '../settings/settings.dart';
import '../shell/shell.dart';
import '../work/work_ledger.dart' show WorkRun;
import '../work/work_prefs.dart';
import '../work/work_runs.dart';
import '../workspace/workspace_screen.dart' show WorkspaceFace;
import '../workspace/workspace_pages.dart' show WorkspaceProfilePage, WorkspaceButton, openWorkspacePage, workspaceMessageChoices, workspaceChatActions, WorkspaceChatBar, workspaceCanWrite, showWorkspaceChannelMenu;
import '../../kit/semantic_colors.dart';
import '../../kit/message_menu.dart';
import '../plugins_page/torrent_actions.dart';
import '../dialup/bevel.dart' show DialupColors, isDialup;
import '../chat/message_emoji.dart';
import '../chat/message_line.dart';
import '../chat/translated_card.dart';
import '../chat/jump_to_latest.dart';
import 'inbox_signin_teams.dart';
import 'inbox_signin_google_chat.dart';
import 'inbox_signin_whatsapp.dart' show WhatsAppLinkScreen;
import 'inbox_signin_matrix.dart';
import '../chat/paste_images.dart';
import '../chat/schedule_ui.dart';
import '../../chat/scheduled.dart' show ScheduleTarget;
import '../../kit/picture_decode.dart';
import '../../plugins/plugin_sync.dart';
import '../../l10n/words.dart';
import '../../chat/typing.dart' show BusyLine, TypingQuill, typingWords;
import '../chat/text_select_gestures.dart';

/// The screens of the inbox of other networks (lib/inbox): a chat's row in the list, the chat itself, signing in, and
/// the sections of Settings for each network.

/// The list's tab for [network] (lib/ui/chat/conversations.dart).
String inboxTab(InboxNetwork network) => '*inbox-${network.id}';

/// The network a tab of the list is, or null for any other tab.
InboxNetwork? inboxOfTab(String? tab) => tab != null && tab.startsWith('*inbox-') ? Inbox.instance.named(tab.substring(7)) : null;

/// A network's logo, as Settings › Me draws it.
Widget inboxMark(InboxNetwork network, {double size = 18, bool badge = false}) => network is ClaudeNetwork
    ? ClaudeFace(size: size, assistant: network.assistant)
    : NetworkMark(
        me.networks.where((n) => n.id == network.id).firstOrNull ?? me.Network(network.id, network.name, 'blue', network.name[0], signIn: false),
        size: size,
        badge: badge,
      );

/// One chat in the list: drawn as a conversation is, so the tab reads like the rest of the app.
class InboxChatRow extends StatelessWidget {
  const InboxChatRow({super.key, required this.chat, required this.onPress, this.onLongPress, this.onMenu, this.selected = false});
  final InboxChat chat;
  final VoidCallback onPress;
  final VoidCallback? onLongPress;

  /// A mouse's other button on the row, and only that: the chat's menu.
  final VoidCallback? onMenu;
  final bool selected;

  // A change to a chat replaces its immutable record. A hover or a change
  // elsewhere in the list can reuse this record's conversation and caption.
  static final _rows = Expando<Conversation>();

  @override
  Widget build(BuildContext context) {
    final network = Inbox.instance.named(chat.network);
    if (chat.avatar == null && !chat.group && (chat.network == 'slack' || chat.network == 'discord')) {
      if (network is AccountHelper) network.requestChatFace(chat.id);
    }
    final c = _rows[chat] ??= Conversation(
      // The row draws from the conversation alone; the id is only for keys.
      id: -(chat.id.hashCode & 0x3fffffff) - 1,
      date: chat.date,
      people: [Person(address: '${chat.network}:${chat.id}', name: chat.title, photo: chat.avatar)],
      snippet: chat.lastFromMe && chat.snippet.isNotEmpty ? 'You: ${chat.snippet}' : chat.snippet,
      unread: chat.unread > 0,
      error: false,
      archived: false,
    );
    // Its network's mark on the corner of the face, so a Telegram or Bluesky chat among the texts says what it is. One
    // person's chats put together wear the mark of where their next message goes (lib/inbox/merged_chats.dart).
    // The Claude chat's face is Claude's own mark already: no mark on its corner.
    final Widget? badge = network == null || network is MergedChats || network is ClaudeNetwork ? null : inboxMark(network, size: 20, badge: true);
    // A touch hold may open the chat. Never inherit that primary action for
    // the secondary button, especially in pickers that mutate the account.
    return Listener(
      // Its messages are here by the time the finger is off it.
      onPointerDown: (_) => network?.messagesOf(chat.id),
      child: ConversationRow(
        conversation: c, selected: selected, badge: badge,
        nameBadge: network is MergedChats
            ? mergedBadge(context, chat.id)
            : chat.channel
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(start: 5),
                    child: Semantics(
                      label: 'Channel'.t,
                      child: AppIcon(Lucide.megaphone, key: const ValueKey('channel-icon'), size: 13, color: context.tokens.color('app-ink-3')),
                    ),
                  )
                : null,
        typing: network == null ? null : SidebarTyping.inbox(network, chat.id),
        onPress: onPress, onLongPress: onLongPress ?? onPress,
        onSecondary: onMenu ?? onLongPress ?? () {},
      ),
    );
  }
}

/// The sign-in code [chat]'s last message is, where it is from the network's own account or a bot (Telegram's codes
/// come from 777000): it goes to the Codes tab with texted codes (lib/plugins/codes.dart's rules).
String? inboxCode(InboxChat chat) => chat.service && !chat.lastFromMe ? core.signInCode(chat.snippet) : null;

/// A chat slid all the way: deleted on its network once asked. A group is left as it goes.
void confirmInboxDelete(BuildContext context, InboxNetwork network, InboxChat chat, {bool slid = false}) {
  final app = AppState.of(context);
  void delete() => network.deleteChat(chat.id);
  if (slid && deleteAskOff(app)) return delete();
  // One person's chats put together: every one of them goes, each on its own network.
  if (network is MergedChats) {
    showChoices(context, title: 'Delete every chat with {name}, on each app? This can\'t be undone.'.tf({'name': chat.title}), choices: [
      Choice('Delete all', Lucide.trash2, delete, danger: true),
      if (slid) dontAskAgainChoice(app, delete),
    ]);
    return;
  }
  showChoices(context, title: chat.group ? 'Leave ${chat.title} and delete it on ${network.name}?' : 'Delete this chat on ${network.name}? This can\'t be undone.', choices: [
    Choice(chat.group ? 'Leave and delete' : 'Delete', Lucide.trash2, delete, danger: true),
    if (slid) dontAskAgainChoice(app, delete),
  ]);
}

/// Whether a conversation slid all the way is deleted without asking: chosen once on the question, undone in Settings
/// › Writing. A delete from a conversation's menu still asks.
bool deleteAskOff(AppState app) => !app.flag('delete_ask', fallback: true);

/// The question's second choice: deletes, and from then on a slide deletes at once.
Choice dontAskAgainChoice(AppState app, VoidCallback delete) => Choice('Delete, and don\'t ask again', Lucide.trash2, () {
      app.setFlag('delete_ask', false);
      delete();
    }, danger: true, hint: 'Sliding deletes straight away. Ask again in Settings › Writing.');

/// Opens [chat] in the pane beside the list, or over it on a phone.
void openInboxChat(BuildContext context, InboxNetwork network, InboxChat chat,{String? message,String? root,String? response, Key? pageKey}) {
  // Asked for now, so that they are here by the frame that draws them.
  network.messagesOf(chat.id);
  final page = InboxChatScreen(key: pageKey, network: network, chatId: chat.id, fallback: chat,showMessage:message,showRoot:root,response:response);
  final shell = AppShell.maybeOf(context);
  if (shell != null) {
    shell.show(page, showing: 'inbox:${network.id}:${chat.id}');
  } else {
    push<void>(context, (_) => page);
  }
}

/// A chat on another network: its messages, and a line to answer in. Sent from here, a message goes as the network's own
/// app would send it. Only phone texts use bubbles, including in linked chats.
class InboxChatScreen extends StatelessWidget implements UsagePage {
  const InboxChatScreen({super.key, required this.network, required this.chatId, this.fallback, this.source, this.showMessage, this.showRoot, this.response, this.draft, this.validateDraft});
  final String? showMessage, showRoot, response, draft;
  final Future<bool> Function()? validateDraft;
  final WorkspaceRef? source;
  final InboxNetwork network;
  final String chatId;

  /// The chat as it was opened: its name and face until the network lists it (a chat begun from Contacts with
  /// someone never written to before is in the network's list only from its first message).
  final InboxChat? fallback;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'conversation/${network.id}';

  @override
  Widget build(BuildContext context) => HiddenChatGuard(
    chat: HiddenChats.network(network.id, chatId),
    builder: (_) => _InboxChatScreenContent(this),
  );
}

class _InboxChatScreenContent extends StatefulWidget {
  const _InboxChatScreenContent(this.page);
  final InboxChatScreen page;
  String get chatId => page.chatId;
  InboxNetwork get network => page.network;
  InboxChat? get fallback => page.fallback;
  WorkspaceRef? get source => page.source;
  String? get showMessage => page.showMessage;
  String? get showRoot => page.showRoot;
  String? get response => page.response;
  String? get draft => page.draft;
  Future<bool> Function()? get validateDraft => page.validateDraft;

  @override
  State<_InboxChatScreenContent> createState() => _InboxChatScreenState();
}

class _InboxChatScreenState extends State<_InboxChatScreenContent> with WidgetsBindingObserver {
  /// The network has answered for this chat's messages once: until then an empty chat is not known to be empty.
  bool _asked = false;

  /// The box this chat is written in (its words, files, the message being answered): [InboxComposer], which a
  /// thread's replies are written in too.
  final _composer = GlobalKey<InboxComposerState>();

  /// The chat's list, starting where the chat was left (lib/ui/chat/jump_to_latest.dart).
  String get _spot => ChatMapData.inboxKey(widget.network.id, widget.chatId);
  late final ScrollController _scroll = ScrollMemory.controllerFor(() => _spot);
  bool _loadingOlder = false;

  InboxNetwork get _n => widget.network;
  late final _updates = _n.changesFor(widget.chatId);

  // A pane replacement builds the next chat before disposing the previous
  // one. A pushed chat can also uncover its predecessor when popped.
  static final _openChats = <_InboxChatScreenState>[];
  late final _opened = (network: _n, chat: widget.chatId, account: _n.account);
  bool get _active => mounted && _openChats.lastOrNull == this && _opened.network == _n &&
      _opened.chat == widget.chatId && _opened.account == _n.account && ModalRoute.isCurrentOf(context) != false;

  // An access interruption invalidates pending lookups. New arrivals in a
  // reconnected account can still be read in the same conversation.
  int? get _epoch => _n is AccountHelper ? (_n as AccountHelper).accessEpoch : null;

  void _watch() {
    if (_opened.network case final MergedChats merged) {
      merged.watchSource(_opened.chat, _readingFrom);
    } else {
      _opened.network.watching = _opened.chat;
    }
    InboxAlerts.showing = '${_opened.network.id}:${_opened.chat}';
  }

  void _stopWatching() {
    final current = _openChats.lastOrNull == this;
    _openChats.remove(this);
    if (!current) return;
    _opened.network.watching = null;
    InboxAlerts.showing = null;
    final previous = _openChats.lastOrNull;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!previous._active) return;
        previous._watch();
        previous._changed();
      });
    }
  }

  /// Unread as the chat was opened, and the message the New messages divider stands above (a group's): found once,
  /// the first time its messages are there, and kept while the chat is open.
  int _unreadAtOpen = 0;
  MergedReading? _linkedReading;
  LinkedDestination? _readingFrom;
  String? _firstNewId;
  bool _newFound = false;

  // Keep the reading filter local to this open page. A saved reply, a
  // pending upload and a send destination are independent of these choices.
  void _pickSource() {
    final merged = _n as MergedChats;
    chooseLinkedSource(context, [
      for (final m in merged.membersOf(widget.chatId)) ?merged.destination(widget.chatId, address: m.address),
    ], _readingFrom, _setSource);
  }

  void _setSource(LinkedDestination? source) {
    if (!mounted || _openChats.lastOrNull != this || source == _readingFrom) return;
    setState(() {
      _readingFrom = source;
      _seen = null;
      _focusMessage = null;
    });
    _watch();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _active) _changed();
    });
  }

  List<InboxMessage> _visibleRows(List<InboxMessage> rows) {
    final source = _readingFrom;
    if (source == null) return rows;
    final merged = _n as MergedChats;
    return [for (final row in rows) if (merged.originOf(row) == source) row];
  }

  Widget _linkedView(Widget child) {
    final source = _readingFrom;
    if (source == null) return child;
    final t = context.tokens;
    return Column(children: [
      Padding(
        padding: EdgeInsetsDirectional.only(start: t.space(4), end: t.space(2)),
        child: Row(children: [
          viaMark(context, source.endpoint.place.network),
          Expanded(child: Text(linkedDestinationName(source), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: pageText(t, t.fontSize('sm'), weight: 'medium'))),
          IconTap(key: const ValueKey('clear-linked-source'), icon: Lucide.x, label: 'All apps'.t,
              onPressed: () => _setSource(null)),
        ]),
      ),
      Expanded(child: child),
    ]);
  }
  /// The [_unreadAtOpen]th newest message from someone else, in [list] (newest first).
  String? _findFirstNew(List<InboxMessage> list) {
    if (_unreadAtOpen <= 0) return null;
    final at = core.unreadLine([for (final m in list) m.mine], _unreadAtOpen);
    return at == null ? null : list[at].id;
  }

  @override
  void initState() {
    super.initState();
    final previous = _openChats.lastOrNull;
    if (previous != null && previous._opened.network != _n) previous._opened.network.watching = null;
    _openChats.add(this);
    if (_n case final MergedChats merged) _linkedReading = merged.reading(widget.chatId);
    _watch();
    _prepareRows();
    // How many were unread as it was opened, before they are marked read: where the New messages divider goes.
    _unreadAtOpen = (_n.chatById(widget.chatId) ?? widget.fallback)?.unread ?? 0;
    // Read as it opens where the app is in front of the person; opened behind another window (the app brought back
    // to a chat by the system, not by a press), it is read on coming back ([didChangeAppLifecycleState]).
    final epoch = _epoch;
    _n.load(widget.chatId).then((_) {
      if (_active && epoch == _epoch && AppSeen.inFront) _markRead(_n.messagesOf(widget.chatId));
    }).catchError((Object e) {
      if (mounted && _active && epoch == _epoch) toast(context, 'Couldn\'t load messages: $e', tone: GlacierToastTone.danger);
    }).whenComplete(() {
      if (!mounted) return;
      setState(() => _asked = true);
      if (widget.showMessage != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_active && epoch == _epoch) _jump(widget.showMessage!, root: widget.showRoot, response: widget.response);
        });
      }
      final source = widget.source;
      if (source != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_active || epoch != _epoch || source.chat != widget.chatId) return;
          if (source.check(_n, WorkspaceEffect.openSource) != WorkspaceResult.completed) {
            toast(context, 'This saved message is unavailable.'.t);
            return;
          }
          _jump(source.message,root:source.root);
        });
      }
    });
    _updates.addListener(_changed);
    _scroll.addListener(_nearTop);
    WidgetsBinding.instance.addObserver(this);
  }

  /// Back in the app with the chat open: what came meanwhile is read now.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _changed();
  }


  /// [body] under the workspace channel's topic, where this is one; [body] alone elsewhere.
  Widget _withTopic(Widget body) => _readingFrom != null ? _linkedView(body) : workspacesOf(_n)?.workspaceOf(widget.chatId) == null
      ? (_n.filtersIn(widget.chatId).isEmpty
          ? body
          // The network's ways to narrow the chat over it (the Claude chat's tasks by where they stand).
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [InboxFiltersRow(network: _n, chatId: widget.chatId), Expanded(child: body)]))
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [WorkspaceChatBar(network: _n, chatId: widget.chatId), Expanded(child: body)]);

  void _showOriginal(InboxMessage m) => showInboxOriginal(context, _n, m);

  /// A message pressed and held: react, reply, copy, see what it said before, translate, or delete it, for this
  /// account or, where the network allows, for everyone. Deleted at once, nothing asked, with a puff.
  void _messageMenu(InboxMessage m) => showInboxMessageMenu(
        context,
        _n,
        widget.chatId,
        m,
        menu: _menus[m.rowId].isEmpty ? null : _menus[m.rowId],
        // Where the chat has threads a reply goes into the message's thread, opened beside the chat to write it in;
        // a reply already in one (shown here because its thread's first message is not held) into the thread it is in.
        onThread: _n.threadsIn(widget.chatId) ? () => _openThread(_rootOf(m), write: true) : null,
        onReply: () => _startReply(m),
        onSelection: _n is MergedChats ? (words) => _composer.currentState?._startReply(m, excerpt: words) : null,
        onCreateReaction: _reactionImage(m),
        onEdit: () => _composer.currentState?.edit(m),
        onDelete: (forEveryone) => setState(() => _poofing[m.id] = forEveryone),
      );

  /// [child], [m]'s line or bubble, with the bar a computer's mouse brings up at its top corner (GMFB-127;
  /// lib/ui/chat/message_hover_bar.dart): three of the network's reactions, Reply, Reply in thread where the chat has
  /// threads, and … for the menu a right click opens.
  Widget _hover(InboxMessage m, Widget child, {required List<String> Function() quick}) {
    final offers = _menus[m.rowId].contains;
    final react = offers(core.MessageAction.react);
    return MessageHoverBar(
      onMore: () => _messageMenu(m),
      quickNow: react ? quick : null,
      onReact: react ? (emoji) => _react(m, emoji) : null,
      onMoreReactions: react && _n.anyReaction ? () => pickReaction(context, onPick: (emoji) => _react(m, emoji), onCreate: _reactionImage(m)) : null,
      onReply: offers(core.MessageAction.reply) ? () => _startReply(m) : null,
      onThread: offers(core.MessageAction.thread) ? () => _openThread(_rootOf(m), write: true) : null,
      onEdit: offers(core.MessageAction.edit) ? () => _composer.currentState?.edit(m) : null,
      child: child,
    );
  }

  VoidCallback? _reactionImage(InboxMessage m) {
    if (!_n.canSendFiles || !_n.canSendEmoji || !workspaceCanWrite(_n, widget.chatId, fallback: widget.fallback) || !mcpImagesEnabled(context)) return null;
    final chat = (_n, widget.chatId);
    return () {
      if (mounted && chat == (_n, widget.chatId)) _composer.currentState?._createImage(McpImageKind.reaction, m);
    };
  }

  /// Messages going in a puff, each with whether it goes for everyone; deleted once it has gone off.
  final Map<String, bool> _poofing = {};
  final _workRuns = WorkRuns();

  InboxTimeline? _timeline;

  /// Keep recent rows across scrolls without retaining every widget and its
  /// callbacks for as long as the channel stays open.
  static const _maxCachedRows = 128;

  /// Unchanged rows kept by [InboxMessage.rowId] so [ChatListView.builder] returns the exact same widget instance
  /// and Flutter short-circuits the entire row subtree (including [SendBubble], [Poof], and [MessageHoverBar]).
  final Map<String, ({List<Object?> of, Widget row, bool newest, Widget said, String? day, DayTalk? talk, Widget wrapped})> _rowCache = {};

  Future<void> _deleteMessage(String id) async {
    final forEveryone = _poofing[id];
    if (forEveryone == null) return;
    await deleteInboxMessage(context, _n, widget.chatId, id, forEveryone: forEveryone);
    // The provider can report failure by retaining the message and publishing
    // an error. A retained row must be visible and deletable again.
    if (mounted) setState(() => _poofing.remove(id));
  }

  (int, String?)? _seen;
  Future<void> _markRead(List<InboxMessage> messages) async {
    if (_n case final MergedChats merged) _linkedReading?.capture(merged, messages);
    final visible = _visibleRows(messages);
    final seen = (visible.length, visible.lastOrNull?.id);
    _seen = seen;
    try {
      if (_n case final MergedChats merged) {
        await merged.markSourceRead(widget.chatId, _readingFrom);
      } else if (_n case final AccountHelper helper when helper.id == 'slack') {
        await helper.markSlackTimelineRead(widget.chatId);
      } else {
        await _n.markRead(widget.chatId);
      }
    } catch (e) {
      if (!mounted || _seen != seen) return;
      _seen = null;
      toast(context, 'Couldn\'t mark as read: $e', tone: GlacierToastTone.danger);
    }
  }

  final _menus = ChatMenus(core.ChatKind.network);

  void _prepareRows() {
    final messages = _n.shownMessages(widget.chatId);
    prepareInboxWords(_n, messages);
    final threads = _n.threadsIn(widget.chatId), writable = workspaceCanWrite(_n, widget.chatId, fallback: widget.fallback);
    _menus.update(messages.map((m) => (m.rowId, _inboxMessageFacts(
      _n, widget.chatId, m, writable: writable, reply: true, thread: threads, edit: true,
    ))));
  }

  void _changed() {
    _prepareRows();
    // Read as it arrives, while the chat is open.
    if (!_asked || !_active || !AppSeen.inFront) return;
    final messages = _n.messagesOf(widget.chatId);
    final n = _n;
    final visible = _visibleRows(messages);
    if (_seen != (visible.length, visible.lastOrNull?.id) || (n is AccountHelper && n.slackTimelineNeedsRead(widget.chatId))) {
      _markRead(messages);
    }
  }

  /// The network has older messages of this chat than the ones held.
  bool get _hasOlder => switch (_n) { Bluesky b => b.hasOlder(widget.chatId), Telegram t => t.hasOlder(widget.chatId), AccountHelper h => h.hasOlder(widget.chatId), _ => false };

  /// Scrolled to within 400 px of the oldest message held: asks the network for older ones, where it has any.
  Future<void> _nearTop() async {
    if (_loadingOlder || !_scroll.hasClients) return;
    if (_scroll.position.pixels < _scroll.position.maxScrollExtent - 400) return;
    final more = _hasOlder;
    if (!more) return;
    setState(() => _loadingOlder = true);
    try {
      await _n.load(widget.chatId, older: true);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t load earlier messages: $e', tone: GlacierToastTone.danger);
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  @override
  void dispose() {
    _rowCache.clear();
    WidgetsBinding.instance.removeObserver(this);
    _updates.removeListener(_changed);
    _stopWatching();
    _scroll.dispose();
    super.dispose();
  }


  /// Puts [emoji] on [m], or takes it off where it is mine already.
  Future<void> _react(InboxMessage m, String emoji) => inboxReact(context, _n, widget.chatId, m, emoji);

  // --- threads (lib/inbox/threads.dart)

  /// The thread open in a panel beside the chat where there is no shell to hold it in its aside, by the message it
  /// hangs from; and whether it was opened to reply in.
  InboxMessage? _threadRoot;
  bool _threadWrite = false;
  String? _focusMessage, _threadTarget, _threadDraft;

  /// A thread of this chat in the shell's aside, by the message it hangs from ('' for what they all start with).
  String _asideId(String root) => inboxThreadAsideId(_n, widget.chatId, root);

  void _besideThread(InboxMessage root, bool write) => setState(() {
        _threadRoot = root;
        _threadWrite = write;
      });

  /// The message [m]'s thread hangs from: itself, or for a reply the message it names, as it is held, else as much
  /// of it as the reply says (its words and who wrote them).
  InboxMessage _rootOf(InboxMessage m) {
    final id = m.thread;
    if (id == null || id.isEmpty || id == m.id) return m;
    return _n.messagesOf(widget.chatId).where((x) => x.id == id).firstOrNull ??
        InboxMessage(id: id, text: m.replyText ?? '', date: m.date, mine: false, sender: m.replySender ?? '');
  }

  /// Opens the thread that hangs from [root] (lib/ui/chat/thread_aside.dart): in the aside at the window's end in a wide
  /// window, in a panel beside the chat where there is no shell, as its page on a phone. [write]: to reply in.
  void _openThread(InboxMessage root, {bool write = false,String? target,String? draft}) {
    _threadTarget=target;
    _threadDraft=draft;
    final chatTitle = (_n.chatById(widget.chatId) ?? widget.fallback)?.title ?? _n.name;
    final workspace = workspacesOf(_n)?.workspaceOf(widget.chatId);
    final title = workspace == null ? chatTitle : '$chatTitle · ${workspace.name}';
    switch (threadPlaceOf(context)) {
      case ThreadPlace.aside:
        final taken = AppShell.maybeOf(context)?.openAside(ShellAside(
              id: _asideId(root.id),
              builder: (context, close) => InboxThreadPanel(key: const ValueKey('thread-panel'), network: _n, chatId: widget.chatId, root: root, chat: title, write: write,target:target,draft:draft,onClose: close),
            )) ??
            false;
        // The shell has nothing to put it beside: in this chat's own panel.
        if (!taken) _besideThread(root, write);
      case ThreadPlace.beside:
        _besideThread(root, write);
      case ThreadPlace.page:
        openInboxThread(context, _n, widget.chatId, root, chat: title, write: write,target:target,draft:draft);
    }
  }

  Future<void> _jump(String id, {String? root, String? response}) async {
    if (!mounted) return;
    final n = _n;
    final chat = widget.chatId;
    final epoch = _epoch;
    InboxMessage? find() => n.shownMessages(chat).where((m) => m.id == id).firstOrNull;
    if (find() == null && n is AccountHelper && n.workspaceMessaging && n.conversationV2) {
      try {
        await n.loadThread(chat, root?.isNotEmpty == true ? root! : id, around: id);
        await WidgetsBinding.instance.endOfFrame;
      } catch (_) {}
      if (!_active || epoch != _epoch) return;
    }
    final m = find();
    if (m == null) {
      if (mounted) toast(context, 'This message is unavailable.');
      return;
    }
    // A result in another source reveals its original context, even when
    // the filter previously left the list empty (no scroll position).
    if (_readingFrom != null && n is MergedChats && n.originOf(m) != _readingFrom) {
      _setSource(null);
      await WidgetsBinding.instance.endOfFrame;
      if (!_active || epoch != _epoch || find() == null) return;
    }
    if (m.thread != null || (response != null && n.id == 'slack')) {
      _openThread(_rootOf(m), target: id, write: response != null, draft: response);
      return;
    }
    if (response != null) {
      final box = _composer.currentState;
      if (box != null && box._text.text.isEmpty) {
        box.reply(m);
        if (box._replying == m && box._text.text.isEmpty) box._text.text = response;
      }
    }
    if (!_scroll.hasClients) return;
    final rows = InboxThreads.of(_visibleRows(n.shownMessages(chat))).timeline;
    final index = rows.indexWhere((m) => m.id == id);
    if (index < 0) return;
    setState(() => _focusMessage = id);
    ChatRail.revealMessage(_scroll, id);
    final p = _scroll.position;
    RenderChatRows.under(p)?.hold(p, rows.length - 1 - index);
  }

  /// Makes the next message an answer to [m].
  void _startReply(InboxMessage m) {
    _composer.currentState?.reply(m);
    if (_n is MergedChats) setState(() {});
  }

  void _chatMenu(BuildContext context, Tokens t) {
    final chat = _n.chatById(widget.chatId) ?? widget.fallback;
    final group = chat?.group ?? false;
    final channel = chat?.channel ?? false;
    final merged = _n is MergedChats;
    final channelTitle = t.graphite && workspacesOf(_n)?.channelOf(widget.chatId) != null;
    if (channelTitle) {
      return showWorkspaceChannelMenu(context, _n, widget.chatId, more: [
        if (chat != null) ?ChatSearch.inbox(context, _n, chat, jump: _jump),
        ?jumpToLatest(_scroll),
      ]);
    }
    final actions = [
      if (chat != null) ?ChatSearch.inbox(context, _n, chat, jump: _jump),
      ?jumpToLatest(_scroll),
      if (merged) Choice('Linked chats…', Lucide.link, () => showMergedMenu(context, widget.chatId, title: chat?.title, jump: _jump, reading: _linkedReading))
      else if (group && !channel) ...[
        Choice('Group details', Lucide.info, () => showGroupDrawer(context, _n, widget.chatId)),
        if (_n.listsGroupMembers) Choice('Members', Lucide.users, () => showGroupMembers(context, _n, widget.chatId, title: chat?.title ?? _n.name, photo: chat?.avatar)),
      ] else if (!group && chat != null && !chat.service) ...[
        if (_n.hasProfiles) Choice('View profile', Lucide.userRound, () => showProfile(context, ProfileSubject.on(_n, id: widget.chatId, name: chat.title))),
        if (_n.canBlock) Choice('Contact actions', Lucide.userRound, () => showPersonBlock(context, BlockTarget.network(_n, widget.chatId, chat.title))),
      ],
    ];
    if (actions.isNotEmpty) showChoices(context, title: chat?.title, choices: actions);
  }

  Object _chromeSnapshot() {
    final chat = _n.chatById(widget.chatId) ?? widget.fallback;
    final merged = _n is MergedChats;
    final w = workspacesOf(_n);
    final ws = w?.workspaceOf(widget.chatId);
    final ch = w?.channelOf(widget.chatId);
    final helper = _n is AccountHelper ? _n as AccountHelper : null;
    return (
      (
        helper?.accessRevoked(widget.chatId),
        chat?.id, chat?.title, chat?.avatar, chat?.group, chat?.channel, chat?.canSend, chat?.adminsWrite, chat?.service,
        chat != null && linkable(chat),
        _n.id, _n.name, _n.state, _n.error, _n.account, _n.listsGroupMembers, _n.hasProfiles, _n.canBlock,
      ),
      (
        workspaceCanWrite(_n, widget.chatId, fallback: widget.fallback),
        ws?.id, w?.kindOf(widget.chatId), w?.offers(WorkspaceFeature.people), w?.offers(WorkspaceFeature.pins),
        ch?.name, ch?.members, ch?.member, ch?.archived, ch?.private, ch?.topic,
        helper?.threadOrigin(widget.chatId),
        _n is ClaudeNetwork ? TaskLayout.of(_n as ClaudeNetwork) : null,
        merged ? MergedChats.instance.target(widget.chatId) : null,
        merged ? [for (final m in MergedChats.instance.membersOf(widget.chatId)) m.address].join('\x00') : null,
        merged ? _composer.currentState?._held : null,
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final app = AppState.of(context);
    return Told<Object>(
      listenable: _updates,
      of: _chromeSnapshot,
      builder: (context, _) {
        final chat = _n.chatById(widget.chatId) ?? widget.fallback;
        if (_n case final AccountHelper helper when helper.accessRevoked(widget.chatId)) {
          return const GhostPage(title: 'Conversation', body: Center(child: Text('This conversation is no longer available.')));
        }
        final group = chat?.group ?? false;
        final channel = chat?.channel ?? false;
        final writable = workspaceCanWrite(_n, widget.chatId, fallback: widget.fallback);
        final inWorkspace = workspacesOf(_n)?.workspaceOf(widget.chatId) != null;
        final isWorkspaceChannel = workspacesOf(_n)?.channelOf(widget.chatId) != null;
        // The window is named for the chat while it is open (lib/ui/shell/window_title.dart).
        // What the name brings up, held down or pressed with a mouse's other button: a group's drawer, or one to one
        // Block or Unblock, on the network itself (lib/ui/people/blocking.dart).
        // One person's chats put together (lib/inbox/merged_chats.dart): each chat on its own, linked or let go.
        final merged = _n is MergedChats;
        final channelTitle = t.graphite && isWorkspaceChannel;
        final menuTitle = channelTitle || (t.graphite && group && !channel && !merged);
        void chatMenu() => _chatMenu(context, t);
        void openTitle(Offset anchor) {
          if (channelTitle) return showWorkspaceChannelMenu(context, _n, widget.chatId, anchor: anchor);
          final title = chat?.title ?? _n.name;
          showChoices(context, anchor: anchor, title: title, choices: [
            Choice('Group details', Lucide.info, () => showGroupDrawer(context, _n, widget.chatId)),
            if (_n.listsGroupMembers)
              Choice('Members', Lucide.users, () => showGroupMembers(context, _n, widget.chatId, title: title, photo: chat?.avatar)),
          ]);
        }
        final VoidCallback? titleMenu = merged
            ? () {
                HapticFeedback.mediumImpact();
                showMergedMenu(context, widget.chatId, title: chat?.title, jump: _jump, reading: _linkedReading);
              }
            : group && !channel
            ? () {
                HapticFeedback.mediumImpact();
                showGroupDrawer(context, _n, widget.chatId);
              }
            : !group && chat != null && !chat.service && _n.canBlock
                ? () {
                    HapticFeedback.mediumImpact();
                    showPersonBlock(context, BlockTarget.network(_n, widget.chatId, chat.title));
                  }
                : null;

        final suggest = chat != null && !channel && linkable(chat);
        final page = WindowTitle(name: chat?.title ?? _n.name, child: LinkPrompts(
          address: suggest ? chatAddressOf(_n, chat) : null,
          child: GhostPage(
          title: chat?.title ?? _n.name,
          rule: true,
          // A workspace's chat (Slack's; lib/inbox/workspaces.dart): its members, its pins, and plugins' buttons.
          actions: [
            if (suggest) const LinkPromptAction(),
            if (_n case final ClaudeNetwork assistant)
              GlacierPressable(
                key: const ValueKey('task-layout'), semanticLabel: 'Task layout'.t,
                onPressed: () => TaskLayout.choose(context, assistant),
                onLongPress: t.desktopMenus ? () => TaskLayout.choose(context, assistant) : null,
                builder: (_, state) => Container(
                  margin: const EdgeInsetsDirectional.only(end: 10), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(color: t.color(state.focused ? 'app-paper-3' : 'app-paper-2'), borderRadius: BorderRadius.circular(10)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    AppIcon(TaskLayout.of(assistant).icon, size: 16, color: t.color('app-ink')),
                    const SizedBox(width: 6), ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width < 400 ? 86 : 140),
                      child: Text(TaskLayout.of(assistant).label, style: pageText(t, 13, weight: 'medium'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    const SizedBox(width: 5), AppIcon(Lucide.chevronDown, size: 13, color: t.color('app-ink')),
                  ]),
                ),
              ),
            ...workspaceChatActions(context, _n, widget.chatId,
              draft: () => _composer.currentState?.workspaceDraft,
              insert: (before, text) => _composer.currentState?.insertWorkspaceDraft(before, text) ?? false),
            // A group's people, in a drawer (lib/ui/inbox/group_members.dart); its details and rules stay behind the name.
            if (group && !channel && !merged && _n.listsGroupMembers)
              IconTap(key: const ValueKey('group-members'), icon: Lucide.users, label: 'Members', onPressed: () => showGroupMembers(context, _n, widget.chatId, title: chat?.title ?? _n.name, photo: chat?.avatar)),
            // Linking this chat to the same person's elsewhere, or the linked chats of a merged one.
            if (merged) ...[
              IconTap(key: const ValueKey('linked-source'), icon: Lucide.listFilter, label: 'Filter by app'.t, onPressed: _pickSource),
              IconTap(key: const ValueKey('merged-menu'), icon: Lucide.link, label: 'Linked chats', onPressed: () =>
                  showMergedMenu(context, widget.chatId, title: chat?.title, jump: _jump, reading: _linkedReading)),
            ] else if (chat != null && linkable(chat))
              IconTap(key: const ValueKey('combine-chat'), icon: Lucide.link, label: 'Same person as…', onPressed: () => showCombinePicker(context, chatAddressOf(_n, chat), chat.title)),
          ],
          // Laid out as a conversation of texts' header is (lib/ui/chat/thread.dart): the face, the name, a line under it;
          // the network's logo on the face's corner is the one difference.
          // A group's drawer from a long press on its name: its details, people and rules, changed on the network itself.
          titleWidget: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: titleMenu,
            // A mouse's other button on the name, where a finger is held on it.
            onSecondaryTap: chatMenu,
            child: Row(children: [
            SizedBox.square(
              dimension: t.lenOf('2.1rem'),
              // Pressed for who it is, in a chat with one person (GMFB-170).
              child: FaceToProfile(address: '${_n.id}:${widget.chatId}', name: chat?.title ?? '', child: Avatar(people: [Person(address: '${_n.id}:${widget.chatId}', name: chat?.title ?? _n.name, photo: chat?.avatar)], size: t.lenOf('2.1rem'), badge: merged || _n is ClaudeNetwork ? null : inboxMark(_n, size: 14, badge: true))),
            ),
            if (!menuTitle) SizedBox(width: t.space(2)),
            Flexible(
              fit: menuTitle ? FlexFit.loose : FlexFit.tight,
              child: Builder(builder: (context) {
                final title = Text(chat?.title ?? _n.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold'));
                final label = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (merged)
                  Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: title),
                    ?mergedBadge(context, widget.chatId, held: _composer.currentState?._editAt ?? _composer.currentState?._held)])
                else if (channel)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: title),
                    Padding(
                      padding: EdgeInsetsDirectional.only(start: t.space(1) + 2),
                      child: Semantics(
                        label: 'Channel'.t,
                        child: AppIcon(Lucide.megaphone, key: const ValueKey('chat-channel-icon'), size: 14, color: t.color('app-ink-3')),
                      ),
                    ),
                  ])
                else
                  title,
                // One to one: whether they are on now, or when they were, where the network says (Telegram does).
                Told(
                  // A merged chat's people are on their own networks: it has no news of its own of who is on.
                  listenable: merged ? Presence.changes : _n.presenceChanges,
                  of: () {
                    final seen = chat?.group == true ? null : _n.presenceOf(widget.chatId)?.words();
                    // A merged chat says every place it is on.
                    final where = merged ? [for (final m in MergedChats.instance.membersOf(widget.chatId)) MergedChats.placeName(m.address).t].join(' · ') : _n.name;
                    return chat?.group == true ? (workspacesOf(_n)?.workspaceOf(widget.chatId)?.name ?? (channel ? '${_n.name} channel' : '${_n.name} group')) : (seen == null ? where : '$where · $seen');
                  },
                  builder: (context, words) => Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                ),
                ]);
                return menuTitle ? ChatTitleMenu(onOpen: openTitle, onMenu: chatMenu, child: label) : label;
              }),
            ),
          ])),
          footer: Padding(
            // The page (GhostPage's footer) leaves the screen's foot under it already, as a conversation of texts.
            padding: composerFootPadding(t),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_n.error != null)
                Padding(
                  padding: EdgeInsets.only(bottom: t.space(2)),
                  child: Text(_n.error!, style: pageText(t, t.fontSize('xs'), color: t.danger)),
                ),
              // The same box as a conversation of texts (lib/ui/chat/composer_box.dart), and a thread's too ([InboxComposer]).
              // Join where this account is not in the channel, who is typing, plugins' lines.
              WorkspaceChatBar(network: _n, chatId: widget.chatId, top: false),
              if (_n case final AccountHelper h)
                if (h.threadOrigin(widget.chatId) case final parent?)
                  Align(alignment:Alignment.centerLeft,child:WorkspaceButton(small:true,onPressed:(){
                    final chat=h.chatById(parent.$1);
                    if(chat!=null) openInboxChat(context,h,chat,message:parent.$2);
                  },child:const Text('Back to original'))),
              // Who is at work on an answer here (Claude, on its tasks).
              InboxBusyLine(network: _n, chatId: widget.chatId),
              if (!isWorkspaceChannel && !writable)
                Padding(
                  key: const ValueKey('inbox-read-only'),
                  padding: EdgeInsets.symmetric(vertical: t.space(2)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    AppIcon(channel ? Lucide.megaphone : Lucide.lock, size: 14, color: t.color('app-ink-3')),
                    SizedBox(width: t.space(1) + 2),
                    Flexible(
                      child: Text(
                        chat?.adminsWrite == true ? 'Only admins can post here'.t : 'You can\'t write in this chat.'.t,
                        textAlign: TextAlign.center,
                        style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')),
                      ),
                    ),
                  ]),
                ),
              if (!isWorkspaceChannel && writable && chat?.adminsWrite == true)
                Padding(
                  key: const ValueKey('inbox-read-only-admin'),
                  padding: EdgeInsetsDirectional.fromSTEB(t.space(3), 0, t.space(3), t.space(1)),
                  child: Row(children: [
                    AppIcon(Lucide.megaphone, size: 13, color: t.color('app-ink-3')),
                    SizedBox(width: t.space(1) + 2),
                    Expanded(child: Tr('Only admins can post here', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
                  ]),
                ),
              if (!inWorkspace && writable && _n is! ClaudeNetwork)
                _InboxTypingLine(network: _n, chatId: widget.chatId),
              if (writable) InboxComposer(key: _composer, jump: _jump, network: _n, chatId: widget.chatId, title: chat?.title ?? _n.name,
                  draft: widget.draft, validateDraft: widget.validateDraft),
            ]),
          ),
          // A workspace channel's topic over its messages (lib/ui/workspace/workspace_pages.dart).
          body: LinkPromptBody(child: ListenableBuilder(
            listenable: _updates,
            builder: (context, _) {
              final chat = _n.chatById(widget.chatId) ?? widget.fallback;
              final group = chat?.group ?? false;
              // Layout is independent of membership. DMs still open a person's profile.
              final flat = _n.id != 'sms';
              // The chat's own messages, newest first: a thread's replies are in its thread, with a line under the message
              // it hangs from (lib/inbox/threads.dart). Every message, where the network keeps no threads.
              final visible = _visibleRows(_n.shownMessages(widget.chatId));
              final view = _timeline = InboxTimeline(visible, previous: _timeline);
              final threads = view.threads;
              final list = view.newest;
              // A prepend shifts every visible index. Match by message ID so a
              // running animation, selection or image stays with its own row.
              late final places = view.places;
              if (_rowCache.length > list.length + 16) {
                _rowCache.removeWhere((id, _) => !places.containsKey(id));
              }
              List<String> quick() => ReactionUsage.quick(app, _n.reactionChoices, any: _n.anyReaction);
              // The thread open beside the chat, by the message it hangs from: in the shell's aside, or in the chat's own
              // panel where there is no shell.
              final inAside = AppShell.asideOf(context);
              final openThreadId = inAside != null && inAside.startsWith(_asideId('')) ? inAside.substring(_asideId('').length) : _threadRoot?.id;
              if (!_newFound && list.isNotEmpty) {
                _newFound = true;
                _firstNewId = _findFirstNew(list);
              }
              final newAt = flat ? _firstNewId : null;
              final stamp = _n.stampFor(widget.chatId);
              // One post of a bot's after another, drawn as one list where the first of them is (lib/ui/work/work_runs.dart).
              final runs = flat && _n is! ClaudeNetwork && WorkLook.of(app) == WorkLook.ledger && app.flag(WorkPrefs.posts)
                  ? _workRuns.of(list, from: newAt, alone: (m) => m.via == 'sms' || _poofing.containsKey(m.id) || threads.lineOf(m.id) != null || _n is AccountHelper && (_n as AccountHelper).childThread(widget.chatId, m.id) != null)
                  : const <String, WorkPosts>{};
              // Which person here is oneself, as the network knows them: the face by one's own lines, and who a mention means.
              final senders = core.inboxSenders([for (final m in list) (id: m.senderId, mine: m.mine)]);
              final myId = (_n is AccountHelper ? (_n as AccountHelper).selfFor(widget.chatId) : null) ?? (flat ? senders.author : '');
              final (mineBg, mineInk) = myBubble(t, app);
              // One of the chat's own messages, in bones, while they are read.
              Widget bone(BuildContext context, StandIn b) {
                final m = InboxMessage(id: b.id, text: b.text, date: b.at, mine: b.mine, sender: b.mine ? '' : b.name);
                return flat
                    ? InboxLine.skeleton(network: _n, chatId: widget.chatId, message: m, first: b.first)
                    : _InboxBubble(network: _n, chatId: widget.chatId, message: m, first: b.first, last: b.last, mineBg: mineBg, mineInk: mineInk);
              }
              return _n is ClaudeNetwork
              ? AssistantTasks(network: _n as ClaudeNetwork, threads: threads, open: _openThread, menu: _messageMenu, selected: openThreadId)
              : _withTopic(list.isEmpty && !_asked && _n.state == InboxState.ready
              // Its messages in bones until the network has answered once: "No messages yet" was said at once, of
              // every chat, before anything had been asked (lib/ui/chat/skeleton.dart).
              ? SkeletonChat(
                  label: 'Loading messages…',
                  group: flat,
                  row: bone)
              : list.isEmpty
              ? MenuTarget(open: chatMenu, child: Center(child: Text(_n.state != InboxState.ready ? 'Not signed in to ${_n.name}' : _n.filtersIn(widget.chatId).isNotEmpty && _n.filterIn(widget.chatId) != 'all' ? 'Nothing here'.t : 'No messages yet', style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3')))))
              // Dial-Up writes the chat as a chat room's transcript (lib/ui/chat/message_line.dart), as it does texts.
              // The down arrow over the list's foot, back to the newest message.
              : JumpToLatest(
                  controller: _scroll,
                  chat: _spot,
                  incoming: senders.incoming.map((i) => list[i].id),
                  // Left of the map's gutter, level with the bubbles' edge: at the list's own edge it stood over the
                  // map's foot and took the presses meant for its lowest lines.
                  inset: EdgeInsets.only(
                    right: ChatRail.gutterFor(list.length, context: context, small: isDialup(context) ? 14 : 38),
                    bottom: isDialup(context) ? 12 : t.space(3),
                  ),
                  child: isDialup(context)
              // Dial-Up's transcript has no thread lines yet: every message is written in it, a thread's replies
              // among them quoting what they answer, so nothing said is out of sight.
              ? _transcript(chat, threads.any ? visible.reversed.toList() : list)
              // The chat's map in the gutter at its right (lib/ui/chat/chat_rail.dart).
              : ChatRail(
                  controller: _scroll,
                  chat: _spot,
                  follow: (id) => followInboxChoice(context, _n, widget.chatId, list.where((m) => m.id == id).firstOrNull),
                  turns: _n is ClaudeNetwork,
                  marks: [for (final m in list) ChatMapData.inbox(m, _n, chat?.title ?? '')],
                  // Match the faces beside the messages.
                  face: flat ? (who, name, mine, size) => InboxFace(network: _n, chat: widget.chatId, id: mine ? myId : (list.any((m) => m.senderId == who) ? who : ''), name: name, mine: mine, size: size) : null,
                  // The list that can go straight to a row (lib/ui/chat/chat_rows.dart).
                  child: ChatListView.builder(
                  onMenu: chatMenu,
                  // A short wheel reversal should reuse the rows just read.
                  // Keep the margin fixed even on a very tall desktop display.
                  scrollCacheExtent: t.desktopMenus ? const ScrollCacheExtent.pixels(600) : null,
                  controller: _scroll,
                  sentAt: list.isNotEmpty && list.first.mine && !list.first.event ? list.first.date : null,
                  reverse: true,
                  padding: ChatRail.listPadding(t, list.length),
                  chat: _spot,
                  idOf: (i) => i < list.length ? list[i].rowId : 'earlier',
                  findChildIndexCallback: (key) => key is ValueKey<(String, String)> && key.value.$1 == 'inbox-row' ? places[key.value.$2] : null,
                  itemCount: list.length + (_loadingOlder ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= list.length) return SkeletonChat(label: 'Loading earlier messages…', most: 3, shrink: true, group: flat, row: bone);
                    final m = list[i];
                    final run = runs[m.rowId];
                    // Its line is in the list the first of its run draws.
                    if (run != null && run.first.$1.rowId != m.rowId) return SizedBox.shrink(key: ValueKey(('inbox-row', m.rowId)));
                    final asLine = flat && m.via != 'sms';
                    final older = i + 1 < list.length ? list[i + 1] : null;
                    final newer = i > 0 ? list[i - 1] : null;
                    final from = merged ? MergedChats.instance.originOf(m) : null;
                    bool differentSource(InboxMessage other) => other.via != m.via ||
                        from != null && MergedChats.instance.originOf(other) != from;
                    // Something that happened (a join, a pin) ends a run of bubbles, as a day's turn does.
                    // In a merged chat a run ends where the next came on another network, so each run says where.
                    final firstOfRun = older == null || older.event || older.mine != m.mine || older.sender != m.sender || differentSource(older) || m.date.difference(older.date).inMinutes > 10;
                    final lastOfRun = newer == null || newer.event || newer.mine != m.mine || newer.sender != m.sender || differentSource(newer) || newer.date.difference(m.date).inMinutes > 10;
                    final newDay = older == null || older.date.day != m.date.day || older.date.month != m.date.month || older.date.year != m.date.year;
                    // Flat lines start a new run on: someone else, another day, something that happened, a pause of five
                    // minutes or the New messages line, and the face, name and time are shown again.
                    final newRun = newDay || older.event || differentSource(older) || _whoOf(older) != _whoOf(m) || FlatLine.apart(older.date, m.date) || m.id == newAt;
                    // The oldest day held may go on in what the network has not given yet.
                    final talk = !newDay || (older == null && _hasOlder) ? null : DayTalk.of(i, (k) => list[k].date.millisecondsSinceEpoch, quiet: (k) => list[k].event);
                    final focused = _focusMessage == m.id;
                    final poofing = _poofing.containsKey(m.id);
                    final menu = _menus[m.rowId];
                    final childThread = _n is AccountHelper ? (_n as AccountHelper).childThread(widget.chatId, m.id) : null;
                    final thread = threads.lineOf(m.id);
                    final threadOpen = thread != null && openThreadId == m.id;
                    final newest = i == 0;
                    final of = <Object?>[
                      _n, widget.chatId, app, InboxSaid(m, stamp), flat, asLine, group, chat?.title, t,
                      ?from,
                      _n.account, _n.canReact, _n.anyReaction, _n.canReply, _n.replyIsThread, _n.hasProfiles,
                      menu,
                      newDay,
                      m.id == newAt,
                      focused, poofing, childThread,
                      if (run != null) ...[_focusMessage, for (final (post, _) in run) InboxSaid(post, stamp)],
                      if (asLine) ...[newRun, myId, if (newRun) ...inboxRunOf(_n, widget.chatId, m, myId)]
                      else ...[firstOfRun, lastOfRun, mineBg, mineInk, if (lastOfRun) messageWhen(m.date)],
                      if (thread != null) ...[
                        thread.count, thread.last.id, thread.last.mine, thread.last.sender,
                        thread.last.senderId, thread.last.text, thread.last.date, ago(thread.last.date),
                        myId, threadOpen, ...inboxRunOf(_n, widget.chatId, thread.last, myId),
                      ],
                    ];
                    final day = newDay ? dayHeading(m.date) : null;
                    // The day is told of every message of it as they come. It stands over its first message and is no part
                    // of that message's row, which is not made again for them.
                    Widget keep(Widget row, [Widget? held]) {
                      final said = held ?? SendBubble(key: const ValueKey('said'), newest: newest, child: row);
                      final wrapped = Column(key: ValueKey(('inbox-row', m.rowId)), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (day != null)
                          DayOver(chat: _spot, talk: talk, quiet: flat
                              ? DayTurn(day)
                              : Padding(
                                  padding: EdgeInsets.symmetric(vertical: t.space(3)),
                                  child: Text(day, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'))),
                                )),
                        said,
                      ]);
                      if (_rowCache.length >= _maxCachedRows) _rowCache.remove(_rowCache.keys.first);
                      _rowCache[m.rowId] = (of: of, row: row, newest: newest, said: said, day: day, talk: talk, wrapped: wrapped);
                      return wrapped;
                    }
                    final cached = _rowCache.remove(m.rowId);
                    if (cached != null && listEquals(cached.of, of)) {
                      if (cached.newest == newest && cached.day == day && cached.talk == talk) {
                        _rowCache[m.rowId] = cached;
                        return cached.wrapped;
                      }
                      return keep(cached.row, cached.newest == newest ? cached.said : null);
                    }
                    final row = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (m.id == newAt) NewMessagesDivider(key: const ValueKey('new-messages'), mark: '${_n.id}:${m.id}'),
                      // Something that happened, not something said: a small line across the middle, as Telegram draws
                      // its own.
                      if (m.event)
                        Padding(
                          key: ValueKey('event-${m.id}'),
                          padding: EdgeInsets.symmetric(horizontal: t.space(6), vertical: t.space(1) + 2),
                          child: Text(m.text, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-3'))),
                        )
                      else if (run != null)
                        WorkRun(key: ValueKey('run-${m.rowId}'), entries: workEntriesOf(run, menu: _messageMenu, focused: _focusMessage))
                      else ...[
                      ColoredBox(color: focused ? t.color('app-accent').withValues(alpha: .12) : const Color(0x00000000), child: Poof(
                        key: ValueKey('poof-${m.rowId}'),
                        gone: poofing,
                        side: m.mine && !asLine ? AxisDirection.right : AxisDirection.left,
                        onDone: () => _deleteMessage(m.id),
                        child: _hover(m, asLine
                            ? InboxLine(key: ValueKey(m.rowId), network: _n, chatId: widget.chatId, message: m, first: newRun, myId: myId, unnamed: group ? null : chat?.title, onMenu: () => _messageMenu(m), onReact: (emoji) => _react(m, emoji), onEditedTap: () => _showOriginal(m))
                            : GestureDetector(
                                onLongPress: () => _messageMenu(m),
                                onSecondaryTap: () => _messageMenu(m),
                                child: _InboxBubble(key: ValueKey(m.rowId), network: _n, chatId: widget.chatId, message: m, first: firstOfRun, last: lastOfRun, mineBg: mineBg, mineInk: mineInk, onReactionsTap: () => _messageMenu(m), onEditedTap: () => _showOriginal(m)),
                              ),
                          quick: quick),
                      )),
                      if (childThread != null && _n is AccountHelper)
                        Align(alignment: Alignment.centerLeft, child: WorkspaceButton(small: true, onPressed: () {
                          final h = _n as AccountHelper;
                          final c = h.chatById(childThread) ?? InboxChat(network: h.id, id: childThread, title: h.channelOf(childThread)?.name ?? 'Thread', group: true, date: m.date);
                          openInboxChat(this.context, h, c);
                        }, child: const Text('Open thread'))),
                      // Its thread's line under it, where it has one: under a line's words, or at a bubble's side.
                      Unfold(from: Alignment.topCenter, child: thread == null ? null : ThreadLine(
                        key: ValueKey('thread-line-${m.id}'),
                        count: thread.count,
                        who: thread.last.id.isEmpty ? '' : _nameIn(thread.last, unnamed: group ? null : chat?.title),
                        words: thread.last.text,
                        face: (size) => InboxFace(network: _n, chat: widget.chatId, id: thread.last.mine ? myId : thread.last.senderId, name: _nameIn(thread.last, unnamed: group ? null : chat?.title), mine: thread.last.mine, size: size),
                        at: thread.last.date,
                        indent: asLine ? FlatLine.wordsLeft(t) : 0,
                        end: !asLine && m.mine,
                        open: threadOpen,
                        onOpen: () => _openThread(m),
                        onJump: () => _jump(m.id),
                        onWrite: menu.contains(core.MessageAction.thread)
                            ? () => _openThread(m, write: true) : null,
                      )),
                      ],
                    ]);
                    return keep(row);
                  },
                ),
                ),
                ));
            },
          )),
        )));
        // A thread open beside the chat where there is no shell to hold it in its aside (a test of this screen).
        final root = _threadRoot;
        if (root == null || threadPlaceOf(this.context) == ThreadPlace.page) return page;
        return BesideThread(
          chat: page,
          panel: InboxThreadPanel(key: const ValueKey('thread-panel'), network: _n, chatId: widget.chatId, root: root, chat: chat?.title ?? _n.name, write: _threadWrite,target:_threadTarget,draft:_threadDraft,onClose: () => setState(() => _threadRoot = null)),
        );
      },
    );
  }
}

extension on _InboxChatScreenState {
  /// The chat as Dial-Up writes it: "Name: words" lines in one white well, the day's turn and where the chat starts
  /// said by the room's Host, and pictures, files and link cards under the line they came with (lib/ui/chat/message_line.dart).
  Widget _transcript(InboxChat? chat, List<InboxMessage> list) {
    final group = chat?.group ?? false;
    final more = _hasOlder;
    return Transcript(
      child: ChatRail.timeline(
        controller: _scroll, chat: _spot, turns: _n is ClaudeNetwork,
        marks: [for (final m in list) ChatMapData.inbox(m, _n, chat?.title ?? '')],
        itemCount: list.length,
        itemBuilder: (context, i) {
          // The well's own colours (a look may write its chat on another ground than its pages': `.parchment`).
          final c = DialupColors.of(context.tokens);
          final m = list[i];
          final older = i + 1 < list.length ? list[i + 1] : null;
          final newer = i > 0 ? list[i - 1] : null;
          final lastOfRun = newer == null || newer.mine != m.mine || newer.sender != m.sender || newer.date.difference(m.date).inMinutes > 10;
          final newDay = older == null || older.date.day != m.date.day || older.date.month != m.date.month || older.date.year != m.date.year;
          final failed = m.state == 'failed';
          final who = m.mine ? 'You' : (group ? _nameIn(m) : (chat?.title ?? _n.name));
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (older == null && !more) ...[
              HostLine('*** You are in "${chat?.title ?? _n.name}". ***'),
              // Signal seals every chat end to end; the other networks' chats are not, so they say nothing.
              if (_n.id == 'signal') const HostLine('Messages here are sealed end to end.'),
            ],
            if (newDay) HostLine.day(m.date),
            if (m.event) HostLine('*** ${m.text} ***') else
            Poof(
              key: ValueKey('poof-${m.rowId}'),
              gone: _poofing.containsKey(m.id),
              side: m.mine ? AxisDirection.right : AxisDirection.left,
              onDone: () => _deleteMessage(m.id),
              child: ShownWords(
                key: ValueKey(m.rowId),
                facts: inboxFacts(_n, widget.chatId, m),
                builder: (_, shown) => MessageLine(
                name: who,
                nameColor: m.mine ? c.nameMine : (group ? c.nameFor(m.sender) : c.nameTheirs),
                mine: m.mine,
                body: shown?.bubble ?? m.shownText,
                reactions: [for (final r in m.reactions) r.emoji],
                onReactionsTap: () => _messageMenu(m),
                // A group's lines as a circle's are: a mention or a name pressed for its profile card, and an edit said.
                mentions: group ? _mentionsIn(m, shown?.bubble ?? m.text,_n) : const [],
                mentionStyle: mentionStyle(context.tokens, on: c.ink),
                onMention: group ? (x) => _openMention(context,_n,widget.chatId,x,(shown?.bubble ?? m.text).substring(x.start,x.end)) : null,
                onNameTap: !group || m.mine || m.senderId.isEmpty || !_n.hasProfiles ? null : () => showProfile(context, ProfileSubject.on(_n, id: m.senderId, name: m.sender)),
                edited: group && m.edited ? 'Edited' : null,
                onEditedTap: () => _showOriginal(m),
                translation: shown,
                media: _inboxMedia(_n, m, c.ink),
                // An app's cards (Slack's alerts), then a card for each link.
                under: [...inboxCards(context, m, onMenu: () => _messageMenu(m)), ..._linkCards(context, m, onMenu: () => _messageMenu(m))],
                status: failed ? 'Not sent' : (lastOfRun ? messageWhen(m.date) : null),
                failed: failed,
                faded: m.state == 'sending',
                onLongPress: (_) => _messageMenu(m),
              )),
            ),
          ]);
        },
      ),
    );
  }
}

/// What an edited message said before: the original, and any wording between it and now, each copied with a press.
/// Edited before this device saw it, there is nothing to show: the network keeps no earlier words.
void showInboxOriginal(BuildContext context, InboxNetwork network, InboxMessage m) {
  if (m.versions.isEmpty) {
    showChoices(context, title: 'Edited before Uplink saw it. ${network.name} doesn\'t keep what it said first.', choices: const []);
    return;
  }
  void copy(String text) => unawaited(copyWithFeedback(context, text, 'Copied'));

  showChoices(context, title: 'First sent as:\n${m.original}', choices: [
    Choice('Copy original', Lucide.copy, () => copy(m.original!)),
    // Edited more than once: each wording on the way, oldest first.
    for (final (i, v) in m.versions.skip(1).indexed) Choice(v, Lucide.clock, () => copy(v), hint: 'Edit ${i + 1} · press to copy'),
  ]);
}

/// Remove a message from the conversation or one of its threads. Some
/// adapters publish their own error, others reject the operation directly.
Future<void> deleteInboxMessage(BuildContext context, InboxNetwork network, String chatId, String id, {required bool forEveryone}) async {
  try {
    await network.deleteMessage(chatId, id, forEveryone: forEveryone);
  } catch (e) {
    if (context.mounted) toast(context, 'Couldn\'t delete the message: $e', tone: GlacierToastTone.danger);
  }
}

/// Puts [emoji] on [m], or takes it off where it is this account's already; says why where the network refuses.
Future<void> inboxReact(BuildContext context, InboxNetwork network, String chatId, InboxMessage m, String emoji) async {
  // Taken off as the network has it, which may write the same emoji otherwise.
  final given = core.inboxReaction([for (final r in m.reactions) if (r.mine) r.emoji], emoji);
  final remove = given != null;
  // Counted, so the reactions given most are offered first (GMFB-175); taking one off is not.
  if (!remove) ReactionUsage.note(AppState.of(context), emoji);
  try {
    await network.react(chatId, m.id, given ?? emoji, remove: remove);
  } catch (e) {
    if (context.mounted) toast(context, 'Couldn\'t react: ${'$e'.replaceFirst(RegExp(r'^(Bad state|StateError|Unsupported operation): '), '')}', tone: GlacierToastTone.danger);
  }
}

/// A message of a chat on another network pressed and held, in the chat or in a thread's view: react, reply, copy,
/// see what it said before, translate, or delete it. [onThread] where a reply goes into the message's thread (the
/// chat has threads: Slack's, Google Chat's), in place of [onReply], a reply that quotes; neither where the network
/// takes no replies. [onDelete] is told whether it goes for everyone.
bool inboxMessageSent(InboxMessage message) => _lineOf(message).stage == core.Stage.sent;

// A single immutable message can appear in a chat, a thread, and several menus.
final _lines = Expando<core.InboxLine>();
core.InboxLine _lineOf(InboxMessage m) => _lines[m] ??= core.inboxLine((
  mine: m.mine, event: m.event, state: m.state, text: m.text, shown: m.shownText.isNotEmpty,
  sender: m.sender, id: m.senderId, reply: m.replyTo != null,
  media: [
    for (final item in m.media)
      (kind: item.kind, local: item.path != null, thumbnail: item.thumbPath != null, requested: item.thumbId != null),
  ],
));

/// Rows of an open inbox or thread change together.
void prepareInboxWords(InboxNetwork network, Iterable<InboxMessage> messages) =>
    MessageFormat.prepare<InboxMessage>(messages, (m) => m.text, (m) => _mentionsIn(m, m.text, network));

// A linked chat's current writer can differ from the service that owns this
// message. A visible reaction is not necessarily one that adapter can toggle.
bool _canReactTo(InboxNetwork network, InboxMessage message) =>
    network.canReact && (network is! MergedChats || network.originOf(message)?.network?.canReact == true);

core.MessageFacts _inboxMessageFacts(InboxNetwork network, String chatId, InboxMessage m, {
  required bool writable, required bool reply, required bool thread, required bool edit,
}) => (
    stage: _lineOf(m).stage,
    facts: [
      if (!writable) core.MessageFact.readOnly,
      if (_canReactTo(network, m)) core.MessageFact.react,
      if (reply && (network is MergedChats || network.canReply)) core.MessageFact.reply,
      if (network.replyIsThread) core.MessageFact.replyIsThread,
      if (thread) core.MessageFact.thread,
      if (m.shownText.isNotEmpty) core.MessageFact.visible,
      if (m.mine) core.MessageFact.mine,
      if (edit && m.mine && network.canEdit(chatId, m)) core.MessageFact.edit,
      if (m.edited) core.MessageFact.original,
      if (network.canDeleteForEveryone(chatId, m)) core.MessageFact.deleteEveryone,
    ],
  );

void showInboxMessageMenu(
  BuildContext context,
  InboxNetwork network,
  String chatId,
  InboxMessage m, {
  List<core.MessageAction>? menu,
  VoidCallback? onThread,
  VoidCallback? onCreateReaction,
  VoidCallback? onReply,
  ValueChanged<String>? onSelection,
  VoidCallback? onEdit,
  required ValueChanged<bool> onDelete,
}) {
  HapticFeedback.mediumImpact();
  late final choices = ReactionUsage.ordered(AppState.of(context), network.reactionChoices, any: network.anyReaction);
  final given = [for (final r in m.reactions) if (r.mine) r.emoji];
  final actions = menu ?? core.messageMenu(core.ChatKind.network, _inboxMessageFacts(
    network, chatId, m, writable: workspaceCanWrite(network, chatId),
    reply: onReply != null, thread: onThread != null, edit: onEdit != null,
  ));
  final offers = actions.contains;
  final selectable = onSelection != null && network is MergedChats && offers(core.MessageAction.reply) && network.canQuote(chatId, m);
  final selection = RightClick.selected;
  final excerpt = selectable && selection != null ? core.linkedExcerpt(m.shownText, selection) : null;
  showMessageChoices(context, header: offers(core.MessageAction.react)
      ? InboxReactionRow(
          choices: choices,
          mine: core.inboxReactions(given, choices).toSet(),
          onPick: (emoji) {
            Navigator.of(context, rootNavigator: true).pop();
            inboxReact(context, network, chatId, m, emoji);
          },
          onMore: network.anyReaction
              ? () {
                  Navigator.of(context, rootNavigator: true).pop();
                  pickReaction(context, onPick: (emoji) => inboxReact(context, network, chatId, m, emoji), onCreate: onCreateReaction);
                }
              : null,
        )
      : null, sections: [
    [
      // A reply and a thread are one thing on some networks (Slack), which then offer the thread alone.
      if (offers(core.MessageAction.reply)) Choice('Reply', LucideMore.reply, onReply!),
      if (selectable) Choice('Reply to selection'.t, LucideMore.reply, () async {
        final words = excerpt ?? await push<String>(context, (_) => LinkedExcerptPage(person: chatId, message: m));
        if (words != null && context.mounted) onSelection(words);
      }),
      if (offers(core.MessageAction.thread) && onThread != null) Choice('Reply in thread', Lucide.messageSquare, onThread),
      if (offers(core.MessageAction.copy)) copyChoice('Copy', m.shownText),
      if (offers(core.MessageAction.copy)) ?torrentMessageChoice(context, m.shownText),
      if (offers(core.MessageAction.follow)) ?followInboxChoice(context, network, chatId, m),
      if (offers(core.MessageAction.edit)) Choice('Edit', Lucide.penLine, onEdit!),
    ],
    [
      // A workspace's own lines (lib/ui/workspace/workspace_pages.dart): pin, and plugins' (Slots.workspaceMessage).
      if (offers(core.MessageAction.tools)) ...workspaceMessageChoices(context, network, chatId, m),
      if (offers(core.MessageAction.original)) Choice('Show original', Lucide.clock, () => showInboxOriginal(context, network, m)),
    ],
    translateChoices(context, inboxFacts(network, chatId, m)),
    [
      if (offers(core.MessageAction.deleteEveryone)) Choice('Delete for everyone', Lucide.trash2, () => onDelete(true), danger: true),
      Choice(offers(core.MessageAction.deleteMine) ? 'Delete for me' : 'Delete', Lucide.trash2, () => onDelete(false), danger: true),
    ],
  ]);
}

/// Slack can supply previews that a public link fetch cannot reproduce.
List<Widget> _linkCards(BuildContext context, InboxMessage message, {VoidCallback? onMenu}) {
  // A page or an issue its card is about is that card's to draw, however either writes the address.
  final work = [for (final card in message.cards) ?workLinkOf(card)?.key];
  final addresses = <String>[
    for (final card in message.cards) ...[?card.source, ?card.link, for (final image in card.images) image.url],
  ];
  return linkCardsUnder(
    context,
    message.shownText,
    skip: (url) => core.workAttached(url: url, addresses: addresses, subjects: work),
    onMenu: onMenu,
  );
}

/// The facts a plugin that shows a message's words otherwise is asked by (the Translate plugin,
/// lib/plugins/translate.dart): none for the person's own, or one still going.
MessageFacts? inboxFacts(InboxNetwork network, String chatId, InboxMessage m) {
  if (!_lineOf(m).facts) return null;
  return MessageFacts(thread: -1, senders: [m.sender], text: m.text, contact: false, outgoing: false, date: m.date, id: '${network.id}:$chatId:${m.id}', network: network.id);
}

/// Who wrote [m], by anything that tells one writer from another.
String _whoOf(InboxMessage m) => _lineOf(m).author;

/// Who wrote [m] in a group, as its line says it: "You" for yourself, as in a circle.
String _nameIn(InboxMessage m, {String? unnamed}) => m.mine ? 'You' : (m.sender.isEmpty ? (unnamed ?? 'Someone') : m.sender);

/// Someone's face in a group on another network: the picture the network has of them, else their initials on their
/// colour. Your own is the network's picture of you where it is held, else your profile's, as in a circle.
class InboxFace extends StatelessWidget {
  const InboxFace({super.key, this.chat, required this.network, required this.id, required this.name, required this.mine, required this.size});
  final InboxNetwork network;

  final String? chat;

  /// The network's own id for them; '' where not known.
  final String id;
  final String name;
  final bool mine;
  final double size;

  @override
  Widget build(BuildContext context) {
    final photo = id.isEmpty ? null : network.faceOf(id);
    final helper = network;
    if (photo == null && helper is AccountHelper) helper.requestFace(id, chat: chat);
    Widget face(String? name) => Avatar(people: [Person(address: '${network.id}:${id.isEmpty ? name : id}', name: name, photo: photo)], size: size, presence: !mine);
    if (!mine) return face(name);
    return ListenableBuilder(
      listenable: Me.instance,
      builder: (context, _) {
        final own = Me.instance.shownName.isNotEmpty ? Me.instance.shownName : (network.account ?? '').replaceFirst('@', '');
        return (photo == null ? faceOfPicture(context, Me.instance.pictureSharp, size) : null) ?? face(own.isEmpty ? 'You' : own);
      },
    );
  }
}

/// Linked phone replies carry their quote in the body. Size only the answer,
/// keeping the original text intact for quoting, copying and reactions.
Widget? _inboxEmoji(BuildContext context, InboxMessage m, String text, List<InlineSpan> after) {
  if (m.media.isNotEmpty || m.cards.isNotEmpty || m.event) return null;
  final reply = (m.via == 'uplink' || m.via == 'sms') && m.replyTo == null && text.startsWith('> ')
      ? core.readAnswer(text)
      : null;
  final emoji = largeMessageEmoji(context, reply?.text ?? text, after: after);
  if (emoji == null || reply == null) return emoji;
  final t = context.tokens;
  return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
    FlatQuote(who: '', text: reply.quote, ink: t.color('app-ink')),
    SizedBox(height: t.space(1)),
    emoji,
  ]);
}

/// [m]'s words, with their links and mentions pressable, in a bubble or on the page.
class _InboxWords extends StatelessWidget {
  final String chatId;
  const _InboxWords({required this.chatId,required this.network, required this.message, required this.text, required this.ink, required this.style, this.shown, this.mentionOn, this.after = const []});
  final InboxNetwork network;

  /// The translation [text] is of, where it is one.
  final ShownView? shown;
  final InboxMessage message;

  /// The words shown: the message's own, or a plugin's in their place.
  final String text;
  final Color ink;
  final TextStyle style;

  /// The ink a mention is drawn in on a bubble of one's own colour.
  final Color? mentionOn;
  final List<InlineSpan> after;

  @override
  Widget build(BuildContext context) => wordsLanding(shown, ink: ink, child: LinkedText(
        text,
        source: message,
        ink: ink,
        style: style,
        after: after,
        // Who an "@" means, as the network said (or the "@username" written, where it said nothing or the words shown are a
        // translation), pressed for their profile.
        mentions: _mentionsIn(message, text,network),
        mentionStyle: mentionStyle(context.tokens, on: mentionOn),
        onMention: (x) => _openMention(context,network,chatId,x,text.substring(x.start,x.end)),
      ));
}

void _quoteJump(BuildContext context,InboxNetwork n,String chat,String id) {
  final screen=context.findAncestorStateOfType<_InboxChatScreenState>();
  if(screen!=null && screen.widget.chatId==chat) {screen._jump(id);return;}
  final c=n.chatById(chat);
  if(c!=null) openInboxChat(context,n,c,message:id);
}

List<Mention> _mentionsIn(InboxMessage m, String text, InboxNetwork n) {
  final source = core.inboxMentions(
    workspace: n is AccountHelper && n.workspaceMessaging,
    via: m.via, original: text == m.text, explicit: m.mentions.isNotEmpty,
  );
  return switch (source) {
    core.InboxMentions.none => const [],
    core.InboxMentions.provider => [for (final e in m.mentions) Mention(e.start, e.length, 'n:${e.user}')],
    core.InboxMentions.explicit => inboxMentions(m),
    core.InboxMentions.handles => handleMentions(text),
  };
}

void _openMention(BuildContext context, InboxNetwork n, String chat, Mention x, String words) {
  if (n is AccountHelper && n.workspaceMessaging) {
    final ws = n.workspaceOf(chat);
    if (ws == null) return;
    final target = core.inboxMentionTarget(
      network: n.id, team: ws.id, id: x.id, connected: ws.connected, synced: n.synced(ws.id), hidden: n.hidden(ws.id),
    );
    if (target == null) return;
    if (target.channel case final address?) {
      final c = n.chatById(address);
      if (c != null && n.channelOf(address)?.member == true) {
        openInboxChat(context, n, c);
      } else {
        toast(context, 'Channel unavailable');
      }
    } else {
      openWorkspacePage(
        context,
        WorkspaceProfilePage(
          network: n,
          workspace: ws.id,
          member: WorkspaceMember(id: target.user, name: words.substring(1)),
        ),
        target.path,
      );
    }
    return;
  }
  showProfile(context, subjectOfMention(x.id, words: words, network: n));
}

/// What [m] says, for the list a line of it is held by ([DrawnFor]): most networks make a chat's messages anew at each
/// event, and a line is drawn again only where its own says something else ([sameInboxMessage]).
class InboxSaid {
  InboxSaid(this.m, [this.stamp = 0]) : _times = [for (final c in m.cards) if (c.date case final at?) messageWhen(at)];
  final InboxMessage m;

  /// How far its chat had come ([InboxNetwork.stampFor]).
  final int stamp;

  /// The time on its cards, in the words of the day it was drawn on.
  final List<String> _times;

  /// Whether something for it is asked for as its line is built, so that one is built at each event as ever: a picture
  /// still to come, and so asked for again where it failed ([InboxMediaView], [InboxSticker]), or what GitHub says of a
  /// link, asked for again once that is old (lib/ui/work/work_watch.dart).
  bool get _asks => _lineOf(m).refresh;

  @override
  bool operator ==(Object other) =>
      other is InboxSaid &&
      listEquals(_times, other._times) &&
      (_asks ? identical(m, other.m) && stamp == other.stamp : identical(m, other.m) || sameInboxMessage(m, other.m));

  @override
  int get hashCode => m.id.hashCode;
}

/// What the first line of a run draws besides its message, for the same list: the time over it, in the words of today,
/// and the face of who wrote it. A face not here yet is asked for, as [InboxFace] does when it is built.
List<Object?> inboxRunOf(InboxNetwork n, String chat, InboxMessage m, String myId) {
  final who = m.mine ? myId : m.senderId;
  final face = who.isEmpty ? null : n.faceOf(who);
  if (face == null && n is AccountHelper) n.requestFace(who, chat: chat);
  return [messageWhen(m.date), face];
}

/// One message of a group on another network, as a channel's line: the same line a circle's chat is drawn with
/// (lib/ui/chat/flat_line.dart), with what a network's message has in it.

class InboxLine extends StatelessWidget {
  const InboxLine({super.key, required this.network, required this.chatId, required this.message, required this.first, required this.myId, required this.onMenu, required this.onReact, required this.onEditedTap, this.inThread = false, this.unnamed});

  /// Stand-in lines have no real message to act on.
  const InboxLine.skeleton({super.key, required this.network, required this.chatId, required this.message, required this.first, this.inThread = false})
      : myId = '', unnamed = null, onMenu = null, onReact = null, onEditedTap = null;

  /// What someone the network gives no name is called: the chat's name, in a chat with one person (a thread's view
  /// draws lines there too); "Someone" where not given.
  final String? unnamed;

  /// Drawn in its thread's own view (lib/ui/inbox/inbox_thread.dart): the quote of the message the thread hangs from is left
  /// out, the message being at the view's top.
  final bool inThread;
  final InboxNetwork network;
  final String chatId;
  final InboxMessage message;

  /// The first of a run from one person.
  final bool first;

  /// Oneself, as the network knows them; '' where not known.
  final String myId;

  /// Pressed and held, or with a mouse's other button; the plus after its reactions.
  final VoidCallback? onMenu;

  /// One of its reactions pressed: yours goes on, or off.
  final ValueChanged<String>? onReact;

  /// A press on "(edited)": what it said before.
  final VoidCallback? onEditedTap;

  /// Someone else's message that mentions you: by your id on the network, or the username the account here goes by.
  bool get _mentionsMe => core.inboxPing(
    mine: message.mine, mentioned: message.mentioned, me: myId, account: network.account,
    ids: [for (final mention in _mentionsIn(message, message.text, network)) mention.id],
  );

  @override
  Widget build(BuildContext context) => ShownWords(facts: inboxFacts(network, chatId, message), builder: _build);

  Widget _build(BuildContext context, ShownView? shown) {
    final t = context.tokens;
    final m = message;
    final going = _lineOf(m).stage == core.Stage.sending, failed = _lineOf(m).stage == core.Stage.failed;
    final react = _canReactTo(network, m) && inboxMessageSent(m);
    final name = _nameIn(m, unnamed: unnamed);
    final from = network is MergedChats ? (network as MergedChats).originOf(m) : null;
    // A card where the network says something of its people (InboxNetwork.hasProfiles); elsewhere a press does nothing.
    final who = _lineOf(m).profile && network.hasProfiles ? ProfileSubject.on(network, id: m.senderId, name: name) : null;
    return FlatLine(
      name: name,
      hasPhotos: _lineOf(m).photos.isNotEmpty,
      at: m.date,
      first: first,
      face: (size) => InboxFace(network: network, chat: chatId, id: m.mine ? myId : m.senderId, name: name, mine: m.mine, size: size),
      badgeFlex: from == null ? 0 : 2,
      badge: m.via == null ? null : (_) {
        final mark = KeyedSubtree(key: ValueKey('via-${m.id}'), child: viaMark(context, m.via!, size: 16));
        if (from == null) return mark;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          mark,
          Flexible(child: Text(linkedDestinationName(from), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
        ]);
      },
      mentionsMe: _mentionsMe,
      onMenu: onMenu,
      onPerson: who == null ? null : () => showProfile(context, who),
      reactions: [for (final r in m.reactions) (emoji: r.emoji, count: r.count, mine: r.mine)],
      reactionsKey: ValueKey('reactions-${m.id}'),
      loadReactionWho: _reactionLoaders(network, chatId, m),
      onReact: react ? onReact : null,
      onAddReaction: react ? onMenu : null,
      body: (context, maxWidth) => messageOpacity(sending: going, child: _body(context, shown)),
      foot: failed
          ? Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('Not sent', style: pageText(t, t.fontSize('xs'), color: t.danger)),
            )
          : null,
    );
  }

  /// What it says: the message it answers, what came with it, its words, and the cards of their links.
  Widget _body(BuildContext context, ShownView? shown) {
    final t = context.tokens;
    final m = message;
    final ink = t.color('app-ink');
    final text = shown?.bubble ?? m.shownText;
    final style = pageText(t, t.chatTextSize, color: ink, height: 1.4);
    final edited = m.edited ? editedMark(style, ink, key: ValueKey('edited-${m.id}'), onTap: onEditedTap) : null;
    final after = <InlineSpan>[?edited, if (shown != null) translationMark(shown, ink)];
    final jumbo = _inboxEmoji(context, m, text, after);
    final quoted = (m.replyText ?? '').trim();
    final media = _inboxMedia(network, m, ink, card: true);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (m.replyTo != null && !(inThread && m.replyTo == m.thread))
        Padding(
          padding: EdgeInsets.only(bottom: t.space(1)),
          child: HoverTarget(child: GestureDetector(onTap:()=>_quoteJump(context,network,chatId,m.replyTo!),child:FlatQuote(key: ValueKey('inbox-quote-${m.id}'), who: m.replySender ?? '', text: quoted.isEmpty ? 'A message' : quoted, ink: ink))),
        ),
      for (final (i, item) in media.indexed)
        Padding(
          padding: EdgeInsets.only(bottom: i + 1 < media.length ? t.space(1) : text.isEmpty ? 0 : FlatLine.captionGap(context)),
          child: item,
        ),
      if (jumbo != null)
        jumbo
      else if (text.isNotEmpty)
        _InboxWords(chatId:chatId,network: network, message: m, text: text, shown: shown, ink: ink, style: style, after: after)
      else if (edited != null)
        Text.rich(TextSpan(children: [edited]), style: style),
      // An app's cards (Slack's alerts: lib/ui/inbox/inbox_cards.dart).
      ...inboxCards(context, m, onMenu: onMenu),
      // A card for each link, while Link previews is on.
      ..._linkCards(context, m, onMenu: onMenu),
    ]);
  }
}

/// One message of a chat with one person as a bubble: its words, what came with it, its reactions and how its sending
/// went.
class _InboxBubble extends StatelessWidget {
  const _InboxBubble({super.key, required this.network, required this.chatId, required this.message, required this.first, required this.last, required this.mineBg, required this.mineInk, this.onReactionsTap, this.onEditedTap});

  /// A press on "Edited": what it said before.
  final VoidCallback? onEditedTap;

  /// A press on its reactions: the message's menu, to add one or take yours off.
  final VoidCallback? onReactionsTap;
  final InboxNetwork network;
  final String chatId;
  final InboxMessage message;
  final bool first, last;
  final Color mineBg, mineInk;

  @override
  Widget build(BuildContext context) => ShownWords(facts: inboxFacts(network, chatId, message), builder: _build);

  /// The bubble, saying [shown]'s words where a plugin shows them otherwise, with the words as they came in a card over it.
  Widget _build(BuildContext context, ShownView? shown) {
    final t = context.tokens;
    final m = message;
    final text = shown?.bubble ?? m.shownText;
    final maxWidth = t.chatBubbleWidth(MediaQuery.sizeOf(context).width, 0.75);
    final media = _inboxMedia(network, m, m.mine ? mineInk : t.color('app-ink'));
    final photos = media.any((item) => item is PhotoStack);
    final round = Radius.circular(lookCorner(t, '1.125rem', most: 1));
    final tight = Radius.circular(lookCorner(t, '0.375rem', most: 1));
    final failed = m.state == 'failed';
    final cardsOnly = text.isEmpty && m.media.isEmpty && m.replyTo == null && m.cards.isNotEmpty;
    // A sticker or photo alone has no bubble behind it.
    final mediaOnly = isStickerAlone(m) || (photos && media.length == 1 && text.isEmpty && m.replyTo == null);
    final jumbo = _inboxEmoji(context, m, text, [if (shown != null) translationMark(shown, t.color('app-ink'))]);
    final bubble = cardsOnly
        ? ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: inboxCards(context, m)))
        : mediaOnly
          ? media.single
          : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: photos ? PhotoStack.maxAcross(context) : maxWidth),
            child: BoneWhole(child: Container(
              padding: jumbo == null ? t.chatBubblePadding : null,
              decoration: jumbo == null ? BoxDecoration(
                // The conversation's own colours (lib/appearance/backgrounds.dart): a white bubble on the light page has a line round it.
                color: m.mine ? mineBg : theirBubble(t, onBackground: false),
                border: chatBubbleRim(t, m.mine, mineBg),
                borderRadius: BorderRadius.only(
                  topLeft: !m.mine && !first ? tight : round,
                  bottomLeft: !m.mine && !last ? tight : round,
                  topRight: m.mine && !first ? tight : round,
                  bottomRight: m.mine && !last ? tight : round,
                ),
              ) : null,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                // The message it answers, quoted at its head.
                if (m.replyTo != null) HoverTarget(child: GestureDetector(onTap:()=>_quoteJump(context,network,chatId,m.replyTo!),child:InboxQuote(sender: m.replySender, text: m.replyText, ink: m.mine && jumbo == null ? mineInk : t.color('app-ink')))),
                for (final item in media) Padding(padding: EdgeInsets.only(bottom: text.isEmpty ? 0 : t.space(2)), child: item),
                // Links underlined and opened by a press, as in a conversation of texts.
                if (jumbo != null)
                  jumbo
                else if (text.isNotEmpty)
                  _InboxWords(
                    shown: shown,
                    chatId:chatId,network: network,
                    message: m,
                    text: text,
                    ink: m.mine ? mineInk : t.color('app-ink'),
                    style: pageText(t, t.chatTextSize, color: m.mine ? mineInk : t.color('app-ink'), height: 1.3),
                    after: [if (shown != null) translationMark(shown, m.mine ? mineInk : t.color('app-ink'))],
                    mentionOn: m.mine ? mineInk : null,
                  ),
              ]),
            )),
          );
    return Padding(
      padding: EdgeInsets.only(top: first ? t.space(2) : 2),
      child: Column(crossAxisAlignment: m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        // Its reactions over the bubble's lower edge, as under a text (lib/ui/chat/thread.dart); the bar a computer's mouse
        // brings up by its top corner (lib/ui/chat/message_hover_bar.dart).
        MessageHoverAnchor(
          mine: m.mine,
          child: _withReactions(context, network, chatId, m, onReactionsTap, messageOpacity(sending: m.state == 'sending', child: bubble)),
        ),
        // An app's cards (Slack's alerts: lib/ui/inbox/inbox_cards.dart), under the bubble.
        if (!cardsOnly) ...inboxCards(context, m),
        // And a card for each, while Link previews is on: the plugin's own, as under a text.
        ..._linkCards(context, m),
        // Changed since it was sent, said under it as under a text (lib/ui/chat/thread.dart); a press shows the original.
        if (m.edited)
          GestureDetector(
            key: ValueKey('edited-${m.id}'),
            onTap: onEditedTap,
            child: Padding(
              padding: EdgeInsetsDirectional.only(top: 3, start: t.space(2), end: t.space(2)),
              child: HoverTarget(enabled: onEditedTap != null, child: Text('Edited', style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-3')))),
            ),
          ),
        if (last || failed)
          Padding(
            padding: EdgeInsetsDirectional.only(top: 2, start: t.space(2), end: t.space(2)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              // In a merged chat, where it came or went (lib/inbox/merged_chats.dart).
              if (m.via != null) KeyedSubtree(key: ValueKey('via-${m.id}'), child: viaMark(context, m.via!, size: 16)),
              Text(
                failed ? 'Not sent' : messageWhen(m.date),
                style: pageText(t, t.fontSize('xs'), color: failed ? t.danger : t.color('app-ink-3')),
              ),
            ]),
          ),
      ]),
    );
  }
}

/// What the list's tab shows where a network has no chats.
Widget inboxEmpty(BuildContext context, InboxNetwork network) {
  final t = context.tokens;
  return Padding(
    padding: EdgeInsets.all(t.space(6)),
    child: SettingsEmpty(
      icon: inboxMark(network, size: 28),
      title: network.state == InboxState.ready ? 'No chats yet' : 'Not signed in to ${network.name}',
      body: Text(network.state == InboxState.ready ? 'Chats on ${network.name} appear here as they come.' : 'Sign in from Settings › ${network.name}.'),
    ),
  );
}

// --- signing in ------------------------------------------------------------------------------------------------------

Widget _icon(LucideIcon icon) => AppIcon(icon, size: 18);

/// Signing in to Bluesky: a handle and an app password that may read direct messages.
class BlueskySignInScreen extends StatefulWidget {
  const BlueskySignInScreen({super.key, required this.network});
  final Bluesky network;

  @override
  State<BlueskySignInScreen> createState() => _BlueskySignInScreenState();
}

class _BlueskySignInScreenState extends State<BlueskySignInScreen> {
  final _handle = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _handle.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_handle.text.trim().isEmpty || _password.text.trim().isEmpty) return;
    await widget.network.signIn(_handle.text, _password.text);
    if (!mounted) return;
    if (core.loginWindow(widget.network.state.name, true).leave) {
      _password.clear();
      toast(context, 'Signed in to Bluesky as @${widget.network.account}');
      SignInWindow.leave(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = widget.network;
    return ListenableBuilder(
      listenable: n,
      builder: (context, _) {
        final busy = core.loginWindow(n.state.name, true).waiting;
        return SignInWindow(
          network: n,
          title: 'Sign in to Bluesky',
          children: [
            PaneSection(
              title: 'Your account',
              description: const Tr(
                  'Use an app password, not your account\'s password. Make one in Bluesky: Settings › Privacy and security › App passwords › Add, with "Allow access to your direct messages" ticked. It can be taken back there at any time.'),
              footer: n.error == null ? null : Text(n.error!, style: TextStyle(color: t.danger)),
              children: [
                SettingRowBox(
                  child: GlacierInput(controller: _handle, placeholder: 'you.bsky.social'.t, ariaLabel: 'Your handle', autoCorrect: false, autoFocus: true, size: GlacierFieldSize.md),
                ),
                SettingRowBox(
                  child: GlacierInput(controller: _password, type: GlacierInputType.password, placeholder: 'xxxx-xxxx-xxxx-xxxx'.t, ariaLabel: 'App password', autoCorrect: false, size: GlacierFieldSize.md, onSubmitted: (_) => _go()),
                ),
                SettingRow(icon: _icon(Lucide.arrowRight), label: busy ? 'Signing in…' : 'Sign in', disabled: busy, onPress: _go),
              ],
            ),
            SizedBox(height: t.space(4)),
            const SettingsFootnote(child: Tr('Your messages go between this device and Bluesky. Uplink\'s own server never sees them, and the app password itself isn\'t kept: only the session Bluesky gives back.')),
          ],
        );
      },
    );
  }
}

/// Linking Signal: the QR code Signal on the person's phone scans (Settings › Linked devices › Link new device). On a
/// computer it is drawn here. A phone cannot scan its own screen, and Signal takes a code from its camera alone (its app
/// answers the code's address with a warning, on purpose), so there it goes on another: the person's own computer
/// (lib/inbox/code_on_computer.dart), or any, by the link to Uplink's pairing page (the same sealed room the Google
/// Messages QR code uses). It is drawn on the phone only for a Signal that is on another phone.
class SignalLinkScreen extends StatefulWidget implements UsagePage {
  const SignalLinkScreen({super.key, required this.network, this.pairing});
  final Signal network;
  final PairRoom? pairing;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'network/signal-link';

  @override
  State<SignalLinkScreen> createState() => _SignalLinkScreenState();
}

class _SignalLinkScreenState extends State<SignalLinkScreen> {
  /// The code on another screen, on the phone (lib/net/pair_room.dart).
  late final _code = InboxLinkCode(widget.pairing, () => widget.network.qr, service: widget.network.id);

  final bool _onPhone = core.loginDevice(NativeClient.current.name, null).phone;

  /// On a phone: the code is drawn here all the same, for a Signal on another phone.
  bool _drawn = false;

  @override
  void initState() {
    super.initState();
    widget.network.begin();
    widget.network.addListener(_changed);
    // The code is scanned from Signal, in front of Uplink: Uplink stays connected behind it.
    if (_onPhone) KeepRunning.instance?.signingIn(widget.network.name);
  }

  Future<void> _openSignal() async {
    final launch = core.loginSignal();
    final ok = await Sms.instance.openApp(launch.apps.single, at: launch.link).catchError((_) => false);
    if (!ok && mounted) toast(context, 'Signal could not be opened.'.t);
  }

  Future<void> _elsewhere() async {
    await _code.share(context, 'Signal');
    if (mounted) setState(() {});
  }

  void _changed() {
    if (!core.loginWindow(widget.network.state.name, true).leave) return _code.refresh();
    _code.close(linked: true);
    if (!mounted) return;
    // Once: the chats that come with it are changes too.
    widget.network.removeListener(_changed);
    toast(context, 'Signal linked${widget.network.account == null ? '' : ' as ${widget.network.account}'}');
    SignInWindow.leave(context);
  }

  /// The ways to another screen, on a phone; and once the code is on the person's computer, what to do with it there.
  Widget _forPhone(String? qr, Widget? error) {
    Widget openSignal() => SettingRow(
          key: const ValueKey('signal-open'),
          icon: _icon(Lucide.externalLink),
          label: 'Open Signal',
          hint: const Tr('Signal first warns about links. Press Continue there, then link a new device and scan the code.'),
          onPress: () => unawaited(_openSignal()),
        );
    if (_code.computer?.on case final computer?) {
      return PaneSection(
        title: 'The code is on your computer',
        description: Text('In Signal on this phone: Settings › Linked devices › Link a new device, then point it at the code on {computer}.'.tf({'computer': computer.isEmpty ? 'your computer'.t : computer})),
        footer: error,
        children: [
          openSignal(),
          SettingRow(icon: _icon(Lucide.arrowLeft), label: 'Show it another way', onPress: () => _code.computer?.end()),
        ],
      );
    }
    return PaneSection(
      title: 'Put the code on another screen',
      description: const Tr('Signal links by scanning a code, and this phone can\'t scan its own screen. Uplink becomes another of your devices, as Signal Desktop is. Messages from now on come here; Signal keeps no older ones for a new device.'),
      footer: error,
      children: [
        ?_code.computerRow(context, widget.network.name),
        if (_code.available) _shareRow(qr),
        if (_code.link != null) openSignal(),
        SettingRow(
          key: const ValueKey('signal-draw'),
          icon: _icon(Lucide.smartphone),
          label: 'Signal is on another phone',
          hint: const Tr('Shows a code to scan with it.'),
          onPress: () => setState(() => _drawn = true),
        ),
      ],
    );
  }

  Widget _shareRow(String? qr) => SettingRow(
        icon: _icon(Lucide.share2),
        label: 'Show it on another screen',
        hint: Text(_code.link != null
            ? 'Open ${_code.link} on a computer or tablet: the code is drawn there, and changes there as it does here. Scan it with Signal on this phone.'
            : 'This phone can\'t scan its own screen: a link opens the code on any other screen, sealed so only that page can read it.'),
        disabled: qr == null,
        onPress: qr == null ? null : _elsewhere,
      );

  @override
  void dispose() {
    if (_onPhone) KeepRunning.instance?.signingIn(null);
    widget.network.removeListener(_changed);
    _code.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = widget.network;
    return ListenableBuilder(
      listenable: Listenable.merge([n, _code.computer]),
      builder: (context, _) {
        final qr = n.qr;
        final pairing = core.loginPairing(
          phone: _onPhone, byNumber: false, drawn: _drawn, qr: qr != null, code: false, available: _code.available,
        );
        final error = n.error == null ? null : Text(n.error!, style: TextStyle(color: t.danger));
        return SignInWindow(
          network: n,
          title: 'Link Signal',
          children: [
            if (pairing.phone) _forPhone(qr, error) else PaneSection(
              title: 'Scan this with Signal',
              description: const Tr('In Signal on your phone: Settings › Linked devices › Link new device, then point it at this code. Uplink becomes another of your devices, as Signal Desktop is. Messages from now on come here; Signal keeps no older ones for a new device.'),
              footer: error,
              children: [
                SignInCode(data: qr, waiting: 'Asking Signal for a code…'.t),
                if (pairing.share) _shareRow(qr),
                SettingRow(icon: _icon(Lucide.rotateCcw), label: 'A new code', onPress: n.begin),
              ],
            ),
            SizedBox(height: t.space(4)),
            const SettingsFootnote(child: Tr('Signal has no API for other apps: Uplink links the way Signal Desktop does, through the open-source mautrix-signal (GNU AGPL). Your messages go between this device and Signal only, never through Uplink\'s servers.')),
          ],
        );
      },
    );
  }
}

/// Signing in to Mastodon: the server, its own page to approve Uplink on, and the code that page shows.
class MastodonSignInScreen extends StatefulWidget {
  const MastodonSignInScreen({super.key, required this.network});
  final Mastodon network;

  @override
  State<MastodonSignInScreen> createState() => _MastodonSignInScreenState();
}

class _MastodonSignInScreenState extends State<MastodonSignInScreen> {
  final _server = TextEditingController();
  final _code = TextEditingController();
  String? _page;

  @override
  void dispose() {
    _server.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _begin() async {
    if (_server.text.trim().isEmpty) return;
    final page = await widget.network.begin(_server.text);
    if (page == null || !mounted) return;
    setState(() => _page = page);
    await Sms.instance.openLink(page);
  }

  Future<void> _finish() async {
    if (_code.text.trim().isEmpty) return;
    await widget.network.sendCode(_code.text);
    if (!mounted || !core.loginWindow(widget.network.state.name, true).leave) return;
    toast(context, 'Signed in to Mastodon as ${widget.network.account}');
    SignInWindow.leave(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = widget.network;
    return ListenableBuilder(
      listenable: n,
      builder: (context, _) => SignInWindow(
        network: n,
        title: 'Sign in to Mastodon',
        children: [
          PaneSection(
            title: _page == null ? 'Your server' : 'The code',
            description: Text(_page == null
                ? 'The server your account is on, or your whole address (@you@mastodon.social). Its own page opens to let Uplink read and send your direct messages.'
                : 'Approve Uplink on the page that opened, then paste the code it shows here.'),
            footer: n.error == null ? null : Text(n.error!, style: TextStyle(color: t.danger)),
            children: [
              if (_page == null) ...[
                SettingRowBox(child: GlacierInput(controller: _server, placeholder: 'mastodon.social'.t, ariaLabel: 'Your server', autoCorrect: false, autoFocus: true, size: GlacierFieldSize.md, onSubmitted: (_) => _begin())),
                SettingRow(icon: _icon(Lucide.arrowRight), label: core.loginWindow(n.state.name, true).waiting ? 'Opening…' : 'Continue', onPress: _begin),
              ] else ...[
                SettingRowBox(child: GlacierInput(controller: _code, placeholder: 'The code from the page'.t, ariaLabel: 'The code', autoCorrect: false, autoFocus: true, size: GlacierFieldSize.md, onSubmitted: (_) => _finish())),
                SettingRow(icon: _icon(Lucide.arrowRight), label: 'Sign in', onPress: _finish),
                SettingRow(icon: _icon(Lucide.externalLink), label: 'Open the page again', onPress: () => Sms.instance.openLink(_page!)),
              ],
            ],
          ),
          SizedBox(height: t.space(4)),
          const SettingsFootnote(child: Tr('Your messages go between this device and your Mastodon server. Uplink\'s own server never sees them; only the token your server gives back is kept.')),
        ],
      ),
    );
  }
}

/// Signing in to Telegram: the phone number, the code Telegram sends, and the two-step password where there is one.
class TelegramSignInScreen extends StatefulWidget implements UsagePage {
  const TelegramSignInScreen({super.key, required this.network});
  final Telegram network;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => 'network/telegram-sign-in';

  @override
  State<TelegramSignInScreen> createState() => _TelegramSignInScreenState();
}

class _TelegramSignInScreenState extends State<TelegramSignInScreen> {
  final _field = TextEditingController();
  InboxStep _shown = InboxStep.none;
  int? _shownDigits;
  bool _editingCode = false;
  bool _busy = false;

  // On a computer paired with a phone signed in to Telegram, the phone signs it in: the phone's own session approves
  // this computer's login link (lib/inbox/telegram.dart).
  bool? _phoneReady;
  String? _phoneAccount;
  String? _phoneError;
  bool _askingPhone = false;

  /// On a computer Telegram's code comes first, scanned with the phone as Telegram's own desktop app has it. A phone
  /// can't scan its own screen, so it asks for the number.
  final bool _canScan = core.loginDevice(NativeClient.current.name, null).scan;
  late bool _byCode = _canScan;

  /// The code asked for, once for each time it is chosen, and why it didn't come.
  bool _codeAsked = false;
  String? _codeError;

  @override
  void initState() {
    super.initState();
    widget.network.begin();
    widget.network.addListener(_changed);
    if (Sms.remote) _phoneStatus();
    _askCode();
  }

  core.LoginTelegram get _view => core.loginTelegram(
    step: widget.network.step.name,
    shown: _shown.name,
    ready: widget.network.state == InboxState.ready,
    byCode: _byCode,
    asked: _codeAsked,
    remote: Sms.remote,
    phoneReady: _phoneReady == true,
  );

  /// Asks Telegram for a code as soon as it is ready to be asked.
  void _askCode() {
    if (!_view.request) return;
    _codeAsked = true;
    widget.network.askLoginLink().then((_) {}, onError: (Object e) {
      if (mounted) setState(() => _codeError = _words(e));
    });
  }

  /// From the code to the number, or back; or for another code after one that didn't come.
  void _way({required bool byCode}) {
    setState(() {
      _byCode = byCode;
      _codeAsked = false;
      _codeError = null;
    });
    if (byCode) return _askCode();
    // Telegram takes no number while it waits for the code to be scanned.
    if (_view.restart) unawaited(widget.network.startOver());
  }

  /// Asks the paired phone whether it is signed in to Telegram, and as whom.
  Future<void> _phoneStatus() async {
    try {
      final s = await Sms.instance.telegram({'dir': 'status'});
      if (!mounted) return;
      setState(() {
        _phoneReady = s['ready'] == true;
        _phoneAccount = s['account'] as String?;
      });
    } catch (_) {
      if (mounted) setState(() => _phoneReady = false);
    }
  }

  /// The phone approves this computer: a login link from Telegram, sent to the phone, approved with its session.
  Future<void> _byPhone() async {
    if (_askingPhone) return;
    setState(() {
      _askingPhone = true;
      _phoneError = null;
    });
    try {
      final link = await widget.network.askLoginLink();
      await Sms.instance.telegram({'dir': 'approve', 'link': link});
      // Telegram now says this device is signed in (or asks its two-step password here): _changed carries on.
    } catch (e) {
      if (mounted) setState(() => _phoneError = _words(e));
    } finally {
      if (mounted) setState(() => _askingPhone = false);
    }
  }

  /// An error's words as a person reads them: a phone's refusal comes as "PlatformException(failed, words, …)".
  static String _words(Object e) => core.loginError('$e');

  /// Telegram moved on: each step starts with an empty field, and once signed in the screen says so and leaves.
  void _changed() {
    final n = widget.network;
    final view = _view;
    final digits = n.step == InboxStep.code ? n.codeDigits : null;
    if (view.update || digits != _shownDigits) {
      _shown = n.step;
      _shownDigits = digits;
      _editingCode = false;
      _field.clear();
      _askCode();
    }
    if (view.leave && mounted) {
      // Once: the chats that come with it are changes too.
      n.removeListener(_changed);
      toast(context, 'Signed in to Telegram${n.account == null ? '' : ' as ${n.account}'}');
      SignInWindow.leave(context);
    }
  }

  @override
  void dispose() {
    widget.network.removeListener(_changed);
    _field.dispose();
    super.dispose();
  }

  /// Hands the field to Telegram as what its step asks for: the phone number, the code, or the two-step password.
  Future<void> _go() async {
    final n = widget.network;
    final v = _field.text;
    if (_busy || v.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _editingCode = false;
    });
    try {
      switch (InboxStep.values.byName(_view.field)) {
        case InboxStep.phone:
          await n.sendPhone(v);
        case InboxStep.code:
          await n.sendCode(v);
        case InboxStep.password:
          await n.sendPassword(v);
        default:
          break;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final n = widget.network;
    return ListenableBuilder(
      listenable: n,
      builder: (context, _) {
        // As it was last, while the window goes once signed in.
        final view = _view;
        final step = InboxStep.values.byName(view.step);
        final digits = step == InboxStep.code ? n.codeDigits : null;
        final error = step == InboxStep.code && _editingCode ? null : n.error;
        final (title, about, placeholder, type, action) = switch (step) {
          InboxStep.phone || InboxStep.elsewhere => ('Your phone number', 'The number of your Telegram account, with its country code. Telegram sends a code to your Telegram app, or texts it.', '+1 555 010 0199', GlacierInputType.tel, 'Send the code'),
          InboxStep.code => ('The code', 'Telegram sent a code to ${n.codeWhere ?? 'you'}.', 'The code', GlacierInputType.text, 'Sign in'),
          InboxStep.password => ('Your password', 'This account has a two-step password${n.passwordHint == null ? '' : ' (hint: ${n.passwordHint})'}.', 'Password', GlacierInputType.password, 'Sign in'),
          _ => ('', '', '', GlacierInputType.text, ''),
        };
        // Nothing of the person's asked for yet.
        final first = view.first;
        return SignInWindow(
          network: n,
          title: 'Sign in to Telegram',
          children: [
            if (n.state == InboxState.unavailable)
              SettingsCallout(child: Text(n.error ?? 'Telegram isn\'t in this build of the app.'))
            else if (step == InboxStep.none && !_byCode)
              Boned(
                label: 'Starting Telegram…',
                child: PaneSection(title: boneWords(17), description: const Text('The number of your Telegram account, with its country code. Telegram sends a code to your Telegram app, or by SMS.'), children: [
                  SettingRowBox(child: GlacierInput(placeholder: '+1 555 010 0199', ariaLabel: '', size: GlacierFieldSize.md)),
                  SettingRow(icon: _icon(Lucide.messageSquare), label: boneWords(13), disabled: true),
                ]),
              )
            else ...[
              // Signed in by the phone, where this computer is paired with one signed in to Telegram.
              if (view.phone) ...[
                PaneSection(
                  title: 'Sign in with your phone',
                  description: Text('Your phone is signed in to Telegram${_phoneAccount == null ? '' : ' as $_phoneAccount'}. It approves this computer, and this computer gets a session of its own: no number, no code.'),
                  footer: _phoneError == null ? null : Text(_phoneError!, style: TextStyle(color: t.danger)),
                  children: [
                    SettingRow(
                      icon: _icon(Lucide.smartphone),
                      label: _askingPhone ? 'Waiting for your phone…' : 'Approve on my phone',
                      disabled: _askingPhone,
                      onPress: _byPhone,
                    ),
                  ],
                ),
                SizedBox(height: t.space(6)),
              ],
              if (view.scan)
                PaneSection(
                  title: 'Scan this with Telegram',
                  description: const Tr('On your phone, open Telegram, then Settings, then Devices, then Link Desktop Device, and point it at this code.'),
                  footer: _codeError == null ? null : Text(_codeError!, style: TextStyle(color: t.danger)),
                  children: [
                    if (_codeError == null)
                      SignInCode(data: step == InboxStep.elsewhere ? n.loginLink : null, waiting: 'Asking Telegram for a code…', label: 'The code to scan with Telegram')
                    else
                      SettingRow(key: const ValueKey('telegram-code-again'), icon: _icon(Lucide.rotateCcw), label: 'A new code', onPress: () => _way(byCode: true)),
                  ],
                )
              else
                PaneSection(
                  key: ValueKey(step == InboxStep.elsewhere ? InboxStep.phone : step),
                  title: view.phone ? 'Or with your number' : title,
                  description: Text(about),
                  footer: error == null ? null : Text(error, style: TextStyle(color: t.danger)),
                  children: [
                    if (digits != null)
                      SettingRowBox(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: VerificationCode(
                            controller: _field,
                            label: 'Verification code'.t,
                            style: CodeStyle.connected,
                            digits: digits,
                            busy: _busy,
                            invalid: error != null,
                            onSubmit: _go,
                            onChanged: () {
                              if (error != null) setState(() => _editingCode = true);
                            },
                          ),
                        ),
                      )
                    else ...[
                      SettingRowBox(child: GlacierInput(controller: _field, type: type, placeholder: placeholder, ariaLabel: title, autoCorrect: false, autoFocus: true, size: GlacierFieldSize.md, onSubmitted: (_) => _go())),
                      SettingRow(icon: _icon(first ? Lucide.messageSquare : Lucide.arrowRight), label: _busy ? 'One moment…' : action, disabled: _busy, onPress: _go),
                    ],
                  ],
                ),
              if (_canScan && first) ...[
                SizedBox(height: t.space(4)),
                PaneSection(
                  title: 'Another way',
                  children: [
                    _byCode
                        ? SettingRow(key: const ValueKey('telegram-by-number'), icon: _icon(Lucide.messageSquare), label: 'Use my phone number instead', onPress: () => _way(byCode: false))
                        : SettingRow(key: const ValueKey('telegram-by-code'), icon: _icon(Lucide.smartphone), label: 'Scan a code instead', onPress: () => _way(byCode: true)),
                  ],
                ),
              ],
            ],
            SizedBox(height: t.space(4)),
            const SettingsFootnote(child: Tr('Uplink signs in as a Telegram app of its own, on this device. Your chats go between it and Telegram; Uplink\'s own server never sees them. Sign out here, or end the session in Telegram › Settings › Devices.')),
          ],
        );
      },
    );
  }
}

// --- Settings --------------------------------------------------------------------------------------------------------

/// Settings › Connections, and each network's own page under it: one row in Settings' list, a page of the
/// networks, connected ones first, and each network's page (who is signed in, signing in or out) opened from its row.
/// The networks' pages are no longer rows of Settings' list; they are still opened by their ids and found by search.
List<SettingsSection> inboxSettingsSections() => [
      SettingsSection(
        id: 'connections',
        label: 'Connections',
        icon: _icon(Lucide.link),
        hue: 'cyan',
        group: 'me',
        summary: (_) {
          final on = [for (final n in Inbox.instance.ready) n.name];
          return on.isEmpty ? 'Telegram, Signal and more' : on.join(', ');
        },
        page: (context, m) => _connections(context),
      ),
      for (final n in Inbox.instance.networks)
        SettingsSection(
          id: 'inbox-${n.id}',
          label: n.name,
          icon: inboxMark(n),
          hue: switch (n.id) { 'telegram' => 'cyan', 'mastodon' => 'purple', 'signal' => 'indigo', 'teams' => 'magenta', 'whatsapp' => 'green', 'matrix' => 'graphite', 'googlechat' => 'mint', 'instagram' => 'rose', 'messenger' => 'blue', 'linkedin' => 'indigo', 'discord' => 'indigo', 'twitter' => 'graphite', 'slack' => 'purple', _ => 'blue' },
          group: 'me',
          listed: false,
          summary: (_) => _summary(n),
          page: (context, m) => _pane(context, n),
        ),
    ];

/// The Connections page: the networks signed in to first, each with how its connection stands
/// (lib/inbox/connection_check.dart), then the others, off until switched on. Each row opens its network's own page.
List<Widget> _connections(BuildContext context) => [
      ListenableBuilder(
        listenable: Listenable.merge([Inbox.instance.switches, HelperStore.instance, GoogleMessagesConnection.desktop, ...Inbox.instance.networks]),
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _connectionsBody(context)),
      ),
    ];

/// The page's sections, as things stand now: the networks signed in to (and the official ones signing in), the official
/// ones that are not, the other plugins, and those still to come.
List<Widget> _connectionsBody(BuildContext context) {
  final all = [...Inbox.instance.official, ...Inbox.instance.plugins];
  final groups = core.loginGroups([for (final n in all) loginNetwork(n)]);
  List<InboxNetwork> rows(Iterable<int> indices) => [for (final index in indices) all[index]];
  final on = rows(groups.connected);
  final off = rows(groups.off);
  final pluginRows = rows(groups.plugins);
  final soon = rows(groups.soon);
  final gm = GoogleMessagesConnection.desktop;
  final android = NativeClient.current == NativeClient.android;
  Widget row(InboxNetwork n, {String? hint}) {
    final card = loginCard(n);
    final words = card.signedOut ? n.error : hint ?? _news(n, card);
    return SettingRow(
      key: ValueKey('connection-${n.id}'),
      icon: inboxMark(n),
      label: n.name,
      hint: words == null ? null : Text(words),
      value: card.mark ? LinkMark(n, wellToo: false) : null,
      onPress: () => push<void>(context, (_) => SettingsSectionScreen('inbox-${n.id}')),
    );
  }
  const intro = Tr('Your chats on other networks among your texts in Messages, each marked with its logo. Uplink signs in to each as an app of its own, on this device; its own server never sees your chats.');
  const pluginIntro = Tr('Uplink can bring in other networks as plugins. These aren\'t official Uplink connections — each signs in the way that network\'s own website or app does, and some don\'t allow other apps at all. Switch one on to connect it.');
  return [
    if (on.isNotEmpty)
      PaneSection(
        title: 'Signed in',
        description: intro,
        children: [if (groups.checks) const LinksRow(key: ValueKey('connections-check')), for (final n in on) row(n)],
      ),
    if (off.isNotEmpty) PaneSection(title: on.isEmpty ? 'Official networks' : 'Add a connection', description: on.isEmpty ? intro : null, children: [for (final n in off) row(n)]),
    if (!Sms.browser && (android || (Sms.computer && gm?.available == true)))
      PaneSection(title: 'Text messages', children: [
        SettingRow(
          key: const ValueKey('connection-gmessages'),
          icon: const GoogleMessagesMark(size: 20),
          label: 'Google Messages',
          hint: android ? null : Text(gm!.pairingStatus.t),
          onPress: () => push<void>(context, (_) => android ? const GmWebScreen() : const SettingsSectionScreen(GoogleMessagesConnection.id)),
        ),
      ]),
    if (DiscordProfileCheck.available) const DiscordProfileCheck(),
    if (pluginRows.isNotEmpty)
      PaneSection(title: 'Plugins', description: on.isEmpty && off.isEmpty ? const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [intro, SizedBox(height: 8), pluginIntro]) : pluginIntro, children: [for (final n in pluginRows) row(n, hint: _pluginHint(n))]),
    if (soon.isNotEmpty) PaneSection(title: 'Coming soon', children: [for (final n in soon) row(n)]),
  ];
}

String? _pluginHint(InboxNetwork n) => switch (core.loginPluginHint(
  available: n.canConnect, enabled: n.enabled, android: NativeClient.current == NativeClient.android,
  elsewhere: PluginSync.instance.saidOn('net${n.id}'),
)) {
  core.LoginPluginHint.unavailable => 'Unavailable',
  core.LoginPluginHint.summary => _summary(n),
  core.LoginPluginHint.otherDevice => 'On your other devices, not on this one yet'.t,
  core.LoginPluginHint.none => null,
};

/// The line under a network's name on the Connections page: whose account it is, or what is under way or in the way. One
/// that is simply not signed in to, or still to come, has the title over it to say so, and one that is off with its helper
/// still to be fetched needs nothing until it is switched on.
String? _news(InboxNetwork n, core.LoginCard card) => switch (card.news) {
      core.LoginNews.hide => null,
      core.LoginNews.account => n.account,
      core.LoginNews.summary => _summary(n),
    };

String _summary(InboxNetwork n) => switch (loginCard(n).summary) {
      core.LoginStatus.soon => 'Coming soon',
      core.LoginStatus.download => 'Downloading…',
      core.LoginStatus.ready => 'Signed in${n.account == null ? '' : ' as ${n.account}'}',
      core.LoginStatus.signing => 'Signing in…',
      core.LoginStatus.signedOut => 'Not signed in',
      core.LoginStatus.passcode => 'Enter your passcode to finish'.t,
      core.LoginStatus.setup => 'Setup needed',
      core.LoginStatus.unavailable => 'Not in this build',
    };

/// [_summary] for a network's plugin: the line under its name in Settings' list (lib/plugins/settings.dart).
String networkSummary(InboxNetwork n) => _summary(n);

/// One network's own page ([_paneBody]), drawn again whenever the network or the plugins' switches change.
List<Widget> _pane(BuildContext context, InboxNetwork n) => [
      ListenableBuilder(
        listenable: Listenable.merge([Inbox.instance.switches, HelperStore.instance, n]),
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _paneBody(context, n)),
      ),
    ];

/// Switches a plugin network off: signs out first where it is signed in, asked for.
Future<void> turnOffNetwork(BuildContext context, InboxNetwork n) async {
  if (!loginCard(n).confirm) {
    // Off on the account's other devices too (GMFB-9; one signed in there stays signed in: lib/plugins/plugin_sync.dart).
    PluginSync.instance.switched('net${n.id}', false);
    await Inbox.instance.disable(n);
    return;
  }
  await showChoices(context, title: 'Turn off ${n.name}?', choices: [
    Choice('Turn off and sign out', Lucide.logOut, () {
      ScrollMemory.forgetAll('inbox:${n.id}:');
      ChatTextFile.forgetPreviews();
      PluginSync.instance.switched('net${n.id}', false);
      Inbox.instance.disable(n);
    }, danger: true, hint: 'You can switch it on and sign in again any time.'),
  ]);
}

/// Opens [n]'s own sign-in, in a window over the app ([SignInWindow]): for a network with workspaces signed in already
/// (Slack's), adding another. Done when the window is closed.
Future<void> openInboxSignIn(BuildContext context, InboxNetwork n) async {
  final screen = switch (n) { Telegram tg => TelegramSignInScreen(network: tg), Bluesky b => BlueskySignInScreen(network: b), Mastodon m => MastodonSignInScreen(network: m), Signal sg => SignalLinkScreen(network: sg), TeamsConnection tm => TeamsSignInScreen(network: tm), GoogleChatConnection gc => GoogleChatSignInScreen(network: gc), WhatsApp wa => WhatsAppLinkScreen(network: wa), Matrix mx => MatrixSignInScreen(network: mx), AccountHelper h => HelperSignInScreen(network: h), _ => null };
  if (screen == null) return;
  final was = n.state;
  await SignInWindow.open(context, screen);
  // Signing in is switching it on, also where it was on here already: a phone that switched it off before is to have it
  // again (lib/inbox/curl_sync.dart).
  if (was != InboxState.ready && loginCard(n).publish) PluginSync.instance.switched('net${n.id}', true);
}

List<Widget> _paneBody(BuildContext context, InboxNetwork n) {
  // A plugin (every network) is off until switched on here, and not signed in to until it is. One not in this build
  // shows why instead of a switch it can't honour; one whose helper this computer would fetch first (n.wanting) is
  // not such a one, and keeps its switch.
  final card = loginCard(n);
  return [
    if (card.toggle)
      PaneSection(
        footer: n.enabled ? const Tr('Turning it off signs you out.') : null,
        children: [
          SettingRow(
            key: const ValueKey('plugin-switch'),
            icon: _icon(pluginIcon),
            label: 'Use {name}'.tf({'name': n.name}),
            control: GlacierSwitch(checked: n.enabled, ariaLabel: 'Use {name}'.tf({'name': n.name}), onCheckedChange: (want) {
              if (!want) return unawaited(turnOffNetwork(context, n));
              // Other devices keep their own download decision.
              PluginSync.instance.switched('net${n.id}', true);
              // On a phone, a sign-in made on another device may be there for it already.
              unawaited(Inbox.instance.enable(n).then((_) => NativeClient.current == NativeClient.android ? CurlSync.instance.pull() : null));
            }),
          ),
        ],
      ),
    if (card.show) ...[
      _accountCard(context, n, title: n.name, description: 'Your ${n.name} chats among your texts in Messages, marked with its logo, read and answered here. They go between this device and ${n.name} only.'),
      ?workspacesSyncSection(n),
    ],
  ];
}

/// Who is signed in to a network, and signing in or out: on its own page here, and on its plugin's
/// ([networkPluginCard]), which says what it is in other words.
Widget _accountCard(BuildContext context, InboxNetwork n, {required String title, String? description}) {
  final card = loginCard(n);
  final fetching = n.fetching;
  return PaneSection(
      title: title,
      description: description == null ? null : Text(description),
      footer: card.footer ? Text(n.error!) : null,
      children: [
        // WhatsApp allows no other apps.
        if (n is WhatsApp) const NetworkWarning(more: whatsAppWarning),
        // Nor do Messenger, Instagram or LinkedIn (lib/inbox/account_helper.dart): the same is said of each.
        if (n is AccountHelper) NetworkWarning(more: helperWarning(n)),
        if (card.display == core.LoginStatus.soon)
          SettingRow(icon: _icon(Lucide.info), label: 'Coming soon', hint: Text('${n.name} chats aren\'t offered yet.'), disabled: true)
        else if (card.display == core.LoginStatus.ready) ...[
          if (n.canPing) LinkRow(n, key: ValueKey('connection-status-${n.id}')),
          SettingRow(icon: _icon(Lucide.userRound), label: n.account ?? 'Signed in', hint: Text('${n.chats.length} chat${n.chats.length == 1 ? '' : 's'}')),
          SettingRow(
            icon: _icon(Lucide.logOut),
            label: 'Sign out',
            onPress: () => showChoices(context, title: 'Sign out of ${n.name}?', choices: [
              // Its chats' kept spots go with it: signed in again, perhaps as someone else, the same ids may name other chats.
              Choice('Sign out', Lucide.logOut, () {
                ScrollMemory.forgetAll('inbox:${n.id}:');
                ChatTextFile.forgetPreviews();
                n.signOut();
              }, danger: true),
            ]),
          ),
        ] else if (card.display == core.LoginStatus.download)
          // What it runs on is being fetched (lib/inbox/helper_store.dart): signing in waits for it.
          SettingRow(key: const ValueKey('helper-fetching'), icon: _icon(Lucide.download), label: 'Downloading…', hint: Text('{percent}% of what {name} needs on this device'.tf({'percent': '${(fetching! * 100).round()}', 'name': n.name})), disabled: true)
        else if (card.display == core.LoginStatus.setup)
          // The fetch failed (the footer says why): asked for again.
          SettingRow(key: const ValueKey('helper-retry'), icon: _icon(Lucide.download), label: 'Try the download again', onPress: () => unawaited(Inbox.instance.enable(n)))
        else if (card.display == core.LoginStatus.unavailable)
          SettingRow(icon: _icon(Lucide.info), label: 'Not in this build', hint: Text(n.error ?? '${n.name} isn\'t set up in this build of the app.'), disabled: true)
        else
          SettingRow(icon: _icon(Lucide.arrowRight), label: card.display == core.LoginStatus.signing ? 'Carry on signing in' : (card.display == core.LoginStatus.passcode ? 'Enter your passcode'.t : 'Sign in'), onPress: () => unawaited(openInboxSignIn(context, n))),
      ],
    );
}

/// Which of a network's workspaces are in Uplink, each with its switch: on its plugin's page and its own page in
/// Settings › Connections, for a network that offers it ([WorkspaceFeature.chooseSynced], Discord's servers) once it
/// is signed in. One switched off is off the rail at once and nothing of it is loaded, counted or notified; switched on
/// it is back. A server joined later is on. One hidden from the rail by its own menu (showWorkspaceMenu) says so, with
/// the way to show it again beside its switch (GMFB-171).
Widget? workspacesSyncSection(InboxNetwork n) {
  final w = workspacesOf(n);
  if (w == null || !core.loginWorkspacePicker(w.offers(WorkspaceFeature.chooseSynced), n.state == InboxState.ready)) return null;
  final all = w.everyWorkspace;
  final rows = core.loginWorkspaceRows([
    for (final ws in all) (synced: w.synced(ws.id), hidden: w.hidden(ws.id)),
  ]);
  if (rows.isEmpty) return null;
  return PaneSection(
    key: ValueKey('workspaces-sync-${n.id}'),
    title: 'Servers',
    description: const Tr('Choose which of your servers are in Uplink. One switched off is left out: not on the navigation rail, and nothing from it is loaded, counted or notified. Servers you join later are on.'),
    children: [
      for (final (i, ws) in all.indexed)
        SettingRow(
          key: ValueKey('workspace-sync-${ws.key}'),
          icon: WorkspaceFace(workspace: ws, size: 22),
          label: ws.name,
          hint: rows[i].hidden ? const Tr('Hidden from the navigation rail') : null,
          control: Row(mainAxisSize: MainAxisSize.min, children: [
            if (rows[i].hidden)
              IconTap(key: ValueKey('workspace-show-${ws.key}'), icon: Lucide.eye, label: 'Show on the navigation rail', onPressed: () => w.setHidden(ws.id, false)),
            GlacierSwitch(checked: rows[i].synced, ariaLabel: ws.name, onCheckedChange: (on) => w.setSynced(ws.id, on)),
          ]),
        ),
    ],
  );
}

/// A network's settings on its plugin's page in the Marketplace and in Settings (lib/plugins/settings.dart): who is
/// signed in, signing in or out (it was a row leading to the network's page in Settings › Connections until GMFB-174);
/// and for Discord, which of its servers are in Uplink.
Widget networkPluginCard(BuildContext context, InboxNetwork n) => PaneLive(
      listenable: Listenable.merge([Inbox.instance.switches, HelperStore.instance, n]),
      cards: () {
        final account = _accountCard(context, n, title: 'Connection');
        final servers = workspacesSyncSection(n);
        if (servers == null) return account;
        // Apart as the page's own cards are (PaneBody's gap).
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [account, SizedBox(height: context.tokens.space(4)), servers]);
      },
    );

/// Puts the networks' sections into Settings, and redraws it as what it says of them changes, not at each message: their
/// rows' lines, whether each is on and can be (its plugin's page), and how many are blocked on it. The cards of a
/// network's own page draw themselves again.
void addInboxSettings() => SettingsSources.add(inboxSettingsSections, watch: [Inbox.instance.switches, ...Inbox.instance.networks], of: (m) => [
      Inbox.instance.switches.value,
      for (final s in inboxSettingsSections()) s.summary?.call(m),
      for (final n in Inbox.instance.networks) ...[n.state, n.enabled, n.canConnect, n.localList('blocked').length],
    ]);



/// The files waiting to go with the next message, above the composer: each with a way to take it off.
class _FilesStrip extends StatelessWidget {
  const _FilesStrip({required this.files, required this.onRemove});
  final List<String> files;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final side = t.lenOf('4rem');
    return SizedBox(
      height: side + t.space(2),
      child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: EdgeInsetsDirectional.only(bottom: t.space(2), start: t.space(1)), child: Comings(axis: Axis.horizontal, cross: CrossAxisAlignment.start, children: [
        for (final f in files)
          KeyedSubtree(key: ValueKey(f), child: draftAttachment(context, f, () => onRemove(f), Padding(
              padding: EdgeInsetsDirectional.only(end: t.space(2)),
              child: Stack(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(t.radius('md')),
                  child: FileKind.drawsAsPicture(f)
                      ? Image.file(File(f), width: side, height: side, fit: BoxFit.cover, frameBuilder: SkeletonPicture.sized(side, side), cacheWidth: faceDecodeWidth(context, side))
                      : Container(
                          width: side,
                          height: side,
                          color: t.color('app-paper-2'),
                          padding: EdgeInsets.all(t.space(1)),
                          alignment: Alignment.center,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            AppIcon(FileKind.of(f) == FileKind.video ? Lucide.play : Lucide.file, size: 18),
                            Text(f.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
                          ]),
                        ),
                ),
                PositionedDirectional(top: 0, end: 0, child: IconTap(icon: Lucide.x, label: 'Take off ${f.split('/').last}', size: 14, box: t.lenOf('1.5rem'), onPressed: () => onRemove(f))),
              ]),
            ))),
      ])),
    );
  }
}

/// Keep the stack at the first photo's position. Stickers and playable media
/// retain their own controls even when they arrive with a group of pictures.
List<Widget> _inboxMedia(InboxNetwork network, InboxMessage m, Color ink, {bool card = false}) {
  final line = _lineOf(m);
  return [
    for (final i in line.media)
      if (i != line.photos.firstOrNull)
        InboxMediaView(network: network, media: m.media[i], mine: m.mine, ink: ink, card: card)
      else
        PhotoStack(key: ValueKey(m.rowId), photos: [
          for (final photo in line.photos.map((index) => m.media[index]))
            ChatPhoto(
              name: photo.name, width: photo.width, height: photo.height,
              preview: switch (photo.thumbPath ?? photo.path) {
                final path? => ResizeImage(FileImage(File(path)), width: 384),
                null => null,
              },
              build: (size, fit) => InboxMediaView(network: network, media: photo, mine: m.mine, ink: ink, photoSize: size, fit: fit),
            ),
        ]),
  ];
}

/// A picture, video, sound or file in a chat's bubble: a picture drawn (brought down as it is first drawn), a video's
/// picture with Play, a sound or file as its name; a tap opens it full screen, in Uplink's player, or in the app that
/// reads it.
class InboxMediaView extends StatelessWidget {
  const InboxMediaView({super.key, required this.network, required this.media, required this.ink, this.card = false, this.mine = false, this.photoSize, this.fit = BoxFit.cover});
  final Size? photoSize;
  final BoxFit fit;

  /// The person sent it themselves: theirs to open, and not from the internet.
  final bool mine;

  /// A sound or a file on a card of its own, as a circle's are (lib/ui/spaces/space_chat_files.dart): on the page, with no
  /// bubble round it.
  final bool card;
  final InboxNetwork network;
  final InboxMedia media;
  final Color ink;

  Future<void> _open(BuildContext context) async {
    // A video or a sound opens at once and waits for its file there, with a spinner.
    if (media.kind == 'video' || media.kind == 'audio') {
      final known = media.path;
      await Navigator.of(context, rootNavigator: true).push(videoRoute(VideoScreen.coming(file: known != null ? Future.value(known) : network.fileOf(media.fileId), title: media.name ?? network.name, received: !mine)));
      return;
    }
    final path = media.path ?? await network.fileOf(media.fileId);
    if (path == null || !context.mounted) return;
    switch (media.kind) {
      case 'photo' || 'sticker':
        // The same full-screen overlay as a picture in a space's chat (lib/ui/chat/picture_overlay.dart).
        await showPictureOverlay(context, path: path, title: media.name);
      default:
        await openReceivedFile(context, path, media.name, mine: mine);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final width = photoSize?.width ?? t.lenOf('15rem');
    final ratio = media.width > 0 && media.height > 0 ? (media.width / media.height).clamp(0.5, 2.0) : 4 / 3;
    Widget picture(String? path, int id) => SizedBox(
        width: width,
        height: photoSize?.height ?? width / ratio,
        child: _ComingPicture(network: network, fileId: id, path: path, picture: (context, path) => Image(
          image: fittedPicture(FileImage(File(path)), fillDecodeWidth(context, photoSize == null ? width * 2 : width).clamp(1, 2048), PhotoStack.decodeHeight(context, photoSize ?? Size.infinite, fit)),
          fit: fit, frameBuilder: SkeletonPicture.frame, errorBuilder: (_, _, _) => const Center(child: AppIcon(Lucide.image)))),
      );

    Widget file() => Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon(media.kind == 'audio' ? Lucide.play : Lucide.file, size: 20, color: ink),
        SizedBox(width: t.space(2)),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(media.name ?? (media.kind == 'audio' ? 'Sound' : 'File'), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
            Text([if (media.duration > 0) _clock(media.duration), if (media.size > 0) _bytes(media.size)].join(' · '), style: pageText(t, t.fontSize('xs'), color: ink.withValues(alpha: 0.7))),
          ]),
        ),
      ]);

    final Widget body = switch (media.kind) {
      'photo' => ClipRRect(borderRadius: BorderRadius.circular(t.radius('md')), child: picture(media.path, media.fileId)),
      // A sticker as it is: its own size, its see-through parts showing the chat behind it, nothing round it.
      'sticker' => InboxSticker(network: network, media: media),
      'video' => ClipRRect(
          borderRadius: BorderRadius.circular(t.radius('md')),
          child: Stack(alignment: Alignment.center, children: [
            media.thumbId == null ? Container(width: width, height: width / ratio, color: const Color(0xFF111111)) : picture(media.thumbPath, media.thumbId!),
            Container(
              padding: EdgeInsets.all(t.space(3)),
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x99000000)),
              child: const AppIcon(Lucide.play, size: 22, color: Color(0xFFFFFFFF)),
            ),
            if (media.duration > 0)
              PositionedDirectional(end: t.space(2), bottom: t.space(2), child: Text(_clock(media.duration), style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: const Color(0xFFFFFFFF)))),
          ]),
        ),
      _ => card
          ? Container(
              padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
              decoration: BoxDecoration(color: theirBubble(t, onBackground: false), border: t.messageStroke(false) ?? theirRim(t), borderRadius: BorderRadius.circular(lookCorner(t, '1rem', most: 1))),
              child: file(),
            )
          : file(),
    };
    final photo = media.kind == 'photo' || media.kind == 'sticker';
    final playable = media.kind == 'video' || media.kind == 'audio';
    final canOpen = photo || playable || FilePlatform.canOpen;
    final name = media.name ?? 'File';
    final text = media.kind == 'file' ? ChatTextKind.of(name, media.mime ?? '') : null;
    return MenuTarget(
      open: () => mediaMenu(context,
        name: media.name ?? (photo ? 'Picture.jpg' : media.kind), mime: media.mime,
        local: media.path, picture: photo, playable: playable, received: !mine,
        resolve: () => network.fileOf(media.fileId),
        open: canOpen ? () => _open(context) : null,
      ),
      child: text != null ? ChatTextFile(
        key: ValueKey((network, media.fileId, name)),
        name: name, kind: text, mime: media.mime, size: media.size,
        local: media.path, received: !mine, resolve: () => network.fileOf(media.fileId),
      ) : GlacierPressable(
        onPressed: () => _open(context),
        semanticLabel: 'Open ${media.name ?? media.kind}',
        builder: (context, state) => Opacity(opacity: state.buttonOpacity(), child: body),
      ),
    );
  }

  static String _clock(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  static String _bytes(int b) => b >= 1 << 20 ? '${(b / (1 << 20)).toStringAsFixed(1)} MB' : '${(b / 1024).ceil()} KB';
}

/// A picture of [network]'s, drawn by [picture] once its file is on this device, and its place until then, with the
/// light crossing it while it is on its way. One that can't be had (a network that has dropped it, a helper that is
/// away) keeps its place at rest, as a text's does: the light went on over it for as long as it was on the screen, and
/// the whole window was drawn at every frame for it.
///
/// The file is asked for as its message is first drawn, and each time that is drawn again, so one refused is tried
/// again.
class _ComingPicture extends StatefulWidget {
  const _ComingPicture({required this.network, required this.fileId, required this.path, required this.picture, this.radius = 0});
  final InboxNetwork network;
  final int fileId;

  /// Where the file is, as its message says; null until it does.
  final String? path;
  final Widget Function(BuildContext context, String path) picture;

  /// The corners of its place.
  final double radius;

  @override
  State<_ComingPicture> createState() => _ComingPictureState();
}

class _ComingPictureState extends State<_ComingPicture> {
  Future<String?>? _asked;

  /// Where the last asking found the file, which its message does not say yet; and whether it can't be had.
  String? _found;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(_ComingPicture old) {
    super.didUpdateWidget(old);
    if (old.fileId != widget.fileId || old.network != widget.network) _found = null;
    _ask();
  }

  void _ask() {
    _gone = false;
    _asked = widget.path != null || Boned.within(context) ? null : widget.network.bring(widget.fileId);
    final asked = _asked;
    if (asked == null) return;
    unawaited(asked.then((path) {
      // A later asking, or another file, answers for itself.
      if (!mounted || _asked != asked) return;
      if (path != _found || path == null) {
        setState(() {
          _found = path;
          _gone = path == null;
        });
      }
    }));
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.path ?? _found;
    return path == null ? SkeletonPicture(radius: widget.radius, still: _gone) : widget.picture(context, path);
  }
}

/// [m] is a sticker and nothing else: drawn with no bubble round it.
bool isStickerAlone(InboxMessage m) => _lineOf(m).sticker;

/// A sticker in a chat: at most 9rem a side in its own shape, contained, nothing
/// behind it; a soft square while it comes down.
class InboxSticker extends StatelessWidget {
  const InboxSticker({super.key, required this.network, required this.media});
  final InboxNetwork network;
  final InboxMedia media;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final most = t.lenOf('9rem');
    final ratio = media.width > 0 && media.height > 0 ? (media.width / media.height).clamp(0.5, 2.0) : 1.0;
    final w = ratio >= 1 ? most : most * ratio, h = ratio >= 1 ? most / ratio : most;
    return SizedBox(
      width: w,
      height: h,
      child: _ComingPicture(network: network, fileId: media.fileId, path: media.path, radius: t.radius('lg'),
        picture: (context, path) => Image.file(File(path), fit: BoxFit.contain, frameBuilder: SkeletonPicture.frame, cacheWidth: fillDecodeWidth(context, w * 2), errorBuilder: (_, _, _) => const Center(child: AppIcon(Lucide.image)))),
    );
  }
}

/// Who gave each of [m]'s reactions, asked for as the pointer rests on one: of the message as [n] holds it then, since
/// its line stays as it was where one person's reaction took another's place.
ReactionLoaders _reactionLoaders(InboxNetwork n, String chat, InboxMessage m) => {
  for (final r in m.reactions) if (r.loadNames != null) r.emoji: () {
    final held = n.messagesOf(chat).where((x) => x.id == m.id).firstOrNull;
    return (held?.reactions.where((x) => x.emoji == r.emoji).firstOrNull?.loadNames ?? r.loadNames!)();
  },
};

/// [bubble] with [m]'s reactions stuck on it, as a text's are (lib/ui/chat/reaction_stickers.dart).
Widget _withReactions(BuildContext context, InboxNetwork n, String chat, InboxMessage m, VoidCallback? onTap, Widget bubble) => m.reactions.isEmpty
    ? bubble
    : ReactionStickers(bubble: bubble, loadWho: _reactionLoaders(n, chat, m), seed: '${m.date.millisecondsSinceEpoch}:${m.id}', kinds: [for (final r in m.reactions) (emoji: r.emoji, count: r.count)], onTap: inboxMessageSent(m) ? onTap : null);

/// The reactions offered over a network message's menu; yours ringed, and a press on one takes it off.
class InboxReactionRow extends MessageReactions {
  const InboxReactionRow({super.key, required List<String> choices, required super.mine, required super.onPick, super.onMore})
      : super(emojis: choices);

  List<String> get choices => emojis;
  @override
  Key get moreKey => const ValueKey('inbox-react-more');

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final side = t.lenOf('2.75rem');
    final scroll = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: scroll.copyWith(scrollbars: false, dragDevices: {...scroll.dragDevices, PointerDeviceKind.mouse}),
      child: Center(
        heightFactor: 1,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(3), t.space(3), t.space(1)),
          child: Row(spacing: t.space(1), mainAxisSize: MainAxisSize.min, children: [
              for (final e in choices)
                GlacierPressable(
                  onPressed: () => onPick(e),
                  semanticLabel: mine.contains(e) ? 'Take off $e' : 'React $e',
                  builder: (context, state) => Container(
                    width: side,
                    height: side,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: state.pressed ? t.color('app-paper-3') : null,
                      border: mine.contains(e) ? Border.all(color: t.color('app-accent'), width: 2) : null,
                    ),
                    child: Text(e, style: pageText(t, t.lenOf('1.45rem'), height: 1.1)),
                  ),
                ),
              if (onMore != null)
                GlacierPressable(
                  key: moreKey,
                  onPressed: onMore,
                  semanticLabel: 'More reactions'.t,
                  builder: (context, state) => Container(
                    width: side,
                    height: side,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: state.pressed ? t.color('app-paper-3') : null),
                    child: AppIcon(Lucide.plus, size: 22, wash: false, color: t.color('app-ink-2')),
                  ),
                ),
          ]),
        ),
      ),
    );
  }
}

/// The message a reply answers, at the head of its bubble: who said it and the start of what they said.
class InboxQuote extends StatelessWidget {
  const InboxQuote({super.key, this.sender, this.text, required this.ink});
  final String? sender;
  final String? text;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      margin: EdgeInsets.only(bottom: t.space(2)),
      padding: EdgeInsets.symmetric(horizontal: t.space(2), vertical: t.space(1)),
      decoration: BoxDecoration(color: ink.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(t.lenOf('0.5rem'))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (sender != null && sender!.isNotEmpty) Text(sender!, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: ink)),
        Text((text ?? '').trim().isEmpty ? 'A message' : text!.trim(), maxLines: 2, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: ink.withValues(alpha: 0.8))),
      ]),
    );
  }
}

/// Over the message box while a reply is written: whom it answers and what, and a way to stop replying.
class InboxReplyBar extends StatelessWidget {
  const InboxReplyBar({super.key, required this.to, required this.text, required this.onClose, this.editing = false});
  final String to;
  final String text;
  final VoidCallback onClose;

  /// The bar of a message being changed, not answered.
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(bottom: t.space(2)),
      child: Row(children: [
        AppIcon(editing ? Lucide.penLine : LucideMore.reply, size: 16, color: t.color('app-accent')),
        SizedBox(width: t.space(2)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(editing ? 'Editing your message'.t : 'Replying to $to', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent'))),
            if (text.isNotEmpty) Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
          ]),
        ),
        IconTap(icon: Lucide.x, label: editing ? 'Stop editing' : 'Stop replying', size: 18, onPressed: onClose),
      ]),
    );
  }
}

/// A network chat's composer: the box it is written in, with every conversation's buttons in their places
/// (lib/ui/chat/composer_box.dart), each greyed out where the network can't do it: files, stickers, emoji, a voice message,
/// the message being answered. A thread's replies are written in the same one ([thread]; lib/ui/inbox/inbox_thread.dart):
/// its words go into the thread on the network, and what a network sends only to the chat itself (files, a sticker, a
/// voice
/// message, a message for later) is greyed out or left off there.
class InboxComposer extends StatefulWidget {
  const InboxComposer({super.key, required this.network, required this.chatId, required this.title, this.thread, this.jump, this.write = false, this.draft, this.validateDraft});
  final String? draft;
  final Future<bool> Function()? validateDraft;
  final ValueChanged<String>? jump;
  final InboxNetwork network;
  final String chatId;

  /// The chat's name: who a reply to a nameless message is to, and who a message kept for later is for.
  final String title;

  /// The message whose thread this writes in, by its id; null for the chat's own.
  final String? thread;

  /// Opened to write in: the box takes the typing at once.
  final bool write;

  @override
  State<InboxComposer> createState() => InboxComposerState();
}

class InboxComposerState extends State<InboxComposer> with WidgetsBindingObserver {
  bool _checkingDraft = false;
  bool _savingEdit = false;
  final _undo = UndoHistoryController();
  final _text = MentionController();
  Timer? _debounce;
  int _lookup = 0;
  int _choice = 0;
  bool _channelQuery = false;
  List<MentionPerson> _people = const [];
  Writing? _query;
  Object? _scope, _suggestionScope, _editScope, _draftScope;
  InboxMessage? _draftReply;
  bool _notify = false, _broadcast = false;
  List<Mention> _draftTags = const [];

  AccountHelper? get _helper => _n is AccountHelper && (_n as AccountHelper).workspaceMessaging ? _n as AccountHelper : null;

  Object? get _currentScope {
    final h = _helper;
    return h == null ? null : (h, widget.chatId, h.selfFor(widget.chatId), h.accessEpoch);
  }

  void _suggest() {
    final h = _helper;
    if (h == null || !h.conversationV2) return;
    final team = h.workspaceOf(widget.chatId);
    if (team == null || !team.connected || !h.synced(team.id) || h.hidden(team.id)) return;
    final value = _text.text;
    final cursor = _text.selection.baseOffset;
    final q = _text.query;
    final channel = cursor > 0 && _text.selection.isCollapsed
        ? Writing.name(value.replaceAll('#', '@'), cursor, made: [for (final m in _text.mentions) (from: m.start, to: m.end)])
        : null;
    final next = channel != null && value[channel.start] == '#' ? channel : q;
    // No "@" or "#" is being written, nor was one, and nobody is offered: nothing to look for, or to put away.
    if (next == null && _query == null && _people.isEmpty) {
      _channelQuery = false;
      return;
    }
    final hash = next != null && value[next.start] == '#';
    if (_query == next && _channelQuery == hash && _suggestionScope == _currentScope) return;
    _debounce?.cancel();
    final lookup = ++_lookup;
    _query = next;
    _channelQuery = hash;
    if (mounted) setState(() => _people = const []);
    final delay = next == null ? null : core.panelMentionDelay(value.substring(0, next.start));
    if (next == null || delay == null) {
      _query = null;
      return;
    }
    final scope = _suggestionScope = _currentScope;
    _debounce = Timer(Duration(milliseconds: delay), () async {
      try {
        final found = <MentionPerson>[];
        if (hash) {
          for (final c in await h.channels(team.id)) {
            final id = core.panelChannelMention(network: h.id, chat: c.chatId, member: c.member, archived: c.archived, thread: c.thread);
            if (id != null) found.add(MentionPerson(id: id, name: c.name, username: null));
          }
        } else {
          final people = await h.members(team.id, query: next.text);
          final suggestions = core.panelSuggestions(
            [for (final p in people) (id: p.id, name: p.name, handle: p.handle, blocked: h.isBlocked(p.id))],
            [for (final m in h.shownMessages(widget.chatId)) (id: m.senderId, event: m.event, at: m.date.millisecondsSinceEpoch)],
          );
          for (final p in suggestions) {
            found.add(MentionPerson(id: p.id, name: p.name, username: p.username, here: p.last != null, last: p.last ?? 0));
          }
        }
        if (!mounted || lookup != _lookup || scope != _currentScope || _query != next || hash != _channelQuery) return;
        setState(() {
          _people = matchMentions(next.text, found, most: 5);
          _choice = 0;
        });
      } catch (_) {
        /* Directory unavailable. Keep the draft literal. */
      }
    });
  }

  Future<void> _groups() async {
    final h = _helper;
    final team = h?.workspaceOf(widget.chatId);
    final scope = _currentScope;
    final q = _query;
    if (q == null || h == null || team == null || _channelQuery || _suggestionScope != scope) return;
    _debounce?.cancel();
    final lookup = ++_lookup;
    try {
      final groups = await h.mentionGroups(team.id);
      if (!mounted || lookup != _lookup || scope != _currentScope || q != _query) return;
      final candidates = [
        for (final e in groups.entries) MentionPerson(id: 'role:${e.key}', name: e.value, username: h.id == 'discord' ? 'role' : 'group'),
      ];
      final matches = matchMentions(q.text, candidates, most: 5);
      if (matches.isEmpty) {
        toast(context, 'No matching groups are available.');
        return;
      }
      setState(() {
        _people = matches;
        _choice = 0;
      });
    } catch (_) {
      if (mounted) toast(context, 'The group directory is unavailable.');
    }
  }

  void _pick(MentionPerson p) {
    final q = _query;
    if (q == null || _suggestionScope != _currentScope) return;
    if (_text.mentions.isNotEmpty && _scope != _currentScope) {
      toast(context, 'Account changed. Remove the previous mentions first.');
      return;
    }
    _scope = _currentScope;
    _text.pick(q, p, prefix: _channelQuery ? '#' : '@');
    setState(() => _people = const []);
    _focus.requestFocus();
  }

  List<Map<String, Object>> _selections(String text) {
    final offset = text.length - text.trimLeft().length;
    return [
      for (final m in _text.mentions)
        if (m.start >= offset && m.end <= text.trimRight().length) {'start': m.start - offset, 'length': m.length, 'user': m.id},
    ];
  }

  InboxNetwork get _n => widget.network;

  /// The emoji a ":jo" being written finds, over the box, and a whole ":joy:" put in as 😂 (lib/ui/chat/emoji_suggestions.dart;
  /// GMFB-22, Matt, Mac 0.12.6: "typing :joy: or something should expand the emoji to the joy emoji and auto suggest
  /// with a popup"). Its list has the keys first while it is open, so Enter there picks rather than sends.
  late final EmojiShortcodeSuggester _shortcodes;
  late final _focus = FocusNode(onKeyEvent: (node, e) => mentionKey(e,count:_people.length,chosen:_choice,
    choose:(i)=>setState(()=>_choice=i),pick:()=>_pick(_people[_choice]),close:()=>setState(()=>_people=const [])) ?? _shortcodes.key(e) ?? KeyEventResult.ignored);
  var _field = GlobalKey<EditableTextState>();
  String? _starterPrefix;

  MergedChats? get _merged => _n is MergedChats ? _n as MergedChats : null;
  LinkedDestination? _held, _displayed, _editAt;
  LinkedDestination? get _writingAt => _editAt ?? _held ?? _displayed;
  bool _unaddressed = false;
  bool _plainQuote = false;
  String? _excerpt;
  bool get _hasDraft => _text.text.isNotEmpty || _files.isNotEmpty || _replying != null;
  final _drafts = <LinkedDestination, ({
    TextEditingValue value, List<String> files, InboxMessage? reply, bool plain, String? excerpt, bool notify,
    (InboxNetwork, String, String)? bound, core.DraftPlace? identity, String? destination,
  })>{};

  // The destination the person saw, even if an update arrived between the
  // last frame and the first keystroke. An offline start needs an explicit
  // choice. Never resolve it silently on the next network notification.
  void _hold() {
    if (_merged == null || _editing != null || _held != null) return;
    _held = _displayed;
    _unaddressed = _held == null;
  }

  void _releaseEmpty() {
    if (_editing == null && !_hasDraft && !_sendingFiles && _recording == null) {
      _held = null;
      _unaddressed = false;
    }
  }

  void _forgetDrafts() {
    for (final draft in _drafts.values) {
      _discardGenerated(draft.files);
    }
    _drafts.clear();
  }

  void _writeAt(LinkedDestination next) {
    if (_held == next) return;
    final was = _held;
    if (was != null && _hasDraft) {
      _drafts[was] = (
        value: _text.value.copyWith(composing: TextRange.empty), files: List.of(_files),
        reply: _replying, plain: _plainQuote, excerpt: _excerpt, notify: _notify,
        bound: _bound, identity: _identity, destination: _replyDestination,
      );
    }
    final saved = _drafts.remove(next);
    final unaddressed = _unaddressed;
    _held = _displayed = next;
    _unaddressed = false;
    _draftRevision++;
    // Keep system undo and IME composition inside the old conversation too.
    _field = GlobalKey<EditableTextState>();
    _files..clear()..addAll(saved?.files ?? const []);
    _replying = saved?.reply;
    _plainQuote = saved?.plain ?? false;
    _excerpt = saved?.excerpt;
    _notify = saved?.notify ?? false;
    _bound = saved?.bound;
    _identity = saved?.identity;
    _replyDestination = saved?.destination;
    if (!unaddressed) _text.value = saved?.value ?? TextEditingValue.empty;
    _held = next;
  }

  bool _choose(LinkedDestination to) {
    if (!mounted || _sendingFiles || _editing != null || _recording != null || _merged == null) return false;
    final merged = _merged!;
    if (_unaddressed && _drafts.containsKey(to)) {
      toast(context, 'There’s already a draft there. Clear this text to resume it.'.t);
      return false;
    }
    if (to.endpoint.person != widget.chatId || merged.destination(widget.chatId, address: to.endpoint.address) != to) {
      toast(context, 'The destination changed. Please try again.', tone: GlacierToastTone.danger);
      return false;
    }
    setState(() => _writeAt(to));
    merged.choose(widget.chatId, to.endpoint.address);
    return true;
  }

  LinkedDestination? _sourceOf(InboxMessage m) {
    final to = _merged!.destination(widget.chatId, source: m);
    if (to == null) toast(context, 'The original conversation changed. Select the message again.', tone: GlacierToastTone.danger);
    return to;
  }

  InboxNetwork? get _route {
    if (_replying != null && !_plainQuote) return _bound?.$1;
    return _writingAt?.network ?? _n;
  }

  bool get _filesAllowed {
    if (_merged != null && _writingAt?.network == null) return _writingAt != null;
    return _route?.canSendFiles ?? false;
  }

  core.LinkedDelivery? get _delivery {
    final merged = _merged;
    if (merged == null) return null;
    final to = _writingAt;
    if (to == null) return core.LinkedDelivery.offline;
    final delivery = merged.delivery(to, source: _editing ?? _replying, editing: _editing != null);
    if (delivery == core.LinkedDelivery.reply && _plainQuote ||
        delivery == core.LinkedDelivery.quote && !_plainQuote) {
      return core.LinkedDelivery.changed;
    }
    return delivery;
  }

  bool _canDispatch() {
    if (_merged == null) return true;
    if (_editing == null && _excerpt != null && _replying != null && !_merged!.canQuote(widget.chatId, _replying!)) {
      toast(context, 'This message is unavailable.'.t);
      return false;
    }
    final state = _delivery;
    if (state == core.LinkedDelivery.offline || state == core.LinkedDelivery.changed) {
      // SendOnBar keeps the error and retry action next to this draft. A
      // second, floating warning would cover Send even after reconnection.
      setState(() {});
      return false;
    }
    return true;
  }

  bool _retrying = false;
  Future<void> _retryConnection() async {
    final old = _writingAt, service = old?.network;
    if (_retrying || old == null || service == null || !identical(Inbox.instance.named(service.id), service)) return;
    setState(() => _retrying = true);
    try {
      // Retry the connection only. Returning online never schedules a send.
      await service.reconnect();
      if (mounted && old == _writingAt && _delivery == core.LinkedDelivery.offline) {
        toast(context, 'Still offline. Your draft stays here.'.t);
      }
    } catch (_) {
      if (mounted && old == _writingAt) toast(context, 'Still offline. Your draft stays here.'.t);
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  void _startTask(UplinkStarter starter) {
    if (!mounted || _n is! ClaudeNetwork || widget.thread != null || _replying != null || _editing != null) return;
    // Switching starters changes only the opening we inserted. Keep any
    // existing draft, including edits to the opening, and attached files.
    final before = _starterPrefix;
    final draft = _text.text;
    final rest = before != null && draft.startsWith(before) ? draft.substring(before.length) : draft;
    final prefix = '${starter.opening} ';
    final text = '$prefix$rest';
    _starterPrefix = prefix;
    _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    _keys();
  }

  String? get workspaceDraft => mounted && _editing == null && _replying == null && !_sendingFiles ? _text.text : null;
  bool insertWorkspaceDraft(String before, String text) {
    if (workspaceDraft != before) return false;
    _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    return true;
  }
  Offset? _fieldDown;

  @override
  void didUpdateWidget(InboxComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.network, oldWidget.chatId, oldWidget.thread) != (_n, widget.chatId, widget.thread)) {
      // A reused composer must never show the previous conversation’s files.
      _discardGenerated(_files);
      _files.clear();
      if (oldWidget.network is MergedChats || _merged != null) {
        _forgetDrafts();
        _held = _displayed = _editAt = null;
        _replying = _editing = _draftReply = null;
        _draft = null;
        _plainQuote = _unaddressed = false;
        _excerpt = null;
        _bound = null;
        _identity = null;
        _replyDestination = null;
        _field = GlobalKey<EditableTextState>();
        _text.clear();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.thread != null) _bind(widget.thread!);
    // A reply pressed on a TL;DR card (lib/chat/composer_handoff.dart): written in, to send or change.
    final handed = ComposerHandoff.take('net:${widget.network.id}:${widget.chatId}', draft: widget.draft, focused: widget.thread != null);
    if (handed != null) {
      _text.value = TextEditingValue(text: handed, selection: TextSelection.collapsed(offset: handed.length));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
    // Seed the field before installing the listeners. A draft isn't typing
    // and the shortcode listener needs an initialized inherited context.
    _displayed = _merged?.destination(widget.chatId);
    if (_hasDraft) _hold();
    _drawn = _holds;
    _text.addListener(_typed);
    _shortcodes = EmojiShortcodeSuggester(_text, app: () => mounted ? AppState.maybeOf(context) : null);
    if (widget.write) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    if (_recording != null) Sms.instance.cancelVoice().catchError((_) {});
    _discardGenerated(_files);
    _forgetDrafts();
    _text.removeListener(_typed);
    _undo.dispose();
    _shortcodes.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Back in the app with the cursor still in the field: the keys come back with it, as a conversation of texts does
  /// (lib/ui/chat/thread.dart). Android hides the keyboard on leaving but the field keeps its focus, and asking for focus it
  /// already has does nothing.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _focus.hasFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _field.currentState?.requestKeyboard());
  }

  /// Makes the next message an answer to [m], shown over the box (the chat's menu, or a slide on the message).
  void reply(InboxMessage m) => _startReply(m);

  /// Puts this account's own message [m] in the box to change (where the network can: Slack's,
  /// [InboxNetwork.canEdit]).
  void edit(InboxMessage m) {
    if (_sendingFiles || _recording != null || _savingEdit) return;
    if (_merged != null) {
      final to = _sourceOf(m);
      if (to == null || !_n.canEdit(widget.chatId, m)) return;
      _editAt = to;
      _field = GlobalKey<EditableTextState>();
    }
    if (_draft==null) {
      _draftTags=_text.mentions;
      _draftScope=_scope;
      _draftReply=_replying;
    }
    _draft ??= _text.value;
    setState(() {
      _editing = m;
      _replying = null;
    });
    _editScope=_scope=_currentScope;
    _text.load(m.text,[if (_helper?.conversationV2==true) for(final x in m.mentions) Mention(x.start,x.length,x.user)]);
    _text.selection = TextSelection.collapsed(offset: m.text.length);
    _look();
    _focus.requestFocus();
  }

  /// A press on the field: focus, and the keyboard asked for even where the field has focus already.
  void _keys() {
    _focus.requestFocus();
    _field.currentState?.requestKeyboard();
  }

  /// What the box is drawn by of what is written in it: whether there is anything (its hint, the microphone), anything
  /// but spaces and new lines (Send), and anyone named (a message kept for later names nobody).
  (bool any, bool words, bool named) get _holds => (_text.text.isNotEmpty, _text.text.trim().isNotEmpty, _text.mentions.isNotEmpty);
  late (bool, bool, bool) _drawn;

  /// Draws the box again where that is no longer so. Asked at each change of the words, and after
  /// [MentionController.load], which says who is named in them once they have been heard of.
  void _look() {
    if (_holds != _drawn && mounted) setState(() => _drawn = _holds);
  }

  /// Files waiting in the composer, and where the active recording began.
  final List<String> _files = [];
  final _generated = <String, ({McpImageKind kind, Object destination})>{};
  final _uploading = <String>{};

  void _discardGenerated(Iterable<String> files, {Iterable<String> kept = const []}) {
    if (_generated.isEmpty) return;
    final copies = [for (final path in files) (path: path, owned: _generated.containsKey(path))];
    for (final i in core.draftRelease(copies, [..._uploading, ...kept])) {
      final path = copies[i].path;
      _generated.remove(path);
      File(path).delete().ignore();
    }
  }

  bool get _canCreate {
    final route = _route;
    if (route == null) return false;
    return core.inboxCanCreate((
      sending: _sendingFiles, editing: _editing != null, recording: _recording != null, files: _files.length,
      assistant: route is ClaudeNetwork, upload: _filesAllowed, emoji: route.canSendEmoji,
      thread: widget.thread != null, threadFiles: _n.canSendFilesInThreads, replying: _replying != null,
      workspace: route is AccountHelper && route.workspaceMessaging, writable: workspaceCanWrite(_n, widget.chatId),
    ));
  }

  void _attachmentMenu() {
    final destination = _mediaDestination;
    showChoices(context, choices: [
      Choice('Photos and files', Lucide.imagePlus, () { if (_sameMediaDestination(destination)) _attach(); }),
      createImageChoice(context, () { if (_sameMediaDestination(destination)) _createImage(McpImageKind.image); }),
    ]);
  }

  Future<void> _createImage(McpImageKind initial, [InboxMessage? reaction]) async {
    if (!mounted || !_canCreate) return;
    final destination = _mediaDestination;
    final n = _n;
    // A reaction has a source even when the service cannot send a native
    // quoted attachment. Check it on both sides of the image picker.
    bool sameSource() {
      if (reaction == null || n is! MergedChats) return true;
      final source = n.destination(widget.chatId, source: reaction);
      return source != null && source == _writingAt &&
          n.shownMessages(widget.chatId).any((m) => m.id == reaction.id && n.originOf(m) == source);
    }
    if (!sameSource()) {
      toast(context, 'Choose where to send this draft.'.t);
      return;
    }
    final quote = core.inboxQuoteImage((
      reaction: reaction != null, replying: _replying != null, files: _files.length, thread: widget.thread != null,
      reply: n.canReply, workspace: n is AccountHelper && n.workspaceMessaging,
      threads: n.threadsIn(widget.chatId), replyIsThread: n.replyIsThread,
    ));
    await attachMcpImage(context, initial: initial, attach: (path, kind) {
      if (!mounted || destination != _mediaDestination || !_canCreate || !sameSource()) return false;
      if (reaction != null && core.inboxAttachAsReply(eligible: quote, reaction: kind == McpImageKind.reaction, files: _files.length)) {
        _startReply(reaction);
      }
      setState(() {
        _hold();
        _files.add(path);
        _generated[path] = (kind: kind, destination: _mediaDestination);
      });
      return true;
    });
  }

  ({int seconds, Object destination})? _recording;
  bool _sendingFiles = false;

  // A picker, a paste or the sticker grid can outlive the selected account.
  // A linked conversation can even change its send destination on an incoming message.
  Object get _mediaDestination {
    final network = _n;
    final chat = widget.chatId;
    final target = _replying?.id ?? widget.thread;
    if (network is MergedChats) {
      final at = _writingAt;
      final current = network.destination(chat, address: (_editAt ?? _held)?.endpoint.address);
      return (network, chat, target, at, current);
    }
    final source = target != null ? _source(target) : (network, chat, '');
    return (network, chat, target, source, _accountOf(source));
  }

  bool _sameMediaDestination(Object destination) {
    if (!mounted) return false;
    if (destination == _mediaDestination) return _canDispatch();
    toast(context, 'The destination changed. Please try again.', tone: GlacierToastTone.danger);
    return false;
  }

  Future<void> _sendMedia(String path, {bool sticker = false, bool voice = false}) {
    final network = _n, chat = widget.chatId, to = _writingAt;
    return _submit(() => network is MergedChats
        ? network.sendFilesAt(to!, [path], sticker: sticker, voice: voice)
        : network.sendFiles(chat, [path], sticker: sticker, voice: voice),
        files: 1, kind: sticker ? 'sticker' : 'voice');
  }

  void _queueFile(String path) {
    if (!core.inboxAttachmentRoom(_files.length)) return;
    setState(() {
      _hold();
      _files.add(path);
    });
  }

  /// A sticker, sent as the picture it is: the app's own sticker, copied out and sent as a file, as Telegram and
  /// Signal take any picture.
  Future<void> _sticker() async {
    final destination = _mediaDestination;
    final asset = await pickSticker(context,
        onCreate: _canCreate && mcpImagesEnabled(context) ? () {
          if (_sameMediaDestination(destination)) _createImage(McpImageKind.sticker);
        } : null);
    if (asset == null || !_sameMediaDestination(destination)) return;
    HapticFeedback.lightImpact();
    try {
      final data = await rootBundle.load(asset);
      final dir = await Directory.systemTemp.createTemp('ghost-sticker');
      final file = File('${dir.path}/${asset.split('/').last}');
      await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      if (!_sameMediaDestination(destination) || _replying != null) return;
      await _sendMedia(file.path, sticker: true);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the sticker: $e', tone: GlacierToastTone.danger);
    }
  }

  /// A picture pasted into the field (PasteImages), kept as one added with + is.
  Future<void> _pasted(String path) async {
    final destination = _mediaDestination;
    try {
      final kept = await Sms.instance.cacheCopy(path);
      if (_sameMediaDestination(destination)) _queueFile(kept);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t add that picture: $e', tone: GlacierToastTone.danger);
    }
  }

  /// Files picked with +: each copied into the app's cache, ten waiting at most.
  Future<void> _attach() async {
    final destination = _mediaDestination;
    final List<String> picked;
    try {
      picked = await Sms.instance.pickFiles();
    } catch (e) {
      if (mounted) toast(context, "Couldn't pick files: $e", tone: GlacierToastTone.danger);
      return;
    }
    for (final p in picked) {
      if (!_sameMediaDestination(destination) || !core.inboxAttachmentRoom(_files.length)) return;
      try {
        final path = await Sms.instance.cacheCopy(p);
        if (!_sameMediaDestination(destination)) return;
        _queueFile(path);
      } catch (e) {
        if (mounted) toast(context, 'Couldn\'t add that file: $e', tone: GlacierToastTone.danger);
      }
    }
  }

  bool _startingVoice = false;

  /// A permission prompt can outlive this chat. Release a newly opened
  /// microphone even if the recorder widget never got a chance to mount.
  Future<void> _record() async {
    if (_startingVoice || _recording != null) return;
    final destination = _mediaDestination;
    _startingVoice = true;
    try {
      final limit = await Sms.instance.startVoice(file: true);
      if (limit == null) {
        if (mounted) toast(context, micRefusedWords(), tone: GlacierToastTone.danger);
        return;
      }
      if (!_sameMediaDestination(destination)) {
        Sms.instance.cancelVoice().catchError((_) {});
        return;
      }
      HapticFeedback.lightImpact();
      setState(() {
        _hold();
        _recording = (seconds: limit, destination: destination);
      });
    } catch (e) {
      if (mounted) toast(context, voiceProblem(e), tone: GlacierToastTone.danger);
    } finally {
      _startingVoice = false;
    }
  }

  Future<void> _sendVoice() async {
    final recording = _recording;
    if (recording == null) return;
    if (!_sameMediaDestination(recording.destination)) {
      _discardVoice();
      return;
    }
    setState(() => _recording = null);
    try {
      // In another voice, where Voice changer is on (lib/voice/voice_changer.dart): never as it was, should that fail.
      final changing = VoiceChanger.instance.active;
      if (changing && mounted) toast(context, 'Changing your voice…');
      final path = await VoiceChanger.instance.forSending(await Sms.instance.finishVoice());
      if (!_sameMediaDestination(recording.destination)) return;
      await _sendMedia(path, voice: true);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the voice message: ${voiceProblem(e)}', tone: GlacierToastTone.danger);
    } finally {
      if (mounted && _merged != null) setState(_releaseEmpty);
    }
  }

  void _discardVoice() {
    Sms.instance.cancelVoice().catchError((_) {});
    setState(() {
      _recording = null;
      _releaseEmpty();
    });
  }
  // A newer draft may already have been sent or erased when a failure arrives.
  int _draftRevision = 0;
  void _typed() {
    if (_text.text.isNotEmpty) _draftRevision++;
    if (_text.text.isNotEmpty) {
      _hold();
    } else {
      _releaseEmpty();
    }
    _suggest();
    final typing = _text.text.isNotEmpty;
    if (!typing) _starterPrefix = null;
    // Said on the network as it is written, where it says who is typing.
    if (typing && _editing == null && _replying == null) {
      if (_merged != null) {
        final to = _writingAt;
        if (to?.network case final n? when workspaceCanWrite(n, to!.endpoint.place.chat)) {
          n.typing(to.endpoint.place.chat);
        }
      } else if (workspaceCanWrite(_n, widget.chatId)) {
        _n.typing(widget.chatId);
      }
    }
    _look();
  }

  /// The message being answered, while a reply is being written.
  InboxMessage? _replying;
  (InboxNetwork, String, String)? _source(String target) {
    final n = _n;
    return n is MergedChats ? n.replySource(widget.chatId, target) : (n, widget.chatId, target);
  }

  (InboxNetwork, String, String)? _bound;
  core.DraftPlace? _identity;
  String? _replyDestination;

  core.DraftPlace? _accountOf((InboxNetwork, String, String)? source) {
    if (source == null) return null;
    final (n, chat, target) = source;
    final helper = n is AccountHelper ? n : null;
    return (
      network: n.id, account: jsonEncode([n.account, helper?.selfFor(chat)]),
      epoch: helper?.accessEpoch ?? 0, chat: chat, target: target,
      destination: helper?.workspaceOf(chat)?.id,
    );
  }

  void _bind(String target) {
    _bound = _source(target);
    final bound = _bound;
    _replyDestination = bound != null && bound.$1 is AccountHelper ? (bound.$1 as AccountHelper).replyTarget(bound.$2, bound.$3) : bound?.$3;
    _identity = _accountOf(_bound);
  }

  void _endReply() {
    setState(() {
      _replying = null;
      _plainQuote = false;
      _excerpt = null;
      _releaseEmpty();
    });
    if (_n is MergedChats) _n.notifyChat(widget.chatId);
  }

  /// The message of this account's being changed, while it is.
  InboxMessage? _editing;
  TextEditingValue? _draft;

  void _finishEdit() {
    if (_editAt != null) _field = GlobalKey<EditableTextState>();
    setState(() {
      _editing = null;
      _editAt = null;
      _replying = _draftReply;
      _draftReply = null;
      _scope = _draftScope;
    });
    _text.load(_draft?.text ?? '',_draftTags);
    _text.value = _draft ?? TextEditingValue.empty;
    _look();
    _draftTags=const [];
    _draft = null;
    _releaseEmpty();
  }

  void _startReply(InboxMessage m, {String? excerpt}) {
    if (_editing != null) _finishEdit();
    if (_sendingFiles || _recording != null) return;
    final merged = _merged;
    if (merged != null) {
      if (_unaddressed) {
        toast(context, 'Choose where to send this draft.'.t);
        return;
      }
      final to = _sourceOf(m);
      if (to == null) return;
      if (excerpt != null && (!merged.canQuote(widget.chatId, m) || core.linkedExcerpt(m.shownText, excerpt) != excerpt)) {
        toast(context, 'This message is unavailable.'.t);
        return;
      }
      _writeAt(to);
      _plainQuote = to.network?.canReply != true;
      _excerpt = excerpt;
    }
    _draftRevision++;
    _notify=false;
    _bind(m.id);
    setState(() => _replying = m);
    _focus.requestFocus();
  }

  void _editQuote() {
    if ((!_plainQuote && _excerpt == null) || _replying == null || _sendingFiles || !_canDispatch()) return;
    final body = _excerpt == null ? core.answerText(_replying!.shownText, _text.text) : core.linkedQuotedText(_excerpt!, _text.text);
    _text.value = TextEditingValue(text: body, selection: TextSelection.collapsed(offset: body.length));
    if (_plainQuote) {
      _endReply();
    } else {
      setState(() => _excerpt = null);
    }
    _keys();
  }

  Future<void> _submit(Future<void> Function() send, {int files = 0, String? kind, bool reply = false, bool thread = false}) =>
      Analytics.instance.submitMessage({
        'chat': thread ? 'network_thread' : 'network', 'network': _n.id, 'files': files,
        'kind': ?kind, 'reply': reply, 'acceptance': 'adapter',
      }, () async {
        if (!await InboxNetwork.accepted(send)) throw StateError(_n.error ?? 'Message was refused');
        return true;
      });

  /// Send separately so a secret never becomes a draft or joins a queued attachment.
  Future<void> _shareVault() async {
    // A vault handoff is offered only for the chat itself. A stale action
    // must never retarget it to a thread after the composer changes.
    if (widget.thread != null) return;
    final network = _n;
    final chat = widget.chatId;
    // Linked chats may switch destinations automatically on an incoming message.
    final merged = network is MergedChats ? network : null;
    final to = _writingAt, place = _mediaDestination;
    if (network is ClaudeNetwork || to?.network is ClaudeNetwork || !_canDispatch()) return;
    final label = to == null ? network.name : linkedDestinationName(to);
    await openVault(context, chat: (
      destination: '${widget.title} ($label)',
      unencrypted: false,
      send: (value) async {
        if (!mounted || !identical(_n, network) || widget.chatId != chat ||
            widget.thread != null || _replying != null || _sendingFiles || _mediaDestination != place) {
          throw StateError('Chat changed');
        }
        if (merged != null) return merged.sendAt(to!, value);
        await network.send(chat, value);
      },
    ));
  }

  final _controls = ChatControls();

  core.ChatFacts _facts(InboxNetwork? route) => (
    kind: widget.thread == null ? core.ChatKind.network : core.ChatKind.thread,
    to: const [], files: _files.length,
    facts: [
      if (!workspaceCanWrite(route ?? _n, _writingAt?.endpoint.place.chat ?? widget.chatId)) core.ChatFact.readOnly,
      if (_editing != null) core.ChatFact.editing,
      if (_replying != null && !_plainQuote) core.ChatFact.replying,
      if (_filesAllowed) core.ChatFact.files,
      if (_n.canSendFilesInThreads) core.ChatFact.threadFiles,
      if (route is AccountHelper) core.ChatFact.accountHelper,
      if (route is AccountHelper && route.workspaceMessaging) core.ChatFact.workspace,
      if ((_merged == null ? _n.canSendVoice : _writingAt?.network?.canSendVoice ?? _filesAllowed) && Sms.canRecordVoice) core.ChatFact.voice,
      if (_merged == null ? _n.canSendStickers : _writingAt?.network?.canSendStickers ?? _filesAllowed) core.ChatFact.stickers,
      if (_n is ClaudeNetwork) core.ChatFact.assistant,
      if (_sendingFiles) core.ChatFact.sending,
      if (_text.mentions.isNotEmpty) core.ChatFact.hasMentions,
      if (widget.validateDraft != null) core.ChatFact.checking,
      if (vaultPlugin(AppState.of(context)) != null) core.ChatFact.vault,
    ],
  );

  /// The network, controller and selection handles stay here. Check the
  /// answer synchronously on return from the dialog, before dispatching.
  bool Function(bool) _review(core.DraftPrompt prompt) {
    final destination = _mediaDestination, scope = _currentScope;
    final tags = _text.mentions, text = _text.text;
    final replying = _replying, editing = _editing;
    final options = (_notify, _broadcast);
    final files = List.of(_files);
    return (approved) {
      final result = core.draftResume(prompt: prompt, approved: approved, changes: [
        if (text != _text.text) core.DraftChange.words,
        if (!listEquals(files, _files)) core.DraftChange.files,
        if (editing != _editing) core.DraftChange.edit,
        if (replying != _replying) core.DraftChange.reply,
        if (destination != _mediaDestination) core.DraftChange.destination,
        if (scope != _currentScope) core.DraftChange.account,
        if (tags != _text.mentions) core.DraftChange.mentions,
        if (options != (_notify, _broadcast)) core.DraftChange.options,
        if (_sendingFiles) core.DraftChange.upload,
      ]);
      switch (result) {
        case core.DraftResume.proceed:
          return true;
        case core.DraftResume.abandon:
          return false;
        case core.DraftResume.retargeted:
          toast(context, 'The destination changed. Please try again.', tone: GlacierToastTone.danger);
          return false;
        case core.DraftResume.expired:
          toast(context, 'This update is out of date. Review the topic again.');
          return false;
      }
    };
  }

  /// Sends what is waiting: the files with the words as their caption, else the words, as a reply where one is being
  /// written.
  Future<void> _send() async {
    if (_sendingFiles || _checkingDraft || _savingEdit || !_canDispatch()) return;
    _shortcodes.finishFaces();
    final text = _text.text;
    if (widget.validateDraft case final check?) {
      final resume = _review(core.DraftPrompt.topic);
      _checkingDraft = true;
      final bool valid;
      try {
        valid = await check();
      } catch (_) {
        if (mounted) toast(context, 'Couldn\'t check this update. Try again.', tone: GlacierToastTone.danger);
        return;
      } finally {
        _checkingDraft = false;
      }
      if (!mounted) return;
      if (!resume(valid)) return;
    }
    final entities = _selections(text);
    if (entities.isNotEmpty && _scope != _currentScope) {
      toast(context, 'Account changed. Select the mentions again.');
      return;
    }
    final replying = _replying;
    final editing = _editing;
    final merged = _merged, to = _writingAt;
    final plain = _plainQuote && replying != null && editing == null;
    final excerpt = replying != null && editing == null ? _excerpt : null;
    final outbound = excerpt != null ? core.linkedQuotedText(excerpt, text) : plain ? core.answerText(replying.shownText, text) : text;
    core.DraftPlan prepare(InboxNetwork? route) => core.draftSend(
      chat: _facts(route), from: core.Sender.own, text: outbound, quote: null, effect: null,
      named: Mention.names(_text.mentions),
    );
    final initial = prepare(_route);
    final groups = initial.groups;
    if (groups.isNotEmpty) {
      if (_checkingDraft) return;
      final resume = _review(core.DraftPrompt.group);
      _checkingDraft = true;
      var approved = false;
      try {
        await showChoices(
          context,
          title: 'Notify ${groups.join(', ')} in ${widget.title}?',
          choices: [Choice('Send with group mentions', Lucide.bell, () => approved = true)],
        );
      } finally {
        _checkingDraft = false;
      }
      if (!mounted) return;
      if (!resume(approved)) return;
    }
    if (editing != null) {
      if (_editScope != _currentScope) {
        toast(context, 'Account changed. Open the message again to edit it.');
        return;
      }
      // Saved on the network; unchanged words just stop the editing.
      final words = core.inboxEditWords(text: text, original: editing.text, helper: _helper != null);
      if (words == null) {
        _finishEdit();
        return;
      }
      _savingEdit = true;
      try {
        if (merged != null) {
          merged.check(to!, source: editing, editing: true);
          if (!merged.canEdit(widget.chatId, editing)) throw StateError('The original chat is unavailable');
          await merged.editMessage(widget.chatId, editing.id, words);
        } else if (_helper case final h?) {
          await h.editMessage(widget.chatId, editing.id, words, entities: entities);
        } else {
          await _n.editMessage(widget.chatId, editing.id, words);
        }
        if (mounted && _editing == editing && _text.text == text) _finishEdit();
      } catch (e) {
        if (mounted) {
          toast(
            context,
            'Couldn\'t save the change: ${'$e'.replaceFirst(RegExp(r'^(Bad state|StateError|Unsupported operation|Exception): '), '')}',
            tone: GlacierToastTone.danger,
          );
        }
      } finally {
        _savingEdit = false;
      }
      return;
    }
    final target = plain ? null : replying?.id ?? widget.thread;
    final bound = _bound;
    final identity = _identity;
    final destination = _replyDestination;
    void verify() {
      if (merged != null) merged.check(to!, source: replying);
      if (target == null) return;
      if (!mounted ||
          bound == null ||
          _source(target) != bound ||
          identity == null || !core.draftSame(identity, _accountOf(bound)!) ||
          target != (_replying?.id ?? widget.thread)) {
        throw StateError('The original conversation changed. Select the message again.');
      }
      if (bound.$1 case final AccountHelper helper) helper.checkDestination(bound.$2, bound.$3);
    }

    final files = List.of(_files);
    if (!core.inboxComposer(text: text, editing: false, files: files.isNotEmpty, sending: false, later: false).enabled) return;
    if (target != null) {
      try {
        verify();
      } catch (e) {
        toast(context, "Couldn't send: ${'$e'.replaceFirst('Bad state: ', '')}", tone: GlacierToastTone.danger);
        return;
      }
    }

    // Capture the outgoing draft once. The next keystroke belongs to a new
    // message, even when it happens to have exactly the same text.
    final (network, chat, _) = target == null
        ? (to?.network ?? _n, to?.endpoint.place.chat ?? widget.chatId, '')
        : bound!;
    final plan = groups.isEmpty && widget.thread == null ? initial : prepare(network);
    if (plan.going.why case final why?) {
      if (why != core.NoWay.empty) {
        toast(context, why == core.NoWay.noFiles ? 'Files cannot be sent with this reply' : 'Cannot send to this chat', tone: GlacierToastTone.danger);
      }
      return;
    }
    final original = target == null ? null : destination!;
    final inThread = widget.thread != null;
    final tags = _text.mentions;
    final notify = _notify, broadcast = _broadcast;
    final revision = _draftRevision;
    final composer = (_n, widget.chatId, widget.thread);
    final sentTo = _mediaDestination;
    final choice = merged == null ? null : ChatLinks.instance.chosen(widget.chatId);
    final uploads = core.inboxUploads(
      files: [
        for (final path in files)
          if (_generated[path] case final generated?)
            (same: generated.destination == sentTo, image: generated.kind == McpImageKind.image)
          else
            null,
      ],
      text: text, target: target != null, stickers: network.canSendStickers, notify: notify, replying: replying != null,
    );
    if (uploads.stale) {
      toast(context, 'The destination changed. Return to the original chat or remove the generated picture.');
      return;
    }
    final sticker = uploads.sticker;
    _uploading.addAll([for (final i in uploads.track) files[i]]);
    final trackFiles = plan.trackFiles;
    core.NoWay? failure;
    var done = 0;
    _text.clear();
    _broadcast = _notify = false;
    if (files.isEmpty) {
      if (replying != null) _endReply();
    } else {
      // File batches recheck their original reply before every upload.
      setState(() {
        _sendingFiles = true;
        if (!trackFiles) _files.clear();
      });
    }

    try {
      await _submit(
        () async {
          if (merged != null) merged.check(to!, source: replying);
          if (excerpt != null && !merged!.canQuote(composer.$2, replying!)) throw StateError('This message is unavailable.');
          switch (plan.dispatch!) {
            case core.LinkedDispatch.direct:
              if (merged != null) return merged.sendAt(to!, plan.body);
              return network.send(chat, plan.body);
            case core.LinkedDispatch.reply:
              return network.reply(chat, original!, plan.body);
            case core.LinkedDispatch.threadReply:
              return network.replyInThread(chat, original!, plan.body);
            case core.LinkedDispatch.compose:
              return (network as AccountHelper).compose(chat, plan.body, target: original, entities: entities,
                  notify: uploads.notify, broadcast: broadcast);
            case core.LinkedDispatch.files:
              if (merged != null) return merged.sendFilesAt(to!, files, caption: plan.body, sticker: sticker);
              return network.sendFiles(chat, files, caption: plan.body, sticker: sticker);
            case core.LinkedDispatch.threadFiles:
              return network.sendFilesInThread(chat, original!, files, caption: plan.body);
            case core.LinkedDispatch.accountFiles:
              return (network as AccountHelper).sendFiles(
                chat,
                files,
                caption: plan.body,
                sticker: sticker,
                entities: entities,
                notify: uploads.notify,
                target: original,
                verify: target == null && merged == null ? null : verify,
                acceptedFile: () => done++,
              );
          }
        },
        files: files.length,
        thread: inThread,
        reply: target != null,
      );
      done = files.length;
      if (mounted && files.isNotEmpty && replying != null && _replying == replying) _endReply();
    } catch (e) {
      final delivered = e is LinkedCaptionFailed;
      failure = delivered ? core.NoWay.captionLeft : core.NoWay.refused;
      if (!mounted || composer != (_n, widget.chatId, widget.thread)) return;
      // Replies belong to their original source even if the default changes.
      // Re-resolve the captured account and link before restoring anything.
      // A deliberate composer switch bumps the revision checked below.
      final same = merged != null
          ? to != null && (_held == null || _held == to) &&
              (replying != null || choice == ChatLinks.instance.chosen(widget.chatId)) &&
              merged.destination(widget.chatId, address: to.endpoint.address, source: replying) == to
          : target == null ? sentTo == _mediaDestination
          : _source(target) == bound && identity != null && core.draftSame(identity, _accountOf(bound)!);
      final back = core.draftReturn(written: text, left: _text.text, outcome: (
        clear: plan.clear, why: failure, files: files.length, accepted: done, linked: true, samePlace: same,
        untouched: _draftRevision == revision && _editing == null &&
            _replying == (files.isEmpty ? null : replying) &&
            (trackFiles ? listEquals(_files, files) : _files.isEmpty) &&
            _recording == null && !_broadcast && !_notify,
      )).back;
      final restore = back == core.GiveBack.all || back == core.GiveBack.words;
      if (restore) {
        setState(() {
          if (!trackFiles && back == core.GiveBack.all) _files.addAll(files);
          _held = to;
          _plainQuote = plain;
          _excerpt = excerpt;
          _replying = replying;
          _notify = notify;
          _broadcast = broadcast;
        });
        _text.load(text, tags);
        _look();
        if (replying != null && _n is MergedChats) _n.notifyChat(widget.chatId);
      }
      final reason = '$e'.replaceFirst(RegExp(r'^(Bad state|StateError|Unsupported operation|Exception): '), '');
      final generic = files.isEmpty && target == null && _helper == null;
      toast(context, delivered ? 'Files sent. The caption could not be sent.' : generic ? "Couldn't send the message." : "Couldn't send: $reason",
        tone: GlacierToastTone.danger,
        action: back != core.GiveBack.offer ? null : GlacierToastAction(
          label: 'Copy unsent text',
          onPress: () => copyWithFeedback(context, text, null),
        ),
      );
    } finally {
      if (mounted && files.isNotEmpty) {
        setState(() {
          if (trackFiles) {
            // The account or linked route can change on the same widget.
            // Keep failed files for retry only at their original destination.
            final remove = core.draftReturn(written: text, left: _text.text, outcome: (
              clear: plan.clear, why: failure, files: files.length, accepted: done, linked: true,
              samePlace: merged == null ? sentTo == _mediaDestination : _held == to, untouched: false,
            )).dropFiles;
            for (final path in files.take(remove)) {
              _files.remove(path);
            }
          }
          _sendingFiles = false;
          _releaseEmpty();
        });
      }
      _uploading.removeAll(files);
      _discardGenerated(files, kept: mounted ? _files : const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final app = AppState.of(context);
    return Told<Object>(
      listenable: _n.changesFor(widget.chatId),
      of: () {
        final route = _route;
        final h = _helper;
        final picks = _n.picksIn(widget.chatId, thread: widget.thread);
        final scope = _currentScope;
        return (
          (
            _n.name,
            _n.state,
            _merged?.destination(widget.chatId),
            _delivery,
            route?.canSendFiles,
            route?.canSendEmoji,
            _n.canSendFilesInThreads,
            _n.canSendVoice,
            _n.canSendStickers,
            _n.canSendEmoji,
            _canCreate,
            _n.canStopIn(widget.chatId, thread: widget.thread),
          ),
          (
            workspacesOf(_n)?.workspaceOf(widget.chatId)?.id,
            h?.workspaceOf(widget.chatId)?.connected,
            scope,
            h?.conversationV2,
            h?.channelOf(widget.chatId)?.name,
            _n is ClaudeNetwork ? (_n as ClaudeNetwork).assistant : null,
            _people.isNotEmpty && _suggestionScope == scope ? [for (final p in _people) _n.faceOf(p.id) ?? '\x01'].join('\x00') : null,
            [for (final p in picks) '${p.id}\x01${p.title}\x01${p.value}\x01${p.options.length}\x01${[for (final o in p.options) '${o.$1}\x03${o.$2}'].join('\x02')}'].join('\x00'),
          ),
        );
      },
      builder: (context, _) {
        _text.style=mentionStyle(t);
        final style = composerTextStyle(t);
        final line = composerLine(context);
        final strut = composerStrutStyle(style);
        final enterSends = app.enterSends;
        // Laid out as a conversation of texts is: + at its start, the microphone while it is empty, Send once there
        // is something. Into a thread a network takes words alone here (InboxNetwork.replyInThread), and files where
        // it says so
        // (InboxNetwork.canSendFilesInThreads, the Claude chat's): what it can't send is greyed out there, as it is
        // wherever a network can't send it. Stickers and voice messages go to the chat itself alone.
        final merged = _merged;
        final suggested = _unaddressed ? null : _held ?? merged?.destination(widget.chatId);
        // An automatic suggestion must never shadow a parked draft. Resume
        // that draft only when this member is deliberately chosen again.
        if (!_drafts.containsKey(suggested)) {
          if (_displayed != suggested && _held == null && !_hasDraft && _editAt == null) {
            _field = GlobalKey<EditableTextState>();
          }
          _displayed = suggested;
        }
        final to = _writingAt;
        final delivery = _delivery;
        final available = delivery != core.LinkedDelivery.offline && delivery != core.LinkedDelivery.changed;
        final route = _route;
        final offers = _controls(_facts(route)).buttons.contains;
        final files = available && offers(core.ChatButton.attach);
        final availability = core.inboxComposer(
          text: _text.text, editing: _editing != null, files: _files.isNotEmpty, sending: _sendingFiles, later: offers(core.ChatButton.later),
        );
        final canSend = availability.enabled;
        // The phone's microphone, or a computer's own (GMFB-32).
        final voice = available && _replying == null && offers(core.ChatButton.voice);
        if (_recording != null) {
          return VoiceRoom(recorder: VoiceRecorder(limit: _recording!.seconds, onDiscard: _discardVoice, onSend: _sendVoice, note: VoiceChanger.instance.note, carrier: false), child: const SizedBox());
        }
        // The same buttons in the same places as every other conversation (lib/ui/chat/composer_box.dart), each
        // greyed out where this network can't do it.
        final ScheduleTarget conversation = (kind: 'inbox', target: '${_n.id}:${widget.chatId}', who: widget.title);
        final ScheduleTarget schedule = merged == null || to == null ? conversation : (
          kind: 'inbox', target: '${_n.id}:${merged.scheduledChat(to)}', who: '${widget.title} · ${linkedDestinationName(to)}',
        );
        Future<void> emoji() async {
          await showEmojiPicker(context, onPick: (e) => insertEmoji(_text, e));
          if (mounted) _focus.requestFocus();
        }
        final create = files && _canCreate && mcpImagesEnabled(context);
        final buttons = composerButtons(
          t,
          onVault: available && _replying == null && offers(core.ChatButton.vault) ? _shareVault : null,
          hasSomething: _text.text.isNotEmpty || _files.isNotEmpty,
          onAttach: files ? (create ? _attachmentMenu : _attach) : null,
          attachmentMenu: create,
          onSticker: available && _replying == null && offers(core.ChatButton.sticker) ? _sticker : null,
          onRecord: voice ? _record : null,
          onSend: canSend ? _send : null,
          // A chat that reads words alone (the Claude chat's) has no emoji, stickers or voice to offer at all.
          emoji: Sms.remote && _n.canSendEmoji,
          stickers: _n.canSendEmoji || _n.canSendStickers,
          voice: _n.canSendEmoji || _n.canSendVoice,
          // Stop in Send's place while a task works and nothing is written; Send again once there is something to say
          // to it.
          send: !canSend && _n.canStopIn(widget.chatId, thread: widget.thread)
              ? IconTap(
                  key: const ValueKey('composer-stop'),
                  icon: Lucide.square,
                  label: 'Stop',
                  filled: true,
                  size: 17,
                  box: composerButtonSize(t),
                  onPressed: () => _n.stopIn(widget.chatId, thread: widget.thread),
                )
              : null,
          // The app's own picker (lib/ui/chat/emoji_picker.dart), into the box where the cursor is.
          onEmoji: emoji,
          // Send later (lib/ui/chat/schedule_ui.dart): words alone, as a new message in this chat.
          // To the chat itself only: a message kept for later is sent as one of the chat's, in no thread.
          onSendMenu: !available || !availability.schedule || _replying != null ? null : () {
            if (!_canDispatch() || _writingAt != to) return;
            final revision = _draftRevision;
            openSendMenu(context, to: schedule, text: _text.text, onScheduled: () {
              if (!mounted || _writingAt != to || _draftRevision != revision) return;
              _text.clear();
              setState(() => _replying = null);
            });
          },
        );
        return VoiceRoom(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (merged != null) SendOnBar(
            person: widget.chatId, to: to, delivery: delivery, saved: _drafts.keys, hasDraft: _hasDraft,
            onChoose: _editing != null || _sendingFiles ? null : _choose, onRetry: _retrying ? null : _retryConnection,
          ),
          if (_editing == null && _replying == null && workspacesOf(_n) != null)
            WorkspaceForms(network: _n, chat: widget.chatId, root: widget.thread,
              current: () => mounted ? WorkspaceRef.capture(_n, widget.chatId, root: widget.thread) : null,
              existing: () => _text.text,
              insert: (text) {
                if (!mounted || _editing != null || _replying != null || _sendingFiles) return false;
                _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
                return true;
              }),
          // Out from behind the box, and back the way it came.
          Unfold(child: _editing != null
            ? draftBar(context, editing: true, cancel: _finishEdit,
              jump: widget.jump == null ? null : () => widget.jump!(_editing!.id),
              child: InboxReplyBar(
              editing: true,
              to: '',
              text: _editing!.text,
              onClose: _finishEdit,
            ))
          : _replying != null
            ? draftBar(context,
                cancel: _endReply,
                jump: widget.jump == null ? null : () => widget.jump!(_replying!.id),
                child: InboxReplyBar(
                to: [if (_replying!.mine) 'yourself' else if (_replying!.sender.isNotEmpty) _replying!.sender else widget.title,
                  if (to != null) linkedService(to) else if (_bound != null && _helper != null) _bound!.$1.name].join(' · '),
                text: _excerpt != null ? core.linkedQuotedText(_excerpt!, '').trimRight() : _plainQuote ? '> ${core.answerQuote(_replying!.shownText)}'
                    : _replying!.text.isNotEmpty ? _replying!.text : (_replying!.media.isNotEmpty ? 'A picture or file' : ''),
                onClose: _endReply,
              )) : null),
          if (_replying != null && (_plainQuote || _excerpt != null))
            Align(alignment: AlignmentDirectional.centerStart, child: WorkspaceButton(small: true, onPressed: _editQuote,
                child: Text('Edit plain-text quote'.t))),
          if (_replying!=null && _bound?.$1 is AccountHelper && _bound?.$1.id=='discord' &&
             (_bound!.$1 as AccountHelper).conversationV2 && !_replying!.mine)
            Align(alignment:Alignment.centerLeft,child:WorkspaceButton(small:true,filled:_notify,
              onPressed:()=>setState(()=>_notify=!_notify), child:Text(_notify?'✓ Notify author':'Notify author'))),
          if (_editing==null && widget.thread!=null && _helper?.id=='slack' && _helper?.conversationV2==true &&
              _helper?.channelOf(widget.chatId)!=null && _files.isEmpty)
            Align(alignment:Alignment.centerLeft,child:WorkspaceButton(small:true,filled:_broadcast,
              onPressed:()=>setState(()=>_broadcast=!_broadcast),child:Text("${_broadcast?'✓ ':''}Also send to #${_helper!.channelOf(widget.chatId)!.name}"))),
          if (_query!=null && !_channelQuery && _helper?.channelOf(widget.chatId)!=null)
            Align(alignment:Alignment.centerLeft,child:WorkspaceButton(small:true,onPressed:_groups,
              child:Text(_helper?.id=='slack'?'Find user groups':'Find roles'))),
          Unfold(ms: Pace.small, child: _people.isEmpty || _suggestionScope != _currentScope ? null :
            MentionSuggestions(people:_people,chosen:_choice,onPick:_pick,
              faceOf: (p) => p.id.contains(':') || _n.faceOf(p.id)==null ? null :
                InboxFace(network:_n,chat:widget.chatId,id:p.id,name:p.name,mine:false,size:26))),
          if (_n.canSendEmoji && (_people.isEmpty || _suggestionScope != _currentScope)) EmojiSuggestions(suggester: _shortcodes),
          // The network's choices for what is written next (the Claude chat's model and effort).
          if (_n.picksIn(widget.chatId, thread: widget.thread) case final picks when picks.isNotEmpty)
            InboxPicksRow(picks: picks, start: _n is ClaudeNetwork && widget.thread == null && _replying == null && _editing == null ? _startTask : null),
          Unfold(child: _editing != null || _files.isEmpty ? null : _FilesStrip(files: [..._files], onRemove: (f) => setState(() {
            _files.remove(f);
            _discardGenerated([f], kept: _files);
            _releaseEmpty();
          }))),
          if (widget.thread == null && schedule != conversation) ScheduledStrip(to: conversation),
          if (widget.thread == null) ScheduledStrip(to: schedule),
          ComposerBox(
          draft: (_text, _focus),
          // Feedback is asked for over the chat's own box, once (FeedbackTab), not over its thread's beside it.
          asksFeedback: widget.thread == null,
          typing: _text.text.isNotEmpty,
          plus: buttons.plus,
          ends: buttons.ends,
          below: buttons.below,
          // A finger down and up close by, as a conversation of texts reads it (lib/ui/chat/thread.dart): a tap
          // gesture here loses to the field's own, so a press on a field with focus would ask for nothing.
          field: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) => _fieldDown = e.position,
            onPointerUp: (e) {
              final down = _fieldDown;
              _fieldDown = null;
              if (down != null && (e.position - down).distance < 18) _keys();
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: line.height),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: line.pad),
                  child: Stack(children: [
                    if (_text.text.isEmpty)
                      IgnorePointer(child: Text(widget.thread != null ? 'Reply in thread'.t : _n is ClaudeNetwork
                          ? (_n as ClaudeNetwork).assistant.isLocal ? 'Ask a local model'.t : (_n as ClaudeNetwork).assistant.isCodex ? 'Give Codex a task'.t : 'Give Claude a task'.t
                          : 'Message on ${to == null ? _n.name : linkedService(to)}', style: style.copyWith(color: composerTokens(t).color('app-ink-3')), strutStyle: strut, textHeightBehavior: composerLeading)),
                    // A picture pasted on a computer goes with the message, as one added with + does
                    // (lib/ui/chat/paste_images.dart).
                    PasteImages(
                      focusNode: _focus,
                      enabled: files,
                      onImage: _pasted,
                      child: ComposerNewLine(controller: _text, child: TextSelectGestures(editableKey: _field, child: EditableText(
                      inputFormatters: ComposerEffects.formatters(context, _field),
                      key: _field,
                      undoController: _undo,
                      selectionControls: GlacierTextSelectionControls(color: t.color('app-accent')),
                      contextMenuBuilder: (_, state) => composerMenu(state, _undo,
                        emoji: _n.canSendEmoji ? emoji : null, attach: files ? _attach : null),
                      // Its words chosen by mouse as in any field (GMFB-99).
                      rendererIgnoresPointer: true,
                      controller: _text,
                      focusNode: _focus,
                      style: style,
                      strutStyle: strut,
                      textHeightBehavior: composerLeading,
                      cursorColor: composerTokens(t).color('app-ink'),
                      backgroundCursorColor: composerTokens(t).color('app-ink-3'),
                      // The look's highlight behind words chosen (GMFB-89: there was none).
                      selectionColor: composerTokens(t).textSelection,
                      minLines: 1,
                      maxLines: 6,
                      keyboardType: enterSends ? TextInputType.text : TextInputType.multiline,
                      textInputAction: enterSends ? TextInputAction.send : TextInputAction.newline,
                      onSubmitted: (_) => _send(),
                      onEditingComplete: enterSends ? () {} : null,
                      textCapitalization: TextCapitalization.sentences,
                    )))),
                  ]),
                ),
              ),
            ),
          ),
        ),
        ]));
      },
    );
  }
}

/// Over a chat's box, or a thread's ([thread]): who is at work on an answer there, as its network says
/// ([InboxNetwork.busyIn]). Looked at again every little while as well as when the
/// network changes, since what it says can run out with nothing said (a computer gone quiet).
class InboxBusyLine extends StatefulWidget {
  const InboxBusyLine({super.key, required this.network, required this.chatId, this.thread});
  final InboxNetwork network;
  final String chatId;
  final String? thread;

  /// How often it looks again while someone is at work.
  static const every = Duration(seconds: 15);

  @override
  State<InboxBusyLine> createState() => _InboxBusyLineState();
}

class _InboxBusyLineState extends State<InboxBusyLine> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Told<(String, bool, bool)>(
        listenable: widget.network.changesFor(widget.chatId),
        of: () {
          final busy = widget.network.busyIn(widget.chatId, thread: widget.thread);
          final live = busy?.live ?? false;
          final stop = busy != null && widget.thread == null && widget.network.canStopIn(widget.chatId, thread: widget.thread);
          return (busy?.words ?? '', live, stop);
        },
        builder: (context, now) {
          final (words, live, stop) = now;
          if (live) {
            _tick ??= Timer.periodic(InboxBusyLine.every, (_) {
              if (mounted) setState(() {});
            });
          } else {
            _tick?.cancel();
            _tick = null;
          }
          // In a thread, Stop is in the box itself (InboxComposer's send), not on this line too.
          return BusyLine(words: words, live: live, onStop: stop ? () => widget.network.stopIn(widget.chatId, thread: widget.thread) : null);
        },
      );
}

/// Over a non-workspace chat's box: who is typing there, as its network says ([InboxNetwork.typingIn]).
/// Its single-line height is kept while nobody types so the messages above stay still as people begin and stop.
class _InboxTypingLine extends StatelessWidget {
  const _InboxTypingLine({required this.network, required this.chatId});
  final InboxNetwork network;
  final String chatId;

  @override
  Widget build(BuildContext context) => Told<String>(
        listenable: network.changesFor(chatId),
        of: () => typingWords(network.typingIn(chatId)),
        builder: (context, words) {
          final t = context.tokens;
          final ink = t.color('app-ink-3');
          final row = Row(children: [
            if (words.isNotEmpty) ...[
              TypingQuill(color: ink),
              SizedBox(width: t.space(1) + 2),
            ],
            Expanded(
              child: Text(
                words.isEmpty ? '\u00a0' : words,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pageText(t, t.fontSize('xs'), color: ink),
              ),
            ),
          ]);
          return Padding(
            key: const ValueKey('inbox-typing'),
            padding: EdgeInsetsDirectional.only(bottom: t.space(1), start: t.space(1)),
            child: words.isEmpty
                ? ExcludeSemantics(child: row)
                : Semantics(liveRegion: true, label: words, child: ExcludeSemantics(child: row)),
          );
        },
      );
}

/// The network's choices over a box ([InboxNetwork.picksIn]): each a small button saying what is chosen, with a menu
/// of what can be.
class InboxPicksRow extends StatelessWidget {
  const InboxPicksRow({super.key, required this.picks, this.start});
  final List<InboxPick> picks;
  final ValueChanged<UplinkStarter>? start;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(bottom: t.space(1) + t.space(1) / 2),
      child: Wrap(spacing: t.space(1) + t.space(1) / 2, runSpacing: t.space(1), children: [
        for (final p in picks)
          InboxChip(
            key: ValueKey('pick-${p.id}'),
            label: p.label,
            chevron: true,
            onTap: () => p.id == 'local-model'
                ? showLocalPicker(context, p, ClaudeNetwork.local.models)
                : showChoices(
                    context,
                    title: p.title,
                    anchorRight: Directionality.of(context) == TextDirection.rtl,
                    choices: [
                      for (final (value, label) in p.options)
                        Choice(label, Lucide.check, () => p.pick(value),
                          selected: value == p.value,
                          mark: value == p.value ? null : SizedBox(width: t.desktopMenus ? 16 : 18),
                        ),
                    ],
                  ),
          ),
        if (start case final onStart?)
          Builder(builder: (chip) => InboxChip(
            key: const ValueKey('uplink-prompts'),
            label: 'Uplink prompts'.t,
            chevron: t.desktopMenus,
            onTap: () => UplinkStarter.choose(chip, onStart),
          )),
      ]),
    );
  }
}

/// A small round-ended button of words: a box's pick ([InboxPicksRow]), a chat's filter ([InboxFiltersRow]).
class InboxChip extends StatelessWidget {
  const InboxChip({super.key, required this.label, required this.onTap, this.chevron = false, this.on = false, this.count = 0});
  final String label;
  final VoidCallback onTap;
  final bool chevron;
  final bool on;
  final int count;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final ink = on ? t.color('app-ink') : t.color('app-ink-2');
    return GlacierPressable(
      selected: on,
      semanticLabel: label,
      haptic: null,
      onPressed: onTap,
      onLongPress: chevron && t.desktopMenus ? onTap : null,
      builder: (context, state) => GlacierFocusRing(
        visible: state.focused,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: t.space(2) + t.space(1) / 2, vertical: t.space(1)),
          decoration: BoxDecoration(
            color: on || state.pressed ? t.color('app-paper-3') : null,
            border: Border.all(color: t.color('app-rule')),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            ExcludeSemantics(child: Text(label, style: pageText(t, t.fontSize('xs'), color: ink, weight: on ? 'semibold' : 'medium'))),
            if (count > 0) ...[
              SizedBox(width: t.space(1)),
              ExcludeSemantics(child: Text('$count', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
            ],
            if (chevron) ...[
              SizedBox(width: t.space(1) / 2),
              AppIcon(Lucide.chevronDown, size: 13, color: t.color('app-ink-3')),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Ways to narrow a chat, over its messages ([InboxNetwork.filtersIn]): the Claude chat's tasks by where they stand.
class InboxFiltersRow extends StatelessWidget {
  const InboxFiltersRow({super.key, required this.network, required this.chatId});
  final InboxNetwork network;
  final String chatId;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final chosen = network.filterIn(chatId);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
      child: Row(children: [
        for (final f in network.filtersIn(chatId)) ...[
          InboxChip(key: ValueKey('filter-${f.id}'), label: f.label, count: f.count, on: f.id == chosen, onTap: () => network.setFilterIn(chatId, f.id)),
          SizedBox(width: t.space(1) + t.space(1) / 2),
        ],
      ]),
    );
  }
}
