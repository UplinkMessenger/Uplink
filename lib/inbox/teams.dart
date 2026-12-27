import 'dart:async';
import 'dart:io';

import 'package:uplink_core/uplink_core.dart' as core;

import '../files/received_file.dart';
import 'office_wire.dart';
import 'office_runtime.dart';

export 'inbox_models.dart' show TeamsCode;

/// Headless Microsoft Graph client. The core runs the same device-code flow
/// and v1 session as it does for the installed Teams adapter.
class Teams extends OfficeLocal {
  Teams({String? clientId, String? login, String? graph, String? folder, HttpClient? client, Duration? slowDown, bool soon = false})
    : super(
        'teams',
        clientId ?? const String.fromEnvironment('GHOST_TEAMS_CLIENT_ID'),
        {
          'login': ?login,
          'graph': ?graph,
          'folder': ?folder,
          if (slowDown != null) 'slowDown': slowDown.inMilliseconds,
        },
        client,
        soon,
      );

  static const adminNeeded =
      'Your organisation needs its IT admin to approve Uplink before you can sign in. Ask them to allow it in Microsoft Entra, then try again.';
  static String get scopes => core.officeScopes(false).join(' ');
  static String plainOf(String html) => core.officePlain(html);
  String get name => 'Microsoft Teams';
  String get lookupHint => 'Work name or email address';
  DateTime get waitingUntil => view.paused ?? DateTime.fromMillisecondsSinceEpoch(0);
  List<String> get reactionChoices => plan.reactions;
  bool get anyReaction => false;
  Future<TeamsCode?> begin() async {
    await request('begin');
    return code;
  }

  void wantFile(int fileId) => unawaited(fileOf(fileId));
  Future<String?> fileOf(int fileId) async {
    final path = await request('file', {'file': fileId}) as String?;
    if (path != null) await markFromInternet(path);
    return path;
  }
}
