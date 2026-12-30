import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/verified_numbers.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/people/premium_mark.dart';
import 'package:ghost_messaging/ui/people/premium_username_badge.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';

const _id = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

class _Faces extends VerifiedNumbers {
  String name = 'maya';
  String? alias;
  bool paid = true;
  int until = DateTime.now().millisecondsSinceEpoch + 30000;
  final asked = <String>[];
  @override
  core.FaceBadges face(String id, String? username) {
    asked.add('$id/$username');
    return (
      face: (id: _id, username: name),
      verified: true,
      badges: const ['founder'],
      shown: 'founder',
      premium: paid,
      premiumUntil: until,
      displayAs: alias,
      displayUntil: alias == null ? null : until,
    );
  }

  void transfer() {
    paid = false;
    notifyListeners();
  }
}

void main() {
  for (final direction in TextDirection.values) {
    testWidgets(
      'changing profiles cannot carry a registration to another name, $direction',
      (tester) async {
        ListPhone([]).install();
        final source = _Faces();
        final name = ValueNotifier<String?>('maya');
        addTearDown(name.dispose);
        await pumpScreen(
          tester,
          await loadSheet(tester),
          GhostPage(
            title: 'Profile',
            body: Directionality(
              textDirection: direction,
              child: ValueListenableBuilder<String?>(
                valueListenable: name,
                builder: (_, current, _) => PremiumUsernameBadge(
                  id: _id,
                  username: current,
                  numbers: source,
                ),
              ),
            ),
          ),
          AppState()..setTheme('dark'),
          theme: 'dark',
        );
        expect(find.byType(PremiumMark), findsOneWidget);
        for (final invalid in <String?>[
          null,
          '',
          'maya#0001',
          '@maya',
          'alex',
        ]) {
          name.value = invalid;
          await tester.pump();
          expect(find.byType(PremiumMark), findsNothing);
        }
        name.value = 'maya';
        await tester.pump();
        expect(find.byType(PremiumMark), findsOneWidget);
        source.transfer();
        await tester.pump();
        expect(find.byType(PremiumMark), findsNothing);
        expect(find.textContaining('Verified on Monad'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        source.dispose();
      },
    );
  }
}
