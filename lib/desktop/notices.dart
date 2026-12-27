import 'dart:async';
import 'dart:typed_data';

import '../analytics/analytics.dart';
import '../app_lock/app_lock.dart';
import '../app/app_seen.dart';
import '../app_state.dart';
import '../me/call_sign.dart';
import '../inbox/alerts.dart';
import '../inbox/inbox.dart';
import '../app/island_notice.dart';
import '../l10n/words.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import '../platform_info.dart';
import '../sms.dart';
import '../app/sounds.dart';
import '../standalone/chat_notice.dart';
import '../ui/inbox/inbox_ui.dart' show InboxChatScreen;
import '../ui/shell/shell.dart' show AppShellState;
import '../voice/channels.dart' show Voice;
import '../voice/mention_alerts.dart';
import 'platform.dart';

/// Direct messages, paired texts, network chats and mentions. In front,
/// use one banner or the profile island. On a background Mac, Notification
/// Center holds one notification per destination. Both use the same preview
/// policy. Android posts its own notifications through Notifier.kt.
class DeskNotices {
  DeskNotices({required this.show, required this.clear, required this.words, this.sound, this.callsign, this.activity, this.banners, this.open, this.openOther, DateTime Function()? now}) : _clock = now ?? DateTime.now;

  /// The running app's notification handler.
  static DeskNotices? instance;

  /// Shows [title] over [body] under [key], in place of what was shown under it; and takes it away.
  final Future<bool> Function(String key, {required String title, required String body}) show;
  final Future<void> Function(String key) clear;

  /// Whether a notification says the message's words now, or only that there is one.
  final bool Function() words;

  /// The app's own message sound.
  final void Function()? sound;
  final void Function(CallSign sign)? callsign;
  final void Function()? activity;
  final bool Function()? banners;
  final void Function(String key)? openOther;

  /// The least between two of them: friends who wrote while the app was closed are all told of as it opens, and each
  /// conversation's sound over the last one's was a clatter.
  static const soundEvery = Duration(seconds: 2);
  final DateTime Function() _clock;
  DateTime? _lastMessage;
  DateTime? _lastActivity;

  /// Opens a conversation by its thread: a notification of it was pressed.
  final void Function(int thread)? open;

  /// The most lines of a conversation one notification says: a banner has room for about that many.
  static const mostLines = 4;

  /// What is said where the words are not, in the language the app is drawn in.
  static String get hidden => 'New message'.t;

  /// Starts this computer's notifications: friends' are told here from now on ([ChatNotice.onComputer]). On a Mac,
  /// macOS is asked (the first time) whether the app may show any, and one pressed opens its conversation, the one
  /// the app was opened by pressing included.
  static void start(AppState app) {
    final mac = PlatformInfo.isMacOS;
    core.DeskNotification visibility() => core.deskNotification(
      preview: app.flag('notif_preview'), locked: AppLock.instance.locked, island: app.flag('notif_island'), front: AppSeen.inFront,
    );
    final notices = DeskNotices(
      show: mac ? MacPlatform.notice : (key, {required title, required body}) async => false,
      clear: mac ? MacPlatform.noticeClear : (key) async {},
      words: () => visibility().words,
      sound: () => Sounds.instance.play(UiSound.messageIn),
      callsign: (sign) => unawaited(Sounds.instance.playMessage(sign)),
      activity: () => Sounds.instance.play(UiSound.notification),
      banners: () => visibility().banners,
      open: openInShell,
      openOther: (key) => unawaited(_openOther(key)),
    );
    use(notices);
    MentionAlerts.instance ??= MentionAlerts(
      notify: notices.mention,
      cancel: notices.dismiss,
      inFront: () => AppSeen.inFront,
      on: () => app.flag('notif_mentions'),
    );
    if (!mac) return;
    unawaited(MacPlatform.noticesReady(notices.pressed).then((key) {
      if (key != null) notices.pressed(key);
    }).catchError((_) {
      // A copy with no notifications of its own (run from the build folder): the sound alone.
    }));
  }

  /// [notices] as this computer's own, told of friends' messages; null for none (a test puts back what it changed).
  static void use(DeskNotices? notices) {
    instance = notices;
    ChatNotice.onComputer = notices?.friend;
    ChatNotice.offComputer = notices?.read;
  }

  /// The key a conversation's notification is shown under, and the conversation a key is of (null for any other).
  static String keyOf(int thread) => core.deskThreadKey(thread);
  static int? threadOf(String key) => core.deskTap(key).thread;

  void watchInbox() {
    InboxAlerts.instance ??= InboxAlerts(
      notify: inbox,
      cancel: (key) => dismiss('inbox:$key'),
      keepAlive: (_) {},
      inFront: () => AppSeen.inFront,
    )..watch(Inbox.instance);
  }

