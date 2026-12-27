import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../account/account.dart';
import '../account/strangers.dart';
import '../me/me.dart';
import '../net/net.dart';
import '../sms.dart';
import '../standalone/overlay.dart';
import 'buddies.dart';

/// On the phone: what a paired computer is handed to have friends and circles of its own
/// (lib/desktop/own_calls.dart). Asked across the pairing's own link, which only that computer and this phone
/// can read (it was confirmed by the six digits both showed): the identity's key, the friends by username, the
/// conversations with them, and who this is (username, name, line).
///
/// `{"buddies": "<json>"}` in what is asked is the computer's own list: taken in first, so a friend made there is
/// this phone's too, and one taken off the list there (`gone`, from a computer of the same identity: `id`) is off this
/// one. `{"only": "buddies"}` hands over the list alone (asked each time the two connect), with its mark
/// (lib/desktop/desk_stamp.dart); a computer that says it `have`s that mark is told `same` in the list's place.
Future<Object?> answerHandover(Map<String, Object?> what) async {
  final ask = core.buddyHandoverRead(jsonEncode(what), Net.instance.id);
  if (ask.device case final hd?) (StrangerWatch.instance?.devices ?? StrangerDevices(Account.instance.store)).linked(hd);
  final book = Buddies.instance;
  if (ask.buddies case final list?) {
    await book.join(list, gone: (jsonDecode(ask.gone) as Map).cast<String, int>());
  }
  final me = Me.instance, address = Account.instance.address, accountName = me.username ?? '';
  final mine = address == null ? null : await me.mineKey();
  final core.BuddyOwner owner = (
    address: address, accountName: accountName, mine: mine, lists: me.goodListsKey,
    username: me.username ?? '', name: me.displayName, bio: me.bio, id: Net.instance.id,
  );
  final scalar = ask.whole ? await Sms.instance.identityExport() : null;
  // Capture the list and its stamp inputs together, after waiting for the key.
  final calls = Sms.calls, list = book.json;
  final cards = ask.whole ? const <core.BuddyCard>[] : book.handoverCards;
  final chats = ask.whole && calls is OverlayCalls ? await calls.chats.oldForm() : null;
  return jsonDecode(core.buddyHandoverAnswer(
    owner: owner, cards: cards, have: ask.have, list: list,
    gone: ask.whole ? '' : jsonEncode(book.gone), scalar: scalar, chats: chats,
  )!);
}

/// On a paired computer: where taking on the phone's identity stands (lib/desktop/main.dart's handover), for Settings
/// › Me to say, with a way to ask again. Until it is done the computer's friends, profile and account are the phone's,
/// asked across the link, and nothing here can be signed in.
///
/// [phase] is `waiting` (the phone is not connected), `old` (the phone's Uplink is from before handovers),
/// `asking`, `failed` (with the phone's [problem]: most often that the app is not open on it, since the phone answers
/// in its Dart, which runs only while the app does) or `done`.
class DeskHandover {
  DeskHandover._();
  static final state = ValueNotifier<({String phase, String? problem})>((phase: 'waiting', problem: null));

  /// Asks the phone again now; null where there is no link to ask over.
  static VoidCallback? retry;
}
