import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../account/account.dart';
import '../account/strangers.dart';
import '../desktop/desk_stamp.dart';
import '../desktop/own_calls.dart' show DeskOwnCalls;
import '../me/me.dart';
import 'package:uplink_crypto/crypto.dart';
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
  // The computer's name on the hub: one of the account's own, sending it copies, whether or not it is signed in to the
  // account (lib/account/strangers.dart).
  final hd = what['hd'];
  if (hd is String) (StrangerWatch.instance?.devices ?? StrangerDevices(Account.instance.store)).linked(hd);
  final theirs = what['buddies'];
  final b = Buddies.instance;
  // Read as it is given, never from before a wait: what friends say goes on coming while the key below is read.
  String list() => jsonEncode([for (final x in b.all) x.toJson()]);
  if (theirs is String && theirs.isNotEmpty) {
    // Kept only where theirs brought something: the same list was written again, the routes read again and everyone
    // here told, each time a computer asked.
    if (what['id'] case final String id when id == Net.instance.id) {
      final gone = Buddies.readGone(what['gone'])..removeWhere((id, at) => (b.gone[id] ?? -1) >= at);
      if (gone.isNotEmpty) await b.takeStandings(taken: gone);
    }
    final had = list(), merged = DeskOwnCalls.mergeBuddies(had, theirs, gone: b.gone);
    if (merged != had) await b.takeAll(merged);
  }
  // The Uplink account this phone is signed in to, by its address and username only (never its words or password):
  // the computer asks to be signed in to the same one, and warns before another, which would make the two different
  // people.
  final account = {'a': Account.instance.address ?? '', 'u': Account.instance.address == null ? '' : (Me.instance.username ?? '')};
  // And the key the account's devices seal copies of their conversations to each other with (made from the words; it
  // opens none of the account's other keys): without it the computer could neither send its own messages on to the
  // phone nor open the phone's, so what was sent on the phone never showed there.
  if (Account.instance.address != null) {
    final mine = await Me.instance.mineKey();
    if (mine != null) account['m'] = NetCrypto.hex(mine);
    if (Me.instance.goodListsKey case final key when key.isNotEmpty) account['l'] = key;
  }
  final me = Me.instance;
  // Who this is, with each sync too: the computer is the same person, by the same username and name.
  final who = {'u': me.username ?? '', 'n': me.displayName, 'b': me.bio, if (Net.instance.id != null) 'id': Net.instance.id};
  if (what['only'] == 'buddies') {
    // The mark leaves out when each was heard, which a request told again moves by itself, and the order they stand in:
    // neither is anything a computer takes in (DeskOwnCalls.mergeBuddies).
    final mark = deskStamp([for (final x in [...b.all]..sort((m, n) => m.id.compareTo(n.id))) x.toJsonUndated()]);
    // With the very list it is the mark of: one friend more in the mark than in the list, and the computer, told `same`
    // from then on, would never hear of them.
    return {if (what['have'] == mark) 'same': 1 else ...{'buddies': list(), 'gone': b.gone}, 'stamp': mark, 'account': account, 'me': who};
  }
  final scalar = await Sms.instance.identityExport();
  final calls = Sms.calls;
  return {
    'scalar': NetCrypto.hex(scalar),
    'buddies': list(),
    if (calls is OverlayCalls) 'chats': jsonDecode(utf8.decode(await calls.chats.oldForm())),
    'me': who,
    'account': account,
  };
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
