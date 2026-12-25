// What the screens and plugin sync need of Microsoft Teams and Google Chat: a sign-in that begins and can be cancelled.
// Interfaces only. The clients behind them are reached through lib/inbox/office_bridge.dart.
import 'inbox_network.dart';

export 'inbox_network.dart';
export '../app_state.dart' show AppState;
export '../app/app_seen.dart' show PacedTimer;

abstract class TeamsConnection extends InboxNetwork {
  String? get portableAccountId;
  TeamsCode? get code;
  Future<TeamsCode?> begin();
  void cancel();
}

abstract class GoogleChatConnection extends InboxNetwork {
  String? get portableAccountId;
  Future<String?> begin();
  Future<void> cancel();
}
