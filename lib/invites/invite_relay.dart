/// Speaking to the relay's keeper of waiting invites (services/relay/lib/invites.dart) over the hub: leaving sealed invites for
/// numbers not on Uplink yet, and, on the install that verified a number, taking those left for it.
library;

import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' show Turns;

import '../net/hub_carrier.dart';
import '../net/net.dart';

/// Why the relay could not be asked, or what it refused.
class InviteRelayError implements Exception {
  const InviteRelayError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One question to the relay and its answer: [what] says `{"dir": …}`, and the answer is the message that comes back
/// with the same `dir`, or an error about it.
typedef InviteAsk = Future<Map<String, dynamic>> Function(Map<String, Object?> what);

int _question = 0;

/// The link owns the request and its deadline, including when the relay
/// predates invitations and never answers.
Future<Map<String, dynamic>> askHub(HubCarrier hub, Map<String, Object?> what, {Duration? wait}) async {
  final engine = hub.core.running, number = ++_question;
  await engine.inviteQuestion(number: number, link: hub.link, text: jsonEncode(what), within: wait?.inMilliseconds);
  try {
    final answer = (await engine.inviteReply(number).firstWhere((it) => it != null))!;
    if (answer.away) throw const InviteRelayError("The relay server can't be reached right now.");
    if (answer.error case final error?) throw InviteRelayError(error.isEmpty ? 'The relay server said no.' : error);
    if (answer.reply case final reply?) return jsonDecode(reply) as Map<String, dynamic>;
    throw const InviteRelayError('The relay server did not answer.');
  } finally {
    await engine.inviteFinished(number);
  }
}

/// Asks the relay over the app's own connection, where it is up. Leaving invites needs someone the relay knows (a
/// verified number or a linked account, services/relay/lib/invites.dart), so there is no asking over a connection made for the
/// question with a key of its own: a paired computer has the phone leave them (lib/invites/text_invites.dart), since
/// the phone is what sends the texts anyway.
Future<Map<String, dynamic>> askAnyHub(Map<String, Object?> what) async {
  final own = Net.instance.hub;
  if (own != null) return askHub(own, what);
  throw const InviteRelayError('The relay server can\'t be reached right now.');
}
