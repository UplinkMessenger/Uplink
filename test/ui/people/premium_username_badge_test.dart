import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/accent.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/me/verified_numbers.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/people/premium_mark.dart';
import 'package:ghost_messaging/ui/people/premium_username_badge.dart';
import 'package:glacier/glacier.dart';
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
    return (face: (id: _id, username: name), verified: true, badges: const ['founder'], shown: 'founder', premium: paid, premiumUntil: until, displayAs: alias, displayUntil: alias == null ? null : until);
  }

  void transfer() {
    paid = false;
    notifyListeners();
  }
}

void main() {
  test('a check requires a current exact identity and alias even on a phone-verified account', () {
    final source = _Faces();
    addTearDown(source.dispose);
    for (final input in ['maya#0001', '@maya', 'maya@relay.example', 'Kay', '']) {
      expect(source.registered(_id, input), false);
    }
    expect(source.asked, isEmpty);
    expect(source.registered(_id, 'maya'), true);
    expect(source.registered(_id, 'maya.chen'), false);
    expect(source.registered('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'maya'), false);
    source.until = DateTime.now().millisecondsSinceEpoch;
    expect(source.registered(_id, 'maya'), false);
  });

  testWidgets('a selected handle changes only the matching address and disappears on transfer', (tester) async {
    ListPhone([]).install();
    final source = _Faces()..alias = 'sunrise'..name = 'sunrise';
    final app = AppState()..setTheme('dark');
    final mark = PremiumUsernameBadge(id: _id, username: 'maya', numbers: source);
    await pumpScreen(tester, await loadSheet(tester), GhostPage(title: 'Profile', body: Column(children: [
      usernameLine('@maya', mark, const TextStyle()),
      usernameLine('My contact', null, const TextStyle()),
    ])), app, theme: 'dark');
    expect(find.text('@sunrise'), findsOneWidget);
    expect(find.text('My contact'), findsOneWidget);
    expect(find.byType(PremiumMark), findsOneWidget);
    expect(source.displayAs('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'maya'), isNull);
    source..alias = null..transfer();
    await tester.pump();
    expect(find.text('@maya'), findsOneWidget);
    expect(find.text('@sunrise'), findsNothing);
    expect(find.byType(PremiumMark), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('the check sits between the exact handle and presence until ownership changes', (tester) async {
    ListPhone([]).install();
    final source = _Faces();
    const key = ValueKey('profile-label');
    const line = '@maya · Online';
    await pumpScreen(
      tester,
      await loadSheet(tester),
      ProfileHandleText(
        line,
        labelKey: key,
        mark: PremiumUsernameBadge(id: _id, username: 'maya', numbers: source),
        style: const TextStyle(),
      ),
      AppState(),
    );
    final text = tester.widget<Text>(find.byKey(key));
    expect(text.textSpan!.toPlainText(), '@maya\ufffc · Online');
    expect(find.byType(PremiumMark), findsOneWidget);
    source.transfer();
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(key)).data, line);
    expect(find.byType(PremiumMark), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });

  testWidgets('a registered name follows the accent, explains its meaning and disappears on transfer', (tester) async {
    ListPhone([]).install();
    final source = _Faces();
    final sheets = (await tester.runAsync(AccentSheets.load))!;
    final seen = <Color>{};
    for (final (theme, bubble) in [('dark', 'ink'), ('light', 'purple'), ('dark', 'ghost')]) {
      final app = AppState()
        ..setTheme(theme)
        ..setBubble(bubble);
      await pumpScreen(
        tester,
        sheets.of(app),
        GhostPage(
          title: 'Profile',
          body: Row(
            children: [
              const Text('@maya'),
              PremiumUsernameBadge(id: _id, username: 'maya', numbers: source),
              PremiumUsernameBadge(id: _id, username: 'maya#0001', numbers: source),
            ],
          ),
        ),
        app,
        theme: theme,
      );
      final mark = find.byType(PremiumMark);
      expect(mark, findsOneWidget);
      final t = tester.element(mark).tokens;
      final colors = tester
          .widgetList<CustomPaint>(find.descendant(of: mark, matching: find.byType(CustomPaint)))
          .map((widget) => (widget.painter as DrawnIconPainter).color);
      expect(colors, [t.color('app-accent'), t.color('app-on-accent')]);
      seen.add(colors.first);
    }
    expect(seen, hasLength(3));
    await tester.tap(find.byType(PremiumMark));
    await settle(tester);
    expect(find.textContaining('@maya is registered on Monad'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    source.transfer();
    await tester.pump();
    expect(find.byType(PremiumMark), findsNothing);
    // Dispose the directory and its expiry timer inside the widget clock.
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  });
}
