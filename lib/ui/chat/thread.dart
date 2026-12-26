// One conversation by text message, with a friend by username, or in a group: its messages, header and composer.
// A space's chat is lib/ui/calls/hangout_screen.dart and another network's is in lib/ui/inbox/inbox_ui.dart.
import 'dart:async';
import '../assistant/mcp_image_panel.dart';
import 'dart:convert' show utf8;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:clock/clock.dart' as time;
import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glacier/glacier.dart';
import 'package:uplink_core/uplink_core.dart' show NewDevices;

import '../../analytics/analytics.dart';
import '../../app/app_seen.dart';
import '../../app_state.dart';
import '../../art/app_icon.dart';
import '../../art/pixel_emoji.dart';
import '../../appearance/backgrounds.dart';
import '../../chat/composer_handoff.dart';
import '../../chat/dm_reply.dart';
import '../../chat/here.dart';
import '../../chat/pending_reconciliation.dart';
import '../../chat/thread_read_queue.dart';
import '../../drop/host.dart';
import '../../drop/screen.dart';
import '../../chat/edits.dart';
import '../../chat/effects.dart';
import '../../files/file_platform.dart';
import '../../files/files_store.dart';
import '../../friends/buddies.dart';
import '../../friends/file_card.dart';
import '../../friends/friend_files.dart';
import '../../friends/friends.dart';
import '../../friends/groups.dart';
import '../../kit/graphite.dart';
import '../../kit/picture_decode.dart' show fittedPicture;
import '../../kit/semantic_colors.dart';
import '../../kit/settings_type.dart';
import '../../l10n/words.dart';
import '../../chat/links.dart';
import '../../me/me.dart' show Me;
import '../../chat/mentions.dart';
import '../../chat/message_format.dart';
import '../../net/moves.dart';
import '../../net/net.dart' show Net;
import '../../chat/notes_to_self.dart';
import '../../platform_info.dart';
import '../../plugins/conversation.dart';
import '../../plugins/plugin.dart' show MessageFacts;
import '../../plugins/registry.dart' show AppStore;
import '../../plugins/shown_store.dart' show ShownStore;
import '../../friends/presence.dart' show Presence;
import '../../chat/reaction_usage.dart';
import '../../chat/reactions.dart';
import '../../safety/abuse_report.dart' show ReportedMessage, withContext;
import '../../chat/scheduled.dart' show ScheduleTarget;
import '../../sms.dart';
import '../../chat/snooze.dart';
import '../../souls/souls_send.dart' show SoulsCard;
import '../../app/sounds.dart';
import '../../standalone/friend_directory.dart';
import '../../stardust/stardust_here.dart';
import '../../stardust/stardust_v2.dart' show StardustV2;
import '../../stardust/tips.dart';
import '../../chat/stickers.dart';
import '../../store_build.dart';
import '../../topics/topics.dart';
import '../../chat/typing.dart';
import '../../vault/host.dart';
import '../../vault/vault_screen.dart';
import '../../voice/channels.dart';
import '../../voice/friend_calls.dart';
import '../../voice/hangout.dart' show HangoutMessage;
import '../../voice/voice.dart';
import '../../wallet/chains.dart' show OwnChain;
import '../../wallet/pay_card.dart' show WalletPayment, WalletRequest, walletCardLike;
import '../people/blocking.dart';
import '../common/boned.dart';
import 'chat_rail.dart';
import 'chat_rows.dart';
import 'chat_settings.dart';
import '../circles/blend_invite.dart' show BlendLinkCard, blendLinkIn, blendLinkLabel, openBlendInvite;
import '../command_palette/command_palette.dart' show ChatSearch;
import '../common/common.dart';
import 'composer_box.dart';
import 'composer_effects.dart';
import 'conversations.dart' show ConversationsScreen;
import '../dialup/bevel.dart' show DialupColors, isDialup;
import 'emoji_picker.dart';
import 'emoji_suggestions.dart';
import '../account/encryption.dart';
import '../../files/ui/file_badge.dart' show FileBadge;
import 'day_chapter.dart';
import '../people/person_light.dart' show LitByPerson;
import 'flat_line.dart' show FlatQuote, FlatLine, faceOfPicture;
import 'followed_topics.dart';
import '../look/interaction_motion.dart';
import '../motion/motion.dart';
import '../motion/trace.dart' show MessageTicks;
import 'jump_to_latest.dart';
import '../calls/loud.dart';
import 'both_here.dart';
import '../dialup/bevel.dart' show isBevelChrome;
import 'markdown_field.dart';
import 'media_menu.dart';
import 'mention_field.dart' show mentionStyle;
import 'message_hover_bar.dart';
import 'message_line.dart';
import 'message_popover.dart';
import 'paste_images.dart';
import '../people/photo_stack.dart';
import 'picture_overlay.dart' show pictureEnding, pictureFile, showPictureOverlay;
import 'poof.dart';
import '../people/profile_card.dart';
import 'reaction_stickers.dart';
import 'report_sheet.dart';
import '../account/safety_number_ui.dart';
import 'schedule_ui.dart';
import '../shell/shell.dart';
import 'skeleton.dart';
import 'snooze_ui.dart';
import '../people/souls_send.dart';
import '../spaces/space_chat_files.dart';
import 'sticker_picker.dart';
import 'synced_draft.dart';
import 'text_attachment.dart';
import 'text_select_gestures.dart';
import '../wallet/tips_ui.dart';
import 'translated_card.dart';
import '../calls/video.dart';
import '../calls/voice.dart';
import '../calls/voice_screen.dart';
import '../wallet/wallet_cards.dart';
import '../wallet/wallet_panel.dart';
import '../calls/watched.dart' show DrawnFor;
import '../shell/window_title.dart';

/// One conversation: its messages oldest at the top, newest by the composer.
class ThreadScreen extends StatefulWidget implements UsagePage {
  const ThreadScreen({super.key, required this.thread, required this.people, this.draft, this.onExpand, this.earlier = false, this.showMessage, this.validateDraft});
  final String? showMessage;
  final Future<bool> Function()? validateDraft;
  final int thread;
  final List<Person> people;
  final String? draft;

  /// Notes to self as it was before Notes became one note (lib/ui/chat/notes_screen.dart): read, with its pictures and files,
  /// and not written in.
  final bool earlier;

  /// In a conversation's bubble (lib/app/bubble.dart): the header's way into the whole app, on this conversation.
  final VoidCallback? onExpand;

  /// What usage events call this page (lib/analytics).
  @override
  String get usagePage => people.length > 1 ? 'conversation/group' : (people.isNotEmpty && FriendDirectory.isUsername(people.first.address) ? 'conversation/friend' : 'conversation/text');

  /// How many of the chat map's marks ([ChatRail.marks]) have been made (a test counts them).
  @visibleForTesting
  static int debugMarksMade = 0;

  /// How many messages the Dial-Up transcript has made into a line's widgets (a test counts them).
  @visibleForTesting
  static int debugLinesMade = 0;

  @override
  State<ThreadScreen> createState() => _ThreadScreenState();
}

/// The friend by username a conversation with [people] is with, where they can be called: one person, a friend. Not a
/// [group]'s, whose call is its space. The conversation's own buttons ask it, and the command palette for the
/// conversation open (lib/ui/command_palette/command_palette.dart).
Buddy? callableFriend(List<Person> people, {bool group = false}) {
  if (group || people.length != 1 || !people.first.address.startsWith('@')) return null;
  final name = people.first.address.substring(1).toLowerCase();
  return Buddies.instance.all.where((b) => b.state == 'yes' && b.username.toLowerCase() == name).firstOrNull;
}

/// Rings [b] with a voice or a [video] call and goes to the call (GMFB-28). Where they couldn't be reached, says so
/// and leaves the call it had made. [context] is where it is said; [shell] is the app's frame where [context] is not
/// under it (the frame's own, for the command palette).
Future<void> callFriend(BuildContext context, Buddy b, {required bool video, AppShellState? shell}) async {
  // A call's room is on one relay (docs/network/open-network.md, section 4: rooms don't cross relays yet): a friend on
  // another would ring and never be met in it, so they are not rung.
  if (Buddies.instance.apart(b)) {
    toast(context, callElsewhereWords(b.shown, Buddies.instance.relayOf(b)));
    return;
  }
  bool rang;
  try {
    rang = await FriendCalls.instance.call(b, video: video);
  } catch (e) {
    if (context.mounted) toast(context, 'Couldn\'t call: $e', tone: GlacierToastTone.danger);
    return;
  }
  if (!context.mounted) return;
  if (!rang) {
    toast(context, '${b.shown} can\'t be reached right now');
    if (Voice.instance.session != null && FriendCalls.isCall(Voice.instance.session!.channel)) unawaited(Voice.instance.leave());
    return;
  }
  final frame = shell ?? AppShell.maybeOf(context);
  if (frame != null) {
    frame.go('voice');
  } else {
    push(context, (_) => const VoiceScreen());
  }
}

class _ThreadScreenState extends State<ThreadScreen> with WidgetsBindingObserver {
  // When replacing a route the next thread opens before the previous one
  // closes. A nested thread can also give the previous one back on pop.
  static final _openThreads = <_ThreadScreenState>[];
  bool get _currentThread => mounted && _openThreads.lastOrNull == this;

  List<Message>? _messages;
  bool _firstFrame = true;
  late List<Person> _people = widget.people;
  final Map<String, Person> _senders = {};

  /// Who gave a reaction, by name: you, the person it came from as the conversation knows them, or their number; null
  /// for one the network keeps without saying who ('?').
  String? _reactorName(String by) {
    if (by == '?') return null;
    if (by.isEmpty) return 'You';
    return _senders[by]?.label ?? _people.where((p) => _same(p.address, by)).firstOrNull?.label ?? (_people.length == 1 ? _people.first.label : by);
  }
  StreamSubscription<int>? _changes;
  // Its formatting markers dimmed as they are typed to a friend or a group of them; a text shows them as written
  // (GMFB-35, lib/ui/chat/markdown_field.dart).
  final _undo = UndoHistoryController();
  late final MarkdownController _text = MarkdownController(text: widget.draft ?? '')..dims = () => _isGhost || _byName;

  /// The emoji a ":jo" being written finds, over the box, and a whole ":joy:" put in as 😂 (lib/ui/chat/emoji_suggestions.dart;
  /// GMFB-22, Matt, Mac 0.12.6: "typing :joy: or something should expand the emoji to the joy emoji and auto suggest
  /// with a popup"). Its list has the keys first while it is open, so Enter there picks rather than sends.
  late final EmojiShortcodeSuggester _shortcodes;
  late final _focus = FocusNode(onKeyEvent: (node, e) => _shortcodes.key(e) ?? _upEdits(e) ?? KeyEventResult.ignored);

