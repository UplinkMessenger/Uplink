import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/friend_directory.dart';
import 'package:uplink_core/uplink_core.dart';

export 'package:uplink_core/uplink_core.dart' show ChatState;

/// What friends and the account's other devices do to the conversations, as [Friends] has the core do it, for a test of the
/// conversations alone.
extension ChatWords on UsernameChats {
  Core get _core => seat.running;

  /// Something a friend wrote; not [fresh], a copy another device of the account passed on.
  Future<ChatKept> textIn(String address, String body, int at, {bool fresh = true, String? mid}) =>
      _core.chatIn(address: address, body: body, at: at, fresh: fresh, mid: mid);

  /// Something the person wrote, on another device where [at] says when; the row it is.
  Future<int> textOut(String address, String body, {int? at, String? mid, ChatState? state}) =>
      _core.chatOut(address: address, body: body, at: at, mid: mid, state: state);
  Future<void> textState(int id, ChatState state) => _core.chatState(id, state);

  /// Another device of the account has read the conversation with [address] up to [at]. Whether that is news here.
  Future<bool> readUpTo(String address, int at) => _core.chatReadUpTo(address, at);
  Map<String, int> readMarks() => {
    for (final chat in all)
      if (FriendDirectory.isUsername(chat.address) && chat.readAt > 0) chat.address: chat.readAt,
  };

  /// What another device is handed of the conversations: all of them, or what was kept in that time.
  Future<List<PastChat>> history({int? since, int? before}) => _core.chatsHistory(most: since == null && before == null ? 300 : null, since: since, before: before);

  /// Keeps what another device holds of a conversation. How many were new.
  Future<int> keepHistory(String address, List<PastRow> rows, {int? readAt}) => _core.chatKeepHistory(address: address, rows: rows, readAt: readAt);
}
