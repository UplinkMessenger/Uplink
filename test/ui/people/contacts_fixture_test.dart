import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/friends.dart';

import '../../support/fake_friends.dart';
import '../../themes_test.dart' show themeScreens;

void main() {
  testWidgets('repeated Contacts visits leave no previous phone connected', (tester) async {
    final phones = <FakePort>[];
    for (final name in ['contacts', 'contacts-friends', 'contacts']) {
      final screen = themeScreens.singleWhere((s) => s.name == name);
      await screen.before!();
      final friends = Friends.instance;
      final phone = friends.port as FakePort;
      phones.add(phone);
      try {
        await tester.pump(const Duration(seconds: 1));
        expect(friends.friends, hasLength(2));
        expect(phone.net.isUp, isTrue);
        expect(phones.where((p) => p.net.isUp), [phone]);
      } finally {
        await screen.after!();
      }
      await tester.pump(const Duration(seconds: 5));
      expect(Friends.ifStarted, isNull);
      expect(friends.friends, isEmpty);
      expect(phones.where((p) => p.net.isUp), isEmpty);
    }
  });
}