  /// Up in an empty box puts this person's last message in it to change, as Discord and Slack do (GMFB-137, Matt:
  /// "Pencil on hover + Up arrow"); null where it isn't that key or there is nothing of theirs to change.
  KeyEventResult? _upEdits(KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.arrowUp || !upEditsLast(_text.text)) return null;
    if (_editing != null || !Sms.can('editMessage')) return null;
    Message? last;
    for (final m in _folded.messages.where(_canEdit)) {
      if (last == null || m.date.isAfter(last.date)) last = m;
    }
    if (last == null) return null;
    _startEdit(last);
    return KeyEventResult.handled;
  }

  /// What the plugins put in a conversation (lib/plugins/conversation.dart): buttons in the header and the
  /// composer's row, lines in a message's menu, a card under a message, replies over the composer.
  late final ConversationPlugins _plugins = ConversationPlugins(thread: widget.thread, people: () => _people, write: _writeIn);

  /// A plugin writes into the composer: in place of what is there, the cursor after it.
  void _writeIn(String text) {
    _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    _focus.requestFocus();
  }

  /// The message field itself, to ask it for the keyboard. A tap on a field that already has the cursor where it was
  /// tapped changes nothing, so Flutter asks for no keyboard: after leaving the app and coming back, or after the
  /// keyboard was put away, the field kept its cursor and no tap would bring the keys back.
  final _field = GlobalKey<EditableTextState>();
  Offset? _fieldDown;
  final List<String> _attachments = [];
  final _fileCopies = FriendFileCopies();
  final _draftVideoPreviews = <String, Future<VideoPreview>>{};
  bool _sending = false;

  /// A voice message is being recorded (lib/ui/calls/voice.dart): the most seconds it may run. Null when none is.
  int? _recordingLimit;
  bool _startingVoice = false;
  StreamSubscription<void>? _voiceStopped;

  /// What [_messages] draws as: reaction texts folded onto their messages, your corrections onto your edits.
  Folded _folded = const Folded(messages: [], reactions: {});

  /// The tips each message's chat says were made on it, by its key (GMFB-161; lib/stardust/tips.dart): counted on its
  /// badge only once the relay says each was paid.
  Map<String, List<TipSaid>> _tips = const {};

  /// Messages sent from here and not yet back from the phone, drawn at once as sending; each goes once the phone's
  /// own copy is read ([_settlePending]), or once it fails, or after two minutes.
  final List<Message> _pending = [];

  // Keep the mounted row through confirmation. Actions still use the phone's message key.
  final _confirmedRows = <String, String>{};
  String _rowKey(Message message) => _confirmedRows[message.key] ?? message.key;
  Set<String> _corrected = const {};

  /// The message being edited in the composer, and what the composer held before.
  Message? _editing;
  TextEditingValue _draftBeforeEdit = TextEditingValue.empty;

  /// The message the next one answers (GMFB-93), shown over the box, or null: what is sent quotes its start
  /// (lib/chat/dm_reply.dart).
  Message? _replying;

  /// The layer effects play on, and the newest message seen, so only one that arrives while this is open plays.
  final _effects = GlobalKey<EffectLayerState>();
  String? _newestKey;

  /// The message that just came or went, whose bubble effect plays as it is drawn; and the invisible-ink
  /// messages tapped open.
  String? _freshKey;
  final Set<String> _revealed = {};
  Timer? _draftSave;

  /// The reactions already seen on this conversation's messages, so one that is a screen effect plays once, as it
  /// arrives or is sent, and not again each time the conversation is read.
  final Set<String> _reactionsSeen = {};

  /// Where Uplink's own encryption stands with the one person here (android/.../E2e.kt); none in a group.
  E2eState _e2e = const E2eState();

  /// The name this conversation was given on this phone, where it was: a group's (lib/ui/chat/chat_settings.dart).
  String? _name;

  /// Settings › Messages: reaction texts hung on their messages. Read as the page's choices change.
  bool _foldOn = true;

  /// More than one person here, or a group of friends: senders are named, and there is no encryption to read.
  bool get _group => _people.length > 1 || _isGhost || _gmGroup != null;
  String? get _gmGroup => gmGroupOf(_people);

  /// The group of friends this conversation is (lib/friends/groups.dart), where it is one: as the phone's own
  /// groups have it, or (on a computer, and before those are read) by the id its conversation carries.
  Group? get _ghost => Groups.instance.ofThread(widget.thread);
  String? _groupId;
  bool get _isGhost => _ghost != null || _groupId != null;

  /// This conversation as lib/chat/typing.dart keys it: a group of friends, or one friend; null for anything else (a text to
  /// a number, a group text), where nobody's typing is told.
  String? get _typingChat {
    final g = _ghost?.id ?? _groupId;
    if (g != null) return Typing.groupChat(g);
    if (!_group && _people.length == 1 && Friends.instance.isFriend(_people.first.address)) return Typing.friendChat(_people.first.address);
    return null;
  }

  /// Who [id] is, typing here: a member of the group by the name it has for them, or the friend this is with.
  /// Never "You": even from another device, a typing indicator names the person.
  String _typistName(String id) {
    final m = _ghost?.member(id);
    if (m != null) return m.name ?? (m.shown.isEmpty ? 'Someone' : m.shown);
    return _people.length == 1 ? _people.first.label : 'Someone';
  }

  /// This device's typing, told to whoever [_typingChat] is.
  late final _typingOut = TypingOut((on) {
    final g = _ghost?.id ?? _groupId;
    if (g != null) {
      unawaited(Groups.instance.sendTyping(g, on));
    } else if (!_group && _people.length == 1 && Friends.instance.isFriend(_people.first.address)) {
      unawaited(Friends.instance.sendTyping(_people.first.address, on));
    }
  });

  /// This chat being open, told to the friend it is with (lib/chat/here.dart): one friend's chat alone.
  late final _hereOut = HereOut((here) => unawaited(Friends.instance.sendHere(_people.first.address, here, typing: _typingOut.on)),
    may: () => _currentThread && AppSeen.inFront && _friendAlone && Here.shared(AppState.of(context)));
  bool get _friendAlone => !_isGhost && !_notes && _typingChat != null;

  /// Written to by username (`@name`, lib/standalone): words alone go that way, no pictures, stickers or voice yet.
  bool get _byName => _gmGroup == null && _people.isNotEmpty && _people.every((p) => p.address.startsWith('@'));

  // Phone threads can also carry Uplink messages. Prefer each message's
  // actual route so an SMS fallback still looks like a text.
  bool get _flatChat => _byName || _isGhost;
  bool _asLine(Message m) => _flatChat || m.kind == 'net' || m.via == 'net' || (m.kind == 'pending' && _friendId != null);

  /// Notes to self (GMFB-88, lib/chat/notes_to_self.dart): words, pictures and files, kept and on your other devices.
  bool get _notes => !_group && _people.length == 1 && isNotes(_people.first.address);

  /// Why nothing can be written here, where nothing can: a group this phone has left, or one seen from a computer.
  String? get _closed {
    if (widget.earlier) return 'Written before Notes became one note. Write in Notes now.'.t;
    if (!_isGhost) return null;
    if (_ghost?.gone ?? false) return 'You are no longer in this group.';
    if (Sms.remote) return 'Write in this group from your phone for now.';
    return null;
  }

  void _groupsChanged() {
    if (mounted) setState(() {});
  }

  /// How many times anything that is not told apart row by row may have changed what a message's row is: this page's own
  /// state, the theme and the rest of what the page stands in (the app's choices, the window's size), the page itself.
  /// Every row is drawn again then, as all of them were at each build. What goes by [_quietly] leaves it be, and draws
  /// the rows that say something else than they did ([_row]).
  int _around = 0;

  @override
  void setState(VoidCallback fn) {
    _around++;
    super.setState(fn);
  }

  /// [setState] for what no message's row reads (whether one is going, recorded or answered, how picture messages
  /// stand), and for the messages and what was folded onto them, which each row is compared by.
  void _quietly(VoidCallback fn) => super.setState(fn);

  @override
  void didUpdateWidget(ThreadScreen old) {
    super.didUpdateWidget(old);
    _around++;
  }

  /// Where a message scheduled from Send goes (lib/ui/chat/schedule_ui.dart): this group of friends, or these people by
  /// text (to a friend by the app's routes where one is up, as Send does); none in a group that can't be written to.
  ScheduleTarget? get _scheduleTarget {
    if (widget.validateDraft != null || _gmGroup != null) return null;
    if (_people.isEmpty) return null;
    final who = _people.map((p) => p.label).join(', ');
    if (_isGhost) return _closed != null ? null : (kind: 'group', target: _ghost?.id ?? _groupId!, who: who);
    return (kind: 'text', target: _people.map((p) => p.address).join(','), who: who);
  }

  /// Send pressed and held, or right-clicked: the menu that schedules what is written (words alone).
  void _sendMenu() {
    openSendMenu(context, to: _scheduleTarget, text: _text.text, onScheduled: () {
      _text.clear();
      _draftSave?.cancel();
      Sms.instance.setDraft(widget.thread, '');
    });
  }

  /// The conversation a text just sent is in, as the phone said: where this page is a stand-in for people nobody had
  /// texted yet (below zero, nothing in it: beside Google Messages Android lets only the default app make a
  /// conversation, android Store.threadFor), the page gives its place to the real one that the first text made.
  void _follow(int thread) {
    if (!mounted || widget.thread >= 0 || thread <= 0 || thread == widget.thread || (_messages?.isNotEmpty ?? false)) return;
    final shell = AppShell.maybeOf(context);
    if (shell != null) return shell.openThread(thread, _people);
    Navigator.of(context).pushReplacement(PageRouteBuilder<void>(pageBuilder: (context, _, _) => ThreadScreen(thread: thread, people: _people)));
  }

  /// Sends plain words from a retry, correction or reaction through the same
  /// route as the composer. Never hand a username or its message to SMS.
  Future<void> _sendWords(String body) async {
    if (_gmGroup case final conv?) {
      await Sms.instance.sendGmGroup(widget.thread, conv, body);
      return;
    }
    if (!_isGhost) {
      final to = _people.map((p) => p.address).toList();
      if (to.any(FriendDirectory.isUsername)) {
        if (to.length != 1 || !Sms.ownNetwork) {
          throw _NotSent('a friend by username is written to from the phone itself, or from a computer with an account of its own');
        }
        if (!await Friends.instance.sendText(to.first, body)) {
          throw _NotSent(Friends.instance.lastRefusal ?? 'no connection. A friend by username is reached over the internet, through the relay');
        }
        return;
      }
      _follow(await Sms.instance.send(to, body, thread: widget.thread));
      return;
    }
    final closed = _closed;
    if (closed != null) throw _NotSent(closed);
    if (!await Groups.instance.sendText(_ghost?.id ?? _groupId!, body)) throw _NotSent('no connection. A group of friends needs the internet');
  }


  @override
  void initState() {
    super.initState();
    _opened.add(this);
    WidgetsBinding.instance.addObserver(this);
    // Open in front of the person, what comes into it is read as it comes; behind another window or with the phone
    // put away it is not (lib/app/app_seen.dart), and is read on coming back ([didChangeAppLifecycleState]).
    _openThreads.add(this);
    Sms.instance.setOpenThread(AppSeen.inFront ? widget.thread : null);
    // Opened from a snoozed message's notification (lib/main.dart): that message, once the messages are read.
    _showOnLoad = widget.showMessage ?? Snoozed.instance.takeShow(Snoozed.text(widget.thread));
    Snoozed.instance.showRequests.addListener(_revealRequested);
    // A reply pressed on a TL;DR card (lib/chat/composer_handoff.dart): written in, to send or change.
    final handed = widget.showMessage == null ? ComposerHandoff.take('text:${widget.thread}') : null;
    if (handed != null) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _writeIn(handed) : null);
    _load(markRead: AppSeen.inFront);
    // The local store often answers before the next frame. Lay out just
    // the newest placeholder first and fill the viewport for slower reads.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _messages == null) setState(() => _firstFrame = false);
    });
    TipBook.instance.addListener(_tipsChanged);
    _loadMms();
    if (_people.isEmpty) {
      Sms.instance.people(widget.thread).then((p) {
        if (!mounted) return;
        setState(() => _people = p);
        _loadE2e();
        _hereOut.look();
      });
    }
    _changes = Sms.instance.changes.stream.listen((t) {
      if (t == widget.thread || t < 0) _load(markRead: AppSeen.inFront);
    });
    // Friends (lib/friends/friends.dart): a request that came or was answered, or a relay server found to answer.
    Friends.instance.addListener(_friendsChanged);
    Groups.instance.addListener(_groupsChanged);
    _followDevices();
    Moves.instance.addListener(_devicesChanged);
    _shortcodes = EmojiShortcodeSuggester(_text, app: () => mounted ? AppState.maybeOf(context) : null);
    _text.addListener(() {
      // The composer draws itself again as the words change (it listens to them): the messages above are not
      // redrawn for a keystroke.
      // Told as typing to a friend, or a group of friends (lib/chat/typing.dart), but not while a sent one is changed.
      if (!_restoringDraft) _typingOut.changed(_editing == null ? _text.text : '');
      // What is typed and not sent is kept for this conversation, a moment after the typing stops.
      if (_editing != null || widget.validateDraft != null) return;
      _draftSave?.cancel();
      _draftSave = Timer(const Duration(milliseconds: 500), () => Sms.instance.setDraft(widget.thread, _text.text));
    });
    if (widget.draft == null) {
      Sms.instance.draft(widget.thread).then((d) {
        if (mounted && d != null && d.isNotEmpty && _text.text.isEmpty && _editing == null) _restoreDraft(d);
      });
    }
  }

  @override
  void dispose() {
    _opened.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    Snoozed.instance.showRequests.removeListener(_revealRequested);
    final current = _currentThread;
    _openThreads.remove(this);
    if (current) {
      final previous = _openThreads.lastOrNull;
      Sms.instance.setOpenThread(AppSeen.inFront ? previous?.widget.thread : null);
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (previous._currentThread && AppSeen.inFront) previous._load(markRead: true);
        });
      }
    }
    unawaited(_fileCopies.discard(_attachments));
    TipBook.instance.removeListener(_tipsChanged);
    Friends.instance.removeListener(_friendsChanged);
    Groups.instance.removeListener(_groupsChanged);
    _newDevicesHeard?.cancel();
    Moves.instance.removeListener(_devicesChanged);
    _changes?.cancel();
    _voiceStopped?.cancel();
    _draftSave?.cancel();
    // Leaving the conversation: a recording under way is thrown away, and whatever is playing stops.
    if (_recordingLimit != null) Sms.instance.cancelVoice().catchError((_) {});
    Sms.instance.stopVoice().catchError((_) {});
    _letPhotosGo(_attachments);
    _pending.forEach(_letPartsGo);
    if (_editing == null && widget.validateDraft == null) Sms.instance.setDraft(widget.thread, _text.text);
    _typingOut.dispose();
    _hereOut.leave();
    // The spot itself was kept by the arrow (JumpToLatest) as it went; how many messages it took to get there goes with it.
    ScrollMemory.hold(_spot, _limit);
    _scroll.dispose();
    _shortcodes.dispose();
    _undo.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_currentThread) return;
    if (state == AppLifecycleState.resumed) {
      Sms.instance.setOpenThread(widget.thread);
      _load(markRead: true);
      _loadMms();
      // Back in the app with the cursor still in the field: the keys come back with it.
      if (_focus.hasFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _field.currentState?.requestKeyboard());
    } else {
      // No longer in front: what comes now is unread until the person is back, on this device and the others.
      Sms.instance.setOpenThread(null);
    }
    _hereOut.look();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _around++;
    // The switch for it is among the app's (Here.shared).
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _hereOut.look() : null);
    final fold = AppState.of(context).foldReactions;
    if (fold == _foldOn) return;
    _foldOn = fold;
    if (_messages != null) _load();
  }

  /// Loading saved words should never tell a friend that we've started typing.
  void _restoreDraft(String text) {
    _restoringDraft = true;
    try {
      _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    } finally {
      _restoringDraft = false;
    }
  }

  /// Reads the conversation's name and which group it is again, and redraws if either changed.
  Future<void> _loadName() async {
    try {
      final c = await Sms.instance.conversation(widget.thread);
      if (mounted && (c?.name != _name || c?.groupId != _groupId)) {
        setState(() {
          _name = c?.name;
          _groupId = c?.groupId;
        });
      }
    } catch (_) {}
  }

  /// Reads the conversation's name, and with one person here where encryption stands with them: asked again each
  /// time the conversation changes, since a key arriving is a text like any other.
  /// [always]: the conversation is built again whatever the answer, since friends changing changes more here than it
  /// says (Add friend, who can be called). Not as the messages are read: they build it themselves, and an answer that
  /// says what the last one did, landing a frame ahead of them, built the whole of it twice.
  Future<void> _loadE2e({bool always = true}) async {
    // A group has no encryption to read, and may have a name: read as the conversation opens, and again after its
    // settings close.
    _loadName();
    if (_group || _people.isEmpty) return;
    try {
      final s = await Sms.instance.e2e(_people.first.address);
      if (mounted && (always || !_e2e.same(s))) setState(() => _e2e = s);
      // Both have the app: whether friends can be offered is looked for, where it is not known yet.
      if (!Sms.paired && (s.on || s.offerable)) Friends.instance.look();
    } catch (_) {}
  }

  /// Whether Add friend is offered here: one person, who has the app, nothing said yet about being friends, a
  /// relay server known to answer, and the offer not put away.
  bool _offersFriend(BuildContext context) =>
      !Sms.paired && !_group && _people.isNotEmpty && Friends.instance.offers(_e2e) && AppState.of(context).flag('friend_banner_${widget.thread}');

  void _friendsChanged() {
    if (mounted) _loadE2e();
    if (mounted) _hereOut.look();
  }

  /// Add friend.
  Future<void> _addFriend() async {
    final who = _people.first;
    try {
      await Friends.instance.add(who.address);
      if (mounted) toast(context, 'Friend request sent to ${who.label}');
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t ask: ${_said(e)}', tone: GlacierToastTone.danger);
    }
    _e2eChanged();
  }

  /// Accepts ([yes]) or declines the friend request the one person here sent.
  Future<void> _answerFriend(bool yes) async {
    final who = _people.first;
    try {
      await (yes ? Friends.instance.accept(who.address) : Friends.instance.decline(who.address));
      if (mounted && yes) toast(context, 'You and ${who.label} are friends');
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t update the friend request: ${_said(e)}', tone: GlacierToastTone.danger);
    }
    _e2eChanged();
  }

  void _e2eChanged() {
    _loadE2e();
    _load();
  }

  /// The warning's Turn off: their texts are coming plain, so this conversation goes plain too and they can read it.
  Future<void> _e2eStop() async {
    final person = _people.first;
    try {
      await Sms.instance.e2eOff(person.address);
      if (mounted) toast(context, 'Encryption is off with ${person.label}. Texts go as ordinary texts again.');
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t turn it off: $e', tone: GlacierToastTone.danger);
    }
    _e2eChanged();
  }

  /// The banner's Turn on: this phone's key goes to them, and encryption starts when they accept.
  Future<void> _e2eStart() async {
    final person = _people.first;
    try {
      await Sms.instance.e2eOffer(person.address);
      if (mounted) toast(context, 'Key sent. Encryption starts when ${person.label} accepts.');
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the key: $e', tone: GlacierToastTone.danger);
    }
    _e2eChanged();
  }

  /// Their key is here and yours goes back: encryption is on from this text.
  Future<void> _e2eAccept() async {
    final person = _people.first;
    try {
      await Sms.instance.e2eOffer(person.address);
      if (mounted) toast(context, 'Encryption is on with ${person.label}');
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the key: $e', tone: GlacierToastTone.danger);
    }
    _e2eChanged();
  }

  /// Whether picture messages can go from this phone (mobile data on, the carrier allowing them), asked as the
  /// conversation opens and again whenever the app comes back to the front.
  MmsStatus? _mms;

  Future<void> _loadMms() async {
    try {
      final s = await Sms.instance.mmsStatus();
      if (mounted && !(_mms?.same(s) ?? false)) _quietly(() => _mms = s);
    } catch (_) {}
  }

  /// How many of the newest messages are held. A conversation opens on its newest [_opening], which is several
  /// screens of them, and takes [_step] more each time the reader nears the oldest held. Before this it held the
  /// newest 300 and no way to the rest.
  late int _limit = math.max(widget.showMessage == null ? _opening : FollowedTopics.textLimit, ScrollMemory.of(_spot)?.held ?? 0);
  static const _opening = 120;
  static const _step = 300;

  /// There are older messages than the ones held, and whether they are being read.
  bool _older = false;
  bool _readingOlder = false;

  /// How many more the bar at the edge reads in at a time, which is to be the whole of the conversation (ChatSpine).
  static const _stride = 3000;

  /// Holds [step] more messages and reads the conversation again; one reading at a time.
  Future<void> _readOlder([int step = _step]) async {
    if (_readingOlder || !_older) return;
    _readingOlder = true;
    _limit += step;
    try {
      await _load();
    } finally {
      // Let go once the longer list is laid out: until then the reader still looks to be at its old top, and
      // would be read for again at once.
      WidgetsBinding.instance.addPostFrameCallback((_) => _readingOlder = false);
    }
  }

  /// Where this conversation was left, and its list's controller, which starts there (lib/ui/chat/jump_to_latest.dart).
  String get _spot => 'sms:${widget.thread}';
  late final ScrollController _scroll = ScrollMemory.controllerFor(() => _spot);

  /// A message a snooze's reminder asked to be shown (GMFB-36), by its key: lit while it is, and its row built under
  /// [_shownRow] so the list can be scrolled to it (scrollToShown). [_showOnLoad]: one asked for by a notification,
  /// shown once the messages are read.
  String? _shown;
  final _shownRow = GlobalKey();
  String? _showOnLoad;

  /// What the conversation is called, as last drawn: what a snoozed message's reminder says it was in.
  String _titleNow = '';

  void _revealRequested() {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final key = Snoozed.instance.takeShow(Snoozed.text(widget.thread));
    if (key == null) return;
    if (_messages == null) {
      _showOnLoad = key;
    } else {
      _showMessage(key);
    }
  }

  /// Shows the message under [key] (lib/chat/snooze.dart): scrolled to, and lit for a moment.
  void _showMessage(String key) {
    if (!_folded.messages.any((m) => m.key == key)) {
      toast(context, 'That message isn\'t here any more');
      return;
    }
    ChatRail.revealMessage(_scroll, key);
    setState(() => _shown = key);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final found = await scrollToShown(_scroll, _shownRow);
      if (!mounted) return;
      if (!found) toast(context, 'That message is too far back to find');
      await Future<void>.delayed(const Duration(seconds: 2));
      if (mounted && _shown == key) setState(() => _shown = null);
    });
  }

  /// The friend's id, where this is a conversation with one friend.
  String? get _friendId => !_group && _people.length == 1 && Friends.instance.isFriend(_people.first.address) ? Friends.instance.idOf(_people.first.address) : null;

  /// When new devices of that friend's account were heard from.
  List<NewDevices> _newDevices = const [];
  StreamSubscription<Object?>? _newDevicesHeard;
  String? _newDevicesOf;

  void _followDevices() {
    final id = _friendId;
    if (id == _newDevicesOf) return;
    _newDevicesOf = id;
    _newDevicesHeard?.cancel();
    _newDevices = const [];
    _newDevicesHeard = id == null
        ? null
        : Buddies.instance.newDevicesOf(id).listen((them) {
            if (them.isEmpty && _newDevices.isEmpty) return;
            _newDevices = them;
            _devicesChanged();
          });
  }

  void _devicesChanged() {
    if (mounted) _load();
  }

  /// The friend by username this conversation is with, where it is with one: who started over with new keys is said
  /// here (lib/net/moves.dart).
  Buddy? get _movedFriend => !_group && _people.length == 1 ? Buddies.instance.byAddress(_people.first.address) : null;

  /// [messages] (newest first) with a line for each time the friend started over with new keys, and one where their old
  /// keys were moved twice and this person is to pick, where each falls among them (docs/security/compromise-recovery.md,
  /// section 5).
  List<Message> _withMoveLines(List<Message> messages, {required bool whole}) {
    final b = _movedFriend;
    if (b == null) return messages;
    final moves = Moves.instance;
    final notes = <({int at, String body, String notice})>[
      for (final old in b.was)
        if (moves.heardAt(old) case final at?) (at: at.millisecondsSinceEpoch, body: old, notice: 'moved'),
      for (final old in [...b.was, b.id])
        if (moves.contestedAt(old) case final at?) (at: at.millisecondsSinceEpoch, body: old, notice: 'contested'),
    ];
    if (notes.isEmpty) return messages;
    final oldest = messages.isEmpty ? null : messages.last.date.millisecondsSinceEpoch;
    final lines = [
      for (final n in notes)
        if (whole || oldest == null || n.at >= oldest)
          Message(id: -n.at - 1, kind: n.notice, address: _people.first.address, body: n.body, date: DateTime.fromMillisecondsSinceEpoch(n.at), outgoing: false, state: 'sent', notice: n.notice),
    ];
    if (lines.isEmpty) return messages;
    return [...messages, ...lines]..sort((a, b) => b.date.compareTo(a.date));
  }

  /// [messages] (newest first) with a line for each time the friend's account was seen using a new device, where it
  /// falls among them: among those read, or before them all where [whole] says nothing older is left to read.
  List<Message> _withDeviceLines(List<Message> messages, {required bool whole}) {
    final notes = _newDevices;
    if (notes.isEmpty) return messages;
    final oldest = messages.isEmpty ? null : messages.last.date.millisecondsSinceEpoch;
    final lines = [
      for (final n in notes)
        if (whole || oldest == null || n.at >= oldest)
          Message(id: -n.at, kind: 'device', address: _people.first.address, body: '${n.count}', date: DateTime.fromMillisecondsSinceEpoch(n.at), outgoing: false, state: 'sent', notice: 'device'),
    ];
    if (lines.isEmpty) return messages;
    return [...messages, ...lines]..sort((a, b) => b.date.compareTo(a.date));
  }

  /// The messages from others, newest first, for the down arrow to count what came while the person was reading back.
  Iterable<Object> get _incoming => _folded.messages.where((m) => !m.outgoing && !_isLine(m)).map((m) => m.key);

  /// The first message unread as the chat was opened (a group's), and whether that has been looked for yet.
  String? _firstNewKey;
  bool _newKnown = false;

  late final _reads = ThreadReadQueue(canRun: () => mounted, run: (markRead) => _loadOnce(markRead: markRead));

  Future<void> _load({bool markRead = false}) => _reads.request(markRead: markRead);

  /// Reads the newest [_limit] messages and folds them for drawing; run as the conversation opens and at every
  /// change to it. [markRead] also marks what came as read, once where the unread began has been noted.
  Future<void> _loadOnce({required bool markRead}) async {
    _loadE2e(always: false);
    _followDevices();
    final asked = _limit;
    final list = await Sms.instance.messages(widget.thread, limit: asked);
    if (!mounted) return;
    // A larger window requested while waiting replaces this one. Do
    // publish same-size reads under continuous traffic to avoid starvation.
    if (_reads.shouldDeferForLargerWindow(askedLimit: asked, currentLimit: _limit, markRead: markRead)) return;
    final edits = foldCorrections(list);
    // Tip lines first, onto the messages they name; only in a chat by username, where this app writes them.
    final tipped = _foldOn && _byName ? foldTips(edits.messages) : (messages: edits.messages, tips: const <String, List<TipSaid>>{});
    final folded = _foldOn ? foldReactions(tipped.messages) : Folded(messages: tipped.messages, reactions: const {});
    _quietly(() {
      _settlePending(list);
      _messages = list;
      // As many as were asked for: there may be more behind them.
      _older = list.length >= asked;
      final shown = _keptOf(_withMoveLines(_withDeviceLines(folded.messages, whole: !_older), whole: !_older), _folded.messages);
      _folded = _pending.isEmpty ? Folded(messages: shown, reactions: folded.reactions) : Folded(messages: [..._pending, ...shown], reactions: folded.reactions);
      _corrected = edits.corrected;
      _tips = tipped.tips;
    });
    _playReactions();
    // A message that came or went while the conversation is open sets off its effect, once.
    final newest = folded.messages.isEmpty ? null : folded.messages.first;
    if (newest != null && _newestKey != null && newest.key != _newestKey && newest.state != 'failed') _playFor(newest);
    _newestKey = newest?.key ?? '';
    // Where the unread began as the group chat was opened, before it is marked read: the New messages divider stays
    // above it while the chat is open (NewMessagesDivider).
    final read = markRead && _currentThread && AppSeen.inFront;
    if (read && !_newKnown) {
      _newKnown = true;
      // Looked for in every chat: who is in it may not be known yet, and the divider is drawn for a group alone.
      final firstNew = list.where((m) => !m.outgoing && !m.read).lastOrNull;
      if (firstNew != null) setState(() => _firstNewKey = firstNew.key);
    }
    if (read && list.any((m) => !m.outgoing)) Sms.instance.markRead(widget.thread);
    if (_group) {
      for (final m in list) {
        if (!m.outgoing && m.address.isNotEmpty && !_senders.containsKey(m.address)) {
          _senders[m.address] = _people.firstWhere((p) => _same(p.address, m.address), orElse: () => Person(address: m.address));
        }
      }
    }
  }

  /// [fresh], with the message held already in place of each that says no more than it did ([Message.same]), so its row
  /// need not be drawn again; [had] itself where nothing is new.
  static List<Message> _keptOf(List<Message> fresh, List<Message> had) {
    if (had.isEmpty) return fresh;
    final was = {for (final m in had) m.key: m};
    final kept = [for (final m in fresh) if (was[m.key] case final old? when old.same(m)) old else m];
    return listEquals(kept, had) ? had : kept;
  }

  /// Whether two addresses are one person's: numbers by their last ten digits, anything without digits as written.
  static bool _same(String a, String b) {
    String d(String s) {
      final x = s.replaceAll(RegExp(r'[^0-9]'), '');
      return x.length > 10 ? x.substring(x.length - 10) : x;
    }
    return d(a).isNotEmpty ? d(a) == d(b) : a == b;
  }

  /// Only a newly arrived outgoing message can confirm a pending send.
  /// Pair them oldest first so two identical texts keep their own rows.
  void _settlePending(List<Message> list) {
    if (_pending.isEmpty) return;
    final settled = reconcilePendingMessages(
      previous: _messages ?? const <Message>[],
      latest: list,
      pending: _pending,
      now: time.clock.now(),
    );
    if (settled.confirmedRows.isNotEmpty) {
      _confirmedRows.addAll(settled.confirmedRows);
      _placedIn = null;
    }
    _pending
      ..clear()
      ..addAll(settled.remaining);
    settled.released.forEach(_letPartsGo);
  }

  /// [body], and the pictures [files], drawn at once as your newest message, sending.
  Message _showPending(String body, {List<String> files = const []}) {
    final now = time.clock.now();
    final held = <Attachment>[];
    // Keep the same preview when a draft becomes a pending message.
    for (final (i, uri) in files.indexed) {
      final id = -(now.microsecondsSinceEpoch % 1000000000) * 10 - i;
      final name = _draftName(uri);
      final mime = FileKind.mimeOf(name), kind = FileKind.of(name);
      if (kind == FileKind.video) {
        Sms.instance.holdVideoPreview(id, _draftVideo(uri));
        held.add(Attachment(id: id, type: mime.startsWith('video/') ? mime : 'video/*', name: name));
      } else {
        Sms.instance.holdDraft(id, uri, notPicture: !uri.startsWith('content:') && kind != FileKind.image && kind != FileKind.other);
        final type = uri.startsWith('content:') || mime.startsWith('image/') || mime == 'application/octet-stream' ? 'image/jpeg' : mime;
        held.add(Attachment(id: id, type: type, name: name));
      }
    }
    _draftVideoPreviews.clear();
    final m = Message(id: -now.microsecondsSinceEpoch, kind: 'pending', address: '', body: body, date: now, outgoing: true, state: 'sending', attachments: held);
    _quietly(() {
      _pending.insert(0, m);
      _folded = Folded(messages: [m, ..._folded.messages], reactions: _folded.reactions);
    });
    return m;
  }

  /// Takes [m] back out of the messages drawn as sending (it failed, or was only ever held here).
  void _dropPending(Message m) {
    if (!_pending.remove(m)) return;
    _quietly(() => _folded = Folded(messages: _folded.messages.where((x) => x.key != m.key).toList(), reactions: _folded.reactions));
    _letPartsGo(m);
  }

  /// Does [go] once what the frame under way takes down is gone; now, where the conversation is closed already.
  void _onceDown(VoidCallback go) => mounted ? WidgetsBinding.instance.addPostFrameCallback((_) => go()) : go();

  /// The conversations open now: a picture sent from one may be over the next one's composer already.
  static final _opened = <_ThreadScreenState>{};

  /// Lets go of what [paths] were shown from over the composer, those that are over none now. Each picture attached was
  /// held whole until the app quit, by [Sms.photo] and by its place in the picture cache.
  void _letPhotosGo(List<String> paths) => _onceDown(() {
        for (final path in paths) {
          if (!_opened.any((s) => s._attachments.contains(path))) _forgetDrawn(Sms.instance.dropPhoto(path), const {(_tileDecode, null)});
        }
      });

  /// Lets go of what [m] was drawn from while it was being sent, its row gone: the phone's own copy of it is asked for
  /// by numbers of its own.
  void _letPartsGo(Message m) => _onceDown(() {
        for (final a in m.attachments) {
          _forgetDrawn(Sms.instance.dropPart(a.id), _Picture._drawnAt.remove(a.id) ?? const {});
        }
      });

  /// Takes what was decoded of [read] at [sizes] ([fittedPicture]'s) out of the picture cache, where each has the whole
  /// file for its name. One still on the screen stays that widget's.
  static void _forgetDrawn(Future<Uint8List?>? read, Set<(int, int?)> sizes) => read?.then((bytes) async {
        if (bytes == null) return;
        for (final (across, tall) in sizes) {
          final source = await fittedPicture(MemoryImage(bytes), across, tall).obtainKey(ImageConfiguration.empty);
          PaintingBinding.instance.imageCache.evict(source, includeLive: false);
        }
      }, onError: (_) {});

  /// Send separately so a secret never becomes a draft or joins a queued attachment.
  Future<void> _shareVault() async {
    final buddy = _soulsFriend;
    if (buddy != null) {
      await openVault(context, friend: buddy);
      return;
    }
    final target = _scheduleTarget;
    if (target == null || (!_isGhost && _byName)) return;
    final addresses = [for (final p in _people) p.address];
    final thread = widget.thread;
    final encryption = (_e2e.on, _e2e.id);
    int? sent;
    await openVault(context, chat: (
      destination: _isGhost ? 'group: ${target.who}' : addresses.join(', '),
      unencrypted: !_isGhost && !_e2e.on,
      send: (value) async {
        if (!mounted || widget.thread != thread || _scheduleTarget != target ||
            _closed != null || _notes || _sending || encryption != (_e2e.on, _e2e.id) ||
            !listEquals(addresses, [for (final p in _people) p.address])) {
          throw StateError('Chat changed');
        }
        if (_isGhost) {
          await _sendWords(value);
        } else {
          if (addresses.any(FriendDirectory.isUsername)) throw StateError('Chat changed');
          sent = await Sms.instance.send(addresses, value, thread: thread);
        }
      },
    ));
    if (mounted && widget.thread == thread && sent != null) _follow(sent!);
  }

  /// Send: what is written and the pictures picked go, drawn at once as sending. If nothing went, the words and
  /// pictures are put back in the composer.
  Future<void> _send({BubbleEffect? loud}) async {
    _shortcodes.finishFaces();
    final typed = _text.text.trim();
    if ((typed.isEmpty && _attachments.isEmpty) || _sending) return;
    final to = _people.map((p) => p.address).toList();
    if (to.isEmpty) return;
    final files = List<String>.of(_attachments);
    final thread = widget.thread;
    final friend = to.length == 1 && FriendDirectory.isUsername(to.first) ? to.first : null;
    final destination = friend == null ? null : friendDestination(friend);
    bool sameFriend() => friend == null || friendDestination(friend) == destination;
    final googleGroup = _gmGroup;
    bool sameDestination() => thread == widget.thread && _gmGroup == googleGroup && sameFriend() &&
        listEquals(to, [for (final p in _people) p.address]);
    if (widget.validateDraft case final check?) {
      _quietly(() => _sending = true);
      final bool valid;
      try {
        valid = await check();
      } catch (_) {
        if (mounted) toast(context, 'Couldn\'t check this update. Try again.', tone: GlacierToastTone.danger);
        return;
      } finally {
        if (mounted) _quietly(() => _sending = false);
      }
      if (!mounted || typed != _text.text.trim() || !listEquals(files, _attachments)) return;
      if (!sameDestination()) {
        toast(context, 'The destination changed. Please try again.', tone: GlacierToastTone.danger);
        return;
      }
      if (!valid) {
        toast(context, 'This update is out of date. Review the topic again.');
        return;
      }
    }
    var filesDelivered = false;
    // An answer (GMFB-93) goes with the start of the message it answers quoted over it; words are needed to answer.
    final replying = _replying;
    final body = loudWords(replying != null && typed.isNotEmpty ? dmReplyBody(sentWith(replying.body).text, typed) : typed, typed.isEmpty ? null : loud);
    if (googleGroup == null && replying != null) _quietly(() => _replying = null);
    final usage = {'chat': 'thread', 'kind': widget.usagePage.split('/').last, 'files': files.length, 'reply': replying != null, 'acceptance': 'transport'};
    // Keep the draft and quote intact until the selected conversation accepts the reply.
    final pending = googleGroup != null || (body.isEmpty && files.isEmpty) ? null : _showPending(body, files: files);
    _quietly(() => _sending = true);
    HapticFeedback.lightImpact();
    void clearDraft() {
      _text.clear();
      _attachments.clear();
      _replying = null;
      _draftSave?.cancel();
      if (widget.validateDraft == null) Sms.instance.setDraft(widget.thread, '');
    }
    if (googleGroup == null) clearDraft();
    try {
      await Analytics.instance.submitMessage(usage, () async {
        // To a friend, words alone go by the app's routes where one that costs nothing is up, and are kept with the
        // conversation as a text is (lib/friends/friends.dart); anything else, and anything the routes could not
        // take, goes as a text.
        if (googleGroup != null) {
          await Sms.instance.sendGmGroup(thread, googleGroup, body, attachments: files);
          final unchanged = mounted && sameDestination() && _editing == null && _text.text.trim() == typed;
          if (unchanged && _replying == replying && listEquals(_attachments, files)) clearDraft();
        } else if (_isGhost) {
          await _sendWords(body);
        } else {
          // A computer with friends of its own (lib/desktop/own_calls.dart) writes to a friend by username itself.
          final own = !Sms.paired || (Sms.ownNetwork && to.length == 1 && FriendDirectory.isUsername(to.first));
          final byRoute = files.isEmpty && to.length == 1 && body.isNotEmpty && own && await Friends.instance.sendText(to.first, body);
          // A friend by username has no number: what the routes didn't take is never handed to texting (here, or on the
          // phone a computer is paired with), which would write the words, unsealed, into the phone's own store of texts
          // (or open Google Messages beside it) for an "@name" no carrier can deliver (found in review, 2026-11-23). It
          // fails here with the reason, and what was written is put back.
          // Pictures and files to a friend by username: put up sealed, and a card sent that says where they are
          // (lib/friends/file_card.dart). Then the words, as a message of their own.
          final asCard = files.isNotEmpty && to.length == 1 && own && FriendDirectory.isUsername(to.first);
          if (asCard) {
            await _sendFilesToFriend(to.first, files);
            // The caption goes separately. If it fails, retry only the words.
            filesDelivered = true;
            if (body.isNotEmpty && !sameFriend()) throw _NotSent('Files sent. The account or friend changed before the caption could be sent.');
            if (body.isNotEmpty && !await Friends.instance.sendText(to.first, body)) throw _NotSent('the files went, the words did not: ${Friends.instance.lastRefusal ?? 'no connection'}');
            if (pending != null && mounted) _dropPending(pending);
          } else if (!byRoute && to.any(FriendDirectory.isUsername)) {
            throw _NotSent(files.isNotEmpty
                ? 'pictures and files go to a friend by username from the phone itself, or from a computer with an account of its own'
                : own
                    // A relay that refused them says why (their relay can't be reached from yours, or won't take them).
                    ? Friends.instance.lastRefusal ?? 'no connection. A friend by username is reached over the internet, through the relay'
                    : 'a friend by username is written to from the phone itself, or from a computer with an account of its own');
          }
          if (!byRoute && !asCard) _follow(await Sms.instance.send(to, body, attachments: files, thread: thread));
        }
        return true;
      });
      // No sound for one's own message going: only one coming in is heard.
    } catch (e) {
      Sounds.instance.play(UiSound.messageFailed);
      if (pending != null && mounted) _dropPending(pending);
      if (mounted) {
        // The keyboard stays up during a send. Never replace a new draft or
        // an edit with the failed one, or attach its quote to the new words.
        final restore = googleGroup == null && sameDestination() && _editing == null &&
            _text.text.isEmpty && _replying == null && _attachments.isEmpty;
        if (restore) {
          _text.text = typed;
          setState(() {
            if (!filesDelivered) _attachments.addAll(files);
            _replying = replying;
          });
        }
        toast(context, 'Couldn\'t send: ${_said(e)}', tone: GlacierToastTone.danger,
          action: restore || typed.isEmpty || _text.text.trim() == typed ? null : GlacierToastAction(
            label: 'Copy unsent text',
            onPress: () => copyWithFeedback(context, typed, null),
          ),
        );
      }
    } finally {
      // Only failed sends restored to this draft need the private copies again.
      unawaited(_fileCopies.discard(files.where((path) => !_attachments.contains(path))));
      if (mounted) _quietly(() => _sending = false);
      // Only now: a send that fails has put them back over the composer.
      _letPhotosGo(files);
      _load();
    }
  }

  /// The stickers' sheet; the one tapped is sent straight away, as a picture message.
  Future<void> _sticker() async {
    final to = _people.map((p) => p.address).toList();
    if (to.isEmpty || _sending || _gmGroup != null) return;
    final asset = await pickSticker(context, encrypted: _e2e.on,
        onCreate: mcpImagesEnabled(context) && Sms.can('sendPictures') ? () => _createImage(McpImageKind.sticker) : null);
    if (asset == null || !mounted) return;
    _quietly(() => _sending = true);
    HapticFeedback.lightImpact();
    try {
      final data = await rootBundle.load(asset);
      await Analytics.instance.submitMessage({'chat': 'thread', 'kind': 'sticker', 'files': 1, 'acceptance': 'transport'}, () async {
        await Sms.instance.sendSticker(to, data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), stickerName(asset));
        return true;
      });
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the sticker: $e', tone: GlacierToastTone.danger);
    } finally {
      if (mounted) _quietly(() => _sending = false);
      _load();
    }
  }

  /// The microphone: starts recording a voice message, asking Android for the microphone the first time.
  Future<void> _record() async {
    if (_sending || _recordingLimit != null || _startingVoice) return;
    _startingVoice = true;
    try {
      final limit = await Sms.instance.startVoice();
      if (!mounted) {
        if (limit != null) Sms.instance.cancelVoice().catchError((_) {});
        return;
      }
      if (limit == null) {
        toast(context, micRefusedWords(), tone: GlacierToastTone.danger);
        return;
      }
      HapticFeedback.lightImpact();
      // The phone throws the recording away if the app leaves the screen: the microphone is never left open.
      _voiceStopped ??= Sms.instance.voiceStopped.stream.listen((_) {
        if (!mounted || _recordingLimit == null) return;
        _quietly(() => _recordingLimit = null);
        toast(context, 'The recording was thrown away when you left Uplink.');
      });
      _quietly(() => _recordingLimit = limit);
    } catch (e) {
      if (mounted) toast(context, voiceProblem(e), tone: GlacierToastTone.danger);
    } finally {
      _startingVoice = false;
    }
  }

  void _discardVoice() {
    Sms.instance.cancelVoice().catchError((_) {});
    _quietly(() => _recordingLimit = null);
  }

  /// Ends the recording and sends it: a picture message with the sound in it, which any phone can play.
  Future<void> _sendVoice() async {
    final to = _people.map((p) => p.address).toList();
    if (to.isEmpty || _sending || _gmGroup != null) return _discardVoice();
    _quietly(() {
      _recordingLimit = null;
      _sending = true;
    });
    HapticFeedback.lightImpact();
    try {
      await Analytics.instance.submitMessage({'chat': 'thread', 'kind': 'voice', 'files': 1, 'acceptance': 'transport'}, () async {
        await Sms.instance.sendVoice(to);
        return true;
      });
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the voice message: ${voiceProblem(e)}', tone: GlacierToastTone.danger);
    } finally {
      if (mounted) _quietly(() => _sending = false);
      _load();
    }
  }

  String _draftName(String path) => path.split(PlatformInfo.pathSeparator).last.split('/').last;

  // Extract a single small PNG and reuse it across keystrokes and while
  // sending. Sms.photo would cache the entire video as if it were an image.
  Future<VideoPreview> _draftVideo(String path) => _draftVideoPreviews.putIfAbsent(path, () async {
    final frame = await FilesStore.thumbnailOfFile(path, FileKind.video);
    return frame == null ? const VideoPreview() : VideoPreview(picture: frame.png, width: frame.width, height: frame.height);
  });

  void _removeAttachment(String path) => setState(() {
    _letPhotosGo([path]);
    _attachments.remove(path);
    if (!_attachments.contains(path)) {
      _draftVideoPreviews.remove(path);
      unawaited(_fileCopies.discard([path]));
    }
  });

  /// How wide a tile's picture is decoded.
  static const _tileDecode = 216;

  Widget _draftPreview(String path, Tokens t) {
    final name = _draftName(path);
    final kind = FileKind.of(name);
    Widget fallback() => ColoredBox(
      color: t.color('app-paper-2'),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
          FileBadge(kind: kind, size: 24),
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-2'))),
        ]),
      ),
    );
    Widget image(Uint8List bytes) => Image.memory(
      bytes, width: 72, height: 72, fit: BoxFit.cover, cacheWidth: _tileDecode,
      frameBuilder: SkeletonPicture.sized(72, 72), errorBuilder: (_, _, _) => fallback(),
    );

    if (kind == FileKind.video) {
      return FutureBuilder<VideoPreview>(
        key: ValueKey(path),
        future: _draftVideo(path),
        builder: (_, snapshot) {
          final frame = snapshot.data?.picture;
          if (frame == null) return fallback();
          return Stack(fit: StackFit.expand, children: [
            image(frame),
            const Center(child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: Color(0x99000000)),
              child: Padding(padding: EdgeInsets.all(6), child: AppIcon(Lucide.play, size: 14, color: Color(0xFFFFFFFF), wash: false)),
            )),
          ]);
        },
      );
    }
    if (!path.startsWith('content:') && !FileKind.drawsAsPicture(name)) return fallback();
    return FutureBuilder<Uint8List?>(
      key: ValueKey(path),
      future: Sms.instance.photo(path),
      builder: (_, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const SkeletonPicture();
        final bytes = snapshot.data;
        return bytes == null ? fallback() : image(bytes);
      },
    );
  }

  /// Picks pictures to send with the next message: five at most in all.
  Future<void> _attach() async {
    final thread = widget.thread;
    final addresses = [for (final p in _people) p.address];
    final friend = addresses.length == 1 && FriendDirectory.isUsername(addresses.single) ? addresses.single : null;
    final destination = friend == null ? null : friendDestination(friend);
    try {
      final uris = await Sms.instance.pickImages();
      if (!mounted || uris.isEmpty) return;
      if (thread != widget.thread || !listEquals(addresses, [for (final p in _people) p.address]) ||
          (friend != null && friendDestination(friend) != destination)) {
        toast(context, 'The destination changed. Please try again.', tone: GlacierToastTone.danger);
        return;
      }
      if (_attachments.length < 5) setState(() => _attachments.addAll(uris.take(5 - _attachments.length)));
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t add the attachment: ${_said(e)}', tone: GlacierToastTone.danger);
    }
  }

  /// A reaction that is a screen effect (a balloon, fireworks: lib/chat/effects.dart) plays over the conversation when it
  /// has just come or gone. Only a new one, and only a recent one: reading further back finds old ones, which stay
  /// chips.
  void _playReactions() {
    ({ScreenEffect effect, String text})? fresh;
    final now = DateTime.now();
    for (final entry in _folded.reactions.entries) {
      for (final r in entry.value) {
        if (!_reactionsSeen.add('${entry.key}|${r.by}|${r.emoji}')) continue;
        final effect = effectForReaction(r.emoji);
        if (effect == null || now.difference(r.date).abs() > const Duration(seconds: 45)) continue;
        final on = _folded.messages.where((m) => m.key == entry.key).firstOrNull;
        fresh = (effect: effect, text: on == null ? '' : sentWith(on.body).text);
      }
    }
    if (fresh != null && mounted && AppState.of(context).effects) _effects.currentState?.play(fresh.effect, text: fresh.text);
  }

  /// Reacts to [m] with [effect]: its emoji goes as a reaction, and the effect plays here as it goes.
  Future<void> _reactWith(Message m, ScreenEffect effect) => _react(m, effectReactionEmoji[effect]!);

  /// [m] just came or went: its bubble's effect plays as it is drawn, and its screen effect over the conversation,
  /// where effects are on.
  void _playFor(Message m) {
    if (!AppState.of(context).effects) return;
    _freshKey = m.key;
    final effect = effectFor(m.body);
    if (effect != null) _effects.currentState?.play(effect, text: sentWith(m.body).text);
  }

  /// Sends [emoji] as your reaction to [m], or takes it off if it is already yours: a text the other phone turns
  /// back into a reaction (lib/chat/reactions.dart).
  Future<void> _react(Message m, String emoji) async {
    final mine = (_folded.reactions[m.key] ?? const <Reaction>[]).any((r) => r.by.isEmpty && r.emoji == emoji);
    // Counted, so the reactions given most are offered first (GMFB-175); taking one off is not.
    if (!mine) ReactionUsage.note(AppState.of(context), emoji);
    Analytics.instance.capture(UsageEvent.reactionAdded, {'chat': 'thread', 'on': !mine});
    HapticFeedback.lightImpact();
    try {
      await _sendWords(reactionText(emoji, m, removed: mine));
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send the reaction: $e', tone: GlacierToastTone.danger);
    }
    _load();
  }

  /// Any other reaction, from the emoji picker: the + after those offered (GMFB-175).
  void _moreReactions(Message m) => pickReaction(context, onPick: (emoji) => _react(m, emoji),
      onCreate: _canCreate && mcpImagesEnabled(context) ? () => _createImage(McpImageKind.reaction, m) : null);

  bool get _canCreate => !_isGhost && !_sending && _editing == null && _people.isNotEmpty &&
      (_byName ? (_soulsFriend != null || _notes && Sms.ownNetwork) && _attachments.length < FileCard.mostFiles
          : Sms.can('sendPictures') && _gmGroup == null && _attachments.length < 5);

  Future<void> _createImage(McpImageKind initial, [Message? reaction]) async {
    if (!mounted || !_canCreate) return;
    final thread = widget.thread;
    final to = [for (final person in _people) person.address];
    final friend = _byName ? friendDestination(to.first) : null;
    final reply = _replying;
    final phone = !_byName;
    await attachMcpImage(context, initial: initial,
      notice: phone ? 'This picture will go by MMS without end-to-end encryption.' : null,
      attach: (path, kind) {
        if (!mounted || !_canCreate || thread != widget.thread || _replying != reply ||
            !listEquals(to, [for (final p in _people) p.address]) ||
            (friend != null && friendDestination(to.first) != friend)) {
          return false;
        }
        _fileCopies.track([(path: path, owned: true)]);
        setState(() {
          if (reaction != null) _replying = reaction;
          _attachments.add(path);
        });
        return true;
      });
  }

  Future<void> _pictureMenu() => showChoices(context, choices: [
    Choice('Photos', Lucide.image, _attach),
    createImageChoice(context, () => _createImage(McpImageKind.image)),
  ]);

  /// Your own words, once they have left the composer for good: not while sending, nor one still coming down.
  bool _canEdit(Message m) => m.outgoing && m.body.isNotEmpty && m.state != 'sending' && m.state != 'pending_download' && m.state != 'downloading';

  /// Makes the next message an answer to [m] (GMFB-93), in place of any edit under way, and puts the cursor in the box.
  void _startReply(Message m) {
    if (_editing != null) _cancelEdit();
    _quietly(() => _replying = m);
    _focus.requestFocus();
  }

  void _stopReplying() => _quietly(() => _replying = null);

  /// Who wrote [m], as the box's "Replying to" names them.
  String _writerOf(Message m) => m.outgoing ? 'yourself' : (_senders[m.address]?.label ?? (_people.length == 1 ? _people.first.label : (m.address.isEmpty ? 'them' : m.address)));

  /// Puts [m]'s words in the composer to be changed, keeping what was being written to put back after.
  void _startEdit(Message m) {
    setState(() {
      if (_editing == null) _draftBeforeEdit = _text.value;
      _replying = null;
      _editing = m;
      // The words alone: how loud they were said is not for changing here.
      final words = sentWith(m.body).text;
      _text.text = words;
      _text.selection = TextSelection.collapsed(offset: words.length);
    });
    _focus.requestFocus();
  }

  void _cancelEdit() {
    setState(() {
      _editing = null;
      _text.value = _draftBeforeEdit;
      _draftBeforeEdit = TextEditingValue.empty;
    });
  }

  /// A failed message is simply sent again with its new words. A sent one is changed on this phone, and the new
  /// words go to the other people as a follow-up text if you choose: SMS can't change what they already have.
  Future<void> _saveEdit() async {
    final m = _editing;
    if (m == null) return;
    final words = _text.text.trim(), was = sentWith(m.body);
    final body = '$words${m.body.substring(was.text.length)}';
    if (words.isEmpty || words == was.text.trim()) {
      _cancelEdit();
      return;
    }
    if (m.state == 'failed') {
      _cancelEdit();
      await _retry(m, body: body);
      return;
    }
    FocusScope.of(context).unfocus();
    await showChoices(context, title: 'Texts can\'t be changed on the other person\'s phone. Send them the change?', choices: [
      Choice('Send correction', Lucide.send, () => _applyEdit(m, body, send: true)),
      Choice('Change on this phone only', Lucide.pencil, () => _applyEdit(m, body, send: false)),
    ]);
  }

  /// Changes [m]'s words on this phone, and with [send] texts the others the correction.
  Future<void> _applyEdit(Message m, String body, {required bool send}) async {
    _cancelEdit();
    try {
      await Sms.instance.editMessage(m, body);
      if (send) await _sendWords(correctionText(sentWith(body).text));
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t edit: $e', tone: GlacierToastTone.danger);
    }
    _load();
  }

  void _showOriginal(Message m) {
    showChoices(context, title: 'First sent as:\n${m.original ?? ''}', choices: [
      Choice('Copy original', Lucide.copy, () => copyWithFeedback(context, m.original ?? '', 'Copied')),
    ]);
  }

  /// Who reacted with what, newest first: a tap on a message's reactions.
  void _showReactions(List<Reaction> list) {
    String who(String by) {
      if (by.isEmpty) return 'You';
      if (by == '?') return 'Someone';
      final p = _senders[by] ?? _people.where((p) => _same(p.address, by)).firstOrNull;
      return p?.label ?? by;
    }
    showChoices(context, title: 'Reactions', choices: [
      for (final r in list.reversed) Choice('${r.emoji}   ${who(r.by)}', Lucide.userRound, () {}),
    ]);
  }

  /// Messages going in a puff, deleted once it has gone off ([_gone]).
  final Set<String> _poofing = {};

  /// A message's puff has gone off: gone from the screen, and deleted; put back, with why, if Android would not.
  Future<void> _gone(Message m) async {
    final before = _messages;
    setState(() {
      _poofing.remove(m.key);
      _messages = _messages?.where((x) => x.key != m.key).toList();
      _folded = Folded(messages: _folded.messages.where((x) => x.key != m.key).toList(), reactions: _folded.reactions);
    });
    try {
      await Sms.instance.deleteMessage(m);
    } catch (e) {
      if (mounted) {
        setState(() => _messages = before);
        toast(context, 'Couldn\'t delete: ${_said(e)}', tone: GlacierToastTone.danger);
      }
    }
    _load();
  }

  /// The facts the plugins are asked [m]'s words by (a translation): its words as its bubble shows them, and none while
  /// it is invisible ink not yet tapped open, whose words a card over it would give away. [sent]: [sentWith] of them.
  MessageFacts? _wordsFacts(Message m, SentWith sent) {
    if (sent.bubble == BubbleEffect.invisibleInk && !_revealed.contains(m.key)) return null;
    return _plugins.words(m, sent.text);
  }

  void _tipsChanged() {
    if (mounted && _tips.isNotEmpty) setState(() {});
  }

  /// This account's Uplink id, as the relay names tippers.
  String get _myId => StardustV2.instance.api.me;

  /// [m]'s tip badge and details both count only the receipts verified for its writer in this chat.
  Widget? _tipBadge(Message m) {
    final claims = _tips[m.key];
    if (claims == null) return null;
    final friend = _soulsFriend;
    if (friend == null) return null;
    final me = _myId;
    final author = m.outgoing ? me : friend.id;
    final said = [for (final s in claims) TipSaid(id: s.id, by: s.by.isEmpty ? me : friend.id, n: s.n)];
    String hashOf(String id) => tipHashInChat(me, friend.id, id);
    final tally = TipBook.instance.tally(said, author: author, hashOf: hashOf);
    if (tally.isEmpty) return null;
    return TipBadge(
      key: ValueKey('tips-${m.key}'),
      message: m.key,
      tally: tally,
      onTap: () => showTippers(context, said: said, author: author, hashOf: hashOf, nameOf: (id) => id == me ? 'You'.t : friend.shown),
    );
  }

  /// Whether [m] may be tipped from here: a friend's own message in a chat by username, where Stardust is spent on
  /// the chain from this device.
  bool _canTip(Message m) => !m.outgoing && m.notice == null && m.kind != 'pending' && _soulsFriend != null && !StoreBuild.on && StardustHere.spends && StardustV2.instance.on && !_notes;

  /// Opens the tip page for [m] (lib/ui/wallet/tips_ui.dart); once paid, a tip line goes into the chat and folds onto [m].
  Future<void> _tip(Message m) async {
    final b = _soulsFriend;
    if (b == null) return;
    final address = _people.first.address;
    final me = _myId;
    await push<void>(context, (_) => TipScreen(message: m.key, to: b.id, name: b.shown, hashFor: (id) => tipHashInChat(me, b.id, id), said: (n, id) => Friends.instance.sendText(address, tipText(n, m, id))));
    if (mounted) _load();
  }

  /// A long press on [m]. [at] is where its bubble is on the screen: the reactions, the screen effects and what else
  /// can be done come up beside it (lib/ui/chat/message_popover.dart). With no [at], a line that is no bubble (a key, a
  /// background), it is the sheet from the foot of the screen.
  bool _canInteract(Message m) => m.kind != 'pending' && m.notice == null &&
      !const {'sending', 'waiting', 'failed', 'pending_download', 'downloading'}.contains(m.state);

  void _messageMenu(Message m, [Rect? at]) {
    final canReact = _canInteract(m);
    final text = sentWith(m.body).text;
    final visible = m.notice == 'undecryptable' ? '' : FileCard.preview(dmReplyOf(text)?.text ?? text);
    // Local echo has no stable id for commands on the phone.
    if (m.kind == 'pending') {
      if (visible.isNotEmpty) showMessageChoices(context, sections: [[copyChoice('Copy text', visible)]]);
      return;
    }
    final mine = {for (final r in _folded.reactions[m.key] ?? const <Reaction>[]) if (r.by.isEmpty) r.emoji};
    final pointer = RightClick.pending;
    final tip = canReact && _canTip(m) ? StardustTipChoice(() => _tip(m)) : null;
    final primary = [
      // Answer it, as in circles (GMFB-93): its start quoted over what is written next.
      if (canReact && _people.isNotEmpty) Choice('Reply', LucideMore.reply, () => _startReply(m)),
      if (!pointer) ?tip,
      if (visible.isNotEmpty)
        Choice('Copy text', Lucide.copy, () => copyWithFeedback(context, visible, 'Copied')),
      if (_canEdit(m) && Sms.can('editMessage')) Choice(m.state == 'failed' ? 'Edit and send again' : 'Edit', Lucide.pencil, () => _startEdit(m)),
      if (m.edited && m.original != null) Choice('Show original', Lucide.clock, () => _showOriginal(m)),
      if (m.state == 'failed' && _canRetry(m)) Choice('Send again', Lucide.rotateCcw, () => _retry(m)),
    ];
    final tools = [
      if (pointer) ?tip,
      if (effectFor(m.body) != null) Choice('Play effect', Lucide.sparkles, () => _effects.currentState?.play(effectFor(m.body)!, text: sentWith(m.body).text)),
      // The plugins' own lines (remind me about this, and the like).
      if (m.notice == null) ..._plugins.message(context, m),
      // Snooze this one message (GMFB-36): back pinned at the top of this conversation at its time.
      if (m.notice == null) snoozeMessageChoice(context, chat: Snoozed.text(widget.thread), id: m.key, title: _titleNow, words: m.body.isEmpty ? 'A picture or a file' : FileCard.preview(m.body)),
      ?followTextChoice(context, widget.thread, m),
    ];
    final moderation = [
      // Report (GMFB-40): someone else's message, in a chat by username or a group of friends.
      if (_reportable && !m.outgoing && m.notice == null) Choice('Report', Lucide.flag, () => _report(m)),
      if (Sms.can('deleteMessage'))
        // At once, nothing asked: the bubble goes in a puff (Poof), then the message is deleted (_gone).
        Choice('Delete message', Lucide.trash2, () {
          HapticFeedback.lightImpact();
          setState(() => _poofing.add(m.key));
        }, danger: true),
    ];
    if (at == null || pointer) {
      final origin = RightClick.inOverlay(context, RightClick.point);
      if (canReact && AppState.of(context).effects) {
        tools.add(Choice('Effects', Lucide.sparkles, () {
          showChoices(context, anchor: origin, title: 'Effects', choices: [
            for (final effect in ScreenEffect.values)
              Choice(effectLabel(effect), Lucide.sparkles, () => _reactWith(m, effect),
                mark: Text(effectReactionEmoji[effect]!)),
          ]);
        }));
      }
      showMessageChoices(
        context,
        title: origin != null || visible.isEmpty ? null : (visible.length > 80 ? '${visible.substring(0, 80)}…' : visible),
        header: canReact
            ? ReactionPickRow(
                emojis: ReactionUsage.ordered(AppState.of(context), reactionChoices),
                mine: mine,
                onPick: (emoji) {
                  Navigator.of(context, rootNavigator: true).pop();
                  _react(m, emoji);
                },
                onMore: () {
                  Navigator.of(context, rootNavigator: true).pop();
                  _moreReactions(m);
                },
              )
            : null,
        sections: [primary, tools, moderation],
      );
      return;
    }
    HapticFeedback.mediumImpact();
    showMessagePopover(
      context,
      bubble: at,
      outgoing: m.outgoing,
      reactions: canReact ? ReactionUsage.ordered(AppState.of(context), reactionChoices) : const [],
      mine: mine,
      onReact: (emoji) => _react(m, emoji),
      onMoreReactions: () => _moreReactions(m),
      // The screen effects, where they are switched on (Settings › Effects).
      effects: canReact && AppState.of(context).effects ? ScreenEffect.values : const [],
      onEffect: (effect) => _reactWith(m, effect),
      choices: [...primary, ...tools, ...moderation],
    );
  }

  /// [child], [m]'s bubble, with the bar a computer's mouse brings up at its top corner (GMFB-127;
  /// lib/ui/chat/message_hover_bar.dart): three quick reactions, Reply, and … for the menu a right click opens.
  Widget _hover(Message m, Widget child) {
    final canReact = _canInteract(m);
    final app = canReact ? AppState.of(context) : null;
    return MessageHoverBar(
      enabled: m.kind != 'pending',
      onMore: () => _messageMenu(m),
      quickNow: app == null ? null : () => ReactionUsage.quick(app, reactionChoices),
      onReact: canReact ? (emoji) => _react(m, emoji) : null,
      onMoreReactions: canReact ? () => _moreReactions(m) : null,
      onReply: canReact && _people.isNotEmpty ? () => _startReply(m) : null,
      onEdit: _canEdit(m) && Sms.can('editMessage') ? () => _startEdit(m) : null,
      child: child,
    );
  }

  /// Whether a message here can be reported (GMFB-40): a chat by username, or a group of friends, both on Uplink. Texts
  /// and the other networks have their own ways to report.
  bool get _reportable => _byName || _isGhost;

  /// Who wrote [m], by address: the person of a chat with one, else the address the message carries.
  String _fromOf(Message m) => m.address.isNotEmpty ? m.address : (_people.length == 1 ? _people.first.address : '');

  /// The report sheet for [m], with what was said round it, oldest first.
  void _report(Message m) {
    final shown = _folded.messages.reversed.where((x) => x.kind != 'pending' && x.notice == null).toList();
    final index = shown.indexWhere((x) => x.key == m.key);
    String nameOf(Message x) => x.outgoing ? 'You' : (_senders[x.address]?.label ?? (_people.length == 1 ? _people.first.label : (x.address.isEmpty ? 'They' : x.address)));
    final list = [
      for (final x in shown) ReportedMessage(from: x.outgoing ? (Me.instance.username == null ? 'me' : '@${Me.instance.username}') : _fromOf(x), name: nameOf(x), at: x.date.millisecondsSinceEpoch, text: x.body, mine: x.outgoing),
    ];
    final from = _fromOf(m);
    final username = from.startsWith('@') ? from.substring(1).toLowerCase() : '';
    final buddy = username.isEmpty ? null : Buddies.instance.all.where((b) => b.username.toLowerCase() == username).firstOrNull;
    unawaited(showReportSheet(
      context,
      ReportTarget(
        id: buddy?.id ?? '',
        username: username,
        name: nameOf(m),
        place: 'chat',
        placeName: _name ?? _ghost?.name ?? (_people.length == 1 ? _people.first.label : ''),
        messages: index < 0 ? [ReportedMessage(from: from, name: nameOf(m), at: m.date.millisecondsSinceEpoch, text: m.body, reported: true)] : withContext(list, index),
      ),
    ));
  }

  final _retrying = <String>{};

  Future<void> _retry(Message m, {String? body}) async {
    if (!_retrying.add(m.key)) return;
    try {
      if (_gmGroup != null && m.attachments.isNotEmpty) throw _NotSent(gmGroupUnavailable);
      if (_gmGroup == null && !_isGhost && m.kind == 'mms') {
        // A picture message goes again with its own pictures, read back from Android's store. Sending its words
        // alone, as this did, lost the picture of every picture message that was tried again.
        await Sms.instance.resendMms(m.id, body: body);
      } else {
        // Keep the failed message available if the phone or group refuses the retry.
        await _sendWords(body ?? m.body);
        try {
          await Sms.instance.deleteMessage(m);
        } catch (e) {
          if (mounted) toast(context, 'Sent, but couldn\'t remove the old copy: ${_said(e)}', tone: GlacierToastTone.danger);
        }
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t send: ${_said(e)}', tone: GlacierToastTone.danger);
    } finally {
      _retrying.remove(m.key);
    }
    if (mounted) _load();
  }

  /// What went wrong, as the phone put it, without the wrapping a channel's error comes in.
  static String _said(Object e) => e is PlatformException ? (e.message ?? e.code) : '$e';

  /// Hops into the group's channel, and shows it.
  Future<void> _voice(VoiceChannel c, {bool video = false}) async {
    try {
      await Voice.instance.join(c, video: video);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t join: $e', tone: GlacierToastTone.danger);
      return;
    }
    if (!mounted) return;
    // Left while it was connecting (the call's banner has Leave from the first moment): there is no call to show.
    if (Voice.instance.session?.channel.room != c.room) return;
    final shell = AppShell.maybeOf(context);
    if (shell != null) {
      shell.go('voice');
    } else {
      push(context, (_) => const VoiceScreen());
    }
  }

  /// The friend by username this conversation is with, where they can be called: one person, a friend.
  Buddy? get _callable => callableFriend(_people, group: _group);

  /// The friend by username souls can be sent to from here, and whose souls cards are drawn here (GMFB-39, "Payments
  /// between friends"): one person, a friend, written to by this app itself
  /// (a computer that shows its phone's conversations leaves it to the phone). Where they are here under two ids, the
  /// newest, which is the one the relay knows their username by.
  Buddy? get _soulsFriend {
    if (_group || _people.length != 1 || !FriendDirectory.isUsername(_people.first.address) || !Sms.ownNetwork) return null;
    final name = _people.first.address.substring(1).toLowerCase();
    return Buddies.instance.shownFriends.where((b) => b.state == 'yes' && b.username.toLowerCase() == name).firstOrNull;
  }

  /// What the composer's + offers in a chat with a friend by username ([friend], [_soulsFriend] as the caller read it):
  /// pictures, files where this device can choose any, and souls. Where there are none the composer has no + rather than
  /// an empty sheet.
  List<Choice> _friendChoices(Buddy? friend) {
    final room = _attachments.length < FileCard.mostFiles;
    return [
      // An iPhone or iPad of its own picks from Photos itself (StandaloneCalls `pickImages`); they go as files do.
      if (room && (Sms.can('sendPictures') || (Sms.standalone && PlatformInfo.isIOS))) Choice('Photos', Lucide.image, _attach),
      if (room && mcpImagesEnabled(context)) createImageChoice(context, () => _createImage(McpImageKind.image)),
      if (room && FilePlatform.canPick) Choice('Files', Lucide.file, _attachFiles),
      // No Stardust in the App Store build (lib/store_build.dart), and none sent from an iPhone
      // (lib/stardust/stardust_here.dart). Not to yourself, in Notes to self.
      if (!StoreBuild.on && StardustHere.spends && !_notes) Choice('Send stardust', Lucide.sparkles, _sendSouls, mark: const StardustIcon()),
      // With the Wallet plugin added: coins from the person's own wallet, and their address for a friend to send to.
      if (_walletFriendOf(friend) case final wallet? when !_notes) ...walletChoices(context, wallet),
      if (friend case final buddy? when !_notes && transferPlugin(AppState.of(context)) != null)
        Choice('Drop', Lucide.send, () => openTransfer(context, friend: buddy), hint: 'Send text, photos or files'),
      if (friend case final buddy? when !_notes && vaultPlugin(AppState.of(context)) != null)
        Choice('Share secret', Lucide.lockKeyhole, () => openVault(context, friend: buddy), hint: 'A locked card from Uplink Vault'),
    ];
  }

  /// The composer's + in a chat with a friend by username ([_friendChoices]): for the friend as they are when it is
  /// pressed.
  Future<void> _plusForFriend() => showChoices(context, stagger: true, choices: _friendChoices(_soulsFriend));

  /// The friend the Wallet plugin's pages and cards are for here (lib/ui/wallet/wallet_cards.dart): the one souls can
  /// be sent to ([_soulsFriend]), with the way words are sent into this conversation.
  WalletFriend? get _walletFriend => _walletFriendOf(_soulsFriend);
  WalletFriend? _walletFriendOf(Buddy? b) {
    if (b == null) return null;
    final address = _people.first.address;
    return (
      id: b.id,
      name: b.shown,
      address: address,
      write: (words) async {
        final sent = await Friends.instance.sendText(address, words);
        if (mounted) unawaited(_load());
        return sent;
      },
    );
  }

  /// Opens the wallet's panel (lib/ui/wallet/wallet_panel.dart) with what has gone back and forth in this chat: its
  /// payment and request cards, and which requests a payment answered.
  void _openWallet() {
    final friend = _walletFriend;
    if (friend == null) return;
    final msgs = _messages ?? const <Message>[];
    final payments = <ChatPayment>[];
    final requests = <ChatRequest>[];
    for (var i = 0; i < msgs.length; i++) {
      final m = msgs[i];
      if (m.notice != null || m.attachments.isNotEmpty || !walletCardLike(m.body)) continue;
      final paid = WalletPayment.of(m.body);
      if (paid != null) payments.add((card: paid, mine: m.outgoing));
      final asked = WalletRequest.of(m.body);
      if (asked != null) requests.add((card: asked, mine: m.outgoing, paid: hasWalletPaymentCard(asked, m, msgs.take(i))));
    }
    unawaited(showWalletPanel(context, friend, payments: payments, requests: requests));
  }

  /// [m] as one of the Wallet plugin's cards, where it is one in a chat with a friend ([_walletFriend]); null for every
  /// other message. Asked of its first words before anything else, so a message that is none costs a glance.
  Widget? _walletCard(Message m, List<Message> msgs, int i, {double maxWidth = 320, Widget Function(String words)? line}) {
    if (!walletCardLike(m.body)) return null;
    final friend = _walletFriend;
    return friend == null ? null : walletCardFor(context, m, friend, msgs, i, maxWidth: maxWidth, onLongPress: () => _messageMenu(m), line: line);
  }

  /// Any files, for a friend by username (the hangout's own picker: lib/files/file_platform.dart).
  Future<void> _attachFiles() async {
    final thread = widget.thread;
    final address = _people.singleOrNull?.address;
    if (address == null) return;
    final destination = friendDestination(address);
    try {
      final picked = await FilePlatform.pick();
      if (picked.isEmpty) return;
      _fileCopies.track(picked);
      if (!mounted || thread != widget.thread || _people.singleOrNull?.address != address ||
          friendDestination(address) != destination) {
        if (mounted) toast(context, 'The destination changed. Please try again.', tone: GlacierToastTone.danger);
        await _fileCopies.discard(picked.map((p) => p.path));
        return;
      }
      final room = FileCard.mostFiles - _attachments.length;
      setState(() => _attachments.addAll(picked.take(room).map((p) => p.path)));
      if (picked.length > room) {
        toast(context, 'Up to ${FileCard.mostFiles} files go with one message.');
        await _fileCopies.discard(picked.skip(room).map((p) => p.path).where((path) => !_attachments.contains(path)));
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t add that: $e', tone: GlacierToastTone.danger);
    }
  }

  /// Puts [picks] (paths, or a phone's content addresses) up sealed and sends [address] the card that says where they
  /// are (lib/friends/file_card.dart). Throws with the reason where they did not go.
  Future<void> _sendFilesToFriend(String address, List<String> picks) async {
    // The same way as one person's chats put together send them (lib/friends/friend_files.dart).
    try {
      await sendFilesToFriend(address, picks);
    } on FriendFilesRefused catch (e) {
      throw _NotSent(e.why);
    }
  }

  /// The cards of files read last, by their messages' keys: what each was read from, and null where that is no card
  /// after all. Read again at every build, a card had its small pictures as new ones, so a video's went grey and the
  /// sheets behind an album were bare until each was decoded again. The page's own, gone when it is closed: a card has
  /// its files' keys.
  final _fileCards = <String, ({String body, String by, int at, FileCard? card})>{};
  static const _fileCardsKept = 100;

  /// [m] as a card of files a friend sent, or you sent them ([FileCard]); null for every other message.
  FileCard? _fileCardOf(Message m) {
    if (!_byName || m.notice != null || m.attachments.isNotEmpty || !m.body.trimLeft().startsWith('📎 ')) return null;
    final body = m.body, by = m.outgoing ? 'me' : m.address, at = m.date.millisecondsSinceEpoch;
    var read = _fileCards.remove(m.key);
    if (read == null || read.at != at || read.by != by || read.body != body) read = (body: body, by: by, at: at, card: FileCard.of(body, by: by, at: at));
    _fileCards[m.key] = read;
    if (_fileCards.length > _fileCardsKept) _fileCards.remove(_fileCards.keys.first);
    return read.card;
  }

  /// A card's files as a space's chat draws a message's (lib/ui/spaces/space_chat_files.dart): pictures as pictures, a chip
  /// for each other file, fetched and opened from the space the card names.
  /// The line for a friend's account seen using a new device ([_withDeviceLines]): how many, and, where this
  /// conversation has a safety number, pressed to compare it (the safety number covers the phones' keys, which a copied
  /// device holds too; comparing still shows who is on the other end).
  Widget _deviceLine(Message m, {required bool busy}) {
    final n = int.tryParse(m.body) ?? 1;
    final who = _people.isEmpty ? '' : _people.first.label;
    final said = n == 1 ? '{name}\'s account has a new device'.tf({'name': who}) : '{name}\'s account has {n} new devices'.tf({'name': who, 'n': n});
    final safety = _e2e.safety != null && _e2e.safety!.isNotEmpty && _people.isNotEmpty;
    return _Notice(
      key: ValueKey('device-line-${m.date.millisecondsSinceEpoch}'),
      icon: Lucide.smartphone,
      text: safety ? '$said. ${'Press to compare the safety number'.t}' : said,
      busy: busy,
      onTap: safety ? () => showSafetyNumber(context, _people.first, _e2e, _loadE2e) : null,
    );
  }

  /// The line for a friend who started over with new keys ([_withMoveLines]), pressed to compare the safety number with
  /// the new keys; or, where their old keys were moved twice, to compare each and pick.
  Widget _moveLine(Message m, {required bool busy}) {
    final b = _movedFriend;
    final who = _people.isEmpty ? '' : _people.first.label;
    final contested = m.notice == 'contested';
    return _Notice(
      key: ValueKey('${m.notice}-line-${m.date.millisecondsSinceEpoch}'),
      icon: contested ? Lucide.triangleAlert : Lucide.keyRound,
      text: contested
          ? '{name}\'s old keys were moved twice, to two different new keys. One of them isn\'t {name}. Check with {name} in person which is theirs. Until then nothing is sent to either.'.tf({'name': who})
          : '{name} started over with new keys. Messages now go to the new ones. Compare the safety number to be sure it\'s {name}.'.tf({'name': who}),
      busy: busy,
      onTap: b == null
          ? null
          : contested
              ? (b.state == Buddies.contestedState ? () => showContestedFriend(context, b) : null)
              : () => showFriendSafetyNumber(context, b),
    );
  }

  /// Who wrote [m]; null for you.
  Person? _speakerOf(Message m) => m.outgoing ? null : _senders[m.address] ?? (_people.length == 1 ? _people.first : Person(address: m.address));

  Widget _fileCard(Tokens t, FileCard card, Message m, {required double maxWidth, required Color ground, required Color ink}) {
    return GestureDetector(
      key: ValueKey('file-card-${m.key}'),
      onLongPress: () => _messageMenu(m),
      onSecondaryTap: () => _messageMenu(m),
      child: SpaceChatFiles(
        channel: FileCard.channelOf(card.seed),
        message: HangoutMessage(id: m.key, from: m.outgoing ? 'me' : m.address, name: '', text: '', at: m.date.millisecondsSinceEpoch, files: card.files),
        maxWidth: maxWidth,
        ground: ground,
        ink: ink,
        mine: m.outgoing,
      ),
    );
  }

  /// Opens the page souls are sent from (lib/ui/people/souls_send.dart). The card goes into this conversation as a message
  /// to the friend, by the app's routes, as words written here do.
  Future<void> _sendSouls() async {
    final b = _soulsFriend;
    if (b == null) return;
    // Souls are kept by the box for all of Uplink's relays: a friend who lives on a relay beyond them has no count here
    // to add to.
    if (Buddies.instance.beyond(b)) {
      toast(context, '${b.shown} is on another relay. Stardust can only be sent to friends on yours.');
      return;
    }
    final address = _people.first.address;
    await push<void>(context, (_) => SendSoulsScreen(to: b.id, name: b.shown, wallet: () => Buddies.instance.walletOf(b.id, chain: OwnChain.chain.id), write: (words) => Friends.instance.sendText(address, words)));
    if (mounted) _load();
  }

  /// [m] as a souls card, where it is one in a chat with a friend souls can be sent to ([_soulsFriend]); null for
  /// every other message, which is drawn as its words.
  ({SoulsCard card, Buddy friend})? _soulsCardOf(Message m) {
    if (m.notice != null || m.attachments.isNotEmpty) return null;
    final card = SoulsCard.of(m.body);
    if (card == null) return null;
    final friend = _soulsFriend;
    return friend == null ? null : (card: card, friend: friend);
  }

  /// The souls card the message at [i] of [msgs] (newest first) is. Who sent to whom is who wrote the message, never
  /// what it says: the relay's receipt has to agree with that before the card says souls were sent, and the same
  /// receipt on a message further up makes this one a repeat that says so.
  Widget _soulsCard(({SoulsCard card, Buddy friend}) souls, List<Message> msgs, int i, {double maxWidth = 320, Widget Function(String words)? line}) {
    final m = msgs[i];
    final me = Net.instance.hub?.signer.id ?? '';
    return SoulsSentCard(
      key: ValueKey('souls-${m.key}'),
      card: souls.card,
      mine: m.outgoing,
      name: souls.friend.shown,
      from: m.outgoing ? me : souls.friend.id,
      to: m.outgoing ? souls.friend.id : me,
      repeat: msgs.skip(i + 1).any((o) => SoulsCard.of(o.body)?.id == souls.card.id),
      maxWidth: maxWidth,
      onLongPress: () => _messageMenu(m),
      line: line,
    );
  }

  /// Rings the friend this conversation is with ([_callable]) and goes to the call. Where they couldn't be reached, says
  /// so and leaves the call it had made.
  Future<void> _callFriend({required bool video}) async {
    final b = _callable;
    if (b != null) await callFriend(context, b, video: video);
  }

  /// Rings everyone in the group, and hops into its channel.
  Future<void> _callGroup() async {
    final g = _ghost;
    if (g == null) return;
    final told = await Voice.instance.ring(g);
    if (mounted) toast(context, told == 0 ? 'Nobody could be rung right now. You\'re in the group\'s space for them.' : 'Calling ${g.name}');
    await _voice(VoiceChannel.ofGroup(g.id, g.name));
  }

  /// The face at the top of a conversation with one person, pressed for their profile.
  Widget _headFace(Widget face) => _group || _people.length != 1 ? face : FaceToProfile(address: _people.first.address, child: face);

  /// Opens the conversation's own settings (lib/ui/chat/chat_settings.dart): its people, its background and bubbles, its
  /// encryption, whether it is muted or pinned. From the cog at the top, and from a tap on the name. Reads the
  /// conversation again once they close.
  List<Choice> _chatChoices() {
    final latest = _messages?.firstOrNull;
    final list = ConversationsScreen.live;
    final existing = list?.every.where((c) => c.id == widget.thread).firstOrNull;
    final profile = !_group && _people.length == 1 ? subjectOfAddress(_people.first.address, name: _titleNow) : null;
    final c = existing ?? Conversation(name: _titleNow, id: widget.thread, date: latest?.date ?? DateTime.now(),
        people: _people, snippet: latest?.body ?? '', unread: false, error: false, archived: false);
    return [
      ?ChatSearch.text(context, c, () {}, jump: _showMessage),
      ?jumpToLatest(_scroll),
      if (profile != null) Choice('View profile', Lucide.userRound, () => showProfile(context, profile)),
      if (list != null && existing != null)
        Choice(existing.muted ? 'Unmute' : 'Mute notifications', Lucide.bell, () => list.mute(existing)),
      Choice('Chat settings', Lucide.settings, _openSettings),
    ];
  }

  Future<void> _openSettings() async {
    await push<void>(context, (_) => ChatSettingsScreen(thread: widget.thread, people: _people));
    _e2eChanged();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final background = ChatBackground.of(AppState.of(context), widget.thread);
    final ghost = _ghost;
    final title = widget.earlier ? 'Earlier notes'.t : ghost != null ? ghost.title : (_people.isEmpty ? (_name ?? '') : (_group ? (_name ?? (_gmGroup != null ? 'Group chat' : Conversation.peopleTitle(_people))) : _people.first.label));
    _titleNow = title;
    // A snoozed message's notification opened this conversation: that message, now the messages are here.
    if (_showOnLoad != null && _messages != null) {
      final key = _showOnLoad!;
      _showOnLoad = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showMessage(key);
      });
    }
    final subtitle = _isGhost
        ? (ghost == null ? 'Group' : '${ghost.members.length} ${ghost.members.length == 1 ? 'member' : 'members'}')
        : _gmGroup != null
        ? 'Google Messages group'
        : _group
        ? '${_people.length} people'
        : _e2e.on
            ? (_e2e.isFriend ? (_e2e.verified ? 'Friend · verified' : 'Friend · encrypted') : (_e2e.verified ? 'Encrypted · verified' : 'Encrypted'))
            : (_people.isNotEmpty && _people.first.name != null ? _people.first.address : null);

    // Beside the list the conversation draws no way back (PaneRoot, lib/ui/common/common.dart). On a computer what the
    // phone at the other end does for one is offered (Sms.can); calling is the phone's alone.
    final remote = Sms.remote;
    final groupMenu = t.graphite && _group;
    final label = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('md'), weight: 'semibold')),
      if (subtitle != null)
        Row(mainAxisSize: MainAxisSize.min, children: [
          if (_e2e.on && !_group) ...[AppIcon(Lucide.lock, size: 11, strokeWidth: 2.4, wash: false, color: t.color('app-ink-3')), const SizedBox(width: 3)],
          Flexible(child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3')))),
        ]),
    ]);
    final who = Avatar(people: _people, size: t.lenOf('2.1rem')), friend = _callable;
    // Called from here, they are carried into the call.
    final face = _headFace(friend == null ? who : Leaving(id: Places.friend(friend.id), child: who));
    // What a plugin's widget in the conversation may do: write into the composer.
    // The window is named for the conversation while it is open (lib/ui/shell/window_title.dart).
    return WindowTitle(name: title, child: PluginThread(write: _writeIn, child: GhostPage(
      title: title,
      back: true,
      rule: true,
      titleWidget: groupMenu ? Row(children: [
        face,
        Flexible(child: ChatTitleMenu(
          onOpen: (anchor) => showChoices(context, anchor: anchor, title: title, choices: [
            ..._chatChoices(),
            // The group's membership and invitations live in Chat settings.
            Choice('Members', Lucide.users, _openSettings),
            if (ghost != null && !ghost.gone && Sms.callsHere) ...[
              Choice('Join voice', LucideMore.headphones, () => _voice(VoiceChannel.ofGroup(ghost.id, ghost.name))),
              Choice('Call the group', LucideMore.phoneCall, _callGroup),
            ],
          ]),
          child: label,
        )),
      ]) : GlacierPressable(
        onPressed: _openSettings,
        // One to one, a long press offers Block, as a Telegram or Signal chat's name does (lib/ui/people/blocking.dart).
        onLongPress: () {
          final block = !_group && _people.length == 1 && Sms.can('setBlocked');
          if (!RightClick.pending && block) {
            showPersonBlock(context, BlockTarget.number(_people.first.address, title, thread: widget.thread));
            return;
          }
          showChoices(context, title: title, choices: [
            ..._chatChoices(),
            if (block) Choice('Contact actions', Lucide.userRound, () => showPersonBlock(context, BlockTarget.number(_people.first.address, title, thread: widget.thread))),
          ]);
        },
        builder: (context, state) => Row(children: [
          // The face opens who it is (GMFB-170); the name beside it, the conversation's settings.
          face,
          Expanded(child: chatTitleSurface(t, state, label)),
        ]),
      ),
      actions: [
        ..._plugins.header(context, newest: _messages?.firstOrNull),
        // A phone call needs a number: a friend by username (`@name`, lib/standalone) has none.
        if (!remote && !_group && _people.isNotEmpty && !_people.first.address.startsWith('@'))
          IconTap(icon: Lucide.phone, label: 'Call', onPressed: () => const MethodChannel('ghost_messaging/sms').invokeMethod('dial', {'address': _people.first.address})),
        // A friend by username rung with a voice or a video call, as a phone would (GMFB-28, from the Uplink gap review:
        // "Ring one friend with a voice or video call, the way you would a phone, without making a space first").
        if (_callable != null && Sms.callsHere) ...[
          IconTap(key: const ValueKey('call-friend'), icon: LucideMore.phoneCall, label: 'Voice call', onPressed: () => _callFriend(video: false)),
          IconTap(key: const ValueKey('video-call-friend'), icon: Lucide.video, size: 22, label: 'Video call', onPressed: () => _callFriend(video: true)),
        ],
        // A group of friends' voice and video channel, open to hop in and out of, and calling the whole group into it
        // (lib/voice).
        if (_ghost != null && !_ghost!.gone && Sms.callsHere) ...[
          ListenableBuilder(
            listenable: Voice.instance.shape,
            builder: (context, _) {
              final c = VoiceChannel.ofGroup(_ghost!.id, _ghost!.name);
              final n = Voice.instance.inChannel(c).length;
              return IconTap(icon: LucideMore.headphones, label: n == 0 ? 'Join voice' : 'Join voice, $n in it', onPressed: () => _voice(c));
            },
          ),
          IconTap(icon: LucideMore.phoneCall, label: 'Call the group', onPressed: _callGroup),
        ],
        // A bubble's way into the whole app (GMFB-8: "message bubbles that just sit on the side of the screen").
        if (widget.onExpand != null) IconTap(icon: Lucide.maximize, label: 'Open in Uplink', onPressed: widget.onExpand),
        // Each conversation's own settings: its background, your bubbles in it, its encryption, mute and pin.
        // On a computer too: what a computer
        // can change of a conversation, and what it can only show (lib/ui/chat/chat_settings.dart).
        IconTap(icon: Lucide.settings, label: 'Conversation settings', onPressed: _openSettings),
      ],
      body: Stack(children: [
        if (!background.isNone) Positioned.fill(child: ChatBackgroundLayer(background: background)),
        if (_friendAlone && !isBevelChrome(t)) Positioned.fill(child: BothHere(chat: _typingChat!, person: _people.first)),
        // Dial-Up writes the conversation as a chat room's transcript (lib/ui/chat/message_line.dart); every other look draws
        // its bubbles, untouched.
        Positioned.fill(
          // Bones that were seen fade from over the messages. A chat that is there at once has none to fade.
          child: Arrived(
            waiting: _messages == null && !_firstFrame,
            child: _messages == null
                ? SkeletonChat(label: 'Loading messages…', group: _group || _flatChat, row: _bone, most: _firstFrame ? 1 : 16)
                : (isDialup(context) ? _lines(t, background, title) : _list(t, background)),
          ),
        ),
        Positioned.fill(child: EffectLayer(key: _effects, style: pageText(t, 26, color: t.color('app-ink')))),
        // At the top: the group's call while others are in it (who, and Join), and messages back from a snooze, pinned
        // until shown (GMFB-36).
        PositionedDirectional(
          start: 0,
          end: 0,
          top: 0,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_ghost != null && !_ghost!.gone && Sms.callsHere)
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(3), 0),
                child: SpaceLiveBar(channel: VoiceChannel.ofGroup(_ghost!.id, _ghost!.name), onJoin: () => _voice(VoiceChannel.ofGroup(_ghost!.id, _ghost!.name))),
              ),
            SnoozedReminders(chat: Snoozed.text(widget.thread), onShow: _showMessage),
          ]),
        ),
      ]),
      // Where nothing can be written (a group this phone has left, or one seen from a computer) it says why.
      footer: _closed != null
          ? Padding(
              padding: EdgeInsetsDirectional.fromSTEB(t.space(4), t.space(3), t.space(4), t.space(4) + MediaQuery.paddingOf(context).bottom),
              child: Text(_closed!, textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
            )
          : ListenableBuilder(
              listenable: _text,
              builder: (context, _) {
                // Over the composer, what the plugins put there: replies to choose from, a word about who wrote.
                final newest = _folded.messages.where((m) => !_isLine(m)).firstOrNull;
                final above = _messages == null
                    ? <Widget>[
                        if (_editing == null && _text.text.isEmpty)
                          if (_plugins.pendingReplies(context) case final replies?) Boned(label: null, child: replies),
                      ]
                    : _editing != null ? const <Widget>[]
                    : _plugins.aboveComposer(
                        context,
                        text: _text.text,
                        lastIn: newest != null && !newest.outgoing ? newest.body : null,
                        lastOut: newest != null && newest.outgoing ? newest.body : null,
                        title: title,
                        count: _folded.messages.length,
                        newestFirst: _folded.messages.where((m) => !_isLine(m)),
                      );
                // Written over, the replies go back behind the box and the chat comes down after them; it used to jump. The
                // same column with and without them: a composer moved in and out of one as they came and went was thrown
                // away and made again, and with it a recording's clock and the offer over a link just pasted.
                return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Unfold(
                    key: const ValueKey('thread-above'),
                    child: above.isEmpty ? null : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: above),
                  ),
                  KeyedSubtree(key: const ValueKey('composer'), child: _composer(t)),
                ]);
              },
            ),
    )));
  }

  /// A message still being read: this conversation's own bubble with stand-in words, drawn in bones (lib/ui/common/boned.dart).
  Widget _bone(BuildContext context, StandIn m) {
    final from = Person(address: '', name: m.name);
    return _Bubble(
      message: Message(id: -1 - m.i, kind: 'sms', address: '', body: m.text, date: m.at, outgoing: m.mine, state: 'sent'),
      flat: _flatChat,
      sender: _group && !m.mine && m.first ? m.name : null,
      senderPerson: (_flatChat || _group) && !m.mine ? from : null,
      showFace: _group && !m.mine && m.last,
      group: _group,
      top: m.first,
      bottom: m.last,
      status: m.last ? messageWhen(m.at) : null,
      onLongPress: null,
      thread: widget.thread,
    );
  }

  /// Each message's place by its row's key ([_rowKey]), so a row keeps what it holds (a bubble leaving, words shown)
  /// when a newer message moves it down the list. Kept for as long as the messages are the same list, any change to
  /// them making a new one ([_folded]), and until a message on its way is confirmed ([_settlePending]).
  Map<String, int> _placesOf(List<Message> msgs) {
    if (!identical(msgs, _placedIn)) {
      _placedIn = msgs;
      _places = {for (var i = 0; i < msgs.length; i++) _rowKey(msgs[i]): i};
    }
    return _places;
  }

  List<Message>? _placedIn;
  Map<String, int> _places = const {};

  /// The chat map's marks of [msgs], the same list again while they would say the same, so the map has nothing to
  /// compare: the messages are the ones they were made from, under the same names (whoever writes in a group for the
  /// first time is known by name a moment after their message is read, with no build of its own), and nobody who
  /// writes has been blocked or unblocked, which this screen is not told of and asks once for each at every build.
  /// Someone with no address is called [nameless].
  List<RailMark> _marksOf(List<Message> msgs, {String nameless = ''}) {
    final one = _people.length == 1 ? _people.first.label : null;
    List<RailMark> make(Map<String, bool> blocked) => [
          for (final m in msgs)
            ChatMapData.text(
              m,
              _senders[m.address]?.label ?? one ?? (m.address.isEmpty ? nameless : m.address),
              blocked: m.outgoing ? null : (blocked[m.address] ??= Buddies.instance.isBlockedAddress(m.address)),
            ),
        ];
    final from = (msgs, _senders.length, one, nameless);
    if (from != _markedFrom || _markedBlocked.entries.any((e) => Buddies.instance.isBlockedAddress(e.key) != e.value)) {
      ThreadScreen.debugMarksMade += msgs.length;
      _markedFrom = from;
      _marks = make(_markedBlocked = {});
    }
    assert(listEquals([for (final m in _marks) _markSays(m)], [for (final m in make({..._markedBlocked})) _markSays(m)]), 'the chat map\'s marks are out of date');
    return _marks;
  }

  (List<Message>, int, String?, String)? _markedFrom;
  Map<String, bool> _markedBlocked = const {};
  List<RailMark> _marks = const [];

  /// All that [m] says, for [_marksOf] to check what it kept against.
  static Object _markSays(RailMark m) => (m.id, m.at, m.who, m.mine, m.name, m.text, m.attachment, m.quiet, m.summarize);

  Widget _list(Tokens t, ChatBackground background) {
    final msgs = _folded.messages;
    final busy = background.busy;
    // Newest first, drawn bottom up.
    String? lastOutgoingKey;
    for (final m in msgs) {
      if (m.outgoing && !_isLine(m)) { lastOutgoingKey = m.key; break; }
    }
    // What stands over the oldest message: "Say hello." in an empty conversation, the wait for earlier ones.
    final tail = <Widget>[
      if (msgs.isEmpty)
        Padding(
          padding: EdgeInsets.all(t.space(8)),
          child: Center(child: OnBackground(busy: busy, child: Text('Say hello.', textAlign: TextAlign.center, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))))),
        ),
      // Older ones are read as the reader nears the oldest held: said at the top while they come.
      if (_older)
        SkeletonChat(label: 'Loading earlier messages…', most: 3, shrink: true, group: _group || _flatChat, row: _bone),
    ];
    final places = _placesOf(msgs);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // Drawn bottom up, so what lies after is the older end.
        if (_older && !_readingOlder && n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 900) _readOlder();
        return false;
      },
      child: JumpToLatest(
        controller: _scroll,
        chat: _spot,
        incoming: _incoming,
        // Left of the map's gutter, level with the bubbles' edge: at the list's own edge it stood over the map's foot
        // and took the presses meant for its lowest lines.
        inset: EdgeInsets.only(right: ChatRail.gutterFor(msgs.length, context: context), bottom: t.space(3)),
        // Built a row at a time, as each comes near the screen: every message held was made a widget at every build
        // (120 at first, 300 more a page), with what the plugins find in each one's words
        // (docs/reports/performance-audit.md, finding 3).
        // The chat's map in the gutter at its right (lib/ui/chat/chat_rail.dart).
        child: ChatRail(
          controller: _scroll,
          chat: _spot,
          follow: (id) => followTextChoice(context, widget.thread, msgs.where((m) => m.key == id).firstOrNull),
          marks: _marksOf(msgs),
          photos: () => _photosOf(msgs),
          person: _group || _people.length != 1 ? null : _people.first,
          whole: _older ? () => _readOlder(_stride) : null,
          face: (who, name, mine, size) => Avatar(people: [mine ? const Person(address: '', name: 'You') : (_senders[who] ?? _people.where((p) => p.address == who).firstOrNull ?? (_people.length == 1 ? _people.first : Person(address: who)))], size: size, presence: false),
          // The list that can go straight to a row (lib/ui/chat/chat_rows.dart): the map sends it to a message in one frame,
          // and it keeps someone reading far back where they are when a message comes.
          child: ChatListView.builder(
          onMenu: () => showChoices(context, choices: _chatChoices()),
          controller: _scroll,
          sentAt: msgs.isNotEmpty && msgs.first.outgoing ? msgs.first.date : null,
          reverse: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: ChatRail.listPadding(t, msgs.length),
          chat: _spot,
          idOf: (i) => i < msgs.length ? _rowKey(msgs[i]) : null,
          itemCount: msgs.length + tail.length,
          findChildIndexCallback: (key) => key is ValueKey<String> && key.value.startsWith('row-') ? places[key.value.substring(4)] : null,
          itemBuilder: (context, i) {
            if (i >= msgs.length) return tail[i - msgs.length];
            final parts = _row(t, background, msgs, i, lastOutgoingKey);
            // Bottom up in the list, so the first part made is the lowest on the page.
            final row = SendBubble(
              key: ValueKey('row-${_rowKey(msgs[i])}'),
              newest: i == 0,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: parts.reversed.toList()),
            );
            // A snooze's reminder asked for it: found under this key (scrollToShown).
            return msgs[i].key == _shown ? KeyedSubtree(key: _shownRow, child: row) : row;
          },
        ),
        ),
      ),
    );
  }

  /// The message at [i] of [msgs] (newest first) as its row's parts, the lowest first: what the plugins put under it,
  /// its bubble, the line over the first new one, the day over the day's first.
  List<Widget> _row(Tokens t, ChatBackground background, List<Message> msgs, int i, String? lastOutgoingKey) {
    final busy = background.busy;
    final items = <Widget>[];
      final m = msgs[i];
      final flat = _asLine(m);
      final newer = i > 0 ? msgs[i - 1] : null;
      final older = i < msgs.length - 1 ? msgs[i + 1] : null;
      bool joins(Message? a, Message b) => a != null && _asLine(a) == flat && !_isLine(a) && a.outgoing == b.outgoing && a.address == b.address && a.date.difference(b.date).inMinutes.abs() < 3;
      if (!_notes && m.body.startsWith('🔐 Shared login')) {
        final card = vaultMessage(context, m.body, _soulsFriend, m.outgoing);
        if (card != null) {
          items.add(card);
          if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
          return items;
        }
      }
      // Pictures and files a friend sent, or you sent them (lib/friends/file_card.dart).
      final filed = _fileCardOf(m);
      if (filed != null) {
        final (mineBg, mineInk) = myBubble(t, AppState.of(context), widget.thread);
        items.add(Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(1)),
          child: Align(
            alignment: m.outgoing && !flat ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
            child: _fileCard(t, filed, m, maxWidth: PhotoStack.maxAcross(context), ground: m.outgoing && !flat ? mineBg : theirBubble(t, onBackground: !background.isNone), ink: m.outgoing && !flat ? mineInk : t.color('app-ink')),
          ),
        ));
        if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
        return items;
      }
      // Souls a friend sent, or you sent them: the card, on the side of whoever sent (lib/ui/people/souls_send.dart; GMFB-39).
      final souls = _soulsCardOf(m);
      if (souls != null) {
        items.add(Padding(
          padding: EdgeInsetsDirectional.fromSTEB(flat ? FlatLine.wordsLeft(t) : t.space(3), t.space(1), t.space(3), t.space(1)),
          child: Align(alignment: m.outgoing && !flat ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart, child: _soulsCard(souls, msgs, i, maxWidth: MediaQuery.sizeOf(context).width * 0.8)),
        ));
        if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
        return items;
      }
      // The Wallet plugin's cards (an ask, an address, a payment), on the side of whoever sent
      // (lib/ui/wallet/wallet_cards.dart).
      final coins = _walletCard(m, msgs, i, maxWidth: MediaQuery.sizeOf(context).width * 0.8);
      if (coins != null) {
        items.add(Padding(
          padding: EdgeInsetsDirectional.fromSTEB(flat ? FlatLine.wordsLeft(t) : t.space(3), t.space(1), t.space(3), t.space(1)),
          child: Align(alignment: m.outgoing && !flat ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart, child: coins),
        ));
        if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
        return items;
      }
      if (m.notice == 'moved' || m.notice == 'contested') {
        // A friend who started over with new keys (lib/net/moves.dart): pressed to compare the safety number.
        items.add(_moveLine(m, busy: busy));
        if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
        return items;
      }
      if (m.notice == 'device') {
        // A friend's account using a device not seen before (A2): quiet, and pressed, where there is a safety number
        // with them, it opens to compare.
        items.add(_deviceLine(m, busy: busy));
        if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
        return items;
      }
      if (_isLine(m)) {
        // A text that carried an encryption key, or a chat background: a line saying so, where its letters would
        // have been a bubble.
        final who = m.outgoing ? 'You' : (_senders[m.address]?.label ?? (_people.length == 1 ? _people.first.label : (m.address.isEmpty ? 'They' : m.address)));
        items.add(_Notice(
          // A line about a group of friends itself ("Ann added Dan") is its own words.
          icon: m.notice == 'call' ? LucideMore.phoneCall : (m.notice == 'group' ? Lucide.users : (m.notice == 'key' ? Lucide.keyRound : Lucide.image)),
          text: m.notice == 'group' || m.notice == 'call' ? m.body : (m.notice == 'key' ? (m.outgoing ? 'You sent your encryption key' : '$who sent an encryption key') : '$who changed the chat background'),
          busy: busy,
          onLongPress: () => _messageMenu(m),
        ));
        if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
        return items;
      }
      final firstOfRun = !joins(older, m) || !_sameDay(older!.date, m.date);
      final lastOfRun = !joins(newer, m) || !_sameDay(newer!.date, m.date);
      final failed = m.state == 'failed';
      // Under the bubble (drawn first: the list is drawn bottom up), what the plugins put there: a link's card, things
      // to do with what it says.
      final badge = _tipBadge(m);
      final under = m.state == 'sending' || m.state == 'waiting' ? const <Widget>[] : [?badge, ..._plugins.under(context, m)];
      if (under.isNotEmpty) {
        items.add(Padding(
          padding: EdgeInsetsDirectional.only(start: flat ? FlatLine.wordsLeft(t) : m.outgoing ? t.lenOf('3rem') : t.space(3) + (_group ? t.lenOf('2.1rem') : 0), end: flat || m.outgoing ? t.space(3) : t.lenOf('3rem'), top: t.space(1), bottom: t.space(1)),
          child: Align(
            alignment: m.outgoing && !flat ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
            child: OnBackground(busy: busy, child: Column(crossAxisAlignment: m.outgoing && !flat ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: under)),
          ),
        ));
      }
      final sent = ChatMapData.said(m);
      final facts = _wordsFacts(m, sent);
      final sender = _group && !m.outgoing && firstOfRun ? (_senders[m.address]?.label ?? m.address) : null;
      final senderPerson = flat && !m.outgoing
          ? (_senders[m.address] ?? (_people.length == 1 ? _people.first : Person(address: m.address)))
          : (_group && !m.outgoing ? _senders[m.address] : null);
      final status = _statusText(m, lastOutgoingKey, !flat && lastOfRun);
      final reactions = _folded.reactions[m.key] ?? const <Reaction>[];
      final edited = m.edited ? (_corrected.contains(m.key) ? 'Edited · correction sent' : 'Edited') : null;
      final lit = _shown == m.key, highlighted = _editing?.key == m.key || (lit && Pace.still(context));
      final concealed = !_revealed.contains(m.key);
      final gone = _poofing.contains(m.key);
      final play = _freshKey == m.key && AppState.of(context).effects;
      // Drawn again only where something of its own changed, or anything round the messages ([_around]). All that the
      // bubble, and what stands under it, reads that this page holds is here, by value; what they read through their own
      // context they are drawn again for as ever. What the plugins put under it, and the lines over it, are drawn at each
      // build: much of what they go by nobody tells.
      items.add(DrawnFor(
        key: ValueKey('held-${_rowKey(m)}'),
        of: [
          // A picture or a file whose bytes were not there is asked for again as its row is built (Sms.part).
          if (m.attachments.isNotEmpty) Object(),
          _around, t, m, flat, firstOfRun, lastOfRun, _group, !background.isNone, busy, sender, senderPerson, status, edited, highlighted, lit, concealed, gone,
          // An effect plays as its bubble is first drawn.
          if (sent.bubble != null) play,
          // What nobody tells this page of, asked at each build as the bubble would: what can be done from here, what the
          // plugins show the words as, the colour of your own bubbles (the wallpaper's), the day turning in the time over
          // a run, and the faces.
          _people.isNotEmpty, _canEdit(m) && Sms.can('editMessage'), m.state == 'pending_download' && Sms.can('retryDownload'), failed && _canRetry(m),
          if (facts != null) ShownStore.instance.of(facts, AppStore(AppState.of(context))),
          if (!flat && m.outgoing) myBubble(t, AppState.of(context), widget.thread),
          if (flat && firstOfRun) ...[messageWhen(m.date), if (m.outgoing) Me.instance.pictureSharp],
          if (!m.outgoing && (flat ? firstOfRun : _group && lastOfRun)) _faceNow(senderPerson),
          for (final r in reactions) ...[r.emoji, r.by, _reactorName(r.by)],
        ],
        builder: (_) => Poof(
        key: ValueKey('poof-${_rowKey(m)}'),
        gone: gone,
        side: m.outgoing && !flat ? AxisDirection.right : AxisDirection.left,
        onDone: () => _gone(m),
        // What the plugins show its words as (a translation, lib/plugins/translate.dart): drawn inline.
        child: _hover(m, ShownWords(
        facts: facts,
        builder: (_, shown) => _Bubble(
        message: m,
        sent: sent,
        shown: shown,
        flat: flat,
        sender: sender,
        senderPerson: senderPerson,
        speaker: _speakerOf(m),
        showFace: _group && !m.outgoing && lastOfRun,
        group: _group,
        top: firstOfRun,
        bottom: lastOfRun,
        status: status,
        onLongPress: (at) => _messageMenu(m, at),
        // A picture that could not be brought down: asked for again from here (the phone's to do, not a computer's).
        onRetryDownload: m.state == 'pending_download' && Sms.can('retryDownload')
            ? () async {
                try {
                  await Sms.instance.retryDownload(m);
                } catch (e) {
                  if (mounted) toast(context, 'Couldn\'t try again: $e', tone: GlacierToastTone.danger);
                }
                _load();
              }
            : null,
        onTapFailed: failed && _canRetry(m) ? () => _retry(m) : null,
        reactions: reactions,
        reactorName: _reactorName,
        onReact: flat && _canInteract(m) ? (emoji) => _react(m, emoji) : null,
        onAddReaction: flat && _canInteract(m) ? () => _moreReactions(m) : null,
        onReactionsTap: () => _showReactions(_folded.reactions[m.key] ?? const []),
        edited: edited,
        onEditedTap: m.edited ? () => _showOriginal(m) : null,
        highlighted: highlighted,
        lit: lit,
        playEntrance: play,
        concealed: concealed,
        onReveal: () => setState(() => _revealed.add(m.key)),
        onBackground: !background.isNone,
        busy: busy,
        thread: widget.thread,
      ))))));
      if (_group && m.key == _firstNewKey) items.add(Padding(key: const ValueKey('new-messages'), padding: EdgeInsets.symmetric(horizontal: t.space(3)), child: NewMessagesDivider(mark: m.key)));
      if (older == null || !_sameDay(older.date, m.date)) items.add(_dayOver(msgs, i, busy: busy));
    return items;
  }

  /// The photos along the conversation, by their message's place in [msgs].
  Map<int, Future<Uint8List?> Function()> _photosOf(List<Message> msgs) {
    final photos = <int, Future<Uint8List?> Function()>{};
    for (final (i, m) in msgs.indexed) {
      final part = m.attachments.where((a) => a.isImage && !a.isSticker).firstOrNull;
      if (part != null) {
        photos[i] = () => Sms.instance.part(part.id);
      } else if (_fileCardOf(m)?.files.where((f) => f.thumb != null).firstOrNull case final file?) {
        photos[i] = () async => file.thumb;
      }
    }
    return photos;
  }

  /// The day over its first message, at [i]: a chapter where there was a conversation in it, in the colour of whoever it
  /// is with.
  Widget _dayOver(List<Message> msgs, int i, {required bool busy}) {
    final quiet = _DayHeading(date: msgs[i].date, busy: busy);
    // Over a picture its words stand on a pill; and the oldest day held may go on in what is not read yet.
    if (busy || (_older && i == msgs.length - 1)) return quiet;
    final talk = DayTalk.of(i, (k) => msgs[k].date.millisecondsSinceEpoch, quiet: (k) => _isLine(msgs[k]));
    if (_group || _people.length != 1) return DayOver(chat: _spot, talk: talk, quiet: quiet);
    return LitByPerson(person: _people.first, builder: (context, light) {
      final t = context.tokens;
      return DayOver(chat: _spot, talk: talk, quiet: quiet, color: light.heard(t.color('app-paper'), t.color('app-accent')));
    });
  }

  /// What [p]'s face is now that this page is not told of: a friend's picture, whose profile a press on it opens, and
  /// the dot of how they are. The face hears of that itself, but not that a network was signed out of, or that a friend
  /// is on another relay now ([Presence.of]).
  static Object? _faceNow(Person? p) {
    if (p == null) return null;
    final photo = p.photo ?? '', who = subjectOfAddress(p.address), here = Presence.of(p.address);
    return (
      photo.startsWith(FriendDirectory.photoPrefix) ? Buddies.instance.byId(photo.substring(FriendDirectory.photoPrefix.length))?.picture : null,
      who?.network, who?.id, who?.username, who?.name, here?.network, here?.online, here?.busy, here?.away,
    );
  }

  /// [_list] as Dial-Up writes it: one transcript in a white well, each message a line, "Name: words", no faces and no
  /// bubbles. The room's own speaker says where
  /// it starts, that it is sealed, what a key or a background was, and where the day turns. What a message does (held
  /// down, tapped to try again, its reactions, its pictures and cards) is as it is in a bubble.
  Widget _lines(Tokens t, ChatBackground background, String title) => Transcript(
        overBackground: !background.isNone,
        // What is written in the well is written in the well's own tokens, which a look may set apart from its pages'
        // (Runestone's parchment, `.parchment` in assets/css/app.css): its colours are read inside it, not out here.
        child: Builder(builder: (well) => _linesIn(well.tokens, title)),
      );

  /// [_lines]' well, from the inside: every line of the conversation, newest at the foot.
  Widget _linesIn(Tokens t, String title) {
    final c = DialupColors.of(t);
    final msgs = _folded.messages;
    // A day heading belongs to its message, so the map always addresses
    // exactly one row per message across the transcript.
    Widget dayOver(Message m, Message? older, Widget row) {
      if (older != null && _sameDay(older.date, m.date)) return row;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [HostLine.day(m.date), row]);
    }
    final mediaWidth = math.min(MediaQuery.sizeOf(context).width * 0.7, 320.0);
    String? lastOutgoingKey;
    for (final m in msgs) {
      if (m.outgoing && !_isLine(m)) { lastOutgoingKey = m.key; break; }
    }
    String nameOf(Message m) => m.outgoing ? 'You' : (_senders[m.address]?.label ?? (_people.length == 1 ? _people.first.label : (m.address.isEmpty ? 'They' : m.address)));
    // One message as its row, made as it comes near the screen, as [_list]'s are: every message held was made its
    // line's widgets at every build (120 at first, 300 more a page).
    Widget lineAt(int i) {
      ThreadScreen.debugLinesMade++;
      final m = msgs[i];
      final newer = i > 0 ? msgs[i - 1] : null;
      final older = i < msgs.length - 1 ? msgs[i + 1] : null;
      if (!_notes && m.body.startsWith('🔐 Shared login')) {
        final card = vaultMessage(context, m.body, _soulsFriend, m.outgoing);
        if (card != null) return dayOver(m, older, card);
      }
      // Pictures and files to or from a friend (lib/friends/file_card.dart), under the name of whoever sent them.
      final filed = _fileCardOf(m);
      if (filed != null) {
        return dayOver(m, older, Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 8, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('${nameOf(m)}:', style: pageText(t, t.fontSize('sm'), weight: 'bold', color: m.outgoing ? c.nameMine : c.nameTheirs)),
            _fileCard(t, filed, m, maxWidth: PhotoStack.maxAcross(context), ground: c.chrome, ink: c.onChrome),
          ]),
        ));
      }
      // Souls sent, as the room's speaker says it (lib/ui/people/souls_send.dart; GMFB-39).
      final souls = _soulsCardOf(m);
      if (souls != null) {
        return dayOver(m, older, _soulsCard(souls, msgs, i, line: (words) => HostLine(words, onLongPress: () => _messageMenu(m))));
      }
      // The Wallet plugin's cards, as the room's speaker says them (lib/ui/wallet/wallet_cards.dart).
      final coins = _walletCard(m, msgs, i, line: (words) => HostLine(words, onLongPress: () => _messageMenu(m)));
      if (coins != null) return dayOver(m, older, coins);
      if (_isLine(m)) {
        final who = nameOf(m);
        return dayOver(m, older, HostLine(
          m.notice == 'group' || m.notice == 'call' ? m.body : (m.notice == 'key' ? (m.outgoing ? 'You sent your encryption key.' : '$who sent an encryption key.') : '$who changed the chat background.'),
          onLongPress: () => _messageMenu(m),
        ));
      }
      final failed = m.state == 'failed';
      // A time only where a run from one person ends, as under bubbles; most of the era's rooms showed none at all.
      final lastOfRun = newer == null || _isLine(newer) || newer.outgoing != m.outgoing || newer.address != m.address || newer.date.difference(m.date).inMinutes.abs() >= 3 || !_sameDay(newer.date, m.date);
      final sent = ChatMapData.said(m);
      final unopened = m.notice == 'undecryptable';
      final photos = _phonePhotos(m);
      final media = <Widget>[
        for (final a in m.attachments)
          if (a.isSticker)
            // At most 96px in a transcript (the design), on the page with nothing round it.
            _Sticker(id: a.id, side: math.min(96, mediaWidth))
          else if (a.isImage) ...[
            if (a == photos.first)
              _phoneStack(m, photos, ground: c.chrome, ink: c.onChrome, title: nameOf(m), onRetry: failed && _canRetry(m) ? () => _retry(m) : null),
          ]
          else if (a.isVideo)
            VideoBubble(video: a, radius: BorderRadius.zero, maxWidth: mediaWidth, ground: c.chrome, ink: c.onChrome, received: !m.outgoing, title: nameOf(m))
          else if (a.isAudio)
            VoiceBubble(part: a.id, attachment: a, speaker: _speakerOf(m), ground: c.chrome, ink: c.onChrome, radius: BorderRadius.zero, rim: Border.all(color: c.shadow), playable: true)
          else
            TextAttachmentPill(attachment: a, ground: c.chrome, ink: c.onChrome),
        if (m.state == 'downloading' || m.state == 'pending_download')
          _Undelivered(
            downloading: m.state == 'downloading',
            maxWidth: mediaWidth,
            ground: c.chrome,
            ink: c.onChrome,
            onRetry: m.state == 'pending_download' && Sms.can('retryDownload')
                ? () async {
                    try {
                      await Sms.instance.retryDownload(m);
                    } catch (e) {
                      if (mounted) toast(context, 'Couldn\'t try again: $e', tone: GlacierToastTone.danger);
                    }
                    _load();
                  }
                : null,
          ),
      ];
      final reactions = _folded.reactions[m.key] ?? const <Reaction>[];
      return dayOver(m, older, Poof(
        key: ValueKey('poof-${_rowKey(m)}'),
        gone: _poofing.contains(m.key),
        side: m.outgoing ? AxisDirection.right : AxisDirection.left,
        onDone: () => _gone(m),
        child: ShownWords(
          facts: _wordsFacts(m, sent),
          builder: (_, shown) => MessageLine(
          name: nameOf(m),
          // Yours in your colour, the other person's in theirs; in a group each keeps one of six, picked by their address.
          nameColor: m.outgoing ? c.nameMine : (_group ? c.nameFor(m.address) : c.nameTheirs),
          mine: m.outgoing,
          body: unopened ? 'Encrypted message that can\'t be opened on this phone' : (shown?.bubble ?? sent.text),
          translation: shown,
          italic: unopened,
          concealed: sent.bubble == BubbleEffect.invisibleInk && !_revealed.contains(m.key),
          onReveal: () => setState(() => _revealed.add(m.key)),
          media: media,
          under: m.state == 'sending' || m.state == 'waiting' ? const <Widget>[] : [?_tipBadge(m), ..._plugins.under(context, m)],
          status: _statusText(m, lastOutgoingKey, lastOfRun),
          faded: m.state == 'sending',
          failed: failed,
          onTapFailed: failed && _canRetry(m) ? () => _retry(m) : null,
          reactions: [for (final r in reactions) r.emoji],
          onReactionsTap: () => _showReactions(reactions),
          edited: m.edited ? (_corrected.contains(m.key) ? 'Edited · correction sent' : 'Edited') : null,
          onEditedTap: m.edited ? () => _showOriginal(m) : null,
          highlighted: _editing?.key == m.key || _shown == m.key,
          onLongPress: (at) => _messageMenu(m, at),
        )),
      ));
    }
    final tail = <Widget>[
      if (_older)
        SkeletonChat(label: 'Loading earlier messages…', most: 3, shrink: true, group: _group || _flatChat, row: _bone)
      else ...[
        // The top of the conversation, where the era's room said who you had walked in on.
        if (_e2e.on) const HostLine('Messages here are sealed end to end.'),
        HostLine('*** You are in "$title". ***'),
      ],
    ];
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (_older && !_readingOlder && n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 900) _readOlder();
        return false;
      },
      // The arrow inside the well, at its corner: a raised square button, as the room's own are.
      child: JumpToLatest(
        controller: _scroll,
        chat: _spot,
        incoming: _incoming,
        inset: EdgeInsets.only(right: ChatRail.gutterFor(msgs.length, context: context, small: 8), bottom: 8),
        child: ChatRail.timeline(
          controller: _scroll, chat: _spot,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          marks: _marksOf(msgs, nameless: 'They'),
          itemCount: msgs.length + tail.length,
          itemBuilder: (_, i) => i >= msgs.length
              ? tail[i - msgs.length]
              : msgs[i].key == _shown
                  ? KeyedSubtree(key: _shownRow, child: lineAt(i))
                  : lineAt(i),
        ),
      ),
    );
  }


  /// Drawn as a line in the conversation, not a bubble: a text that carried a key or a chat background.
  static bool _isLine(Message m) => ChatMapData.isNotice(m);

  static const _evenLeading = TextHeightBehavior(leadingDistribution: TextLeadingDistribution.even);

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  /// A picture message says why, where the phone was told; trying again is
  /// a tap, where it can be tried from here ([_canRetry]).
  String _notSent(Message m) {
    final said = m.why == null || m.why!.isEmpty ? 'Not sent' : 'Not sent: ${m.why}';
    return _canRetry(m) ? '$said. Tap to try again.' : said;
  }

  /// Whether [m], which did not go, can be sent again from here: always on the phone; on a computer where the phone
  /// it is paired with does that for one (a picture message goes again whole, a text is deleted and sent anew).
  static bool _canRetry(Message m) => Sms.can(m.kind == 'mms' ? 'resendMms' : 'deleteMessage');

  /// Sending uses the usual end-of-run timestamp so consecutive sends keep their height.
  String? _statusText(Message m, String? lastOutgoingKey, bool showTime) {
    if (m.outgoing) {
      if (m.state == 'waiting') return 'Waiting for your phone';
      if (m.state == 'failed') return _notSent(m);
      if (m.key == lastOutgoingKey) {
        // The ticks beside the time say sent and delivered. Read is told from delivered by their colour alone, so it is
        // in words too, and Dial-Up draws no ticks.
        if (m.state == 'sending' || (m.state != 'read' && !isDialup(context))) return messageWhen(m.date);
        return '${_ticksWord(m.state)} · ${messageWhen(m.date)}';
      }
    }
    return showTime ? messageWhen(m.date) : null;
  }

  bool _restoringDraft = false;

  Widget _composer(Tokens t) {
    final editing = _editing != null;
    // The field's own tokens for what is typed in it (lib/ui/chat/composer_box.dart): a look may write on another ground there.
    final typed = composerTokens(t);
    final composerText = composerTextStyle(t);
    final line = composerLine(context);
    final composerStrut = StrutStyle.fromTextStyle(composerText, forceStrutHeight: true, leadingDistribution: TextLeadingDistribution.even);
    final canSend = editing ? _text.text.trim().isNotEmpty : (_text.text.trim().isNotEmpty || _attachments.isNotEmpty) && !_sending;
    final isMms = !_isGhost && _gmGroup == null && (_group || _attachments.isNotEmpty);
    // A sealed text goes as `ghost:e1:` and base64 of its bytes with 28 more (E2eCrypto.seal): longer than what was
    // typed, and plain letters whatever was typed.
    final sealed = _e2e.on && !isMms;
    final len = sealed ? 9 + ((28 + utf8.encode(_text.text.trim()).length) * 4 / 3).ceil() : _text.text.length;
    // An SMS is 160 GSM characters (70 with an emoji or other Unicode), and 153 / 67 a part once it is split.
    final unicode = !sealed && _text.text.runes.any((r) => r > 0x7F);
    final enterSends = AppState.of(context).enterSends;
    final per = unicode ? 67 : 153;
    final single = unicode ? 70 : 160;
    final parts = len <= single ? 1 : (len / per).ceil();
    return _FootGround(
      child: Padding(
        padding: composerFootPadding(t),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if ((_isGhost || _e2e.on) && _typingChat != null)
            SyncedDraft(chat: _typingChat!, controller: _text, editing: () => _editing != null,
              restore: _restoreDraft),
          // Both phones have Uplink and nothing has been exchanged: encryption is offered, until it is
          // turned on or the banner is dismissed.
          // They asked to be friends: said here until it is answered.
          if (!Sms.paired && !_group && _people.isNotEmpty && _e2e.on && _e2e.friend == 'invited')
            _E2eBar(
              icon: Lucide.userPlus,
              text: '${_people.first.label} wants to add you as a friend. Friends chat over the internet, encrypted, not by text.',
              action: 'Accept',
              onAction: () => _answerFriend(true),
              onDismiss: () => _answerFriend(false),
            ),
          // Both have Uplink and nothing has been said about being friends: offered where a relay server
          // answers, until it is asked or put away. It stands in for the offer of encryption below, which adding a
          // friend turns on.
          if (_offersFriend(context))
            _E2eBar(
              icon: Lucide.userPlus,
              text: '${_people.first.label} has Uplink too. Friends chat over the internet, encrypted, not by text.',
              action: 'Add friend',
              onAction: _addFriend,
              onDismiss: () => AppState.of(context).setFlag('friend_banner_${widget.thread}', false),
            ),
          if (_e2e.friend == 'want' || _e2e.friend == 'asked')
            _E2eBar(
              icon: Lucide.userCheck,
              text: 'Friend request sent. Waiting for ${_people.isEmpty ? 'them' : _people.first.label} to accept.',
            ),
          if (!_offersFriend(context) && Sms.can('e2eOffer') && !_group && _people.isNotEmpty && _e2e.offerable && AppState.of(context).flag('e2e_banner_${widget.thread}'))
            _E2eBar(
              text: '${_people.first.label} has Uplink too. Encrypt this conversation for better security?',
              action: 'Turn on',
              onAction: _e2eStart,
              onPress: () => showEncryptionChoices(context, _people.first, _e2e, _e2eChanged),
              onDismiss: () => AppState.of(context).setFlag('e2e_banner_${widget.thread}', false),
            ),
          // Encryption is on and their texts are coming without it: said here, with Turn
          // off beside it. Put away, it comes back with their next plain text; it goes by itself when one comes sealed.
          // Where encryption cannot be turned off from here (a computer whose phone has an older app) it is said and
          // not offered.
          if (!_group && _people.isNotEmpty && _e2e.plainWarning)
            _E2eBar(
              warning: true,
              text: '${_people.first.label}\'s ${_e2e.plain == 1 ? 'last text' : 'last ${_e2e.plain} texts'} came without encryption. '
                  'They may have turned it off or changed phones, and then can\'t read what you send.${Sms.can('e2eOff') ? '' : ' Turn it off from the phone.'}',
              action: Sms.can('e2eOff') ? 'Turn off' : null,
              onAction: _e2eStop,
              onPress: Sms.can('e2eOff') ? () => showEncryptionChoices(context, _people.first, _e2e, _e2eChanged) : null,
              onDismiss: Sms.can('e2ePlainSeen') ? () => Sms.instance.e2ePlainSeen(_people.first.address).then((_) => _e2eChanged()).catchError((_) {}) : null,
            ),
          if (Sms.can('e2eOffer') && !_group && _people.isNotEmpty && (_e2e.state == 'pending' || (_e2e.state == 'offered' && _e2e.friend.isEmpty)))
            _E2eBar(
              text: switch (_e2e.state) {
                'pending' => _e2e.changed ? '${_people.first.label} sent a NEW encryption key' : '${_people.first.label} wants to encrypt this conversation',
                _ => 'Waiting for ${_people.first.label} to accept encryption',
              },
              // A new key is looked at before it is taken: the sheet says why.
              action: _e2e.state != 'pending' ? null : (_e2e.changed ? 'Review' : 'Turn on'),
              onAction: _e2e.changed ? () => showEncryptionChoices(context, _people.first, _e2e, _e2eChanged) : _e2eAccept,
              onPress: () => showEncryptionChoices(context, _people.first, _e2e, _e2eChanged),
            ),
          // What would stop a picture message going from this phone, said before it is tried.
          if (isMms && !editing && _mms?.obstacle != null)
            Padding(
              padding: EdgeInsetsDirectional.only(start: t.space(3), end: t.space(3), bottom: t.space(2)),
              child: Text('${_mms!.obstacle}.', style: pageText(t, t.fontSize('xs'), color: t.danger)),
            ),
          // Not to a friend by username, whose pictures go sealed as files do (lib/friends/file_card.dart).
          if (_e2e.on && !_byName && _attachments.isNotEmpty)
            Padding(
              padding: EdgeInsetsDirectional.only(start: t.space(3), end: t.space(3), bottom: t.space(2)),
              child: Text('Pictures aren\'t encrypted. This goes as an ordinary picture message.', style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
            ),
          Unfold(child: editing || _attachments.isEmpty ? null : Padding(
              padding: EdgeInsetsDirectional.only(start: t.space(2), bottom: t.space(2)),
              child: SizedBox(
                height: 72,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final (i, a) in _attachments.indexed)
                    MotionCue(delay: 24 * i, ms: 160, child: draftAttachment(context, a, () => _removeAttachment(a), Padding(
                        padding: EdgeInsetsDirectional.only(end: t.space(2)),
                        child: Stack(children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(t.radius('md')),
                            child: SizedBox.square(dimension: 72, child: _draftPreview(a, t)),
                          ),
                          PositionedDirectional(
                            end: 2,
                            top: 2,
                            child: GlacierPressable(
                              onPressed: () => _removeAttachment(a),
                              semanticLabel: FileKind.of(_draftName(a)) == FileKind.video ? 'Remove video'.t : 'Remove picture'.t,
                              builder: (context, state) => Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(shape: BoxShape.circle, color: Color(state.pressed ? 0xE6000000 : 0xB3000000)),
                                alignment: Alignment.center,
                                child: const AppIcon(Lucide.x, size: 14, color: Color(0xFFFFFFFF), wash: false),
                              ),
                            ),
                          ),
                        ]),
                      ))),
                ]),
              ),
            )),
          // Out from behind the box, and back the way it came.
          Unfold(child: _replying != null && !editing ? draftBar(context, cancel: _stopReplying, jump: () => _showMessage(_replying!.key), child: Padding(
                key: const ValueKey('thread-replying'),
                padding: EdgeInsetsDirectional.only(start: t.space(3), bottom: t.space(1)),
                child: Row(children: [
                  AppIcon(LucideMore.reply, size: 14, color: t.color('app-accent')),
                  SizedBox(width: t.space(2)),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text('Replying to ${_writerOf(_replying!)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent'))),
                      Text(dmReplyQuote(sentWith(_replying!.body).text), maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: t.color('app-ink-3'))),
                    ]),
                  ),
                  IconTap(key: const ValueKey('thread-replying-stop'), icon: Lucide.x, label: 'Stop replying', size: 16, onPressed: _stopReplying),
                ]),
              )) : editing ? draftBar(context, editing: true, cancel: _cancelEdit, jump: () => _showMessage(_editing!.key), child: Padding(
              padding: EdgeInsetsDirectional.only(start: t.space(3), bottom: t.space(1)),
              child: Row(children: [
                AppIcon(Lucide.pencil, size: 14, color: t.color('app-ink-2')),
                SizedBox(width: t.space(2)),
                Expanded(
                  child: Text(
                    _editing!.state == 'failed' ? 'Edit, then send again' : 'Editing message',
                    style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink-2')),
                  ),
                ),
                IconTap(icon: Lucide.x, label: 'Stop editing', size: 16, onPressed: _cancelEdit),
              ]),
            )) : null),
          VoiceRoom(recorder: _recordingLimit == null ? null : VoiceRecorder(
              limit: _recordingLimit!,
              onDiscard: _discardVoice,
              onSend: _sendVoice,
              note: _e2e.on ? 'Voice messages aren\'t encrypted. This goes as an ordinary message.' : null,
            ), child:
          // The field, with everything in its box: empty, Add an attachment at its start and the
          // stickers and microphone at its end; once there are words they have the whole width and the buttons slide
          // into a row under them, Send at its end. The words' field keeps its place in the tree whichever way it is
          // laid out, so the keyboard stays up as it changes.
          Builder(builder: (context) {
            final typing = _text.text.isNotEmpty || editing;
            // An iPhone or a computer of its own sends no texts (unless a phone is linked for them, Sms.texts): a conversation not (or no longer) sealed there is a
            // plain "Message", never "Text message".
            final hint = _gmGroup != null || _isGhost || (!Sms.texts && !sealed) ? 'Message' : isMms ? 'Picture message' : (sealed ? 'Encrypted message' : 'Text message');
            // Notification replies are text only. Only the phone's paired web connection accepts group files.
            final group = _gmGroup;
            final canAttach = group == null || (!Sms.remote && group.isNotEmpty && !group.startsWith('gm:'));
            final picker = canAttach && Sms.can('sendPictures') && !_isGhost && !_byName && !editing && _attachments.length < 5;
            // Read once for all the buttons, which are made again at every letter: a pass over the friends each time.
            final friend = _soulsFriend;
            final more = !editing && (friend != null || (_notes && Sms.ownNetwork)) && _friendChoices(friend).isNotEmpty;
            final create = picker && _canCreate && mcpImagesEnabled(context);
            final attach = create ? _pictureMenu : picker ? _attach : more ? _plusForFriend : null;
            Future<void> emoji() async {
              await showEmojiPicker(context, onPick: (e) => insertEmoji(_text, e));
              if (mounted) _focus.requestFocus();
            }
            final field = Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (e) => _fieldDown = e.position,
                      onPointerUp: (e) {
                        final down = _fieldDown;
                        _fieldDown = null;
                        if (down != null && (e.position - down).distance < 18) _field.currentState?.requestKeyboard();
                      },
                      child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: line.height),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                        padding: EdgeInsets.symmetric(vertical: line.pad),
                      child: Stack(children: [
                        if (_text.text.isEmpty)
                          composerHint(IgnorePointer(child: Text(hint, style: composerText.copyWith(color: typed.color('app-ink-3')), strutStyle: composerStrut, textHeightBehavior: _evenLeading))),
                        // On a computer the paste keys bring in a picture on the clipboard first, then words as ever
                        // (on the Mac
                        // the window catches ⌘V ahead of its Edit menu: lib/ui/chat/paste_images.dart).
                        // Named and pressed into in a browser's tree for screen readers (composerSemantics).
                        composerSemantics(
                          hint: hint,
                          onPress: () {
                            _focus.requestFocus();
                            _field.currentState?.requestKeyboard();
                          },
                          child: PasteImages(
                          focusNode: _focus,
                          enabled: Sms.remote && !editing && _attachments.length < 5 && (picker || more && FilePlatform.canPick),
                          onImage: (path) => setState(() => _attachments.add(path)),
                          child: ComposerNewLine(
                            controller: _text,
                            child: TextSelectGestures(editableKey: _field, child: EditableText(
                          inputFormatters: ComposerEffects.formatters(context, _field),
                          key: _field,
                          // Its words chosen by mouse as in any field (GMFB-99): the gestures round it take the pointer.
                          rendererIgnoresPointer: true,
                          controller: _text,
                          focusNode: _focus,
                          style: composerText,
                          strutStyle: composerStrut,
                          textHeightBehavior: _evenLeading,
                          cursorColor: typed.color('app-ink'),
                          backgroundCursorColor: typed.color('app-ink-3'),
                          selectionColor: typed.textSelection,
                          minLines: 1,
                          maxLines: 6,
                          // Settings › Messages › Enter sends: the keyboard's Enter is Send, and the words still wrap.
                          keyboardType: enterSends ? TextInputType.text : TextInputType.multiline,
                          textInputAction: enterSends ? TextInputAction.send : TextInputAction.newline,
                          onSubmitted: enterSends ? (_) => editing ? _saveEdit() : _send() : null,
                          // Sending leaves the keyboard up for the next one.
                          onEditingComplete: enterSends ? () {} : null,
                          textCapitalization: TextCapitalization.sentences,
                          undoController: _undo,
                          selectionControls: GlacierTextSelectionControls(color: t.color('app-accent')),
                          contextMenuBuilder: (_, state) => composerMenu(state, _undo, emoji: emoji, attach: attach),
                        )),
                          ),
                        ),
                        ),
                      ]),
                    ),
                      ),
                    ));
            // The same buttons in the same places as every other conversation (lib/ui/chat/composer_box.dart), each greyed out
            // where this one can't do it.
            final reach = _gmGroup == null && !_isGhost && !_byName && !editing && _people.isNotEmpty;
            final buttons = composerButtons(
              t,
              hasSomething: _text.text.isNotEmpty || _attachments.isNotEmpty || editing,
              // To a friend by username, where pictures can't go yet, the + offers what can: Send souls (GMFB-39).
              onAttach: attach,
              attachmentMenu: create || (!picker && more),
              onSticker: Sms.can('sendSticker') && reach && !_sending && _attachments.isEmpty ? _sticker : null,
              onRecord: Sms.can('sendVoice') && Sms.canRecordVoice && reach && !_sending && _attachments.isEmpty ? _record : null,
              onSend: canSend ? _send : null,
              emoji: Sms.remote,
              // The app's own picker (lib/ui/chat/emoji_picker.dart), into the box where the cursor is.
              onEmoji: emoji,
              send: editing ? IconTap(key: const ValueKey('composer-send'), icon: Lucide.check, label: 'Save edit', filled: true, size: 16, box: composerButtonSize(t), onPressed: canSend ? _saveEdit : null) : null,
              onSendMenu: editing || _replying != null || _attachments.isNotEmpty || _scheduleTarget == null || _text.text.trim().isEmpty ? null : _sendMenu,
              // To friends on Uplink alone: another phone would show the note it goes with.
              loud: (_byName || _isGhost) && !_notes && _attachments.isEmpty && _text.text.trim().isNotEmpty ? (() => _text.text.trim(), (e) => _send(loud: e)) : null,
              // The Wallet plugin's wallet, in a chat with a friend: its panel of balances, Send and Request.
              onVault: !editing && !_notes && !_sending && _scheduleTarget != null &&
                  (_isGhost || !_byName || friend != null) && vaultPlugin(AppState.of(context)) != null ? _shareVault : null,
              extra: [
                if (friend case final buddy? when !editing && !_notes && transferPlugin(AppState.of(context), location: true) != null)
                  IconTap(key: const ValueKey('composer-share-location'), icon: Lucide.mapPin, label: 'Share Location', size: 19, box: composerButtonSize(t), color: t.color('app-ink-2'), onPressed: () => openTransfer(context, friend: buddy, pin: true)),
                if (!editing && friend != null && walletOn(context))
                  IconTap(key: const ValueKey('composer-wallet'), icon: LucideMore.wallet, label: 'Wallet', size: 19, box: composerButtonSize(t), color: t.color('app-ink-2'), onPressed: _openWallet),
              ],
            );
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              EmojiSuggestions(suggester: _shortcodes),
              // Who is typing here (lib/chat/typing.dart): a friend, or members of a group of friends.
              if (_typingChat case final chat? when !editing) TypingLine(chat: chat, nameOf: _typistName),
              if (!editing) ScheduledStrip(to: _scheduleTarget),
              LoudGround(child: ComposerBox(draft: (_text, _focus), asksFeedback: true, field: field, typing: typing, plus: buttons.plus, ends: buttons.ends, below: buttons.below)),
            ]);
          })),
          if (!isMms && !editing && parts > 1)
            Padding(
              padding: EdgeInsetsDirectional.only(top: t.space(1), end: t.space(3)),
              child: Text(sealed ? '$parts texts once encrypted' : '$len · $parts texts', textAlign: TextAlign.end, style: pageText(t, t.fontSize('xs'), color: t.color('app-ink-3'))),
            ),
        ]),
      ),
    );
  }


}

