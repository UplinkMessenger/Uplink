import 'dart:async';

import 'package:uplink_core/uplink_core.dart';

import 'helped_account.dart';
import 'inbox_network.dart';
import 'linked_people.dart';

export 'helped_account.dart' show HelperLink;

/// An account that is a phone's, and lets this device in as another of its own: Signal's and WhatsApp's. The person scans a
/// code with the app there ([qr]). Neither service has an API for other apps; this is the way their own desktop apps go,
/// and may need mending when they change.
abstract class PhoneAccount extends HelpedAccount with LinkedPeople {
  PhoneAccount({super.soon, super.link, super.folder});

  @override
  LinkedService get there;

  @override
  bool get isSealed => false;

  PhoneLink linking(LinkedNews? it) => phoneLink(state: state.name, signing: it?.signing, failed: it?.why != null);

  @override
  InboxStep get step => linking(news).prompt ? .code : .none;

  /// The text to draw as a QR code, while linking.
  String? get qr => linking(news).link;

  /// Asks the helper for a QR code to link this device with ([qr]).
  Future<void> begin() async {
    if (helper == null) return;
    error = null;
    state = .signingIn;
    notifyListeners();
    await core.linkedSignInByCode(there).catchError((_) {});
  }

  @override
  String? wordsOf(LinkedTrouble? why, String? words) => switch (why) {
    .refused => words ?? 'Linking did not finish. Try again.',
    .removed => '$name removed this device. Link it again to carry on.',
    _ => super.wordsOf(why, words),
  };

  @override
  String get nameless => '$name contact';
  @override
  String untitled({required bool isGroup}) => isGroup ? '$name group' : nameless;

  @override
  bool get canBlock => true;
}
