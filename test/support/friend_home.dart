import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/net/home_record.dart';

/// What the home record held of a friend says.
extension FriendHome on Buddy {
  /// 0 with none.
  int get homeCount => home?['n'] as int? ?? 0;

  /// The host of the relay it names; empty with none.
  String get homeHost => (home?['h'] as List? ?? const []).cast<String>().map(hostOfHome).firstWhere((x) => x.isNotEmpty, orElse: () => '');
}
