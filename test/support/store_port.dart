import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/standalone/chats.dart';

import 'fake_friends.dart';

/// A device whose conversations are kept by the app's own store, reached as the app reaches it: what the store's
/// calls answer (lib/standalone/standalone.dart), read as lib/friends/friends.dart reads it. [chats] is opened first.
class StorePort extends FakePort {
  StorePort(super.me, List<Buddy> friends) : chats = UsernameChats(buddies: () => friends);
  final UsernameChats chats;

  /// Each conversation's messages, in the order the device shows them, and whether each is ours.
  Future<Map<String, List<(String, bool)>>> said() async => {
    for (final chat in chats.all)
      if (chat.last != null) chat.address: [for (final row in (await chats.messages(chat.id, 0)).reversed) (row['body'] as String, row['outgoing'] as bool)],
  };

  /// The list of conversations as the device shows it: each with its last line, the newest first.
  Future<List<(String, String)>> sidebar() async => [for (final chat in await chats.sorted()) (chat.address, '${chats.conversation(chat)['snippet']}')];

  @override
  Future<int> storeOut(String address, String words, {int? at, String? id, String? state}) => chats.textOut(address, words, at: at, mid: id, state: state);
  @override
  Future<void> rowState(int id, String state) => chats.textState(id, state);
  @override
  Future<void> dropRow(int id) => chats.dropRow(id);
  @override
  Future<int?> storeIn(String address, String words, int at, {bool fresh = true, String? id, String? score}) async => (await chats.textIn(address, words, at, fresh: fresh, mid: id)).at;
  @override
  Future<List<Held>> history({int? keptSince, int? keptBefore}) async => Friends.heldIn(await chats.historyAnswer(keptSince: keptSince, keptBefore: keptBefore));
  @override
  Future<int> keepHistory(String address, List<PastRow> rows, {int? readAt, List<String?>? ids}) =>
      chats.keepHistory(address, UsernameChats.pastRows(Friends.rowsOf(rows, ids)), readAt: readAt);

  @override
  Future<Map<String, int>?> readMarks() async => chats.readMarks();
  @override
  Future<bool> keepRead(String address, int at) => chats.readUpTo(address, at);
}