  void _chime({bool mention = false, Object? score}) {
    final at = _clock();
    // A muted mention must never consume a message's chime.
    final previous = mention ? _lastActivity : _lastMessage;
    final sign = mention ? null : CallSign.fromScore(score);
    final soundToPlay = core.noticeChime(
      now: at.millisecondsSinceEpoch, previous: previous?.millisecondsSinceEpoch, activity: mention,
      previews: words(), score: sign != null && callsign != null,
    );
    switch (soundToPlay) {
      case core.Chime.silent: return;
      case core.Chime.activity:
        _lastActivity = at;
        activity?.call();
      case core.Chime.callsign:
        _lastMessage = at;
        callsign!(sign!);
      case core.Chime.message:
        _lastMessage = at;
        sound?.call();
    }
  }

  void friend(Map<String, Object?> notice) {
    final thread = (notice['thread'] as num?)?.toInt();
    if (thread == null) return;
    _chime(score: notice['score']);
    final said = core.deskFriendNotice(
      entries: [for (final l in (notice['lines'] as List?) ?? const []) if (l is Map) '${l['body'] ?? ''}'],
      body: '${notice['body'] ?? ''}', unread: (notice['unread'] as num?)?.toInt(),
    );
    _show(keyOf(thread), '${notice['who'] ?? ''}', bodyOf(said.lines),
        picture: notice['picture'] as Uint8List?, unread: said.unread);
  }

  void text(Conversation c) {
    _chime();
    _show(keyOf(c.id), c.title, bodyOf([c.snippet]), people: c.people);
  }

  void inbox(InboxAlert alert) {
    _chime();
    _show('inbox:${alert.key}', '${alert.title} · ${alert.network}', bodyOf([alert.body]), unread: alert.count);
  }

  void mention(MentionAlert alert) {
    _chime(mention: true);
    _show(alert.key, '${alert.title} · ${alert.where}', bodyOf([alert.body]));
  }

  void read(int thread) => dismiss(keyOf(thread));

  void dismiss(String key) {
    IslandNotices.clear(key);
    unawaited(clear(key).catchError((_) {}));
  }

  void _show(String key, String title, String body, {List<Person>? people, Uint8List? picture, int unread = 1}) {
    if (banners?.call() ?? true) {
      IslandNotices.latest.value = IslandNotice(
        key: key, thread: threadOf(key), who: title, said: body.split('\n').last, people: people, picture: picture, unread: unread,
      );
    }
    unawaited(show(key, title: title, body: body).then((_) {}).catchError((_) {}));
  }

  /// What a notification says for [lines], oldest first: the newest [mostLines] of them without their formatting
  /// marks, one to a line; [hidden] where the words are not to be said, or there are none to say (a picture alone).
  String bodyOf(List<String> lines) {
    final said = core.desktopLines(lines, words());
    return [for (final line in said) line.isEmpty ? hidden : line].join('\n');
  }

  /// A notification was pressed: its conversation is opened.
  void pressed(String key) {
    final tap = core.deskTap(key);
    if (tap.thread case final thread?) {
      open?.call(thread);
    } else if (tap.other) {
      openOther?.call(key);
    }
  }

  static Future<AppShellState?> _shell() async {
    for (var tries = 0; AppShellState.live == null; tries++) {
      final delay = core.deskShellRetry(tries);
      if (delay == null) break;
      await Future<void>.delayed(Duration(milliseconds: delay));
    }
    return AppShellState.live;
  }

  static Future<void> _openOther(String key) async {
    final shell = await _shell();
    if (shell == null || !shell.mounted) return;
    final tap = core.deskTap(key);
    if (tap.room case final room?) {
      final channel = Voice.instance.channels.where((c) => c.room == room).firstOrNull;
      if (channel != null) shell.openSpace(channel);
      return;
    }
    if (tap.network == null || tap.target == null) return;
    final network = Inbox.instance.named(tap.network!);
    if (network == null) return;
    final (id, target, root) = InboxAlerts.destination(tap.target!);
    final chat = network.chats.where((c) => c.id == id).firstOrNull;
    shell.home();
    shell.show(InboxChatScreen(network: network, chatId: id, fallback: chat, showMessage: target, showRoot: root), showing: key);
  }

  static Future<void> openInShell(int thread) async {
    final shell = await _shell();
    if (shell == null || !shell.mounted) return;
    Analytics.instance.capture(UsageEvent.notificationOpened, {'kind': 'thread'});
    try {
      final people = await Sms.instance.people(thread);
      if (!shell.mounted) return;
      shell.home();
      shell.openThread(thread, people);
    } catch (_) {
      // A conversation that is no more (deleted since): the app is in front, on whatever it was showing.
    }
  }
}
