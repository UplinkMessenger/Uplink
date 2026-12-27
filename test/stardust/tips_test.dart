import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/stardust/tips.dart';
import 'package:ghost_messaging/ui/motion/motion.dart';
import 'package:ghost_messaging/ui/wallet/tips_ui.dart';
import 'package:uplink_core/uplink_core.dart' show ChatKind, tipText;

import '../support/list_harness.dart';
import '../support/open_chat.dart';
import '../support/still_clock.dart';
import '../support/stardust_relay.dart';

/// Tips on messages (GMFB-161; lib/stardust/tips.dart, lib/ui/wallet/tips_ui.dart): the line a chat by username is told of a
/// tip in, folded onto its message; a badge that counts only what the relay says was paid; and the tip page, drawn
/// both ways round.
Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

Message _m(int id, String body, {bool outgoing = false, String address = '@maya'}) =>
    Message(id: id, kind: 'sms', address: address, body: body, date: DateTime(2026, 12, 12, 10, id), outgoing: outgoing, state: outgoing ? 'sent' : 'received');

Map<String, String> _wordsOf(String lang) {
  final en = Words.parseArb(File('assets/l10n/app_en.arb').readAsStringSync());
  final there = Words.parseArb(File('assets/l10n/app_$lang.arb').readAsStringSync());
  return {
    for (final e in there.entries)
      if (en[e.key] case final english? when e.value.trim().isNotEmpty) english: e.value,
  };
}