/// Over the composer while encryption waits on someone: their key is here and wants a yes, or yours went and theirs
/// has not come. A press anywhere opens what can be done about it, where there is anything.
class _E2eBar extends StatelessWidget {
  const _E2eBar({required this.text, this.onPress, this.action, this.onAction, this.onDismiss, this.warning = false, this.icon});
  final String text;

  /// The mark at its start, where it is not the lock: a friend's.
  final LucideIcon? icon;

  /// Something is wrong, not waiting: a warning's mark in place of the lock.
  final bool warning;

  /// Null where there is nothing to open: the strip does not light up.
  final VoidCallback? onPress;
  final String? action;
  final VoidCallback? onAction;

  /// An offer can be put away: a small cross at its end.
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget strip({bool pressed = false}) => Container(
      padding: EdgeInsetsDirectional.fromSTEB(t.space(3), t.space(2), t.space(2), t.space(2)),
      decoration: BoxDecoration(color: t.color(pressed ? 'app-paper-3' : 'app-paper-2'), borderRadius: BorderRadius.circular(t.radius('lg'))),
      child: Row(children: [
        if (warning) AppIcon(Lucide.triangleAlert, size: 16, color: t.warn, wash: false) else AppIcon(icon ?? Lucide.lock, size: 16, color: t.color('app-ink-2')),
        SizedBox(width: t.space(2)),
        Expanded(child: Text(text, style: pageText(t, t.fontSize('sm'), weight: 'medium', color: t.color('app-ink'), height: 1.3))),
        if (action != null) ...[
          SizedBox(width: t.space(2)),
          GlacierPressable(
            onPressed: onAction,
            semanticLabel: action,
            builder: (context, s) => Container(
              padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
              decoration: BoxDecoration(color: t.color(s.pressed ? 'app-ink-2' : 'app-ink'), borderRadius: BorderRadius.circular(lookCorner(t, '1rem', most: 1))),
              child: Text(action!, style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: t.color('app-paper'))),
            ),
          ),
        ],
        if (onDismiss != null) IconTap(icon: Lucide.x, label: 'Not now', size: 16, box: t.lenOf('2.25rem'), onPressed: onDismiss),
      ]),
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(start: t.space(1), end: t.space(1), bottom: t.space(2)),
      child: onPress == null ? strip() : GlacierPressable(onPressed: onPress, builder: (context, state) => strip(pressed: state.pressed)),
    );
  }
}

