import '../chat/hidden_chats.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' show ChatLine, FriendNotice, noticeWords, Turns;

import '../me/call_sign.dart';
import 'chats.dart';

/// A friend's notification: what it says, and when it is said.
///
/// Friends by username are kept by the app itself ([UsernameChats]) wherever it runs, so what their notification says is
/// worked out here once and said by whatever the device has: an Android phone's own notification (android
/// Notifier.chat, told by `notifyChat`: lib/standalone/overlay.dart), a Mac's (lib/desktop/notices.dart, for a Mac
/// with friends of its own, paired or not).
class ChatNotice {
  ChatNotice(this.chats, {required this.say}) {
    chats.seat.running.friendNotices().listen((notices) {
      for (final notice in notices) {
        if (_session == notice.session && !HiddenChats.instance.hidesText(notice.thread) && wanted(notice.thread) != null) _deliver(notice);
      }
    });
  }

  /// The conversations it speaks for.
  final UsernameChats chats;

  /// Says a notification on this device: [of]'s map.
  final void Function(Map<String, Object?> notice) say;

  /// A computer's own notifications, where it has them (a Mac's: lib/desktop/notices.dart): what says a friend's
  /// notification there, and what takes it away once the conversation is read. Null on a phone, whose own side says
  /// them, and on a computer that has none.
  static void Function(Map<String, Object?> notice)? get onComputer => _onComputer;
  static set onComputer(void Function(Map<String, Object?> notice)? receiver) {
    if (identical(_onComputer, receiver)) return;
    _onComputer = receiver;
    _session++;
  }

  static void Function(Map<String, Object?> notice)? _onComputer;
  static int _session = 0;
  static void Function(int thread)? offComputer;

  /// How long a friend's message waits for another before the conversation's notification is said ([soon]), and the
  /// longest the first of a run of them waits. Nothing: said at once (a test's).
  @visibleForTesting
  static Duration after = Duration(milliseconds: _limits.after);
  @visibleForTesting
  static Duration most = Duration(milliseconds: _limits.most);
  static final _limits = core.noticeLimits();

  /// As the app has them, for a test to put back.
  @visibleForTesting
  static void resetTiming() {
    after = Duration(milliseconds: _limits.after);
    most = Duration(milliseconds: _limits.most);
  }

  /// The most of a friend's unread messages one notification lists, as a text's does (android Notifier.MOST_LINES).
  static int get lines => _limits.lines;

  /// [thread]'s notification, said a moment from now and once for everything that comes in that moment. What the relay
  /// held for a closed phone is handed over all at once (android HubPeek.kt starts the app to take it): said message
  /// by message, the phone rang for each one, and Android lets an app change a notification only so many times a
  /// second and drops the rest, the newest among them, so the notification stopped short of the last lines. One
  /// message alone is said [after] after it came; a run of them, that long after its last, and never more than [most]
  /// after its first.
  void soon(int thread, String body, {Object? score}) {
    if (HiddenChats.instance.hidesText(thread)) return;
    final running = chats.seat.running;
    unawaited(running.noticeSoon(session: _session, thread: thread, score: CallSign.readScore(score), after: after.inMilliseconds, most: most.inMilliseconds));
  }

  void _deliver(FriendNotice notice) {
    say({
      'thread': notice.thread,
      'who': chats.friends.person(notice.address)['name'] as String? ?? notice.address,
      'body': notice.lines.last.body,
      'lines': [for (final line in notice.lines) {'body': line.body, 'at': line.at}],
      'unread': notice.unread,
      'picture': ?_picture(notice.address),
      'score': ?notice.score,
    });
  }

  /// The conversation, where it is still kept, still unread and not muted: read or deleted meanwhile, there is nothing
  /// to say.
  ChatLine? wanted(int thread) => switch (chats[thread]) {
    final chat? when core.noticeStillWanted(open: chats.isOpen, unread: chat.unread, muted: chat.muted) => chat,
    _ => null,
  };

  /// [body] as a notification says it, which is how the conversation's line in the list does (lib/ui/
  /// conversations.dart): a reply by its answer, a reaction as "Reacted ❤️ to “…”", a card of files, souls or a payment
  /// by its own words without the line that is for the app. Formatting marks are taken off where it is shown.
  static String words(String body) => noticeWords(body);

  Uint8List? _picture(String address) {
    try {
      final kept = chats.friends.buddyAt(address)?.picture ?? '';
      if (kept.isNotEmpty) return base64Decode(kept);
    } catch (_) {
      // A picture that can't be read leaves the friend's letter.
    }
    return null;
  }

  /// What a notification of [chat] says once [body] has come into it: the friend's name, each message of theirs that is
  /// still unread as a line with when it was written (oldest first, the newest [lines]: a second message used to take
  /// the first one's place), how many are unread in all, and their own picture where they have one. `body` is what
  /// has just come, for where no line is unread.
  Future<Map<String, Object?>> of(ChatLine chat, String body) async {
    final unread = await chats.unread(chat.id, lines);
    final picture = _picture(chat.address);
    return {
      'thread': chat.id,
      'who': chats.friends.person(chat.address)['name'] as String? ?? chat.address,
      'body': words(body),
      'lines': [for (final r in unread.rows) {'body': words(r.body), 'at': r.at}],
      'unread': unread.total,
      'picture': ?picture,
    };
  }
}
