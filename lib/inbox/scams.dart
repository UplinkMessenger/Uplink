/// Spam and scams in chats on Telegram and the other networks.
///
/// A chat is taken out of the list, into Spam, when:
///
/// - the network itself marks the account a scam or a fake (Telegram's own labels, `verification_status`); or
/// - an account names itself Telegram without being Telegram's own; or
/// - someone who is not a contact wrote first (Telegram shows its "Report spam" bar for such a chat) and the newest
///   message shows a sign of one: the come-on and the flirty emoji, the romance opener ("hello dear", "sorry, wrong
///   number"), the "investment" pitch (crypto, forex, trading mentors), the fake Telegram support or giveaway, the
///   money ask (gift cards, sugar daddies, loans), or the too-good job; or the name is dressed for romance: a heart, a
///   kiss or a rose in it, or three emoji or more, whatever the newest message is (a photo, a sticker).
///
/// What shows a sign is the core's to say (native/core/src/strangers/scams.rs). A contact's chat, or a group, is never
/// taken out; "Not spam" puts a chat back for good. Everything is looked at on the device; nothing is reported, blocked
/// or deleted.
library;

import 'package:uplink_core/uplink_core.dart' as core;

import 'inbox.dart';

/// How the row in Spam says a sign, after "Looks like a scam:".
String _says(core.ScamSign sign) => switch (sign) {
      .telegram => 'calls itself Telegram',
      .hearts => 'hearts and roses in the name',
      .dressed => 'a name full of emoji',
      .romance => 'a romance opener',
      .flirt => 'a come-on from a stranger',
      .emoji => 'a flirty emoji',
      .invest => 'an investment pitch',
      .support => 'a fake support or giveaway message',
      .money => 'a money ask',
      .job => 'a too-good job',
    };

/// Why [chat] looks like spam or a scam, in words for its row; null where it does not.
///
/// Remembered for a chat as it stands (its name, its newest words, who it is from): the list asks for every chat at
/// every build, and the signs are a dozen patterns run over the words (docs/reports/performance-audit.md, finding 2).
String? scamOf(InboxChat chat) {
  final key = (chat.network, chat.id, chat.title, chat.snippet, chat.flag, chat.group, chat.lastFromMe, chat.service, chat.stranger, chat.cold);
  if (_scams.containsKey(key)) return _scams[key];
  if (_scams.length >= _cacheLimit) _scams.clear();
  return _scams[key] = _scamOf(chat);
}

final _cacheLimit = core.inboxScamCacheLimit();
final Map<(String, String, String, String, String?, bool, bool, bool, bool, bool), String?> _scams = {};

core.LinkedChat noticeChat(InboxChat c, {int? at}) => (
  id: c.id, title: c.title, at: at ?? c.date.millisecondsSinceEpoch, said: c.snippet, kind: null,
  unread: c.unread, group: c.group, picture: c.avatar, fromMe: c.lastFromMe, muted: c.muted,
  pinned: c.pinned, archived: false, listed: c.listed, invite: false, service: c.service, stranger: c.stranger, cold: c.cold, flag: c.flag,
  channel: c.channel, canSend: c.canSend, adminsWrite: c.adminsWrite,
);

String? _scamOf(InboxChat chat) {
  final reason = core.inboxScam(chat.network, noticeChat(chat));
  if (reason == null) return null;
  if (reason.marked case final flag?) return flag;
  if (reason.pretends) return 'Pretends to be Telegram';
  return 'Looks like a scam: ${reason.signs.map(_says).join(', ')}';
}