/// The day, centred above the first message of each day.
class _DayHeading extends StatelessWidget {
  const _DayHeading({required this.date, this.busy = false});
  final DateTime date;

  /// Over a picture or a colour of the person's: the words stand on a pill ([OnBackground]).
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(top: t.space(4), bottom: t.space(2)),
      child: Center(child: OnBackground(busy: busy, child: Text(dayHeading(date), textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-ink-3'))))),
    );
  }
}

/// A line in the conversation that is not a message's words: a text that carried an encryption key.
class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.icon, required this.text, this.onLongPress, this.onTap, this.busy = false});
  final LucideIcon icon;
  final String text;
  final VoidCallback? onLongPress;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: t.space(2)),
        child: Center(
          child: HoverTarget(enabled: onTap != null, child: OnBackground(
            busy: busy,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              AppIcon(icon, size: 12, strokeWidth: 2.2, wash: false, color: t.color('app-ink-3')),
              SizedBox(width: t.space(1)),
              Flexible(child: Text(text, textAlign: TextAlign.center, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-3')))),
            ]),
          )),
        ),
      ),
    );
  }
}

/// What the ticks of a message of yours say, in words.
String _ticksWord(String state) => switch (state) {
      'read' => 'Read'.t,
      'delivered' => 'Delivered'.t,
      'sending' || 'waiting' => 'Sending'.t,
      _ => 'Sent'.t,
    };

