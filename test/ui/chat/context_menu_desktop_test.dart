// Right-click, the Menu key and Shift+F10 on a computer: the menu opens at the pointer or the focused row, and offers
// what is under it, be it a message, a picture, a link, selected words or a draft.
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/emoji/emoji_data.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/plugins/plugin.dart' show ShownText;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart' show showMembersDrawer;
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/chat/emoji_picker.dart' show pickReaction;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/markdown_field.dart' show MarkdownController;
import 'package:ghost_messaging/ui/chat/media_menu.dart';
import 'package:ghost_messaging/ui/chat/merged_chat_ui.dart';
import 'package:ghost_messaging/ui/shell/nav_history.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/people/souls.dart' show showSouls;
import 'package:ghost_messaging/ui/chat/sticker_picker.dart' show pickSticker;
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/chat/translated_card.dart' show TranslationMark, ShownView;

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;
import '../../support/space_store.dart';

class _Network extends FakeNetwork {
  _Network(List<InboxMessage> messages)
    : super(
        'telegram',
        'Telegram',
        [InboxChat(network: 'telegram', id: 'sample', title: 'Sample Friend', date: DateTime(2026), unread: 1)],
        {'sample': messages},
      );

  @override
  bool get canReact => true;
  @override
  bool get canReply => true;
}

