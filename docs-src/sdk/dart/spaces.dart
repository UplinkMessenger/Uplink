import 'dart:io';

import 'package:uplink_sdk/uplink_sdk.dart';

void main() {
  final owner = Keys.fromHex(Platform.environment['UPLINK_KEY'] ?? '');
  final link = Platform.environment['UPLINK_SPACE'] ?? '';

  // #region create
  final space = Space.create('Acme Lobby', owner);
  print(space.link); // https://satellite.im/join/#…: save it, and share it
  // #endregion

  // #region kinds
  final voice = Space.create('Acme Voice', owner).withKind(SpaceKind.voice);
  final ours = Space.create('Acme Lobby', owner).onRelay('relay.acme.example');
  // #endregion

  // #region from-link
  final lobby = Space.fromLink(link);
  print('${lobby.name} ${lobby.kind} ${lobby.relay} ${lobby.ownerId}');
  // #endregion

  // #region members-only
  final paid = Space.createMembersOnly('Acme Pro', owner);
  try {
    print(paid.link);
  } on StateError catch (e) {
    print(e.message); // a members-only space has no link: …
  }
  // #endregion

  print('$voice $ours');
}
