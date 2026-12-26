import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/chat/reaction_usage.dart';
import 'package:ghost_messaging/ui/chat/emoji_picker.dart' show EmojiSheet;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/reaction_stickers.dart';

import '../support/list_harness.dart';
import 'inbox_signal_test.dart' as signal show FakeHelper, settle;
import 'inbox_telegram_test.dart' as tg show FakeTd, settle, signedInTo;

/// Reacting to and replying to a Signal or Telegram message.
class _Net extends InboxNetwork {
  _Net({this.any = true, this.group = false});
  final bool group;
  final bool any;
  @override
  bool get anyReaction => any;
  final reacted = <(String, String, bool)>[];
  final replied = <(String, String)>[];
  final sent = <String>[];
  var list = <InboxMessage>[
    InboxMessage(id: '1', text: 'are you coming tonight?', date: DateTime(2026, 11, 17, 9), mine: false, sender: 'Jo', reactions: const [InboxReaction(emoji: '❤️', count: 2, mine: true)]),
    InboxMessage(id: '2', text: 'yes!', date: DateTime(2026, 11, 17, 9, 1), mine: true, replyTo: '1', replyText: 'are you coming tonight?', replySender: 'Jo'),
  ];

  @override
  String get id => 'signal';
  @override
  String get name => 'Signal';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => null;
  @override
  List<InboxChat> get chats => [InboxChat(group: group, network: 'signal', id: 'c1', title: 'Jo', date: DateTime(2026, 11, 17, 9, 1), snippet: 'yes!')];
  @override
  List<InboxMessage> messagesOf(String chatId) => list;
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async => sent.add(text);
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
  @override
  bool get canReact => true;
  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async => reacted.add((messageId, emoji, remove));
  @override
  bool get canReply => true;
  @override
  Future<void> reply(String chatId, String messageId, String text) async => replied.add((messageId, text));
}