/// One message drawn: its words and attachments in a bubble, the sender's name and face where the list asks for
/// them, its reactions, and the status line where one is given.
class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    required this.top,
    required this.bottom,
    required this.group,
    required this.onLongPress,
    this.onRetryDownload,
    this.sender,
    this.senderPerson,
    this.speaker,
    this.flat = false,
    this.showFace = false,
    this.status,
    this.onTapFailed,
    this.reactions = const [],
    this.reactorName,
    this.onReactionsTap,
    this.onReact,
    this.onAddReaction,
    this.edited,
    this.onEditedTap,
    this.highlighted = false,
    this.lit = false,
    this.playEntrance = false,
    this.concealed = true,
    this.onReveal,
    this.onBackground = false,
    this.busy = false,
    this.thread,
    this.shown,
    this.sent,
  });

  final Message message;

  /// [sentWith] of its words, where whoever draws it has asked already.
  final SentWith? sent;
  final bool flat;

  /// What a plugin shows its words as (lib/ui/chat/translated_card.dart): the bubble says [ShownView.bubble].
  final ShownView? shown;
  final bool top;
  final bool bottom;
  final bool group;
  final String? sender;
  final Person? senderPerson;

  /// Who says it, in every layout: whose light a voice message is heard in. Null for you.
  final Person? speaker;
  final bool showFace;
  final String? status;
  /// Told where the bubble is on the screen, so what a long press brings up can sit beside it.
  final ValueChanged<Rect>? onLongPress;
  final VoidCallback? onTapFailed;

  /// Try again, for a picture message that could not be brought down; null where it is not this one's to offer.
  final VoidCallback? onRetryDownload;
  final List<Reaction> reactions;
  final VoidCallback? onReactionsTap;
  final ValueChanged<String>? onReact;
  final VoidCallback? onAddReaction;

  /// The name of who gave a reaction ([Reaction.by]), for the popover a reaction rested on opens; null where it isn't
  /// known (one the network keeps without saying who).
  final String? Function(String by)? reactorName;

  /// "Edited" or "Edited · correction sent", under the bubble.
  final String? edited;
  final VoidCallback? onEditedTap;

  /// Being edited in the composer.
  final bool highlighted;

  /// Jumped to: light passes over it once.
  final bool lit;

  /// The message just arrived: its bubble effect (an iPhone's "sent with Slam") plays.
  final bool playEntrance;

  /// An invisible-ink message not yet tapped open.
  final bool concealed;
  final VoidCallback? onReveal;

  /// The conversation has a background (lib/appearance/backgrounds.dart), and one the small words need a pill on.
  final bool onBackground;
  final bool busy;

  /// The conversation, for its own bubble colour.
  final int? thread;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final m = message;
    // The words without an iPhone's "(sent with Slam)" at their end, which is played and not shown.
    final sent = this.sent ?? ChatMapData.said(m);
    // Sealed, and the key that opens it is not on this phone (a reinstall, a new key since): said in its place.
    final unopened = m.notice == 'undecryptable';
    // An answer (GMFB-93): the start of the message it answers quoted over it, the answer in the bubble.
    final reply = unopened ? null : dmReplyOf(sent.text);
    final body = unopened ? 'Encrypted message that can\'t be opened on this phone' : (shown?.bubble ?? reply?.text ?? sent.text);
    final app = AppState.of(context);
    final out = m.outgoing;
    final failed = m.state == 'failed';
    // On a computer a bubble is a size smaller than on the phone: its words, the room round them and its corners. A
    // window is read from further off than a
    // phone is held, but it is also far wider, and the phone's bubbles filled it.
    final desk = Sms.computer;
    final size = desk ? 0.88 : 1.0;
    final big = lookCorner(t, desk ? '1rem' : '1.15rem', most: 1);
    final small = lookCorner(t, '0.3rem', most: 1);
    final radius = BorderRadius.only(
      topLeft: Radius.circular(!out && !top ? small : big),
      bottomLeft: Radius.circular(!out && !bottom ? small : big),
      topRight: Radius.circular(out && !top ? small : big),
      bottomRight: Radius.circular(out && !bottom ? small : big),
    );
    // Your own bubbles: this conversation's colour, else everywhere's (Settings › Appearance).
    final (mine, onMine) = myBubble(t, app, thread);
    final ground = out && !flat ? (failed ? t.failedGround : mine) : theirBubble(t, onBackground: onBackground);
    final ink = out && !flat && !failed ? onMine : t.color('app-ink');
    // A look that rims bubbles (Sharp) rims a failed one of yours in the failure's red, as its dark half's
    // near-black failed ground already got a rim and its light half's pink one did not.
    final failedRim = failed && theirRim(t) != null ? Border.all(color: t.danger, width: 1.5) : null;
    final rim = (failed ? null : t.messageStroke(out)) ??
        (out ? failedRim : theirRim(t)) ??
        (!onBackground && bubbleNeedsRim(ground, t.color('glacier-bg')) ? Border.all(color: t.color('app-rule')) : null);
    final maxWidth = flat ? t.lenOf('34rem') : t.chatBubbleWidth(MediaQuery.sizeOf(context).width, desk ? 0.62 : 0.76);
    final faceSize = t.lenOf('1.75rem');
    final emojis = m.attachments.isEmpty && !unopened && app.bigEmoji ? emojiOnly(body) : 0;
    final jumbo = emojis >= 1 && emojis <= 3;
    final photos = _phonePhotos(m);
    final loud = unopened ? 0.0 : loudness(sent.bubble);

    final content = <Widget>[
      for (final a in m.attachments)
        if (a.isSticker)
          // One of the app's stickers: small, on the page, with no bubble and no corners cut.
          _Sticker(id: a.id, side: math.min(t.lenOf('9.5rem'), maxWidth))
        else if (a.isImage) ...[
          if (a == photos.first)
            Padding(
              padding: EdgeInsets.only(bottom: body.isEmpty ? 0 : t.space(1)),
              child: _phoneStack(m, photos, ground: ground, ink: ink, title: out ? 'You' : sender, onRetry: failed ? onTapFailed : null),
            ),
        ]
        else if (a.isVideo)
          // A video: a picture of where it starts, and a button that plays it (it was drawn as its file's name).
          Padding(
            padding: EdgeInsets.only(bottom: body.isEmpty ? 0 : t.space(1)),
            child: VideoBubble(video: a, radius: radius, maxWidth: maxWidth, ground: ground, ink: ink, received: !out, title: out ? 'You' : sender),
          )
        else if (a.isAudio)
          // A voice message: a player (on a computer, its name: the sound stays on the phone).
          Padding(
            padding: EdgeInsets.only(bottom: body.isEmpty ? 0 : t.space(1)),
            child: VoiceBubble(
              part: a.id, attachment: a, speaker: speaker,
              ground: ground,
              ink: ink,
              radius: radius,
              rim: rim,
              playable: true,
            ),
          )
        else
          // Any other file (a contact's card, a PDF): a press opens, saves or shares it (lib/ui/chat/text_attachment.dart).
          TextAttachmentPill(attachment: a, ground: ground, ink: ink),
      // A picture message the carrier announced that is not here: coming down now, or it could not be, with a way to
      // ask for it again.
      if (m.state == 'downloading' || m.state == 'pending_download') _Undelivered(downloading: m.state == 'downloading', maxWidth: math.max(maxWidth, math.min(MediaQuery.sizeOf(context).width * 0.8, t.lenOf('26rem'))), ground: ground, ink: ink, onRetry: onRetryDownload),
      if (reply != null)
        Padding(
          key: ValueKey('thread-quote-${m.key}'),
          padding: EdgeInsets.only(bottom: t.space(1)),
          child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: FlatQuote(who: '', text: reply.quote, ink: t.color('app-ink'))),
        ),
      if (body.isNotEmpty && jumbo)
        // One to three emoji and nothing else: large, on the page, with no bubble.
        Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space(1)),
          child: Text(body.trim(), style: pageText(t, t.lenOf(emojis == 1 ? '5rem' : '4rem') * size, color: t.color('app-ink'), height: 1.2)),
        )
      else if (body.isNotEmpty)
        BoneWhole(child: Container(
          constraints: BoxConstraints(maxWidth: maxWidth),
          padding: flat ? EdgeInsets.zero : t.graphite
              ? t.chatBubblePadding
              : desk
                  ? EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2) - 2)
                  : EdgeInsets.symmetric(horizontal: t.space(3) + 2, vertical: t.space(2)),
          // A bubble the page would swallow (white on the light page) wears a line round it.
          decoration: flat ? null : BoxDecoration(color: ground, borderRadius: radius, border: rim),
          child: unopened
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  AppIcon(Lucide.lock, size: 14, strokeWidth: 2.2, wash: false, color: ink),
                  SizedBox(width: t.space(2)),
                  Flexible(child: Text(body, style: pageText(t, t.fontSize('sm') * size, color: ink, height: 1.35).copyWith(fontStyle: FontStyle.italic))),
                ])
              : wordsLanding(shown, ink: ink, child: LinkedText(
                  body,
                  ink: ink,
                  style: loud == 0
                      ? pageText(t, t.chatTextSize * (t.graphite ? 1.0 : size), color: ink, height: 1.35)
                      : loudStyle(t, body, loud, t.chatTextSize * (t.graphite ? 1.0 : size), ink),
                  // An "@username" pressed opens who it is on Uplink.
                  mentions: handleMentions(body),
                  after: [if (shown != null) translationMark(shown!, ink)],
                  mentionStyle: mentionStyle(t, on: ink),
                  onMention: (m) => showProfile(context, subjectOfMention(m.id)),
                )),
        )),
    ];
    // A message with nothing in it to draw (a picture message whose picture this phone was never told of) is still a
    // message: a pill says what it was, where only its "Delivered" stood.
    // One of Google Messages' whose picture only its notification told of says what it was, and where it is.
    if (content.isEmpty) content.add(_Pill(text: m.missing != null ? missingPill(m.missing!) : m.outgoing ? 'Picture or file, not kept on this phone' : 'Attachment', ground: ground, ink: ink));

    Widget bubble = Column(crossAxisAlignment: out && !flat ? CrossAxisAlignment.end : CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: content);
    final ink0 = sent.bubble == BubbleEffect.invisibleInk && concealed;
    if (ink0) {
      // Invisible ink: blurred past reading until it is tapped.
      bubble = Stack(alignment: Alignment.center, children: [
        ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 7, sigmaY: 7), child: bubble),
        Text('Tap to reveal', style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: ink)),
      ]);
    }
    // Where the bubble is on the screen goes with the long press, so what it brings up sits beside the bubble.
    // Loading rows have no message actions and need no recognizers.
    final showMenu = onLongPress;
    if (showMenu != null) {
      final held = bubble;
      bubble = Builder(
        builder: (at) {
          void menu() {
            final box = at.findRenderObject();
            // Measured against the pane the conversation is in, which is where what it brings up is drawn: beside
            // the list (lib/ui/shell/shell.dart) that is not the whole window.
            final pane = Navigator.of(at).context.findRenderObject();
            if (box is RenderBox && box.hasSize) showMenu(box.localToGlobal(Offset.zero, ancestor: pane) & box.size);
          }

          // A mouse's other button on it is the long press (a computer's window, a phone with a mouse).
          return GestureDetector(onLongPress: menu, onSecondaryTap: menu, onTap: ink0 ? onReveal : onTapFailed, child: held);
        },
      );
    }
    if (sent.bubble != null && sent.bubble != BubbleEffect.invisibleInk) {
      bubble = BubbleEntrance(effect: sent.bubble!, play: playEntrance, large: loud > 0, child: bubble);
    }
    if (highlighted) {
      bubble = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: t.chosen, width: 2)),
        child: bubble,
      );
    }
    if (lit) bubble = LightPass(value: message.key, onInsert: true, shape: radius, color: t.chosen, strength: .34, hold: .7, ms: 1200, child: bubble);
    // When the clock is shown, it already announces the sending state.
    if (out) bubble = messageOpacity(sending: m.state == 'sending', announce: status == null, child: bubble);
    // What a computer's mouse brings up goes by the bubble: its top right where received, its top left where sent.
    bubble = MessageHoverAnchor(mine: out && !flat, child: bubble);
    final counts = <String, int>{};
    final who = <String, List<String>>{};
    for (final r in reactions) {
      counts[r.emoji] = (counts[r.emoji] ?? 0) + 1;
      if (reactorName?.call(r.by) case final name?) (who[r.emoji] ??= []).add(name);
    }
    if (!flat && reactions.isNotEmpty) {
      bubble = ReactionStickers(bubble: bubble, seed: message.key, kinds: [for (final e in counts.entries) (emoji: e.key, count: e.value)], onTap: onReactionsTap, who: who);
    }
    final faceGap = !flat && group && !out ? faceSize + t.space(2) : 0.0;

    final row = Padding(
      padding: EdgeInsets.only(top: flat ? 0 : (top ? t.space(2) : 2)),
      child: Column(
        crossAxisAlignment: out && !flat ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (!flat && sender != null)
            Padding(
              // On the same left edge as the time under the bubble.
              padding: EdgeInsetsDirectional.only(start: (group ? faceSize + t.space(2) : 0) + t.space(2), bottom: 2),
              // A sender's name over their bubble in the app's primary colour: the accent chosen in Settings, as the
              // read ticks are.
              child: OnBackground(busy: busy, child: Text(sender!, style: pageText(t, t.fontSize('xs'), weight: 'semibold', color: t.color('app-accent')))),
            ),
          Row(
            mainAxisAlignment: out && !flat ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!flat && group && !out) ...[
                SizedBox(width: faceSize, child: showFace && senderPerson != null ? FaceToProfile(address: senderPerson!.address, child: Avatar(people: [senderPerson!], size: faceSize)) : null),
                SizedBox(width: t.space(2)),
              ],
              Flexible(child: bubble),
            ],
          ),
          if (edited != null)
            GestureDetector(
              onTap: onEditedTap,
              child: Padding(
                padding: EdgeInsetsDirectional.only(top: 3, start: faceGap + t.space(2), end: t.space(2)),
                child: HoverTarget(enabled: onEditedTap != null, child: OnBackground(busy: busy, child: Text(edited!, style: pageText(t, t.fontSize('xs'), weight: 'medium', color: t.color('app-ink-3'))))),
              ),
            ),
          if (status != null)
            GestureDetector(
              // "Tap to try again" is said here, so here is where a tap is taken.
              behavior: HitTestBehavior.opaque,
              onTap: failed ? onTapFailed : null,
              child: Padding(
              padding: EdgeInsetsDirectional.only(top: 3, start: faceGap + t.space(2), end: t.space(2), bottom: failed ? 6 : 0),
              child: HoverTarget(enabled: failed && onTapFailed != null, child: OnBackground(busy: busy, child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: failed ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
                if (failed) ...[Padding(padding: const EdgeInsets.only(top: 2), child: AppIcon(Lucide.circleAlert, size: 12, color: t.danger)), const SizedBox(width: 4)],
                // A text that travelled sealed, where others go plain. A friend's messages all do, as the chat's head says.
                if (m.encrypted && !flat) ...[Semantics(label: 'Encrypted', child: AppIcon(Lucide.lock, size: 11, strokeWidth: 2.4, wash: false, color: t.color('app-ink-3'))), const SizedBox(width: 4)],
                // Why a message did not go can run to two lines: it wraps under the bubble, where a time never needs to.
                // What went between friends by the internet is a line, not a bubble: a screen reader is told so.
                Flexible(child: Text(status!, semanticsLabel: m.via == 'net' ? '${'Sent over the internet'.t}, $status' : null, textAlign: out && !flat ? TextAlign.end : TextAlign.start, style: pageText(t, t.fontSize('xs'), color: failed ? t.danger : t.color('app-ink-3')))),
                // Your messages' ticks: a clock while it goes, one for sent, two for delivered, two in colour for read.
                if (out && !failed) ...[
                  const SizedBox(width: 4),
                  Semantics(
                    label: _ticksWord(m.state),
                    child: MessageTicks(state: m.state, size: 14, stroke: 2.4, ink: t.color('app-ink-3'), read: t.color('app-accent')),
                  ),
                ],
              ]))),
            ),
            ),
        ],
      ),
    );
    if (!flat) return row;
    final person = senderPerson ?? const Person(address: '', name: 'You');
    return FlatLine(
      first: top,
      hasPhotos: photos.isNotEmpty,
      at: m.date,
      name: out ? 'You' : person.label,
      face: (size) {
        final face = Avatar(people: [person], size: size, presence: !out);
        return out ? (faceOfPicture(context, Me.instance.pictureSharp, size) ?? face)
            : FaceToProfile(address: person.address, child: face);
      },
      body: (_, _) => row,
      reactionWho: who,
      reactions: [for (final e in counts.entries)
        (emoji: e.key, count: e.value, mine: reactions.any((r) => r.emoji == e.key && r.by.isEmpty))],
      onReact: onReact,
      onAddReaction: onAddReaction,
    );
  }
}