void main() {
  setUpAll(_fonts);
  final tip1 = 'a1' * 16, tip2 = 'b2' * 16, maya = 'c3' * 16, me = 'd4' * 16;

  group('the tip line', () {
    String line(int n, String on, String id) => tipText(amount: n, on: on, id: id);
    const chart = 'Here is the chart for Friday';

    test('says the amount, the message and the tip, and is read back on that message', () async {
      final words = line(25, chart, tip1);
      expect(words, 'Tipped ✦25 to “Here is the chart for Friday” · tip $tip1');
      final row = (await drawn([_m(2, words, outgoing: true), _m(1, chart)], kind: ChatKind.friend)).single;
      expect(row.look.tips.single, (id: tip1, by: '', amount: 25), reason: 'yours');
      final picture = Message(id: 1, kind: 'sms', address: '@maya', body: '', date: DateTime(2026), outgoing: false, state: 'received', attachments: const [Attachment(id: 1, type: 'image/png')]);
      expect((await drawn([_m(2, line(5, '', tip2)), picture], kind: ChatKind.friend)).single.look.tips.single, (id: tip2, by: '@maya', amount: 5));
    });

    test('anything else is not one', () async {
      for (final (words, reason) in [
        ('Tipped ✦25 to “hi”', 'no tip id'),
        ('Tipped ✦0 to “hi” · tip $tip1', 'nothing'),
        ('Tipped ✦25 to hi · tip $tip1', 'no quote'),
      ]) {
        final rows = await drawn([_m(2, words), _m(1, 'hi')], kind: ChatKind.friend);
        expect([for (final row in rows) row.look.tips.length], [0, 0], reason: reason);
      }
      expect(await drawn([_m(2, line(25, chart, tip1)), _m(1, chart)]), hasLength(2), reason: 'only a friend by username is tipped');
    });
  });

  group('the badge counts only what was paid', () {
    test('a tip the relay doesn\'t know adds nothing; one it knows, by whom and to whom it says', () async {
      String chat(String id) => tipHashInChat(me, maya, id);
      final r = StardustRelay()..paid(tip1, from: me, to: maya, n: 25, of: chat(tip1));
      final clock = StillClock(), book = TipBook(stardust: TipsPaid(r, seat: clock.core()));
      final said = [TipSaid(id: tip1, by: me, n: 25), TipSaid(id: tip2, by: me, n: 500)];
      expect(book.tally(said, author: maya, hashOf: chat), TipTally.none, reason: 'not asked yet');
      await clock.pass(const Duration(seconds: 1));
      final t = book.tally(said, author: maya, hashOf: chat);
      expect([t.n, t.people], [25, 1], reason: 'the 500 was never paid');
      final mine = [TipSaid(id: tip1, by: '', n: 25)];
      expect(book.tally(mine, author: maya, hashOf: chat, me: me), t, reason: 'the blank sender stands for me');
      expect(book.tally(mine, author: maya, hashOf: chat), TipTally.none, reason: 'an unknown sender cannot claim my receipt');
      expect(book.tally(mine, author: maya, hashOf: chat, me: 'old', same: (a, b) => a == me && b == 'old'), t, reason: 'the account may know an older id');
      expect(book.tally([TipSaid(id: tip1, by: maya, n: 25)], author: maya, hashOf: chat).isEmpty, isTrue, reason: 'said by someone else than who paid it');
      expect(book.tally(said, author: me, hashOf: chat).isEmpty, isTrue, reason: 'paid to someone else than this message\'s writer');
      expect(book.tally(said, author: maya, hashOf: (id) => tipHashInChat(me, 'e6' * 16, id)).isEmpty, isTrue, reason: 'paid in another chat');
      expect(book.tally(said, author: maya, hashOf: (_) => tipHashInSpace('room', 'm1')).isEmpty, isTrue, reason: 'paid for another message');
      expect(r.tipsAsked, 1);
      await clock.pass(const Duration(seconds: 50));
      expect(r.tipsAsked, 1, reason: 'one unknown is asked again only after a minute');
      r.paid(tip2, from: me, to: maya, n: 500, of: chat(tip2));
      await clock.pass(const Duration(seconds: 20));
      expect(book.tally(said, author: maya, hashOf: chat), const TipTally(525, 1), reason: 'which was slower to be final');
    });

    test('the hashes the relay keeps are the same either way round, and differ by tip and by message', () {
      expect(tipHashInChat(me, maya, tip1), tipHashInChat(maya, me, tip1));
      expect(tipHashInChat(me, maya, tip1), isNot(tipHashInChat(me, maya, tip2)));
      expect(tipHashInSpace('room', 'm1'), isNot(tipHashInSpace('room', 'm2')));
      expect(tipHashInSpace('room', 'm1'), matches(RegExp(r'^[0-9a-f]{64}$')));
    });
  });

  group('drawn', () {
    tearDown(() {
      Me.instance.seedSouls(0);
      Words.instance.setForTest('en', const {});
    });

    for (final way in TextDirection.values) {
      testWidgets('the badge: the sign at the start of its line, the sum, how many people (${way.name})', (tester) async {
        final sheet = await loadSheet(tester);
        await pumpScreen(
          tester,
          sheet,
          const Center(child: TipBadge(tally: TipTally(130, 3))),
          AppState(),
          direction: way,
        );
        expect(find.text('130 · 3'), findsOneWidget);
        final flame = tester.getCenter(find.byKey(const ValueKey('tip-badge'))).dx;
        final sum = tester.getCenter(find.text('130 · 3')).dx;
        // The sign leads the line: at its left reading left to right, at its right mirrored.
        final signX = tester.getTopLeft(find.byKey(const ValueKey('tip-badge'))).dx;
        expect(way == TextDirection.ltr ? sum > signX : sum < tester.getTopRight(find.byKey(const ValueKey('tip-badge'))).dx, isTrue);
        expect(flame, isNonZero);
      });

      testWidgets('the tip page: amounts, another, what reaches them after Uplink\'s 5% (${way.name})', (tester) async {
        final sheet = await loadSheet(tester);
        final v2 = TipsPaid(StardustRelay());
        Me.instance.seedSouls(900);
        if (way == TextDirection.rtl) Words.instance.setForTest('ar', _wordsOf('ar'));
        await pumpScreen(tester, sheet, TipScreen(to: maya, name: 'Maya', hashFor: (_) => '1' * 64, said: (_, _) async => true, stardust: v2), AppState(), direction: way);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        for (final a in tipChoices) {
          expect(find.byKey(ValueKey('tip-amount-$a')), findsOneWidget);
        }
        final hint = tester.widget<Text>(find.byKey(const ValueKey('tip-hint'))).data!;
        if (way == TextDirection.ltr) expect(hint, 'Maya gets 24; Uplink keeps 5%.', reason: '25 picked first, 5% of it kept');
        // Laid out from the start of the line: the first amount at the left, or mirrored at the right.
        final first = tester.getCenter(find.byKey(const ValueKey('tip-amount-5'))).dx, last = tester.getCenter(find.byKey(const ValueKey('tip-amount-500'))).dx;
        expect(way == TextDirection.ltr ? first < last : first > last, isTrue);
        await tester.tap(find.byKey(const ValueKey('tip-amount-100')));
        await tester.pump();
        if (way == TextDirection.ltr) expect(tester.widget<Text>(find.byKey(const ValueKey('tip-hint'))).data, 'Maya gets 95; Uplink keeps 5%.');
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/tips/tip-page-${way.name}.png'));
      });
    }

    testWidgets('a tip paid goes out of Tip and down into the badge under its message', (tester) async {
      final sheet = await loadSheet(tester);
      final stardust = TipsPaid(StardustRelay()), was = TipBook.instance, book = TipBook.instance = TipBook(stardust: stardust);
      addTearDown(() {
        TipBook.instance = was;
        book.dispose();
      });
      Me.instance.seedSouls(900);
      final said = <(int, String)>[];
      final chat = GlobalKey();
      await pumpScreen(
        tester,
        sheet,
        ListenableBuilder(
          key: chat,
          listenable: book,
          builder: (context, _) => Align(alignment: Alignment.topLeft, child: TipBadge(message: 'm1', tally: TipTally(said.isEmpty ? 0 : said.single.$1, 1))),
        ),
        AppState(),
      );
      final page = TipScreen(message: 'm1', to: maya, name: 'Maya', hashFor: (_) => '1' * 64, said: (n, id) async {
        said.add((n, id));
        return true;
      }, stardust: stardust);
      unawaited(Navigator.of(chat.currentContext!).push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => page)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('tip-badge')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tip-amount-100')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tip-send')));
      await tester.pump();
      expect(said.single.$1, 100);
      book.tally([TipSaid(id: said.single.$2, by: '', n: 100)], author: maya, hashOf: (_) => '1' * 64);
      expect(Places.coming.value, contains(Places.money('m1')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('tip-badge')), findsOneWidget, reason: 'the page is closed and the badge is there to land in');
      expect(Places.coming.value, isNotEmpty);
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(Places.coming.value, isEmpty);
      expect(find.text('100'), findsOneWidget);
      expect(find.byType(TipScreen), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('where the relay takes no tips, the page says so and Tip can\'t be pressed', (tester) async {
      final sheet = await loadSheet(tester);
      final r = StardustRelay()..hold = null;
      Me.instance.seedSouls(900);
      await pumpScreen(tester, sheet, TipScreen(to: maya, name: 'Maya', hashFor: (_) => '1' * 64, said: (_, _) async => true, stardust: TipsPaid(r)), AppState());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const ValueKey('tip-hint'))).data, 'Tips aren\'t taken on this relay yet.');
    });
  });
}
