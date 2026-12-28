/// Use the same authors, message identities and text in unopened chats,
/// their timelines and reply threads. In particular an event or attachment
/// label must never become a quotation in a generated summary.
library;

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../chat/effects.dart' show SentWith, sentWith;
import '../friends/buddies.dart' show Buddies;
import '../friends/file_card.dart' show FileCard;
import '../inbox/inbox.dart';
import '../sms.dart';
import '../ui/chat/chat_rail.dart' show RailMark;
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart' show HangoutMessage;

abstract final class ChatMapData {
  static String inboxKey(String network, String chat) => core.chatMapInboxKey(network, chat);
  static String threadKey(String parent, String root) => core.chatMapThreadKey(parent, root);

  static Set<String> bookmarks(AppState? app, String chat) =>
      core.chatMapBookmarks(app?.choice(core.chatMapBookmarkKey(chat), '') ?? '').toSet();

  static RailMark inbox(InboxMessage m, InboxNetwork network, String title) => RailMark(
    id: m.id,
    at: m.date.millisecondsSinceEpoch,
    who: m.mine ? 'me' : (m.senderId.isNotEmpty ? m.senderId : m.sender),
    mine: m.mine,
    name: m.mine ? 'You' : (m.sender.isNotEmpty ? m.sender : title),
    text: m.event ? '' : m.text,
    attachment: m.media.firstOrNull?.name ?? m.media.firstOrNull?.kind ?? '',
    quiet: m.event,
    summarize: m.mine || m.senderId.isEmpty || !network.isBlocked(m.senderId),
  );

  /// How many marks [space] has made, for a test to count (test/circles/perf_audit6_circlechat_test.dart).
  @visibleForTesting
  static int spaceCalls = 0;

  /// Everyone blocked, by id, as [Buddies.isBlocked] answers for each: where two friends are kept under one id, the
  /// first is the one that counts ([Buddies.byId]). One walk of the friends for a whole chat's marks ([space]).
  static Set<String> blockedIds() => core.chatMapBlocked([
    for (final b in Buddies.instance.all) (id: b.id, state: b.state),
  ]).toSet();

  /// [blocked]: [blockedIds], from whoever makes a whole chat's marks at once; with none, the friends are asked for
  /// this one writer.
  static RailMark space(HangoutMessage m, String? me, {Set<String>? blocked}) {
    spaceCalls++;
    return RailMark(
      id: m.id,
      at: m.at,
      who: m.from == me ? 'me' : m.from,
      mine: m.from == me,
      name: m.from == me ? 'You' : (m.name.isEmpty ? Voice.instance.nameOf(m.from) : m.name),
      text: m.text,
      attachment: m.text.isEmpty ? m.summary : '',
      summarize: m.from == me || !(blocked?.contains(m.from) ?? Buddies.instance.isBlocked(m.from)),
    );
  }

  static final _said = Expando<SentWith>('what a text says, and how loud');

  /// [sentWith] of [m]'s words, looked for once for each message held: a conversation asks at every build of its rows,
  /// and for all its marks whenever a message comes.
  static SentWith said(Message m) => _said[m] ??= sentWith(m.body);

  static bool isNotice(Message m) => m.notice != null && core.chatMapNotice(m.notice);

  /// [blocked]: whether whoever sent it is blocked, where the caller has asked ([Buddies.isBlockedAddress]).
  static RailMark text(Message m, String sender, {bool? blocked}) {
    final words = said(m).text, preview = FileCard.preview(words);
    final file = preview != words, quiet = isNotice(m);
    return RailMark(
      id: m.key,
      at: m.date.millisecondsSinceEpoch,
      who: m.outgoing ? 'me' : m.address,
      mine: m.outgoing,
      name: m.outgoing ? 'You' : sender,
      text: quiet || file ? '' : words,
      attachment: file ? preview : m.attachments.firstOrNull?.name ?? '',
      quiet: quiet,
      summarize: m.notice == null && (m.outgoing || !(blocked ?? Buddies.instance.isBlockedAddress(m.address))),
    );
  }
}