/// Where a picture would be, for one that is not here: being brought down, or it could not be.
class _Undelivered extends StatelessWidget {
  const _Undelivered({required this.downloading, required this.maxWidth, required this.ground, required this.ink, this.onRetry});
  final bool downloading;

  /// The widest a picture here is drawn: one coming down stands in the room it will have ([_Picture._room]).
  final double maxWidth;
  final Color ground;
  final Color ink;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (downloading) {
      return SizedBox(
        key: const ValueKey('picture-downloading'),
        width: maxWidth * 0.7,
        height: maxWidth * 0.7,
        child: SkeletonPicture(radius: lookCorner(t, '1.1rem', most: 1)),
      );
    }
    return Container(
      width: t.lenOf('14rem'),
      padding: EdgeInsets.all(t.space(3)),
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(lookCorner(t, '1.1rem', most: 1))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          AppIcon(LucideMore.imageOff, size: 20, color: ink),
          SizedBox(width: t.space(2)),
          Expanded(
            child: Text(
              'This picture couldn\'t be downloaded',
              style: pageText(t, t.fontSize('sm'), weight: 'medium', color: ink, height: 1.3),
            ),
          ),
        ]),
        ...[
          SizedBox(height: t.space(1)),
          Text('Check mobile data is on: pictures come over it even on Wi-Fi.', style: pageText(t, t.fontSize('xs'), color: ink.withValues(alpha: 0.7), height: 1.35)),
          if (onRetry != null) ...[
            SizedBox(height: t.space(2)),
            GlacierPressable(
              onPressed: onRetry,
              semanticLabel: 'Try again',
              builder: (context, state) => Container(
                padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
                decoration: BoxDecoration(color: ink.withValues(alpha: state.pressed ? 0.24 : 0.14), borderRadius: BorderRadius.circular(lookCorner(t, '1rem', most: 1))),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  AppIcon(Lucide.rotateCcw, size: 15, color: ink, wash: false),
                  SizedBox(width: t.space(2)),
                  Text('Try again', style: pageText(t, t.fontSize('sm'), weight: 'semibold', color: ink)),
                ]),
              ),
            ),
          ],
        ],
      ]),
    );
  }
}

