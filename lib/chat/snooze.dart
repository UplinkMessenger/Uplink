/// Snoozing a conversation (GMFB-36, from the Uplink gap review: snoozed messages were in Uplink's backlog, #53): it
/// leaves Messages until the time chosen, then comes back at the top with a notification, and stays at the top until
/// it is opened.
///
/// Kept with the app's choices, by the conversation's key (`text:<thread>`, or `space:<room>` for a space's chat in
/// Messages), by the core, which knows when each is over while the app runs (native/core/src/open_chat/later.rs): a snooze
/// whose time came while Uplink was closed ends as soon as it opens again. Where the device has no notification for it (a
/// computer), the app says it itself while it is open ([Snoozed.back]).
///
/// One message can be snoozed too, by its conversation's key and its own id ([Snoozed.message]): it comes back as a
/// notification and as a reminder pinned at the top of its conversation, which shows it, and its conversation comes to
/// the top of Messages as a snoozed one does. Kept beside the conversations', on this device alone.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' show Away, Core, SnoozeId, SnoozeLength, SnoozeReminder, Turns, snoozeChat, snoozeChoices, snoozedIn;

import '../app_core.dart';
import '../app_state.dart';

/// The conversations snoozed and those just back from a snooze; whoever listens is told as either changes.
class Snoozed extends ChangeNotifier {
  Snoozed._();
  static final Snoozed instance = Snoozed._();

  /// The name it is kept under with the app's choices.
  static const storeKey = 'snoozed';

  /// Says a snooze is over ([key], what it was called): a notification on the phone. A test puts its own here.
  static void Function(String key, String title) woke = (_, _) {};

  /// Says one message's snooze is over ([chat], the conversation's key, and the message's [id]; [title], what the
  /// conversation was called, and [words], the message's): a notification on the phone. A test puts its own here.
  static void Function(String chat, String id, String title, String words) wokeMessage = (_, _, _, _) {};

  /// Whether this device puts up a notification as a snooze ends; where it doesn't, [back] says it.
  static bool notifies = false;

  /// Says a snooze is over inside the app, where the device puts up no notification of it: [title] is what the
  /// conversation was called. Messages sets it while it is on the screen (lib/ui/chat/conversations.dart) and says so in
  /// a toast; null while there is nowhere to say it.
  static void Function(String title)? back;

  AppCore? _seat;
  Core get _core => _seat!.running;
  StreamSubscription<Away>? _news;
  bool get loaded => _seat != null;

  /// Each snoozed conversation's key, and each snoozed message's ([message]): until when (ms).
  Map<String, int> _until = const {}, _messages = const {};

  /// The messages back from a snooze, pinned at the top of their conversation until shown or put away, the first back
  /// first.
  List<SnoozeReminder> _back = const [];
  List<SnoozeId> _followUps = const [];
  Map<String, int> _spaces = const {};

  /// Those back from a snooze and not yet opened: at the top of Messages.
  Set<String> _woken = const {};

  /// What another of the account's devices put away. It says there when that is over.
  Set<String> _mirrored = const {};

  /// A message to show as its conversation opens (a notification of its snooze was pressed): its key.
  String? _show;

  void _take(Away away) {
    _until = {for (final it in away.chats) it.key: it.at};
    _messages = {for (final it in away.messages) it.key: it.at};
    _back = away.reminders;
    _followUps = away.followUps;
    _spaces = {for (final it in away.spaces) it.key: it.at};
    _woken = away.woken.toSet();
    _mirrored = away.mirrored.toSet();
    notifyListeners();
  }

  /// Reads what was kept, and ends each snooze at its time from now on.
  void start(AppState app) {
    final seat = AppCore.of(app);
    if (identical(seat, _seat)) return;
    unawaited(_news?.cancel());
    _seat = seat..keepLater(app);
    // At once, so that nothing that is put away is in the first list drawn.
    _take(snoozedIn(app.choice(storeKey, '')));
    _news = _core.snoozed().listen(_take);
  }

  /// For a test: as it was before [start].
  @visibleForTesting
  void reset() {
    unawaited(_news?.cancel());
    unawaited(_seat?.end());
    _seat = null;
    _until = _messages = const {};
    _back = const [];
    _followUps = const [];
    _spaces = const {};
    _woken = _mirrored = const {};
    _show = null;
  }

  Map<String, int> get spaceTimers => Map.of(_spaces);

  /// What the account's other devices have put away in spaces, and until when: only ids and times cross devices, no titles
  /// or words.
  Future<void> mirror(Map<String, int> incoming) async {
    if (loaded) await _core.snoozeMirror([for (final e in incoming.entries) (key: e.key, at: e.value, words: '')]);
  }

