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
  final key = '${chat.network}\u001f${chat.id}\u001f${chat.title}\u001f${chat.snippet}\u001f${chat.flag}\u001f${chat.group}${chat.lastFromMe}${chat.service}${chat.stranger}';
  if (_scams.containsKey(key)) return _scams[key];
  if (_scams.length >= 4000) _scams.clear();
  return _scams[key] = _scamOf(chat);
}

final Map<String, String?> _scams = {};

String? _scamOf(InboxChat chat) {
  if (chat.group || chat.lastFromMe && chat.flag == null) return null;
  final flag = chat.flag;
  if (flag != null) return flag;
  final signs = core.scamSigns(chat.title, chat.snippet);
  // Only Telegram's real account (777000, [InboxChat.service]) may have its name.
  if (signs.contains(core.ScamSign.telegram) && !chat.service && chat.network == 'telegram') return 'Pretends to be Telegram';
  if (!chat.stranger) return null;
  final shown = signs.where((s) => s != .telegram);
  return shown.isEmpty ? null : 'Looks like a scam: ${shown.map(_says).join(', ')}';
}