void main() {
  test('Signal\'s reactions, one a person, as kinds: how many each and whether yours is among them', () async {
    final dir = Directory.systemTemp.createTempSync('signal-reactions');
    addTearDown(() => dir.deleteSync(recursive: true));
    final helper = signal.FakeHelper();
    final s = Signal(link: () async => helper.lines, folder: dir.path);
    addTearDown(s.dispose);
    await s.start(AppState());
    helper.event({'ev': 'linked', 'aci': 'aci-me', 'number': '+15550100199'});
    helper.event({'ev': 'message', 'chat': 'g1', 'group': true, 'from': 'aci-jo', 'mine': false, 'ts': 5, 'text': 'hi', 'media': const []});
    for (final (from, emoji) in [('aci-jo', '❤️'), ('aci-sam', '👍'), ('aci-me', '😂'), ('aci-sam', '❤️')]) {
      helper.event({'ev': 'reaction', 'chat': 'g1', 'target_ts': 5, 'from': from, 'emoji': emoji, 'remove': false});
    }
    await signal.settle();
    s.messagesOf('g1');
    await signal.settle();
    expect(s.messagesOf('g1').single.reactions.map((x) => (x.emoji, x.count, x.mine)), [('❤️', 2, false), ('😂', 1, true)]);
  });

  test('Telegram\'s reactions: the emoji ones, with their counts and whether this account chose them', () async {
    final td = tg.FakeTd(), n = await tg.signedInTo(td);
    n.messagesOf('42');
    td.say({
      '@type': 'updateNewMessage',
      'message': {
        'id': 1, 'chat_id': 42, 'date': 1763200000, 'sender_id': {'@type': 'messageSenderUser', 'user_id': 42},
        'content': {'@type': 'messageText', 'text': {'text': 'Hi'}},
        'interaction_info': {
          'reactions': {
            'reactions': [
              {'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'}, 'total_count': 3, 'is_chosen': true},
              {'type': {'@type': 'reactionTypeCustomEmoji', 'custom_emoji_id': '1'}, 'total_count': 1, 'is_chosen': false},
            ],
          },
        },
      },
    });
    await tg.settle();
    expect(n.messagesOf('42').single.reactions.map((x) => (x.emoji, x.count, x.mine)), [('👍', 3, true)]);
    expect(n.reactionChoices, isNot(contains('😂')), reason: 'Telegram has no 😂; 🤣 stands in');
  });

  for (final group in [false, true]) {
    testWidgets('hover resolves names only after resting on a ${group ? "chip" : "sticker"}', (tester) async {
      final sheet = await loadSheet(tester);
      var calls = 0;
      final net = _Net(group: group)..list = [
        InboxMessage(id: '1', text: 'Hi', date: DateTime(2026), mine: false, sender: 'Jo', reactions: [
          InboxReaction(emoji: '🎉', count: 2, loadNames: () async {
            calls++;
            return ['Jo', 'Sam'];
          }),
        ]),
      ];
      await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: 'c1'), AppState(),
          size: group ? const Size(1200, 800) : const Size(412, 892), theme: group ? 'dark' : 'light');
      await settle(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('🎉').first));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 0);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(calls, 1);
      expect(find.text('Jo, Sam'), findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(find.text('Jo, Sam'), findsNothing);
    });
  }

  testWidgets('yours is known in the row whichever way the network writes it, and is taken off as the network has it', (tester) async {
    const said = '👍\uFE0F';
    final net = _Net()..list = [InboxMessage(id: '1', text: 'Hi', date: DateTime(2026), mine: false, sender: 'Jo', reactions: const [InboxReaction(emoji: said, count: 1, mine: true)])];
    await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: net, chatId: 'c1'), AppState());
    await settle(tester);
    await tester.longPress(find.text('Hi').last);
    await settle(tester);
    final row = tester.widget<InboxReactionRow>(find.byType(InboxReactionRow));
    expect(row.choices, contains('👍'));
    expect(row.mine, {'👍'});
    await tester.tap(find.descendant(of: find.byType(InboxReactionRow), matching: find.text('👍')));
    await settle(tester);
    expect(net.reacted.single, ('1', said, true));
  });

  testWidgets('a long press reacts, or takes yours off; Reply quotes the message and sends as a reply', (tester) async {
    final sheet = await loadSheet(tester);
    final net = _Net();
    await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: 'c1'), AppState());
    await settle(tester);
    expect(find.byType(FlatQuote), findsOneWidget);
    expect(find.text('❤️'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);

    await tester.longPress(find.text('are you coming tonight?').last);
    await settle(tester);
    expect(find.byType(InboxReactionRow), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(InboxReactionRow), matching: find.text('😂')));
    await settle(tester);
    expect(net.reacted.last, ('1', '😂', false));

    // Yours again takes it off.
    await tester.longPress(find.text('are you coming tonight?').last);
    await settle(tester);
    await tester.tap(find.descendant(of: find.byType(InboxReactionRow), matching: find.text('❤️')));
    await settle(tester);
    expect(net.reacted.last, ('1', '❤️', true));

    // Reply: the bar says to whom, and the words go as a reply.
    await tester.pump(const Duration(seconds: 6));
    await tester.longPress(find.text('are you coming tonight?').last);
    await settle(tester);
    await tester.tap(find.text('Reply'));
    await settle(tester);
    expect(find.text('Replying to Jo'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'on my way');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(net.replied.single, ('1', 'on my way'));
    expect(net.sent, isEmpty);
    expect(find.text('Replying to Jo'), findsNothing, reason: 'the bar goes once sent');
  });

  // GMFB-175.
  testWidgets('the reactions given most come first, and the + opens the emoji picker for any other', (tester) async {
    final sheet = await loadSheet(tester);
    final net = _Net();
    final app = AppState();
    await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: 'c1'), app);
    await settle(tester);
    Future<void> menu() async {
      await tester.longPress(find.text('are you coming tonight?').last);
      await settle(tester);
    }

    await menu();
    String firstOffered() => (tester.widget<InboxReactionRow>(find.byType(InboxReactionRow))).choices.first;
    expect(firstOffered(), '❤️');
    final row = find.byType(InboxReactionRow);
    final more = find.byKey(const ValueKey('inbox-react-more'));
    final first = find.descendant(of: row, matching: find.text('❤️'));
    expect(tester.getCenter(more).dy, closeTo(tester.getCenter(first).dy, 1));
    expect(more.hitTestable(), findsNothing);
    await tester.drag(row, const Offset(-300, 0));
    await settle(tester);
    expect(more.hitTestable(), findsOneWidget);
    await tester.tap(find.descendant(of: row, matching: find.text('🔥')));
    await settle(tester);
    expect(net.reacted.last, ('1', '🔥', false));

    // Given once, 🔥 leads the row now.
    await menu();
    expect(firstOffered(), '🔥');
    // The + puts the menu away and opens the picker; one picked is the reaction, and the picker goes.
    await tester.ensureVisible(more);
    await tester.tap(more);
    await settle(tester);
    expect(find.byType(InboxReactionRow), findsNothing);
    expect(find.byType(EmojiSheet), findsOneWidget);
    tester.widget<EmojiSheet>(find.byType(EmojiSheet)).onPick('🦄');
    await settle(tester);
    expect(net.reacted.last, ('1', '🦄', false));
    expect(find.byType(EmojiSheet), findsNothing);
    expect(ReactionUsage.quick(app, net.reactionChoices), ['🦄', '🔥', '❤️'], reason: 'counted too: once each, the last given first');
  });

  testWidgets('a network that takes only its own reactions has no +', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, InboxChatScreen(network: _Net(any: false), chatId: 'c1'), AppState());
    await settle(tester);
    await tester.longPress(find.text('are you coming tonight?').last);
    await settle(tester);
    expect(find.byType(InboxReactionRow), findsOneWidget);
    expect(find.byKey(const ValueKey('inbox-react-more')), findsNothing);
  });

  testWidgets('an edited message says Edited under it, and a press shows what it first said', (tester) async {
    final sheet = await loadSheet(tester);
    final net = _Net()
      ..list = [
        InboxMessage(id: '1', text: 'see you at 9', date: DateTime(2026, 11, 17, 9), mine: false, sender: 'Jo', edited: true, versions: const ['see you at 7', 'see you at 8']),
        InboxMessage(id: '2', text: 'ok!', date: DateTime(2026, 11, 17, 9, 1), mine: true),
      ];
    await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: 'c1'), AppState());
    await settle(tester);
    expect(find.byKey(const ValueKey('edited-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('edited-2')), findsNothing);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(InboxChatScreen), matchesGoldenFile('shots/x-inbox-edited.png'));
    await tester.tap(find.byKey(const ValueKey('edited-1')));
    await settle(tester);
    expect(find.text('First sent as:\nsee you at 7'), findsOneWidget);
    expect(find.text('Copy original'), findsOneWidget);
    expect(find.text('see you at 8'), findsOneWidget, reason: 'the wording between, as Edit 1');
  });

  test('a sticker lands in the same place every time, askew, along the foot or a lower corner', () {
    final a = stickerPlace('sms:7', '❤️', 0, 1), b = stickerPlace('sms:7', '❤️', 0, 1);
    expect((a.x, a.y, a.turn, a.scale), (b.x, b.y, b.turn, b.scale), reason: 'the same message and emoji: the same place');
    final six = [for (var i = 0; i < 6; i++) stickerPlace('sms:7', 'e$i', i, 6)];
    expect(six.every((p) => p.turn.abs() <= 0.3), isTrue, reason: 'at most about 17 degrees');
    expect(six.every((p) => p.scale >= 0.85 && p.scale <= 1.2), isTrue, reason: 'a little bigger or smaller, no more');
    expect(six.map((p) => p.scale).toSet().length, greaterThan(3), reason: 'each its own size');
    expect(six.every((p) => p.y >= 0.3), isTrue, reason: 'low on the bubble, clear of most of its words');
    expect(six.where((p) => p.out != 0), isNotEmpty, reason: 'with many, some go on a corner\'s side');
    expect(six.map((p) => p.turn).toSet().length, greaterThan(3), reason: 'each leans its own way');
  });

  testWidgets('Signal DMs group reactions into chips below each message', (tester) async {
    final sheet = await loadSheet(tester);
    final net = _Net()
      ..list = [
        InboxMessage(id: '1', text: 'are you coming tonight?', date: DateTime(2026, 11, 17, 9), mine: false, sender: 'Jo', reactions: const [InboxReaction(emoji: '❤️')]),
        InboxMessage(id: '2', text: 'Damn we were going to have a Steve and Katelynn were coming over party', date: DateTime(2026, 11, 17, 9, 1), mine: true, reactions: const [InboxReaction(emoji: '😂', count: 3), InboxReaction(emoji: '❤️'), InboxReaction(emoji: '🔥')]),
        InboxMessage(id: '3', text: 'lol ask him, he\'s the boss', date: DateTime(2026, 11, 17, 9, 2), mine: false, sender: 'Katelynn', reactions: const [
          InboxReaction(emoji: '❤️'), InboxReaction(emoji: '😂'), InboxReaction(emoji: '👍'), InboxReaction(emoji: '🔥'), InboxReaction(emoji: '🎉'), InboxReaction(emoji: '😮'),
        ]),
      ];
    await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: 'c1'), AppState());
    await settle(tester);
    expect(find.byType(ReactionStickers), findsNothing);
    final chips = tester.widgetList<ReactionChips>(find.byType(ReactionChips));
    expect(chips.map((c) => c.kinds.length), unorderedEquals([1, 3, 6]));
    expect(chips.expand((c) => c.kinds).where((r) => r.emoji == '😂').map((r) => r.count), unorderedEquals([1, 3]));
  });
}
