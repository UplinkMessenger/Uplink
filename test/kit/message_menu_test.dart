// A message's menu as it opens (showMessageChoices in lib/ui/common/menus.dart): right-click, long press, keyboard,
// short windows and right-to-left. test/ui/chat/message_menu_interactions_test.dart has its hover and press colours.

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxReactionRow;
import 'package:ghost_messaging/ui/chat/reaction_stickers.dart';
import 'package:glacier/glacier.dart';

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(RightClick.watch);
  final menu = find.byKey(const ValueKey('choice-menu'));
  final actions = find.byKey(const ValueKey('message-actions'));
  final reactions = find.byKey(const ValueKey('reaction-pick-row'));
  final more = find.byKey(const ValueKey('react-more'));
  final picked = <String>[];
  setUp(picked.clear);

  Widget sample({bool restricted = false}) => Builder(
    builder: (context) {
      void pick(String value) {
        Navigator.of(context, rootNavigator: true).pop();
        picked.add(value);
      }

      const emojis = ['👍', '😂', '❤️', '🔥', '🎉', '🙏', '👋'];
      void open() => showMessageChoices(
        context,
        header: restricted
            ? InboxReactionRow(choices: emojis, mine: const {}, onPick: pick)
            : ReactionPickRow(emojis: emojis, mine: const {'❤️'}, onPick: pick, onMore: () => pick('more')),
        sections: [
          [
            Choice('Reply', LucideMore.reply, () => picked.add('reply')),
            Choice('Reply in thread', Lucide.messageSquare, () => picked.add('thread')),
            Choice('Copy', Lucide.copy, () => picked.add('copy')),
          ],
          [],
          [
            StardustTipChoice(() => picked.add('tip')),
            Choice('Pin to top', Lucide.pin, () => picked.add('pin')),
            Choice('Snooze…', Lucide.clock, () => picked.add('snooze')),
          ],
          [
            Choice('Copy translation', Lucide.copy, () => picked.add('translation')),
            Choice('Show untranslated', LucideMore.languages, () => picked.add('original')),
          ],
          [
            Choice('Report', Lucide.flag, () => picked.add('report')),
            Choice('Delete for everyone', Lucide.trash2, () => picked.add('delete'), danger: true),
          ],
        ],
      );
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTap: open,
        onLongPress: open,
        child: ColoredBox(color: context.tokens.color('app-paper'), child: const SizedBox.expand()),
      );
    },
  );

  Future<void> rightClick(WidgetTester t, Offset at) async {
    await t.tapAt(at, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await settle(t);
  }

  for (final dark in [true, false]) {
    testWidgets('full list, separate strip and keyboard activation (dark: $dark)', (t) async {
      final harness = await SpaceHarness.load(t);
      await harness.shoot(
        t,
        sample(),
        'before',
        dark: dark,
        dir: '../build/message-menus',
        size: const Size(404, 512),
      );
      const point = Offset(90, 54);
      await rightClick(t, point);
      if (autoUpdateGoldenFiles) await harness.again(t, 'flutter', dark: dark, dir: '../build/message-menus');
      expect(t.getTopLeft(menu), point);
      expect(t.getSize(menu).width, lessThan(260));
      expect(t.getSize(menu).height, lessThan(440));
      expect(t.getRect(actions).top, greaterThan(t.getRect(reactions).bottom));
      expect(t.getRect(actions).width, t.getRect(reactions).width);
      expect(find.text('🎉'), findsOneWidget);
      expect(find.text('🙏'), findsNothing);
      expect(t.getCenter(more).dy, t.getCenter(find.text('👍')).dy);
      expect(find.text('A tip for this message'), findsNothing);
      final replyIcon = find.descendant(of: find.byKey(const ValueKey('choice-Reply')), matching: find.byType(AppIcon));
      expect(t.getCenter(replyIcon).dx, greaterThan(t.getTopRight(find.text('Reply')).dx));
      double gap(String a, String b) => t.getCenter(find.text(b)).dy - t.getCenter(find.text(a)).dy;
      expect(gap('Copy', 'Tip stardust'), greaterThan(gap('Reply', 'Reply in thread')));
      expect(gap('Copy', 'Tip stardust'), closeTo(gap('Show original', 'Report'), 1));
      expect(find.text('Delete for everyone').hitTestable(), findsOneWidget);
      expect(picked, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(t);
      expect(picked, ['thread']);
      expect(menu, findsNothing);
      await rightClick(t, point);
      final hold = await t.startGesture(t.getCenter(find.byKey(const ValueKey('react-👍'))));
      await t.pump(const Duration(milliseconds: 120));
      await hold.cancel();
      await t.pump();
      await t.tap(more);
      await settle(t);
      expect(picked.last, 'more');
      expect(menu, findsNothing);
    });
  }

  testWidgets('a fixed network keeps every emoji without a picker', (t) async {
    await pumpScreen(t, await loadSheet(t), sample(restricted: true), AppState(), platform: 'desktop');
    await rightClick(t, const Offset(30, 70));
    expect(find.byKey(const ValueKey('inbox-react-more')), findsNothing);
    expect(more, findsNothing);
    await t.tap(find.text('👋'));
    await settle(t);
    expect(picked, ['👋']);
    expect(menu, findsNothing);
  });

  testWidgets('right-to-left and short windows keep the final action reachable', (t) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      sample(),
      AppState(),
      platform: 'desktop',
      direction: TextDirection.rtl,
      size: const Size(300, 240),
    );
    await rightClick(t, const Offset(296, 236));
    expect(t.getRect(menu).right, lessThan(300));
    expect(t.getRect(menu).bottom, lessThan(240));
    final replyIcon = find.descendant(of: find.byKey(const ValueKey('choice-Reply')), matching: find.byType(AppIcon));
    expect(t.getCenter(replyIcon).dx, lessThan(t.getTopLeft(find.text('Reply')).dx));
    final last = find.byKey(const ValueKey('choice-Delete for everyone'));
    await t.ensureVisible(last);
    await t.pumpAndSettle();
    await t.tap(last);
    await settle(t);
    expect(picked, ['delete']);
  });

  testWidgets('long press retains the touch row and tip hint', (t) async {
    await pumpScreen(t, await loadSheet(t), sample(), AppState());
    await t.longPressAt(const Offset(28, 42));
    await settle(t);
    expect(find.byType(ReactionPickRow), findsOneWidget);
    expect(actions, findsNothing);
    expect(find.text('A tip for this message'), findsOneWidget);
  });
}
