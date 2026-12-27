import 'dart:io';

import 'package:uplink_core/uplink_core.dart' show LinkedService;

import '../app_state.dart';
import 'inbox_network.dart';
import 'phone_account.dart';

/// Signal, linked to the person's account as another device, as Signal Desktop is: the helper `signal-sidecar`
/// (native/bridges/signal, on mautrix-signal's signalmeow and Signal's libsignal, GNU AGPL) speaks
/// native/bridges/signal/PROTOCOL.md. Its code is a `sgnl://linkdevice` address (Settings › Linked devices › Link new
/// device). Signal keeps no history for a new linked device, so what arrives from then on is kept here.
class Signal extends PhoneAccount {
  Signal({super.soon, super.link, super.folder});

  @override
  String get id => 'signal';
  @override
  String get name => 'Signal';
  @override
  String get helperName => 'signal';
  @override
  LinkedService get there => .signal;

  // The helper writes its store and its log at every start, signed in or not, so the folder alone says nothing: what
  // only a linked device has is the chats kept here, or the faces of the people in them.
  @override
  Future<bool> keptHere(AppState app) async => await File('$dir/chats.json').exists() || await Directory('$dir/avatars').exists();

  @override
  String get lookupHint => 'Full username (name.12) or +country code and number';
  @override
  bool acceptsLookup(String query) => lookupNumber(query) != null || RegExp(r'^@?[a-zA-Z0-9_]{3,32}\.\d{2,9}$').hasMatch(query.trim());

  @override
  bool get hasProfiles => true;

  @override
  bool get bringsInParts => true;
}
