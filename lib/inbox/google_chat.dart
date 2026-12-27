import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;

import 'office_wire.dart';
import 'office_runtime.dart';

/// Headless Google Chat client. A test can supply loopback services while
/// exercising the same PKCE, directory, thread and session logic in Rust.
class GoogleChat extends OfficeLocal {
  GoogleChat({
    HttpClient? client,
    bool soon = false,
    String? clientId,
    String? clientSecret,
    String? authUrl,
    String? tokenUrl,
    String? revokeUrl,
    String? chatBase,
    String? peopleBase,
  }) : super(
         'googlechat',
         clientId ?? const String.fromEnvironment('GHOST_GCHAT_CLIENT_ID'),
         {
           'clientSecret': clientSecret ?? const String.fromEnvironment('GHOST_GCHAT_CLIENT_SECRET'),
           'authUrl': ?authUrl,
           'tokenUrl': ?tokenUrl,
           'revokeUrl': ?revokeUrl,
           'chatBase': ?chatBase,
           'peopleBase': ?peopleBase,
         },
         client,
         soon,
       );

  static List<String> get scopes => core.officeScopes(true);
  static String challengeOf(String verifier) => core.officeChallenge(verifier);
  String get name => 'Google Chat';
  String get lookupHint => 'Google Workspace directory · name or email';
  Future<String?> begin() async => await request('begin') as String?;
  bool get hasThreads => plan.google;
  bool threadsIn(String chat) => core.officeThreads(plan.google, chats.where((c) => c.id == chat).firstOrNull?.group ?? false);
  @override
  bool canDeleteForEveryone(String chat, InboxMessage message) => core.officeDelete(mine: message.mine, sent: message.state == 'sent', googleAdapter: true);
}
