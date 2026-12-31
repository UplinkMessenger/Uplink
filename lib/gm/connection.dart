import 'package:flutter/foundation.dart';

/// Status exposed by the desktop shell while its Google Messages settings
/// page is registered. Phone linking and this direct session are independent.
abstract interface class GoogleMessagesConnection implements Listenable {
  static const id = 'gmessages';
  static GoogleMessagesConnection? desktop;

  bool get available;
  bool get paired;
  bool get connected;
}

extension GoogleMessagesStatus on GoogleMessagesConnection {
  String get pairingStatus => paired ? (connected ? 'Connected' : 'Paired') : 'Not paired';
}
