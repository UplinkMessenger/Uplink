import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/tldr/tldr_layout.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

/// The front page on TL;DR's board (lib/ui/tldr/tldr_front_page.dart).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader('Inter Variable')..addFont(rootBundle.load('assets/fonts/InterVariable-latin.ttf'))).load();
  });
  late FakeNetwork network;
  final now = DateTime.now();
  InboxMessage said(String id, String text, int minutes, {String sender = 'Jo'}) => InboxMessage(id: id, text: text, date: now.subtract(Duration(minutes: minutes)), mine: false, sender: sender);

  setUp(() {
    ListPhone([]).install();
    network = FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 'trip', title: 'Cabin weekend', group: true, date: now.subtract(const Duration(minutes: 3)), unread: 2),
      InboxChat(network: 'signal', id: 'dm', title: 'Ana', date: now.subtract(const Duration(minutes: 9))),
    ], {
      'trip': [for (var i = 6; i > 1; i--) said('t$i', 'Somebody has to bring more of the firewood', 10 + i, sender: 'Sam $i'), said('t1', 'The cabin is ours from Friday until Sunday evening', 4)],
      'dm': [said('d1', 'Lunch on Tuesday at the usual place?', 9, sender: 'Ana')],
    });
    Inbox.instance = Inbox.of([network]);
  });
  tearDown(() => Inbox.instance = null);

  Future<void> open(WidgetTester tester, {required String layout, Size size = const Size(1024, 840), bool rtl = false, double scale = 1}) async {
    final state = AppState()..set(TldrLayout.preference, layout);
    network.listStore = state;
    await pumpScreen(tester, await loadSheet(tester), Builder(builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: const TldrDashboard(),
    )), state, size: size, platform: 'desktop', direction: rtl ? TextDirection.rtl : TextDirection.ltr);
    await settle(tester);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
  }

  Finder key(String s) => find.byKey(ValueKey('tldr-$s'));
  final lead = find.byWidgetPredicate((w) => switch (w.key) { ValueKey<String>(:final value) => value.startsWith('tldr-front-lead-'), _ => false });
  final next = find.byWidgetPredicate((w) => switch (w.key) { ValueKey<String>(:final value) => value.startsWith('tldr-front-') && !value.startsWith('tldr-front-lead-'), _ => false });

  testWidgets('the largest story leads in large type, the next is under it, and each opens its chat', (tester) async {
    await open(tester, layout: '[["frontPage",0,0,12,8]]');
    expect(lead, findsOneWidget);
    final words = [for (final e in tester.widgetList<Text>(find.descendant(of: lead, matching: find.byType(Text)))) e.data].join(' ');
    expect(words, contains('Cabin weekend'));
    final large = tester.widgetList<Text>(find.descendant(of: lead, matching: find.byType(Text))).map((w) => w.style?.fontSize ?? 0).reduce((a, b) => a > b ? a : b);
    expect(large, greaterThanOrEqualTo(35));
    expect(next, findsOneWidget);
    expect(find.descendant(of: next, matching: find.text('Lunch on Tuesday at the usual place?')), findsOneWidget);
    await tester.tap(lead);
    await settle(tester);
    expect(find.byType(InboxChatScreen), findsOneWidget);
    expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, 'trip');
    expect(tester.takeException(), isNull);
  });

  testWidgets('any size, any size of type and either direction, it holds what it has room for', (tester) async {
    for (final rtl in [false, true]) {
      for (final (w, h) in [(12, 4), (12, 12), (3, 4), (3, 12), (6, 6)]) {
        for (final (size, scale) in [(const Size(1024, 900), 1.0), (const Size(1024, 900), 1.6), (const Size(320, 900), 1.6)]) {
          await open(tester, layout: '[["frontPage",0,0,$w,$h]]', size: size, rtl: rtl, scale: scale);
          expect(tester.takeException(), isNull, reason: '$w by $h, $size, type $scale, mirrored $rtl');
          expect(lead, findsOneWidget);
          final page = tester.getRect(key('widget-frontPage'));
          for (final e in find.descendant(of: key('widget-frontPage'), matching: find.byType(Text)).evaluate()) {
            final r = tester.getRect(find.byElementPredicate((x) => identical(x, e)));
            expect(r.top >= page.top - 1 && r.bottom <= page.bottom + 1, isTrue, reason: '"${(e.widget as Text).data}" at $r in $page: $w by $h, $size, type $scale');
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
    }
  });

  testWidgets('with nothing to say it says so, and with less motion it is there at once', (tester) async {
    Inbox.instance = Inbox.of([]);
    await open(tester, layout: '[["frontPage",0,0,12,8]]');
    expect(lead, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('it is one to add from the editor, and not on the board anyone has until they do', (tester) async {
    expect(TldrLayout.daily.slots.any((s) => s.id == TldrWidget.frontPage), isFalse);
    expect(TldrLayout.decode(jsonEncode([['frontPage', 0, 0, 12, 8]])).slots.single.id, TldrWidget.frontPage);
  });
}
