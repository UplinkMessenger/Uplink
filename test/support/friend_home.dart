import 'package:ghost_messaging/friends/buddies.dart';

/// What the home record held of a friend says.
extension FriendHome on Buddy {
  /// 0 with none.
  int get homeCount => home?['n'] as int? ?? 0;

  /// The host of the relay it names; empty with none.
  String get homeHost => Uri.parse((home?['h'] as List?)?.first as String? ?? '').host;
}
