import 'dart:convert';

import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/standalone/friend_directory.dart';
import 'package:uplink_crypto/crypto.dart';

/// Those of [list] the routes reach, as FriendDirectory.peers gives them, their keys made here in Dart.
List<Map<String, Object>> peersOf(List<Buddy> list, NetKeys mine) => [
  for (final b in list)
    if (const {'yes', 'asked', 'invited'}.contains(b.state))
      if (_public(b) case final public?)
        {
          'id': b.id,
          'address': b.state == 'yes' ? FriendDirectory.addressOf(b.username) : '',
          'key': NetCrypto.netKey(NetCrypto.conversationKey(mine, public)!),
        },
];

List<int>? _public(Buddy b) {
  try {
    final public = base64Decode(b.key);
    return public.length == 33 && NetCrypto.idOf(public) == b.id ? public : null;
  } on FormatException {
    return null;
  }
}