Future<void> secondary(WidgetTester tester, Offset at) async {
  await tester.tapAt(at, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await settle(tester);
}

Finder choice(String name) => find.byKey(ValueKey('choice-$name'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(RightClick.watch);
  late AppState app;
  late _Network network;
  const person = Person(address: '+15551230042', name: 'Maya');
  setUp(() {
    app = AppState();
    ListPhone([]).install();
    ChatLinks.reset(app);
    MergedChats.reset();
    network = _Network([])..listStore = app;
    Inbox.instance = Inbox.of([network]);
  });
  tearDown(() {
    Inbox.instance = null;
    MergedChats.reset();
    ChatLinks.reset();
    ChatSelection.selectable = null;
  });

  Future<void> screen(WidgetTester t, Widget child) async {
    await pumpScreen(t, await loadSheet(t), child, app, size: const Size(945, 720), platform: 'desktop');
    await settle(t);
  }

  final menu = find.byKey(const ValueKey('choice-menu'));

  testWidgets('Messages more options opens under the ellipsis on primary click', (t) async {
    app.set('look', 'orbit');
    final phone = ListPhone([ListPhone.conversation(7, '+15551230042', 'Hello', name: 'Maya', unread: true)])..install();
    await screen(t, const AppShell());
    final more = find.byWidgetPredicate((w) => w is IconTap && w.label == 'More options');
    final button = t.getRect(more);
    await t.tap(more, kind: PointerDeviceKind.mouse);
    await settle(t);
    expect(menu, findsOneWidget);
    final popup = t.getRect(menu);
    expect(popup.top, closeTo(button.bottom + 5, 1));
    expect(popup.right, closeTo(button.right, 1));
    expect(popup.width, lessThan(320));
    expect(choice('Share feedback'), findsOneWidget);
    expect(choice('Mark all read'), findsOneWidget);
    expect(phone.asked.where((x) => x.startsWith('markRead')), isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(menu, findsNothing);
    await t.tap(more, kind: PointerDeviceKind.mouse);
    await settle(t);
    await t.tap(choice('Mark all read'));
    await settle(t);
    expect(menu, findsNothing);
    expect(phone.asked.where((x) => x.startsWith('markRead')), isNotEmpty);
  });

  testWidgets('an ordinary desktop click uses the pointer in a narrow window and dismisses outside', (t) async {
    app.set('look', 'dialup');
    var picked = false;
    await pumpScreen(t, await loadSheet(t), Builder(builder: (context) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showChoices(context, choices: [Choice('Copy', Lucide.copy, () => picked = true)]),
      child: const SizedBox.expand(),
    )), app, platform: 'desktop', size: const Size(345, 460));
    const point = Offset(64, 95);
    await t.tapAt(point, kind: PointerDeviceKind.mouse);
    await settle(t);
    expect(t.getTopLeft(menu), point);
    await t.tapAt(const Offset(15, 15));
    await settle(t);
    expect(menu, findsNothing);
    expect(picked, isFalse);
  });

  testWidgets('keyboard activation flips a long icon menu above the control and allows scrolling', (t) async {
    int? picked;
    await pumpScreen(t, await loadSheet(t), Align(
      alignment: Alignment.bottomRight,
      child: Builder(builder: (context) => IconTap(
        icon: Lucide.ellipsis,
        label: 'Options',
        onPressed: () => showChoices(context, choices: [
          for (var i = 0; i < 40; i++) Choice('Item $i', Lucide.check, () => picked = i),
        ]),
      )),
    ), app, platform: 'desktop', size: const Size(370, 420));
    final button = t.getRect(find.byType(IconTap));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    final popup = t.getRect(menu);
    expect(popup.bottom, closeTo(button.top - 5, 1));
    expect(popup.right, lessThan(370));
    expect(popup.top, greaterThan(0));
    await t.ensureVisible(choice('Item 39'));
    await settle(t);
    await t.tap(choice('Item 39'));
    await settle(t);
    expect(picked, 39);
    expect(menu, findsNothing);
  });

  testWidgets('an RTL header menu aligns to the button and follows arrow keys and Enter', (t) async {
    String? picked;
    await pumpScreen(t, await loadSheet(t), Center(
      child: Builder(builder: (context) => IconTap(
        icon: Lucide.ellipsis,
        label: 'Options',
        onPressed: () => showChoices(context, choices: [
          Choice('First', Lucide.check, () => picked = 'first'),
          Choice('Second', Lucide.copy, () => picked = 'second'),
        ]),
      )),
    ), app, platform: 'desktop', size: const Size(900, 600), direction: TextDirection.rtl);
    final trigger = find.byType(IconTap);
    await t.tap(trigger, kind: PointerDeviceKind.mouse);
    await settle(t);
    expect(t.getRect(menu).left, closeTo(t.getRect(trigger).left, 1));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(picked, 'second');
    expect(menu, findsNothing);
  });

  testWidgets('a reaction picker opens above the composer and returns one selection', (t) async {
    await t.runAsync(EmojiData.load);
    final picked = <String>[];
    await screen(t, Align(
      alignment: Alignment.bottomLeft,
      child: Builder(builder: (context) => IconTap(
        icon: Lucide.plus,
        label: 'React',
        onPressed: () => pickReaction(context, onPick: picked.add),
      )),
    ));
    final trigger = find.byType(IconTap);
    await t.tap(trigger, kind: PointerDeviceKind.mouse);
    await settle(t);
    final picker = find.byKey(const ValueKey('emoji-sheet'));
    final box = t.getRect(picker);
    expect(box.bottom, closeTo(t.getRect(trigger).top - 5, 1));
    expect(box.width, lessThan(450));
    await t.tap(find.byKey(const ValueKey('emoji-😀')).first);
    await settle(t);
    expect(picked, ['😀']);
    expect(picker, findsNothing);
  });

  testWidgets('Escape cancels a sticker popover without a selection', (t) async {
    final picked = <String?>[];
    await screen(t, Align(
      alignment: Alignment.topRight,
      child: Builder(builder: (context) => IconTap(
        icon: Lucide.plus,
        label: 'Stickers',
        onPressed: () => pickSticker(context).then(picked.add),
      )),
    ));
    final trigger = find.byType(IconTap);
    await t.tap(trigger, kind: PointerDeviceKind.mouse);
    await settle(t);
    final picker = find.byKey(const ValueKey('action-popover'));
    expect(t.getRect(picker).top, closeTo(t.getRect(trigger).bottom + 5, 1));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(picker, findsNothing);
    expect(picked, [null]);
  });

  testWidgets('Stardust opens by the pointer and can open its guide in the same window', (t) async {
    await screen(t, Builder(builder: (context) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showSouls(context),
      child: const SizedBox.expand(),
    )));
    const where = Offset(120, 90);
    await t.tapAt(where, kind: PointerDeviceKind.mouse);
    await settle(t);
    final card = find.byKey(const ValueKey('souls-sheet'));
    expect(t.getTopLeft(card), where);
    await t.tap(find.byKey(const ValueKey('souls-guide')));
    await settle(t);
    expect(card, findsNothing);
    expect(menu, findsOneWidget);
    t.view.physicalSize = const Size(680, 820);
    await settle(t);
    expect(t.getRect(menu).right, lessThan(340));
    expect(t.getRect(menu).bottom, lessThan(410));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(menu, findsNothing);
  });

  testWidgets('the shared members and feedback dialog opens in the middle of the desktop', (t) async {
    await screen(t, Builder(builder: (context) => Center(child: IconTap(
      icon: Lucide.plus,
      label: 'People',
      onPressed: () => showMembersDrawer(context, title: 'People', list: (_) => const Text('Maya')),
    ))));
    await t.tap(find.byType(IconTap));
    await settle(t);
    expect(t.getCenter(find.text('Maya')).dy, closeTo(360, 70));
    await t.tapAt(const Offset(10, 10));
    await settle(t);
    expect(find.text('Maya'), findsNothing);
  });

  for (final id in ['telegram:sample', 'text:+15551230042']) {
    testWidgets('secondary click on $id leaves the chats separate and unread', (t) async {
      MergedChats.instance.noteTexts([
        Conversation(id: 9, people: const [person], date: DateTime(2026), snippet: 'Hi', unread: true, error: false, archived: false),
      ]);
      await screen(t, const CombinePicker(address: 'text:@sample', title: 'Sample Friend'));
      await secondary(t, t.getCenter(find.byKey(ValueKey('combine-$id'))));
      expect(ChatLinks.instance.people, isEmpty);
      expect(network.read, isEmpty);
      expect(choice('Open chat'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      expect(choice('Open chat'), findsNothing);
      expect(ChatLinks.instance.people, isEmpty);
    });
  }

  for (final composer in ['direct', 'network', 'space']) {
    testWidgets('right click keeps a selected draft in the $composer field', (t) async {
      final text = TextEditingController();
      final focus = FocusNode();
      addTearDown(text.dispose);
      addTearDown(focus.dispose);
      await screen(t, switch (composer) {
        'direct' => const ThreadScreen(thread: 9, people: [person]),
        'network' => Center(
          child: SizedBox(
            width: 540,
            child: InboxComposer(network: network, chatId: 'sample', title: 'Maya'),
          ),
        ),
        _ => Center(
          child: SizedBox(
            width: 540,
            child: ComposerField(controller: text, focusNode: focus, hint: 'Message', onSubmitted: () {}),
          ),
        ),
      });
      final field = find.byType(EditableText);
      await t.showKeyboard(field);
      const value = TextEditingValue(text: 'hello friend', selection: TextSelection(baseOffset: 0, extentOffset: 5));
      t.testTextInput.updateEditingValue(value);
      await settle(t);
      final editor = t.state<EditableTextState>(field);
      final render = editor.renderEditable;
      await secondary(t, render.localToGlobal(render.getLocalRectForCaret(const TextPosition(offset: 2)).center));
      for (final name in ['Copy', 'Cut', 'Paste', 'Select all']) {
        expect(choice(name), findsOneWidget);
      }
      expect(editor.widget.controller.value, value);
      expect(editor.widget.focusNode.hasFocus, isTrue);
    }, variant: TargetPlatformVariant.desktop());
  }

  testWidgets('a failed outgoing message has no remote actions', (t) async {
    final n = _Network([InboxMessage(id: '1', text: 'See you at eight', date: DateTime(2026), mine: true, state: 'failed')])..listStore = app;
    await screen(t, InboxChatScreen(network: n, chatId: 'sample'));
    await secondary(t, t.getCenter(find.byType(LinkedText).first));
    expect(choice('Copy'), findsOneWidget);
    expect(choice('Reply'), findsNothing);
    expect(find.byType(InboxReactionRow), findsNothing);
  });

  testWidgets('the embedded link wins over the message menu', (t) async {
    await screen(
      t,
      Center(
        child: Builder(
          builder: (context) => MenuTarget(
            open: () => showChoices(context, choices: [Choice('Reply', Lucide.messageSquare, () {})]),
            child: const LinkedText('see https://example.org here', ink: Color(0xff000000), style: TextStyle(fontSize: 16)),
          ),
        ),
      ),
    );
    await secondary(t, t.getCenter(find.byType(LinkedText)));
    expect(choice('Copy link address'), findsOneWidget);
    expect(choice('Copy message'), findsOneWidget);
    expect(choice('Reply'), findsNothing);
  });

  testWidgets('Menu key opens at the focused target without fetching media', (t) async {
    var effects = 0;
    await screen(
      t,
      Center(
        child: Builder(
          builder: (context) => MenuTarget(
            open: () => mediaMenu(
              context,
              name: 'photo.png',
              picture: true,
              resolve: () async {
                effects++;
                return null;
              },
              open: () => effects++,
            ),
            child: const Focus(autofocus: true, child: Text('photo')),
          ),
        ),
      ),
    );
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(t);
    expect(choice('Open'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(choice('Open'), findsNothing);
    expect(effects, 0);
  });

  testWidgets('Shift F10 edits a draft without sending or dropping focus', (t) async {
    final text = TextEditingController(text: 'waiting');
    final focus = FocusNode();
    addTearDown(text.dispose);
    addTearDown(focus.dispose);
    var sent = 0;
    await screen(
      t,
      Center(
        child: ComposerField(controller: text, focusNode: focus, hint: 'Message', onSubmitted: () => sent++),
      ),
    );
    await t.showKeyboard(find.byType(EditableText));
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(t);
    expect(choice('Paste'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(choice('Paste'), findsNothing);
    expect(focus.hasFocus, isTrue);
    expect(text.text, 'waiting');
    expect(sent, 0);
  });

  testWidgets('right click in a range spanning messages only offers the selected words', (t) async {
    ChatSelection.selectable = true;
    await screen(
      t,
      Center(
        child: ChatSelection(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final text in ['Morning Alice', 'Afternoon Bob'])
                Builder(
                  builder: (context) => MenuTarget(
                    open: () => showChoices(context, choices: [Choice('Reply', Lucide.messageSquare, () {})]),
                    child: Text(text, style: const TextStyle(fontSize: 22)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final first = t.getRect(find.text('Morning Alice'));
    final last = t.getRect(find.text('Afternoon Bob'));
    final drag = await t.startGesture(first.centerLeft + const Offset(1, 0), kind: PointerDeviceKind.mouse);
    await t.pump();
    await drag.moveTo(last.centerRight - const Offset(1, 0));
    await t.pump();
    await drag.up();
    await t.pump();
    await secondary(t, last.center);
    expect(choice('Copy selection'), findsOneWidget);
    expect(choice('Reply'), findsNothing);
  });

  testWidgets('working with three selected rows never toggles them on right click', (t) async {
    final phone = ListPhone([for (var i = 1; i <= 4; i++) ListPhone.conversation(i, '+1555123004$i', 'Morning', name: 'Person $i', unread: true)])
      ..install();
    await screen(t, const ConversationsScreen());
    await secondary(t, t.getCenter(find.text('Person 1')));
    expect(phone.asked.where((x) => x.startsWith('read')), isEmpty);
    await t.tap(choice('Select'));
    await settle(t);
    await t.tap(find.text('Person 2'));
    await t.tap(find.text('Person 3'));
    await settle(t);
    await secondary(t, t.getCenter(find.text('Person 2')));
    expect(choice('Archive 3 conversations'), findsOneWidget);
    expect(choice('Clear selection'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    await secondary(t, t.getCenter(find.text('Person 4')));
    expect(choice('Add to selection'), findsOneWidget);
    expect(phone.asked.where((x) => x.startsWith('archive')), isEmpty);
  });

  testWidgets('sidebar search scopes the palette without opening a chat', (t) async {
    ListPhone([ListPhone.conversation(9, person.address, 'A fresh start', name: 'Maya')])
      ..messages[9] = [
        {'id': 1, 'kind': 'sms', 'body': 'Lunch tomorrow', 'date': 1700000000000},
      ]
      ..install();
    await screen(t, const AppShell());
    await secondary(t, t.getCenter(find.text('Maya').first));
    await t.tap(choice('Search in this chat'));
    await settle(t);
    expect(find.byKey(const ValueKey('command-scope')), findsOneWidget);
    expect(find.byType(ThreadScreen), findsNothing);
    final hit = find.byKey(const ValueKey('command-hit-msg:c:9:sms:1'));
    await secondary(t, t.getCenter(hit));
    expect(choice('Jump to message'), findsOneWidget);
    expect(choice('Copy text'), findsOneWidget);
  });

  testWidgets('cancel edit restores the previous draft and selection', (t) async {
    final key = GlobalKey<InboxComposerState>();
    await screen(
      t,
      Center(
        child: InboxComposer(key: key, network: network, chatId: 'sample', title: 'Maya'),
      ),
    );
    final editor = t.state<EditableTextState>(find.byType(EditableText));
    const draft = TextEditingValue(text: 'unsent', selection: TextSelection.collapsed(offset: 2));
    editor.widget.controller.value = draft;
    key.currentState!.edit(InboxMessage(id: '1', text: 'old message', date: DateTime(2026), mine: true));
    await settle(t);
    await secondary(t, t.getCenter(find.byType(InboxReplyBar)));
    await t.tap(choice('Cancel edit'));
    await settle(t);
    expect(editor.widget.controller.value, draft);
    expect(network.sent, isEmpty);
  });

  test('history menus are bounded and nearest first and respect overlays', () {
    final history = NavHistory();
    for (var i = 0; i < 12; i++) {
      history.visit(NavPlace(side: 'item $i'));
    }
    expect(history.nearby(forward: false).length, 8);
    history.step(-3);
    expect(history.nearby(forward: true).first.side, 'item 9');
    expect(history.nearby(forward: false).first.side, 'item 7');
    history.over = true;
    expect(history.nearby(forward: false), isEmpty);
    history.dispose();
  });

  testWidgets('a read-only space still offers copy and open, with no reply shortcuts', (t) async {
    final room = (await SpaceHarness.load(t)).room(threaded: true)..knows(factsOf(open: false));
    await screen(t, HangoutChat(room: room));
    await secondary(t, t.getCenter(find.text('On my way!')));
    expect(choice('Copy'), findsOneWidget);
    expect(choice('Reply'), findsNothing);
    expect(choice('Reply in thread'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    await secondary(t, t.getCenter(find.text('2 replies')));
    expect(choice('Open thread'), findsOneWidget);
    expect(choice('Jump to parent'), findsOneWidget);
    expect(choice('Reply in thread'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a picture uses its own actions while its caption uses the message menu', (t) async {
    final n = _Network([
      InboxMessage(
        id: '1',
        text: 'Caption',
        date: DateTime(2026),
        mine: false,
        media: const [InboxMedia(kind: 'photo', fileId: 44, name: 'photo.png')],
      ),
    ])..listStore = app;
    await screen(t, InboxChatScreen(network: n, chatId: 'sample'));
    await secondary(t, t.getCenter(find.byType(InboxMediaView).first));
    expect(choice('Open'), findsOneWidget);
    expect(choice('Message actions'), findsOneWidget);
    expect(choice('Reply'), findsNothing);
    await t.tap(choice('Message actions'));
    await settle(t);
    expect(choice('Reply'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    await secondary(t, t.getCenter(find.text('Caption')));
    expect(choice('Reply'), findsOneWidget);
    expect(choice('Open'), findsNothing);
  });

  testWidgets('the translation icon offers both wordings without writing to the clipboard on right click', (t) async {
    const view = ShownView('translated', ShownText(text: 'Hello', original: 'Hola', note: 'Spanish'));
    await screen(t, const Center(child: TranslationMark(view: view, ink: Color(0xff000000))));
    final copied = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments['text'] as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await secondary(t, t.getCenter(find.byType(TranslationMark)));
    expect(choice('Copy original'), findsOneWidget);
    expect(choice('Copy translation'), findsOneWidget);
    expect(copied, isEmpty);
    await t.tap(choice('Copy translation'));
    await settle(t);
    expect(copied, ['Hello']);
  });

  testWidgets('dismissing a sticker menu never requests the original image', (t) async {
    var reads = 0;
    const key = ValueKey('test-sticker');
    await screen(
      t,
      Center(
        child: Builder(
          builder: (context) => stickerTarget(
            context,
            name: 'Pack.png',
            bytes: () async {
              reads++;
              throw StateError('unexpected sticker read');
            },
            child: const SizedBox.square(key: key, dimension: 80),
          ),
        ),
      ),
    );
    await secondary(t, t.getCenter(find.byKey(key)));
    expect(choice('Open'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(reads, 0);
    expect(choice('Open'), findsNothing);
  });

  testWidgets('a direct bubble opens a single pointer menu with reply and copy', (t) async {
    ListPhone([ListPhone.conversation(9, person.address, 'A fresh start', name: 'Maya')])
      ..messages[9] = [
        {'id': 1, 'kind': 'sms', 'body': 'Lunch tomorrow', 'date': 1700000000000},
      ]
      ..install();
    await screen(t, const ThreadScreen(thread: 9, people: [person]));
    await secondary(t, t.getCenter(find.text('Lunch tomorrow').first));
    expect(find.byKey(const ValueKey('choice-menu')), findsOneWidget);
    expect(choice('Reply'), findsOneWidget);
    expect(choice('Copy text'), findsOneWidget);
  });

  testWidgets('an empty draft offers paste, emoji and the enabled attachment picker', (t) async {
    await screen(
      t,
      Center(
        child: InboxComposer(network: network, chatId: 'sample', title: 'Maya'),
      ),
    );
    await secondary(t, t.getCenter(find.byType(EditableText)));
    expect(choice('Paste'), findsOneWidget);
    expect(choice('Cut'), findsNothing);
    expect(choice('Copy'), findsNothing);
    expect(choice('Add an attachment'), findsOneWidget);
    expect(choice('Insert emoji'), findsOneWidget);
    expect(network.sent, isEmpty);
  });

  testWidgets('Format wraps just the selected words in a markup field', (t) async {
    final text = MarkdownController();
    final focus = FocusNode();
    addTearDown(text.dispose);
    addTearDown(focus.dispose);
    await screen(
      t,
      Center(
        child: ComposerField(controller: text, focusNode: focus, hint: 'Message', onSubmitted: () {}),
      ),
    );
    final field = find.byType(EditableText);
    await t.showKeyboard(field);
    t.testTextInput.updateEditingValue(const TextEditingValue(text: 'hello friend', selection: TextSelection(baseOffset: 0, extentOffset: 5)));
    await settle(t);
    final render = t.state<EditableTextState>(field).renderEditable;
    await secondary(t, render.localToGlobal(render.getLocalRectForCaret(const TextPosition(offset: 2)).center));
    await t.tap(choice('Format'));
    await settle(t);
    await t.tap(choice('Bold'));
    await settle(t);
    expect(text.text, '**hello** friend');
    expect(text.selection.textInside(text.text), 'hello');
    expect(focus.hasFocus, isTrue);
  });
}
