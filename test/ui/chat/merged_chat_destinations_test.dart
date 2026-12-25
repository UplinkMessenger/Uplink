// One person's chats on several networks shown as one (lib/ui/chat/merged_chat_ui.dart): choosing which to link, opening a
// single one of them, and separating them again.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/merged_chat_ui.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

void main() {
  late AppState app;
  const number = '+15550000012';
  const text = 'text:$number';
  const telegram = 'telegram:alex';
  const extra = 'telegram:alex-2';
  const title = 'Alex';
  final now = DateTime(2025, 12, 19);
  late FakeNetwork network;
  late Conversation conversation;
  setUp(() {
    app = AppState();
    ChatLinks.reset(app);
    MergedChats.reset();
    network = FakeNetwork('telegram', 'Telegram', [
      InboxChat(id: 'alex', network: 'telegram', title: title, date: now),
      InboxChat(id: 'alex-2', network: 'telegram', title: 'Alex Jones', date: now),
      InboxChat(id: 'group', network: 'telegram', title: 'Class', date: now, group: true),
    ], {});
    Inbox.instance = Inbox.of([network]);
    final details = ListPhone.conversation(12, number, 'See you then', name: 'Alex (phone)');
    ListPhone([details]).install();
    conversation = Conversation.from(details);
    MergedChats.instance.noteTexts([conversation]);
    addTearDown(() {
      Inbox.instance = null;
      ChatLinks.reset();
      MergedChats.reset();
    });
  });
  Future<void> picker(WidgetTester t) async {
    await pumpScreen(t, await loadSheet(t), const CombinePicker(address: telegram, title: title), app);
    expect(find.text('Class'), findsNothing);
    expect(find.byKey(const ValueKey('combine-$telegram')), findsNothing);
  }

  Future<void> menu(WidgetTester t, {bool shell = false}) async {
    final person = ChatLinks.instance.link(telegram, text);
    ChatLinks.instance.link(text, extra);
    await pumpScreen(
      t,
      await loadSheet(t),
      shell ? const AppShell() : const Text('Chats'),
      app,
      size: Size(shell ? 1250 : 620, 1000),
    );
    await settle(t);
    final context = t.element(shell ? find.byType(ConversationsScreen).first : find.text('Chats'));
    showMergedMenu(context, person);
    await settle(t);
  }

  Future<void> press(WidgetTester t, String label) async {
    await t.tap(find.text(label).first);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('The picker filters by name and links the phone conversation to the chosen network chat', (t) async {
    await picker(t);
    await t.enterText(find.byType(EditableText), 'not here');
    await settle(t);
    expect(find.text('No other chats with one person'), findsOneWidget);
    await t.enterText(find.byType(EditableText), '(PHONE)');
    await settle(t);
    expect(find.byKey(const ValueKey('combine-$extra')), findsNothing);
    await t.tap(find.byKey(const ValueKey('combine-$text')));
    await settle(t);
    final person = ChatLinks.instance.personOf(telegram);
    expect(person, isNotNull);
    expect(ChatLinks.instance.membersOf(person!), [telegram, text]);
    expect(ChatLinks.instance.personOf(extra), isNull);
    await close(t);
  });
  for (final address in [text, extra]) {
    testWidgets('Previewing $address in the picker opens that conversation without linking', (t) async {
      await picker(t);
      await t.longPress(find.byKey(ValueKey('combine-$address')));
      await settle(t);
      await press(t, 'Open chat');
      if (address == text) {
        expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, conversation.id);
      } else {
        expect(t.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, 'alex-2');
      }
      expect(ChatLinks.instance.people, isEmpty);
      await close(t);
    });
  }
  for (final shell in [false, true]) {
    testWidgets('Open on Text message targets the right phone thread (shell $shell)', (t) async {
      await menu(t, shell: shell);
      await press(t, 'Open on Text message');
      final screen = t.widget<ThreadScreen>(find.byType(ThreadScreen));
      expect(screen.thread, conversation.id);
      expect(screen.people.single.address, number);
      expect(ChatLinks.instance.personOf(text), isNotNull);
      await close(t);
    });
  }
  testWidgets('Open on Telegram targets a single network conversation and preserves all links', (t) async {
    await menu(t);
    await press(t, 'Open on Telegram');
    expect(t.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, 'alex');
    expect(ChatLinks.instance.personOf(text), ChatLinks.instance.personOf(telegram));
    await close(t);
  });
  testWidgets('Separating the phone chat keeps the network conversations linked', (t) async {
    await menu(t);
    await press(t, 'Separate Text message');
    expect(find.text('Separated'), findsOneWidget);
    expect(ChatLinks.instance.personOf(text), isNull);
    final person = ChatLinks.instance.personOf(telegram);
    expect(person, isNotNull);
    expect(ChatLinks.instance.membersOf(person!), [telegram, extra]);
    await close(t);
  });
}
