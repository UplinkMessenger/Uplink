import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationRow, ConversationsScreen, HistoryPartNotice;
import 'package:ghost_messaging/sms.dart' show Person;
import 'package:ghost_messaging/ui/chat/skeleton.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../support/list_harness.dart';

// Each skeleton is the real widget
// with stand-in words (lib/ui/common/boned.dart), so here each is measured against the real one. With --update-goldens the
// pictures are build/bones/*.png, bones over the real thing.

Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

Future<void> shot(String name) async {
  if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/$name.png'));
}

void main() {
  setUpAll(_fonts);

  testWidgets('The loading placeholder hides the editable value and keeps its field size', (tester) async {
    final focus = FocusNode();
    final input = TextEditingController(text: 'private words');
    addTearDown(focus.dispose);
    addTearDown(input.dispose);
    final sheet = await loadSheet(tester);
    final field = EditableText(controller: input, focusNode: focus, style: const TextStyle(fontSize: 16),
        cursorColor: const Color(0xff121212), backgroundCursorColor: const Color(0xffffffff));
    await pumpScreen(tester, sheet, Center(child: Boned(label: 'Waiting', child: field)), AppState());
    final before = tester.getRect(find.byType(Boned));
    expect(find.bySemanticsLabel('private words'), findsNothing);
    input.clear();
    await tester.pump();
    expect(tester.getRect(find.byType(Boned)), before);
    expect(find.bySemanticsLabel('Waiting'), findsOneWidget);
  });

  testWidgets('a late history reminder and its dismissal leave the first conversation in place', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone([ListPhone.conversation(9, '+15551230009', 'hi', name: 'Maya')]).install();
    final state = AppState();
    await pumpScreen(tester, sheet, const ConversationsScreen(), state, size: const Size(1280, 800), platform: 'desktop');
    final first = find.byType(ConversationRow).first;
    final before = tester.getRect(first);
    state.setFlag('history_partial', true);
    await settle(tester);
    expect(find.byType(HistoryPartNotice), findsOneWidget);
    expect(tester.getRect(first), before);
    state.setFlag('history_partial', false);
    await settle(tester);
    expect(find.byType(HistoryPartNotice), findsNothing);
    expect(tester.getRect(first), before);
  });

  testWidgets('a known history reminder stays in place throughout loading', (tester) async {
    final sheet = await loadSheet(tester);
    final phone = ListPhone([ListPhone.conversation(9, '+15551230009', 'hi', name: 'Maya')])
      ..held.add('conversationsPage')
      ..install();
    await pumpScreen(tester, sheet, const ConversationsScreen(), AppState()..setFlag('history_partial', true));
    final reminder = find.byType(HistoryPartNotice);
    final first = find.byType(ConversationRow).first;
    final notice = tester.getRect(reminder);
    final top = tester.getTopLeft(first);
    expect(find.byType(SkeletonCards), findsOneWidget);
    await shot('reminder-bones');
    phone.release();
    await settle(tester);
    expect(find.byType(SkeletonCards), findsNothing);
    expect(tester.getRect(reminder), notice);
    expect(tester.getTopLeft(first), top);
    await shot('reminder-real');
  });

  testWidgets('a conversation in bones is the row itself: the same size in every look, with a bar for each line', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    for (final look in Look.values) {
      final state = AppState()..setLook(look);
      await pumpScreen(
        tester,
        sheet,
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SkeletonCards(most: 4, shrink: true),
          for (var i = 0; i < 4; i++) ConversationRow(key: ValueKey(i), conversation: SkeletonCards.standIn(i), onPress: () {}, onLongPress: () {}),
        ]),
        state,
      );
      await shot('conversations-${look.name}');
      final placeholders = tester.widgetList<ConversationRow>(
        find.descendant(of: find.byType(SkeletonCards), matching: find.byType(ConversationRow)),
      );
      expect(placeholders, hasLength(4));
      expect(placeholders.every((row) => row.onPress == null && row.onLongPress == null), isTrue);
      final real = [for (var i = 0; i < 4; i++) tester.getSize(find.byKey(ValueKey(i)))];
      expect(tester.getSize(find.byType(SkeletonCards)).height, real.fold<double>(0, (a, b) => a + b.height));
      expect(tester.getTopLeft(find.byKey(const ValueKey(0))).dy, tester.getSize(find.byType(SkeletonCards)).height);
    }
  });

  for (final slow in [false, true]) {
    testWidgets('Thread fills the placeholder list only when messages are still pending (slow: $slow)', (tester) async {
      const maya = Person(address: '+15551230009', name: 'Maya');
      final phone = ListPhone([ListPhone.conversation(9, maya.address, 'Fresh message', name: maya.name)]);
      phone.messages[9] = [
        {'id': 1, 'kind': 'sms', 'address': maya.address, 'body': 'Fresh message', 'date': DateTime.now().millisecondsSinceEpoch,
          'outgoing': false, 'state': 'sent', 'read': true, 'attachments': const []},
      ];
      if (slow) phone.held.add('messages');
      phone.install();
      final open = ValueNotifier<bool>(false);
      addTearDown(open.dispose);
      await pumpScreen(tester, await loadSheet(tester), ValueListenableBuilder<bool>(
        valueListenable: open,
        builder: (_, visible, _) => visible ? const ThreadScreen(thread: 9, people: [maya]) : const SizedBox(),
      ), AppState());
      final loading = find.byType(SkeletonChat);
      final placeholders = find.descendant(of: loading, matching: find.byType(BoneWhole));
      open.value = true;
      await tester.pump();
      expect(loading, findsOneWidget);
      expect(placeholders, findsOneWidget);
      final newest = tester.getRect(placeholders.first);
      await tester.pump();
      if (slow) {
        expect(placeholders.evaluate().length, greaterThan(1));
        expect(tester.getRect(placeholders.first), newest);
        phone.release();
        await settle(tester);
      }
      expect(loading, findsNothing);
      expect(find.textContaining('Fresh message', findRichText: true), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  /// Where every shape that moves with its words is: the bubbles and the faces.
  List<Rect> bubbles(WidgetTester tester) => [for (final e in find.byType(BoneWhole).evaluate()) tester.getRect(find.byElementPredicate((x) => identical(x, e)))];

  testWidgets('a conversation being read: its own bubbles, each where the real one comes to stand', (tester) async {
    final sheet = await loadSheet(tester);
    const maya = Person(address: '+15551230009', name: 'Maya');
    final phone = ListPhone([ListPhone.conversation(9, maya.address, 'hi', name: maya.name)])..held.add('messages');
    // Keep this single-day fixture clear of midnight. A date separator is
    // known only once messages arrive and would shift the older bubbles.
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    phone.messages[9] = [
      for (var i = 0; i < 16; i++)
        if (StandIn.nth(i) case final m)
          {'id': i + 1, 'kind': 'sms', 'address': maya.address, 'body': m.text, 'date': noon.subtract(Duration(minutes: i * 2)).millisecondsSinceEpoch, 'outgoing': m.mine, 'state': 'sent', 'read': true, 'attachments': const []},
    ];
    phone.install();
    await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [maya]), AppState());
    expect(find.byType(SkeletonChat), findsOneWidget);
    await shot('thread-bones');
    final bones = bubbles(tester);
    phone.release();
    await settle(tester);
    expect(find.byType(SkeletonChat), findsNothing);
    await shot('thread-real');
    final real = bubbles(tester);
    expect(real.length, greaterThan(6));
    // The reply row is reserved before the newest message arrives.
    expect(bones.length, greaterThanOrEqualTo(real.length));
    for (var i = 0; i < real.length; i++) {
      expect(real[i], rectMoreOrLessEquals(bones[i], epsilon: 0.01), reason: 'bubble $i');
    }
  });

  testWidgets('bones are no page: nothing in them is pressed, read aloud or moving, and what is waited for is said', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    var pressed = 0;
    await pumpScreen(tester, sheet, Boned(label: 'Reading it', child: GestureDetector(onTap: () => pressed++, child: const SizedBox(width: 200, height: 50, child: Text('stand-in')))), AppState());
    await tester.tapAt(const Offset(10, 10));
    expect(pressed, 0);
    final handle = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Reading it'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('stand-in')), findsNothing);
    handle.dispose();
    expect(tester.renderObject<RenderBox>(find.byType(Boned)).size, isNotNull);
  });

  testWidgets('settings placeholders keep the chevron and the real row size without a tap handler', (tester) async {
    ListPhone(const []).install();
    final words = boneWords(18);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const BonedRow(press: true),
        SettingRow(label: words, onPress: () {}),
      ]),
      AppState(),
    );
    final rows = find.byType(SettingRow);
    expect(tester.widget<SettingRow>(rows.first).onPress, isNull);
    expect(tester.widget<SettingRow>(rows.first).reserveChevron, isTrue);
    expect(tester.getSize(rows.first), tester.getSize(rows.last));
    expect(tester.getSize(find.text(words).first), tester.getSize(find.text(words).last));
  });
}
