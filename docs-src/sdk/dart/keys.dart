import 'dart:io';

import 'package:uplink_sdk/uplink_sdk.dart';

void main() {
  // #region make
  final keys = Keys.generate();
  print(keys.id); // its name: 32 hex digits, what everyone sees it as
  // Store private keys in a secret store. Only share public identifiers.
  // #endregion

  // #region load
  final mine = Keys.fromHex(Platform.environment['UPLINK_KEY'] ?? '');
  // #endregion

  // #region public
  print(mine.publicHex); // the public key, 66 hex digits: what a space's link names as its owner
  // #endregion
}
