import 'dart:async';

import 'package:uplink_core/uplink_core.dart';

import 'inbox_network.dart';
import 'linked_account.dart';
import 'phone_account.dart';

/// What the person is told before linking WhatsApp, and in WhatsApp's settings.
const whatsAppWarning =
    'WhatsApp doesn\'t support or allow other apps. Uplink links as another of your devices, the way WhatsApp Web does, through the open-source whatsmeow library. WhatsApp may suspend or ban accounts it finds using unofficial apps. Use it at your own risk.';

/// WhatsApp, linked to the person's account as another device, as WhatsApp Web is: the helper `whatsapp-sidecar`
/// (native/bridges/whatsapp, on whatsmeow, MPL-2.0) speaks native/bridges/whatsapp/PROTOCOL.md.
///
/// The code is scanned under Settings › Linked devices › Link a device, once the person has agreed to the warning
/// ([whatsAppWarning]; lib/ui/inbox/inbox_signin_whatsapp.dart). Unlike Signal, WhatsApp gives a new linked device its
/// recent history. Chats and people are named by JID; messages by WhatsApp's own id.
class WhatsApp extends PhoneAccount {
  WhatsApp({super.soon, super.link, super.folder});

  @override
  String get id => 'whatsapp';
  @override
  String get name => 'WhatsApp';
  @override
  String get helperName => 'whatsapp';
  @override
  LinkedService get there => .whatsApp;

  /// Used locally to match a connection even after a display name changes.
  @override
  String? get portableAccountId => myServiceId?.split('@').first.split(':').first;

  /// The eight-letter code to type on the phone instead, once asked for ([pairWithPhone]).
  String? get pairCode => orNull(news?.signing?.code ?? '');

  /// WhatsApp's "Link with phone number instead": an eight-letter code for [phone] ([pairCode]), typed on the phone.
  Future<String?> pairWithPhone(String phone) async {
    if (helper == null) return null;
    await core.linkedSignInByPhone(there, phone).catchError((_) {});
    await until((it) => it.signing == null || it.signing!.code.isNotEmpty || it.why != null);
    return pairCode;
  }

  @override
  String? wordsOf(LinkedTrouble? why, String? words) => switch (why) {
    .noNumber => 'Type your WhatsApp number with its country code.',
    .ranOut => 'That code ran out. Get a new one.',
    .held => words ?? 'WhatsApp temporarily banned this account.',
    _ => super.wordsOf(why, words),
  };

  @override
  String get lookupHint => 'Full phone number with +country code';
  @override
  bool acceptsLookup(String query) => lookupNumber(query) != null;
}