  bool mirrored(String key) => _mirrored.contains(key);

  /// The key of a conversation of texts or with a friend, by its thread.
  static String text(int thread) => 'text:$thread';

  /// The key of a space's chat in Messages, by its room.
  static String space(String room) => 'space:$room';

  /// The key of one message, [id], in the conversation kept under [chat] ([text] or [space]).
  static String message(String chat, String id) => '$chat#$id';

  /// The conversation's key in a message's [key], or [key] itself where it is a conversation's.
  static String chatOf(String key) => snoozeChat(key);

  /// Whether [key] is out of Messages now.
  bool hides(String key) => _until.containsKey(key);

  /// Whether [key] is back from a snooze and not yet opened.
  bool woken(String key) => _woken.contains(key);

  /// When [key]'s snooze ends, where it is snoozed.
  DateTime? until(String key) => _when(_until[key]);

  static DateTime? _when(int? at) => at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);

  /// How many are snoozed now.
  int get count => _until.length;

  /// Puts [key] away until [when].
  Future<void> snooze(String key, DateTime when, {String title = ''}) => _core.snooze(key: key, until: when.millisecondsSinceEpoch, title: title, words: '');

  /// Brings [key] back now, without a notification: a conversation, or a message by its key ([message]).
  Future<void> unsnooze(String key) async {
    // An immediate Undo can precede the feed for the snooze it cancels.
    if (loaded) await _core.unsnooze(key);
  }

  /// [key] was opened: it goes back to its place by date.
  Future<void> opened(String key) async {
    if (loaded) await _core.snoozeOpened(key);
  }

  /// When message [id] in [chat] comes back, where it is snoozed.
  DateTime? messageUntil(String chat, String id) => _when(_messages[message(chat, id)]);

  /// Puts message [id] in [chat] away until [when]: [title] is what the conversation is called, [words] the message's.
  Future<void> snoozeMessage(String chat, String id, DateTime when, {String title = '', String words = ''}) =>
      _core.snooze(key: message(chat, id), until: when.millisecondsSinceEpoch, title: title, words: words);

  /// Takes message [id] in [chat]'s snooze off, without a reminder.
  Future<void> unsnoozeMessage(String chat, String id) => unsnooze(message(chat, id));

  /// Only IDs are needed to link reminders older than the dashboard window.
  Iterable<({String chat, String id})> get followUps => _followUps;

  /// Also include reminders already delivered but not dismissed.
  DateTime? followUpAt(String chat, String id) =>
      _when(_messages[message(chat, id)] ?? _back.where((it) => it.chat == chat && it.id == id).firstOrNull?.at);

  /// The reminders back in [chat], in the core's order.
  List<({String id, String words, DateTime at})> remindersIn(String chat) => [
    for (final it in _back)
      if (it.chat == chat) (id: it.id, words: it.words, at: DateTime.fromMillisecondsSinceEpoch(it.at)),
  ];

  /// Message [id] in [chat]'s reminder is put away (shown, or closed).
  Future<void> dismiss(String chat, String id) => _core.snoozeDismiss(message(chat, id));

  /// A reminder or a search result can target a chat already on screen.
  /// Those chats listen here. Newly opened chats consume the same request at startup.
  final showRequests = ValueNotifier<int>(0);

  void showOnOpen(String chat, String id) {
    _show = message(chat, id);
    showRequests.value++;
  }

  /// The message to show in [chat] as it opens, once: its id, or null.
  String? takeShow(String chat) {
    final s = _show;
    if (s == null || chatOf(s) != chat) return null;
    _show = null;
    return s.substring(chat.length + 1);
  }

  /// The times offered, from [from]: in an hour, in three hours, this evening at six (while it is before five), tomorrow
  /// at nine, and next Monday at nine.
  static List<({String label, DateTime at})> choices(DateTime from) {
    final day = DateTime(from.year, from.month, from.day);
    final choices = snoozeChoices(now: from.microsecondsSinceEpoch, midnight: day.microsecondsSinceEpoch, hour: from.hour, weekday: from.weekday);
    return [
      for (final it in choices)
        (
          label: switch (it.length) {
            SnoozeLength.hour => 'For an hour',
            SnoozeLength.threeHours => 'For 3 hours',
            SnoozeLength.evening => 'Until this evening (6 PM)',
            SnoozeLength.tomorrow => 'Until tomorrow (9 AM)',
            SnoozeLength.monday => 'Until next week (Monday, 9 AM)',
          },
          at: DateTime.fromMicrosecondsSinceEpoch(it.at, isUtc: from.isUtc && (it.length == SnoozeLength.hour || it.length == SnoozeLength.threeHours)),
        ),
    ];
  }
}
