// The quill beside a conversation in the list while someone there is typing (lib/ui/shell/sidebar_typing.dart).
// In a group it stays until the last of them stops.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/chat/typing.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/shell/sidebar_typing.dart';

import '../../support/space_call_harness.dart';

void main() {
  testWidgets('only the typing conversation shows a quill until the last writer stops', (tester) async {
    final h = await SpaceHarness.load(tester);
    final typing = Typing.instance;
    addTearDown(typing.clear);
    Widget row(int id, String name, {String? group}) {
      final c = Conversation(
        id: id,
        date: DateTime.now(),
        people: [Person(address: '@$name', name: name)],
        groupId: group,
        snippet: 'Hello $name',
        unread: true,
        error: false,
        archived: false,
      );
      return ConversationRow(
        key: ValueKey(id),
        conversation: c,
        typing: SidebarTyping.conversation(c),
        onPress: () {},
        onLongPress: () {},
      );
    }

    await h.shoot(
      tester,
      GhostPage(
        title: 'Messages',
        body: Column(
          children: [
            row(1, 'Maya'),
            row(2, 'Friday', group: 'friday'),
          ],
        ),
      ),
      'sidebar-typing',
      dir: '../build',
    );
    final quill = find.byType(TypingQuill);
    expect(quill, findsNothing);
    final friend = Typing.friendChat('@Maya');
    final group = Typing.groupChat('friday');
    typing.heard(friend, 'maya', on: true);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey(1)), matching: quill), findsOneWidget);
    expect(quill, findsOneWidget);
    await h.again(tester, 'sidebar-typing-active', dir: '../build');
    expect(find.text('Hello Maya'), findsOneWidget);
    typing.heard(friend, 'maya', on: false);
    typing.heard(group, 'sam', on: true);
    typing.heard(group, 'kai', on: true);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey(2)), matching: quill), findsOneWidget);
    typing.heard(group, 'sam', on: false);
    await tester.pump();
    expect(quill, findsOneWidget);
    typing.heard(group, 'kai', on: false);
    await tester.pump();
    expect(quill, findsNothing);
  });
}