/// The composer's strip, coloured where it is drawn: under Dial-Up it stands in GhostPage's silver foot, whose
/// `.dialup-panel` makes the ground the window's face and whose light edge replaces the rule, where the page's own
/// tokens, read before, painted it white between two silver strips (the review of the looks, 2026-11-16).
class _FootGround extends StatelessWidget {
  const _FootGround({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return DecoratedBox(
      decoration: BoxDecoration(color: t.color('glacier-bg'), border: isDialup(context) ? null : Border(top: BorderSide(color: t.color('app-rule')))),
      child: child,
    );
  }
}

/// An attachment that is not drawn (a file, or one this phone no longer has): a file mark and its name or kind.
/// The pill of a message of Google Messages' whose [kind] ("Picture", "Video", …) this phone could not get.
String missingPill(String kind) => '$kind: open it in Google Messages to see it';

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.ground, required this.ink});
  final String text;
  final Color ground;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      margin: EdgeInsets.only(bottom: t.space(1)),
      padding: EdgeInsets.symmetric(horizontal: t.space(3), vertical: t.space(2)),
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(lookCorner(t, '1rem', most: 1))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AppIcon(Lucide.fileCode, size: 14, color: ink),
        SizedBox(width: t.space(1)),
        Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: pageText(t, t.fontSize('sm'), color: ink))),
      ]),
    );
  }
}

