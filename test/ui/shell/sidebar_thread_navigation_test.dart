// Threads listed in the sidebar (lib/ui/shell/sidebar_thread.dart): a press opens the side panel, a right click only the
// menu. A quote from outside the loaded chat opens the original in its own network's conversation.
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/sidebar_thread.dart';
import 'package:ghost_messaging/ui/chat/thread_aside.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('Thread links open a side panel and distinguish a menu press in $direction', (t) async {
      final selected = ValueNotifier(false);
      addTearDown(selected.dispose);
      var menus = 0;
      await pumpScreen(
        t,
        await loadSheet(t),
        ValueListenableBuilder<bool>(
          valueListenable: selected,
          builder: (_, open, _) => BesideThread(
            chat: Center(
              child: SidebarThread(
                title: 'Review the plan',
                label: 'Review the plan, three replies',
                first: true,
                last: false,
                selected: open,
                unread: true,
                onMenu: () => menus++,
                onPress: () => selected.value = true,
              ),
            ),
            panel: open
                ? ThreadAside(
                    chat: 'Workshop',
                    onClose: () => selected.value = false,
                    child: const Text('Three replies'),
                  )
                : null,
          ),
        ),
        AppState(),
        direction: direction,
        platform: 'desktop',
        size: const Size(1240, 760),
      );
      final title = find.text('Review the plan');
      final panel = find.text('Three replies');
      await t.tap(title, buttons: kSecondaryButton);
      await settle(t);
      expect(menus, 1);
      expect(panel, findsNothing);
      await t.tap(title);
      await settle(t);
      expect(panel, findsOneWidget);
      final chatBox = t.getRect(find.byType(SidebarThread));
      final side = t.getRect(find.byType(ThreadAside));
      if (direction == TextDirection.rtl) {
        expect(side.right, lessThanOrEqualTo(chatBox.left));
      } else {
        expect(side.left, greaterThanOrEqualTo(chatBox.right));
      }
      await t.tap(find.byKey(const ValueKey('thread-panel-close')));
      await settle(t);
      expect(panel, findsNothing);
      expect(title, findsOneWidget);
      expect(menus, 1);
    });
  }
  testWidgets('An out-of-chat quote opens the original in its own network conversation', (t) async {
    ListPhone([]).install();
    final when = DateTime(2026, 12, 10);
    final original = InboxMessage(id: 'root', text: 'Review the plan', date: when, mine: false, sender: 'Alex');
    final reply = InboxMessage(
      id: 'answer',
      text: 'Thanks',
      date: when.add(const Duration(minutes: 1)),
      mine: true,
      replyTo: original.id,
      replyText: original.text,
      replySender: original.sender,
    );
    final network = FakeNetwork(
      'telegram',
      'Telegram',
      [InboxChat(network: 'telegram', id: 'workshop', title: 'Workshop', date: when)],
      {
        'workshop': [reply, original],
      },
    );
    Inbox.instance = Inbox.of([network]);
    addTearDown(() {
      Inbox.instance = null;
      network.dispose();
    });
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: InboxLine(
          network: network,
          chatId: 'workshop',
          message: reply,
          first: true,
          myId: 'self',
          onMenu: () {},
          onReact: (_) {},
          onEditedTap: () {},
        ),
      ),
      AppState(),
      size: const Size(600, 940),
    );
    await t.tap(find.byKey(const ValueKey('inbox-quote-answer')));
    await settle(t);
    final chat = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(chat.network, same(network));
    expect(chat.chatId, 'workshop');
    expect(chat.showMessage, 'root');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
