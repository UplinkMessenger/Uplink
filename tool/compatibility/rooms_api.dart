// The few handles that changed since the release. The scenario and assertions are shared.
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/space_facts.dart';

Future<String?> roomLink(Circles circles, InviteWords words, String word) => words.resolve(word, circles: circles);

Future<Circle?> roomInvite(Circles circles, String link) async {
  final offered = await circles.offerLink(link);
  final invite = offered?.invite;
  if (invite == null || !invite.link || offered?.held != null) return null;
  return circles.acceptInvite(invite.seed);
}

bool roomJoined(Circles circles, Circle circle) => circle.line.open;

int roomEpoch(Circles circles, String seed) => circles.keys.lacking(seed) ? 0 : circles.keys.known(seed);

HangoutStore roomStore(Circles circles) => HangoutStore(circles.seat);

void roomPolicy(Circles circles, HangoutRoom room) {
  room.facts = () => factsFrom(circles, room.channel);
}

Future<void> closeRoomHub(HubCarrier hub) => hub.dispose();