List<Attachment> _phonePhotos(Message m) => [for (final a in m.attachments) if (a.isImage && !a.isSticker) a];

/// Keep retry on a failed send and the file action for formats the phone can't draw.
Widget _phoneStack(Message m, List<Attachment> photos, {required Color ground, required Color ink, String? title, VoidCallback? onRetry}) =>
    PhotoStack(
      key: ValueKey(m.key),
      naturalSingle: true,
      photos: [
        for (final a in photos)
          ChatPhoto(
            name: a.name,
            build: (size, fit) => _Picture(
              id: a.id, radius: BorderRadius.zero, maxWidth: size.width, fixed: photos.length > 1 ? size : null, fit: fit,
              onTap: onRetry, name: a.name, title: title, otherwise: TextAttachmentPill(attachment: a, ground: ground, ink: ink),
            ),
          ),
      ],
    );

/// A message's picture, read from the phone by its part's [id]; a tap opens it over the whole screen, with Copy and
/// Save ([showPictureOverlay], the overlay a circle's pictures open in: GMFB-92).
///
/// It keeps the room it was last drawn in (GMFB-73, @kevin, Android 0.12.47: "When an image is present on mobile
/// scrolling down seems to loop or jitter"). A picture scrolled away is let go and read again when scrolled back to
/// (Sms.part keeps the last forty), and coming back it was a grey square, then nothing at all while its bytes were
/// made into a picture, then its own shape: three heights in a list that holds its place from the foot, so everything
/// above it jumped each time. Now the square is the picture's own shape from the first frame, and stays until the
/// picture is drawn.
class _Picture extends StatelessWidget {
  const _Picture({required this.id, required this.radius, required this.maxWidth, this.fixed, this.fit = BoxFit.contain, this.onTap, this.otherwise, this.name, this.title});
  final Size? fixed;
  final BoxFit fit;
  final int id;

  /// The file's name, which Save keeps, and the overlay's title (who sent it).
  final String? name;
  final String? title;
  final BorderRadius radius;
  final double maxWidth;

  /// What stands for a picture whose bytes are here and can't be read as one: its file's row (GMFB-60: a HEIC where
  /// the system reads none was a grey square that opened to a black page).
  final Widget? otherwise;

  /// What a tap does in place of opening the picture: sending a message that failed again.
  final VoidCallback? onTap;

  /// Each picture's shape as it was last drawn, by its part's id: how wide it was of the width it was given, and how
  /// tall. The last few hundred, far more than a conversation shows at once.
  static final _shapes = <int, ({double across, double tall})>{};
  static const _shapesKept = 400;

  static void _keepShape(int id, Size size, double maxWidth) {
    if (maxWidth <= 0 || size.width <= 0 || size.height <= 0) return;
    _shapes.remove(id);
    _shapes[id] = (across: size.width / maxWidth, tall: size.height / maxWidth);
    while (_shapes.length > _shapesKept) {
      _shapes.remove(_shapes.keys.first);
    }
  }

  /// How large each picture of a message being sent was decoded ([fittedPicture]), by its number, to be let go with it.
  static final _drawnAt = <int, Set<(int, int?)>>{};

  /// The whole file, of which [drawn] is the start alone where its name says it is no picture ([Sms.partToDraw]); null
  /// where it can't be read.
  Future<Uint8List?> _whole(Uint8List drawn) async => Sms.instance.drewStart(id) ? Sms.instance.part(id) : drawn;

  Future<void> _open(BuildContext context, Uint8List drawn) async {
    final bytes = await _whole(drawn);
    if (bytes != null && context.mounted) await showPictureOverlay(context, bytes: bytes, title: title, name: name);
  }

  /// The room a picture takes before it is drawn: its own, where it was drawn before; else a square.
  Size get _room {
    if (fixed != null) return fixed!;
    final shape = _shapes[id];
    return shape == null ? Size(maxWidth * 0.7, maxWidth * 0.7) : Size(maxWidth * shape.across, maxWidth * shape.tall);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget waiting() => SizedBox(
          key: const ValueKey('picture-waiting'),
          width: _room.width,
          height: _room.height,
          child: ClipRRect(borderRadius: radius, child: const SkeletonPicture()),
        );
    // One that could not be read keeps its place, with nothing moving over it.
    Widget gone() => Container(key: const ValueKey('picture-gone'), width: _room.width, height: _room.height, decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: radius));
    return FutureBuilder<Uint8List?>(
      key: ValueKey(id),
      future: Sms.instance.partToDraw(id),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null) return snap.connectionState == ConnectionState.done ? gone() : waiting();
        final across = (maxWidth * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 2048);
        final tall = PhotoStack.decodeHeight(context, fixed ?? Size.square(maxWidth * 1.3), fit);
        if (Sms.instance.isDraft(id)) (_drawnAt[id] ??= {}).add((across, tall));
        return HoverTarget(child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap ?? () => unawaited(_open(context, bytes)),
          onSecondaryTap: () => mediaMenu(context,
            name: name ?? 'Picture.${pictureEnding(bytes)}', picture: true,
            resolve: () async {
              final whole = await _whole(bytes);
              return whole == null ? null : pictureFile(whole);
            },
            open: () => unawaited(_open(context, bytes)),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxWidth * 1.3),
              // One that cannot be drawn is its file's row, which opens, saves and shares it ([otherwise]; its own
              // press wins over this one's); with none given it keeps its place as the grey of one coming: it drew as
              // nothing at all, and a picture message showed only its "Delivered".
              child: Image(
                image: fittedPicture(MemoryImage(bytes), across, tall),
                width: fixed?.width, height: fixed?.height, fit: fit,
                gaplessPlayback: true,
                // Until its first frame is made an image has no size at all: the room it will take stands for it.
                frameBuilder: (context, child, frame, _) {
                  if (frame == null) return waiting();
                  if (fixed != null) return child;
                  return _Sized(onSize: (size) => _keepShape(id, size, maxWidth), child: child);
                },
                errorBuilder: (context, _, _) => otherwise ?? Container(width: maxWidth * 0.7, height: maxWidth * 0.7, decoration: BoxDecoration(color: t.color('app-paper-2'), borderRadius: radius)),
              ),
            ),
          ),
        ));
      },
    );
  }
}

/// Tells [onSize] how large [child] was laid out, each time that changes.
class _Sized extends SingleChildRenderObjectWidget {
  const _Sized({required this.onSize, super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSized(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderSized renderObject) => renderObject.onSize = onSize;
}

class _RenderSized extends RenderProxyBox {
  _RenderSized(this.onSize);
  ValueChanged<Size> onSize;
  Size? _told;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _told) return;
    _told = size;
    onSize(size);
  }
}

/// A conversation's picture by itself, for a test.
@visibleForTesting
Widget threadPictureForTest({required int id, required double maxWidth}) => _Picture(id: id, radius: BorderRadius.zero, maxWidth: maxWidth);

/// A sticker in the conversation: its picture as it is, clear round its edge.
class _Sticker extends StatelessWidget {
  const _Sticker({required this.id, required this.side});
  final int id;
  final double side;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      key: ValueKey(id),
      future: Sms.instance.part(id),
      builder: (context, snap) {
        final bytes = snap.data;
        return SizedBox(
          width: side,
          height: side,
          child: bytes == null
              ? (snap.connectionState == ConnectionState.done ? null : SkeletonPicture(radius: context.tokens.radius('lg')))
              : stickerTarget(context,
                  name: 'Sticker.${pictureEnding(bytes)}',
                  bytes: () async => bytes,
                  child: Image.memory(bytes, frameBuilder: SkeletonPicture.frame, fit: BoxFit.contain, cacheWidth: (side * MediaQuery.devicePixelRatioOf(context)).round(), gaplessPlayback: true, filterQuality: FilterQuality.medium),
                ),
        );
      },
    );
  }
}

/// The reactions on a message as one chip: each kind once, in the order they came, with the count when there are
/// several. A press lists who reacted with what.
/// A message's words with its links underlined, and a press on one opening it in the browser (lib/chat/links.dart).
/// A long press is still the message's own, wherever it lands.
///
/// And drawn with the formatting written into them (GMFB-35, lib/chat/message_format.dart): bold, italic, strike, code and
/// blocks of it, quotes behind a bar, and spoilers as a block of ink until pressed. The markers are not drawn; links
/// and mentions work inside formatting as outside it, and nothing in code is a link. A list's items ("- ", "1. ")
/// each have their bullet or number at the left and their lines hanging beside it.
class LinkedText extends StatefulWidget {
  const LinkedText(this.text, {super.key, required this.ink, required this.style, this.before = const [], this.after = const [], this.mentions = const [], this.mentionStyle, this.onMention});
  final String text;
  final Color ink;
  final TextStyle style;

  /// The "@Name"s in [text] that mean someone (lib/chat/mentions.dart), drawn in [mentionStyle] and pressed for
  /// [onMention]. A link inside one is part of the mention.
  final List<Mention> mentions;
  final TextStyle? mentionStyle;
  final ValueChanged<Mention>? onMention;

  /// Drawn in the same run of words, before and after the message's own: Dial-Up's bold "Name: " and its small status,
  /// so a wrapped line goes back to the left edge under the name (lib/ui/chat/message_line.dart).
  final List<InlineSpan> before, after;

  @override
  State<LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<LinkedText> {
  List<MessageLink> _links = const [];
  final List<TapGestureRecognizer> _taps = [];
  List<Mention> _mentions = const [];
  final List<TapGestureRecognizer> _mentionTaps = [];
  MessageFormat _format = MessageFormat.parse('');
  final List<TapGestureRecognizer> _spoilerTaps = [];

  /// The spoilers pressed open.
  final Set<int> _revealed = {};

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(LinkedText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text || !listEquals(old.mentions, widget.mentions) || (old.onMention == null) != (widget.onMention == null)) _read();
  }

  /// Finds the links and mentions in the words and makes a tap for each; a link inside a mention is left to the
  /// mention. The old taps are let go first.
  void _read() {
    for (final t in [..._taps, ..._mentionTaps, ..._spoilerTaps]) {
      t.dispose();
    }
    _taps.clear();
    _mentionTaps.clear();
    _spoilerTaps.clear();
    _revealed.clear();
    _mentions = Mention.checked(widget.mentions, widget.text, channelLinks: true);
    bool inMention(MessageLink l) => _mentions.any((m) => l.start < m.end && l.end > m.start);
    _links = [for (final l in MessageLink.find(widget.text)) if (!inMention(l)) l];
    _format = MessageFormat.parse(widget.text, keep: [for (final m in _mentions) (m.start, m.end)], links: [for (final l in _links) (l.start, l.end)]);
    for (final link in _links) {
      _taps.add(TapGestureRecognizer()
        ..onTap = (() => _open(link.address))
        ..onSecondaryTap = () => linkMenu(context, link.address, open: () => _open(link.address), message: widget.text));
    }
    for (final m in _mentions) {
      _mentionTaps.add(TapGestureRecognizer()
        ..onTap = (() => widget.onMention?.call(m))
        ..onSecondaryTap = widget.onMention == null ? null : () => widget.onMention!(m));
    }
    for (var i = 0; i < _format.spoilers; i++) {
      _spoilerTaps.add(TapGestureRecognizer()..onTap = () => setState(() => _revealed.add(i)));
    }
  }

  Future<void> _open(String address) async {
    // A blend's invite: which circle to bring in is asked here, in the app (lib/ui/circles/blend_invite.dart), where
    // the system would have taken the link to a browser.
    if (blendLinkIn(address) != null && openBlendInvite(context, address)) return;
    var opened = false;
    try {
      opened = await Sms.instance.openLink(address);
    } catch (_) {}
    if (!opened && mounted) toast(context, 'Couldn\'t open that link', tone: GlacierToastTone.danger);
  }

  @override
  void dispose() {
    for (final t in [..._taps, ..._mentionTaps, ..._spoilerTaps]) {
      t.dispose();
    }
    super.dispose();
  }

  /// How a formatted stretch looks, over the words' own style.
  TextStyle? _look(FormatRun r) {
    if (r.flags == 0) return null;
    final ink = widget.ink;
    final size = widget.style.fontSize ?? 14;
    final lines = <TextDecoration>[
      if (r.has(Fmt.strike)) TextDecoration.lineThrough,
      if (r.has(Fmt.link)) TextDecoration.underline,
    ];
    return TextStyle(
      fontWeight: r.has(Fmt.bold) ? FontWeight.w700 : null,
      fontStyle: r.has(Fmt.italic) ? FontStyle.italic : null,
      decoration: lines.isEmpty ? null : TextDecoration.combine(lines),
      decorationColor: lines.isEmpty ? null : ink,
      color: r.has(Fmt.quote) ? ink.withValues(alpha: 0.72) : null,
      fontFamily: r.has(Fmt.code) ? 'JetBrains Mono Variable' : null,
      fontSize: r.has(Fmt.code) ? size * 0.9 : null,
      backgroundColor: r.has(Fmt.code) ? ink.withValues(alpha: 0.1) : null,
    );
  }

  /// The first of [count] things, in order, that ends after [at], given where each [end]s; [count] where none does.
  static int _firstAfter(int count, int Function(int) end, int at) {
    var lo = 0, hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (end(mid) <= at) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// The words from [from] to [to] as they are drawn, given the links and mentions in the order they come ([marks]):
  /// all of them, or one list item's, or the lines between two.
  List<InlineSpan> _spans(int from, int to, List<(int, int, bool, int)> marks) {
    final text = widget.text;
    final ink = widget.ink;
    final runs = _format.runs;
    final spans = <InlineSpan>[];
    var ri = _firstAfter(runs.length, (i) => runs[i].end, from), mi = _firstAfter(marks.length, (i) => marks[i].$2, from);
    // Cut where a formatted stretch, a link or a mention begins or ends; each piece drawn as all three say.
    final cuts = <int>{
      from,
      to,
      for (var i = ri; i < runs.length && runs[i].start < to; i++) ...[runs[i].start, runs[i].end],
      for (var i = mi; i < marks.length && marks[i].$1 < to; i++) ...[marks[i].$1, marks[i].$2],
    }.where((c) => c >= from && c <= to).toList()
      ..sort();
    for (var c = 0; c + 1 < cuts.length; c++) {
      final a = cuts[c], b = cuts[c + 1];
      if (b <= a) continue;
      while (ri < runs.length && runs[ri].end <= a) {
        ri++;
      }
      while (mi < marks.length && marks[mi].$2 <= a) {
        mi++;
      }
      final r = ri < runs.length ? runs[ri] : FormatRun(a, b, 0);
      if (r.marker || r.item) continue;
      if (r.bar) {
        // A quote's "> " as a bar at the line's start.
        if (a == r.start) spans.add(TextSpan(text: '\u258D ', style: TextStyle(color: ink.withValues(alpha: 0.45), fontWeight: FontWeight.w700, fontStyle: FontStyle.normal)));
        continue;
      }
      final words = text.substring(a, b);
      final mark = mi < marks.length && marks[mi].$1 <= a && marks[mi].$2 >= b ? marks[mi] : null;
      final hidden = r.spoiler >= 0 && !_revealed.contains(r.spoiler);
      var style = _look(r);
      if (r.spoiler >= 0) {
        // Ink on ink until pressed; then a faint wash says it was one.
        style = (style ?? const TextStyle()).merge(hidden ? TextStyle(color: ink, backgroundColor: ink, decorationColor: ink) : TextStyle(backgroundColor: ink.withValues(alpha: 0.1)));
      }
      if (hidden) {
        spans.add(TextSpan(text: words, style: style, recognizer: _spoilerTaps[r.spoiler], mouseCursor: SystemMouseCursors.click, semanticsLabel: 'Spoiler, tap to reveal'));
        continue;
      }
      // Nothing in code is a link.
      final code = r.has(Fmt.code);
      if (mark != null && mark.$3) {
        final m = _mentions[mark.$4];
        final press = widget.onMention != null;
        spans.add(TextSpan(
          text: words,
          style: (style ?? const TextStyle()).merge(widget.mentionStyle ?? const TextStyle(fontWeight: FontWeight.w600)),
          recognizer: press ? _mentionTaps[mark.$4] : null,
          mouseCursor: press ? SystemMouseCursors.click : null,
          semanticsLabel: a == m.start && b == m.end ? 'Mention: ${words.substring(1)}' : null,
        ));
      } else if ((mark != null && !code) || r.link >= 0) {
        // A link as written, or the words of a [words](address) one.
        final i = r.link >= 0 ? r.link : mark!.$4;
        // A blend's invite written out whole is some two hundred letters: what it is an invite into stands for them (its
        // card under the words has the rest).
        final invite = r.link < 0 && a == _links[i].start && b == _links[i].end ? blendLinkLabel(_links[i].address) : null;
        spans.add(TextSpan(
          text: invite ?? words,
          style: (style ?? const TextStyle()).merge(TextStyle(decoration: TextDecoration.underline, decorationColor: ink)),
          recognizer: _taps[i],
          mouseCursor: SystemMouseCursors.click,
          semanticsLabel: r.link >= 0 ? 'Link: $words, ${_links[i].address}' : 'Link: ${invite ?? words}',
        ));
      } else {
        spans.add(TextSpan(text: words, style: style));
      }
    }
    // Emoji in square pixels where the look draws them so (lib/art/pixel_emoji.dart). Words drawn with no theme over
    // them (a test of the words alone) are as they were.
    final look = GlacierTheme.maybeOf(context);
    return look != null && pixelEmojiOn(look) ? pixelEmojiSpans(spans, widget.style) : spans;
  }

  @override
  Widget build(BuildContext context) {
    final words = _words(context);
    // A blend's invite among the words: its card under them, with the way to bring a circle in.
    final invite = _links.map((l) => blendLinkIn(l.address)).whereType<String>().firstOrNull;
    if (invite == null) return words;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [words, BlendLinkCard(link: invite)]);
  }

  /// The words themselves, with their links, mentions and formatting.
  Widget _words(BuildContext context) {
    final text = widget.text;
    // Links and mentions in the order they come in the words (none over another: a link in a mention was left out).
    final marks = <(int, int, bool, int)>[
      for (var i = 0; i < _links.length; i++) (_links[i].start, _links[i].end, false, i),
      for (var i = 0; i < _mentions.length; i++) (_mentions[i].start, _mentions[i].end, true, i),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    if (!_format.hasItems) return Text.rich(TextSpan(children: [...widget.before, ..._spans(0, text.length, marks), ...widget.after]), style: widget.style, textDirection: ownDirection(text));
    // A list (GMFB-35): the words in parts one under another, each either the lines between two items, drawn as ever,
    // or an item, with its bullet or number (null for lines) and how far in it stands. A paragraph has no hanging
    // indent, so an item is its mark and its words side by side.
    final parts = <(String?, int, List<InlineSpan>)>[];
    var at = 0;
    for (final r in _format.runs) {
      if (!r.item) continue;
      // The lines before it, without the line break that ends them.
      if (r.start > at) parts.add((null, 0, _spans(at, r.start - 1, marks)));
      var end = text.indexOf('\n', r.end);
      if (end < 0) end = text.length;
      final (mark, depth) = MessageFormat.itemMark(text.substring(r.start, r.end));
      parts.add((mark, depth, _spans(r.end, end, marks)));
      at = end + 1;
    }
    if (at <= text.length) parts.add((null, 0, _spans(at, text.length, marks)));
    // Dial-Up's "Name: " stays on the first line where that is words, and has a line of its own above a list.
    if (widget.before.isNotEmpty) {
      if (parts.first.$1 == null) {
        parts.first.$3.insertAll(0, widget.before);
      } else {
        parts.insert(0, (null, 0, [...widget.before]));
      }
    }
    parts.last.$3.addAll(widget.after);
    final size = widget.style.fontSize ?? 14;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (mark, depth, spans) in parts)
        if (mark == null)
          Text.rich(TextSpan(children: spans), style: widget.style)
        else
          Padding(
            padding: EdgeInsetsDirectional.only(start: size * 1.1 * depth),
            child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Numbers each as wide as another, so "9." and "10." keep their words in a line.
              Padding(
                padding: EdgeInsetsDirectional.only(start: size * 0.2, end: size * 0.45),
                child: Text(mark, style: widget.style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]), semanticsLabel: mark == '\u2022' ? 'Bullet' : mark),
              ),
              Flexible(child: Text.rich(TextSpan(children: spans), style: widget.style)),
            ]),
          ),
    ]);
  }
}

/// Why something was not sent, in words for the person.
class _NotSent implements Exception {
  _NotSent(this.why);
  final String why;
  @override
  String toString() => why;
}


