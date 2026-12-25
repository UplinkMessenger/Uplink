// Controls over a chat's messages: mentions, snoozing, the message menu, the banner of a new message, and the button
// back to the latest. lib/ui/chat/thread.dart is the chat they sit in.
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/app/island_notice.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/chat/jump_to_latest.dart';
import 'package:ghost_messaging/ui/chat/mention_field.dart';
import 'package:ghost_messaging/ui/chat/message_banner.dart';
import 'package:ghost_messaging/ui/chat/message_popover.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart';
import 'package:ghost_messaging/ui/chat/snooze_ui.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';

void main() {
  test('Picking and backspacing a mention in the middle preserves both neighbours and their identities', () {
    final c = MentionController();
    addTearDown(c.dispose);
    c.load('@Ann @ma @Dan', const [Mention(0, 4, 'ann'), Mention(9, 4, 'dan')]);
    c.selection = const TextSelection.collapsed(offset: 8);
    c.pick(c.query!, const MentionPerson(id: 'maya', name: 'Maya'));
    expect(c.text, '@Ann @Maya @Dan');
    expect(c.mentions, const [Mention(0, 4, 'ann'), Mention(5, 5, 'maya'), Mention(11, 4, 'dan')]);
    c.value = const TextEditingValue(text: '@Ann @May @Dan', selection: TextSelection.collapsed(offset: 9));
    expect(c.text, '@Ann  @Dan');
    expect(c.selection.baseOffset, 5);
    expect(c.mentions, const [Mention(0, 4, 'ann'), Mention(6, 4, 'dan')]);
  });

  testWidgets('Unsnoozing a message from its menu leaves another reminder in the same chat intact', (t) async {
    ListPhone([]).install();
    final app = AppState();
    final z = Snoozed.instance
      ..reset()
      ..start(app);
    addTearDown(z.reset);
    final chat = Snoozed.text(45);
    final until = DateTime.now().add(const Duration(hours: 1));
    for (final id in ['demo', 'other']) {
      z.snoozeMessage(chat, id, until, title: 'Meeting', words: 'Read $id');
    }
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: Builder(
          builder: (ctx) => GestureDetector(
            onTap: () => showChoices(
              ctx,
              choices: [snoozeMessageChoice(ctx, chat: chat, id: 'demo', title: 'Meeting', words: 'Read demo')],
            ),
            child: const Text('Reminders'),
          ),
        ),
      ),
      app,
    );
    await t.tap(find.text('Reminders'));
    await settle(t);
    expect(find.textContaining('Until '), findsOneWidget);
    await t.tap(find.text('Unsnooze'));
    await settle(t);
    expect(z.messageUntil(chat, 'demo'), isNull);
    expect(z.messageUntil(chat, 'other')?.millisecondsSinceEpoch, until.millisecondsSinceEpoch);
    expect(find.text('Snooze taken off'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    z.reset();
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('A message menu moves above its bubble when the safe area shrinks and still dispatches once', (t) async {
    var actions = 0;
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: Builder(
          builder: (ctx) => GestureDetector(
            onTap: () => showMessagePopover(
              ctx,
              bubble: const Rect.fromLTWH(14, 342, 128, 58),
              outgoing: false,
              choices: [Choice('Reply here', Lucide.messageSquare, () => actions++)],
            ),
            child: const Text('A message'),
          ),
        ),
      ),
      AppState(),
      size: const Size(420, 600),
    );
    await t.tap(find.text('A message'));
    await t.pumpAndSettle();
    final action = find.text('Reply here');
    expect(t.getTopLeft(action).dy, greaterThan(400));
    t.view.padding = const FakeViewPadding(bottom: 390);
    await t.pumpAndSettle();
    expect(t.getBottomRight(action).dy, lessThan(342));
    await t.tap(action);
    await t.pumpAndSettle();
    expect(actions, 1);
    expect(action, findsNothing);
  });

  testWidgets('A network banner uses initials for missing or unreadable pictures and expires', (t) async {
    IslandNotices.latest.value = null;
    addTearDown(() => IslandNotices.latest.value = null);
    await pumpScreen(t, await loadSheet(t), const MessageBanner(hasIsland: false), AppState());
    Future<void> receive(Uint8List? picture) async {
      IslandNotices.latest.value = IslandNotice(
        key: 'network:test',
        who: 'Robin',
        said: 'Meeting soon',
        picture: picture,
      );
      await settle(t);
      expect(find.text('Meeting soon'), findsOneWidget);
    }

    await receive(null);
    expect(t.widget<ProfileFace>(find.byType(ProfileFace)).name, 'Robin');
    await receive(Uint8List(0));
    expect(t.widget<ProfileFace>(find.byType(ProfileFace)).name, 'Robin');
    await receive(Uint8List.fromList([1, 2, 3]));
    final image = find.descendant(of: find.byType(MessageBanner), matching: find.byType(Image));
    final source = t.widget<Image>(image).image as ResizeImage;
    expect(source.width, 76);
    final ctx = t.element(image);
    Object? error;
    await t.runAsync(() => precacheImage(source, ctx, onError: (e, _) => error = e));
    await settle(t);
    expect(error, isNotNull);
    expect(t.widget<ProfileFace>(find.byType(ProfileFace)).name, 'Robin');
    await t.pump(IslandNotices.duration);
    expect(IslandNotices.latest.value, isNull);
    // It leaves the way it came.
    await settle(t);
    expect(find.text('Meeting soon'), findsNothing);
  });

  testWidgets(
    'Changing timeline controller keeps separate reading positions and the Dial-Up badge resets at the foot',
    (t) async {
      ScrollMemory.clear();
      addTearDown(ScrollMemory.clear);
      final first = ScrollMemory.controllerFor(() => 'sms:1'), second = ScrollMemory.controllerFor(() => 'sms:2');
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final feed = ValueNotifier((chat: 1, count: 0));
      addTearDown(feed.dispose);
      final sheet = await loadSheet(t);
      final bevel = TokenSheet.kept([
        ...sheet.rules,
        ...TokenSheet.parse(':root { --app-chrome-style: bevel; --app-danger: #ffe9da; }').rules,
      ]);
      await pumpScreen(
        t,
        bevel,
        Center(
          child: SizedBox(
            height: 470,
            child: ValueListenableBuilder(
              valueListenable: feed,
              builder: (context, value, _) {
                final c = value.chat == 1 ? first : second;
                return JumpToLatest(
                  controller: c,
                  chat: 'sms:${value.chat}',
                  incoming: [for (var i = value.count; i >= 0; i--) i],
                  child: ListView.builder(
                    key: ValueKey(value.chat),
                    controller: c,
                    itemCount: 200,
                    itemExtent: 64,
                    reverse: true,
                    itemBuilder: (_, i) => Text('Message $i'),
                  ),
                );
              },
            ),
          ),
        ),
        AppState(),
      );
      final jump = find.byKey(const ValueKey('jump-to-latest')).hitTestable();
      await first.animateTo(0, duration: const Duration(milliseconds: 150), curve: Curves.linear);
      expect(first.position.isScrollingNotifier.value, isFalse);
      first.jumpTo(1200);
      await settle(t);
      expect(jump, findsOneWidget);
      feed.value = (chat: 1, count: 102);
      await settle(t);
      final badge = find.text('99+');
      expect(t.widget<Text>(badge).style!.color!.computeLuminance(), lessThan(.10));
      feed.value = (chat: 2, count: 0);
      await settle(t);
      expect(jump, findsNothing);
      expect(first.hasClients, isFalse);
      expect(ScrollMemory.of('sms:1')?.offset, 1200);
      second.jumpTo(950);
      await settle(t);
      expect(jump, findsOneWidget);
      await t.tap(jump);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await settle(t);
      expect(jump, findsNothing);
      expect(second.offset, 0);
      expect(ScrollMemory.of('sms:2'), isNull);
      expect(ScrollMemory.of('sms:1')?.offset, 1200);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Loading rows expose no actions until a real contact or message is available', (t) async {
    final phone = ListPhone([ListPhone.conversation(1, '+15550100222', 'Hello', name: 'Lee')])
      ..contacts.add({'name': 'Lee', 'address': '+15550100222'})
      ..held.add('searchContacts')
      ..install();
    Inbox.instance = Inbox.of([]);
    addTearDown(() => Inbox.instance = null);
    final sheet = await loadSheet(t);
    final app = classicListState();
    await pumpScreen(t, sheet, const ComposeScreen(), app);
    await t.pump(const Duration(milliseconds: 500));
    final blanks = find.descendant(of: find.byType(BonedList), matching: find.byType(GlacierPressable));
    expect(blanks, findsWidgets);
    expect(t.widgetList<GlacierPressable>(blanks).every((b) => b.onPressed == null), isTrue);
    phone.release();
    await settle(t);
    expect(blanks, findsNothing);
    final contact = find.ancestor(of: find.text('Lee'), matching: find.byType(GlacierPressable));
    expect(t.widget<GlacierPressable>(contact.first).onPressed, isNotNull);

    await t.pumpWidget(const SizedBox());
    phone.held.add('messages');
    await pumpScreen(
      t,
      sheet,
      const ThreadScreen(
        thread: 1,
        people: [Person(address: '+15550100222', name: 'Lee')],
      ),
      app,
    );
    await t.pump(const Duration(milliseconds: 500));
    final skeleton = find.byType(SkeletonChat);
    expect(skeleton, findsOneWidget);
    final actions = find.descendant(
      of: skeleton,
      matching: find.byWidgetPredicate(
        (w) => w is GestureDetector && (w.onLongPress != null || w.onSecondaryTap != null),
      ),
    );
    expect(actions, findsNothing);
    phone.release();
    await settle(t);
    expect(skeleton, findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
