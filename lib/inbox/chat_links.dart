import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_state.dart';
import '../chat/kept_lists.dart';

/// Chats marked as one person's: which chats are linked, and which of them the person last chose to write on. What is
/// drawn from it is lib/inbox/merged_chats.dart.
///
/// A chat is named by its address: `<network>:<chat>` for a chat on another network (Telegram's `telegram:123`), and
/// `text:<address>` for a conversation with one person kept with the phone's messages, an Uplink friend's (by their
/// username) or a number's texts. Both stay the same on every device of the account, where a thread's number would not.
///
/// It is kept in the choice [key], which every device of the account joins with its own (lib/chat/kept_lists.dart). What it
/// says, and how it changes, is the core's.
class ChatLinks extends ChangeNotifier {
  ChatLinks._();
  static ChatLinks instance = ChatLinks._();

  /// A fresh one for a test.
  @visibleForTesting
  static void reset([AppState? app]) => instance = ChatLinks._()..app = app;

  /// Where it is kept: the app's choices. The app's own (KeptLists') where none was given.
  AppState? app;
  AppState? get _app => app ?? KeptLists.instance.app;

  /// Whether a link made now is kept: there are choices to keep it in.
  bool get keeps => _app != null;

  /// Match the phone conversation's choice even when it is shown with other services.
  bool get foldReactions => _app?.foldReactions ?? true;

  static const key = 'inbox_links';

  /// The address of a chat on another network, and of a conversation with one person kept with the phone's messages.
  static String chat(String network, String id) => linkedChatAddress(network, id);
  static String text(String address) => linkedChatAddress(null, address);

  // What is kept, and what it says: read again only once it is another.
  String? _kept;
  var _people = <String, ChatPerson>{};
  var _personOf = <String, String>{};

  String get kept => _raw;
  String get _raw => _app?.choice(key, '') ?? '';

  void _read() {
    final kept = _raw;
    if (kept == _kept) return;
    _kept = kept;
    _people = {for (final it in chatPeople(kept)) it.id: it};
    _personOf = {for (final it in _people.values) for (final chat in it.chats) chat: it.id};
  }

  /// The person [address] is linked to; null where it is linked to no one.
  String? personOf(String address) {
    _read();
    return _personOf[address];
  }

  /// The chats linked as [person], in the order they were linked.
  List<String> membersOf(String person) {
    _read();
    return _people[person]?.chats ?? const [];
  }

  /// Every person with any chat linked, by their chats.
  Map<String, List<String>> get people {
    _read();
    return {for (final it in _people.values) it.id: it.chats};
  }

  /// The chat [person] last chose to write on, and when; null where they never chose.
  ({String address, DateTime at})? chosen(String person) {
    _read();
    return switch (_people[person]) {
      ChatPerson(chosen: final address?, :final chosenAt) => (address: address, at: DateTime.fromMicrosecondsSinceEpoch(chosenAt)),
      _ => null,
    };
  }

  /// Links [other] to [address]: both become one person's, with everyone either was linked to already.
  /// Answers the person's id.
  String link(String address, String other) {
    final result = chatLink(kept: _raw, chat: address, other: other, now: _now);
    _write(result.kept);
    return result.person;
  }

  /// Make one account change for the whole picker. Never absorb other chats
  /// linked on another device while the picker was open.
  String? linkSelected(String address, List<String> others) {
    if (!keeps || others.isEmpty || personOf(address) != null ||
        others.any((id) => id == address || personOf(id) != null)) {
      return null;
    }
    var next = _raw;
    late String person;
    for (final other in others) {
      final result = chatLink(kept: next, chat: address, other: other, now: _now);
      next = result.kept;
      person = result.person;
    }
    // Keep replies on the conversation from which linking was requested.
    _write(chatChosen(kept: next, person: person, chat: address, now: _now));
    return person;
  }

  void dismissSuggestions(String address, List<String> others, {bool dismissed = true}) =>
      _write(chatLinkDismissed(kept: _raw, chat: address, others: others, dismissed: dismissed, now: _now));

  /// Takes [address] out of whoever it was linked to. A person left with one chat has no one else to be: that one is
  /// let go too, and the chat stands on its own again.
  void unlink(String address) => _write(chatUnlinked(kept: _raw, chat: address, now: _now));

  /// Every chat of [person] apart again.
  void separate(String person) => _write(chatsSeparated(kept: _raw, person: person, now: _now));

  /// [person] chose to write on [address] from now on, also where it was the last choice: a newer message in another chat
  /// outdoes a choice made before it.
  void choose(String person, String address) => _write(chatChosen(kept: _raw, person: person, chat: address, now: _now));

  /// Links read back from the account's other devices (lib/chat/kept_lists.dart): drawn again.
  void heard() => notifyListeners();

  void _write(String kept) {
    final app = _app;
    if (app == null || kept == _raw) return;
    app.set(key, kept);
    KeptLists.instance.changed();
    KeptLists.instance.linksChanged();
    notifyListeners();
  }

  static int get _now => DateTime.now().microsecondsSinceEpoch;
}
