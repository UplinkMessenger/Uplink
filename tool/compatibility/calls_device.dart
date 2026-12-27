import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';

import '../../test/support/listed_friends.dart';
import 'calls_peer.dart';

Buddies contactList(Buddy friend, String name, String me) => Buddies(ListedFriends([friend], name, me));

Future<void> joinRinging(FriendCalls client, VoiceRing ring) => client.joining(ring.channel);

Future<void> stopCalls(FriendCalls client) => client.close();

Future<void> closePhone(SignalPhone phone) async {
  await phone.board.dispose();
  await phone.hub.dispose();
}
