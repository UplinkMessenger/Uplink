// Jumping to one message in a conversation from a search or reminder, and its highlight.
// When the message is too far back to load, that is said once.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../support/list_harness.dart';

const _person = Person(address: '+15550100017', name: 'Lee');
void main() {
  setUp(() {
    Inbox.instance = Inbox.of([]);
    addTearDown(() => Inbox.instance = null);
  });

  Future<void> open(
    WidgetTester t, {
    required int id,
    required int count,
    bool transcript = false,
    bool long = false,
  }) async {
    final phone = ListPhone([ListPhone.conversation(id, _person.address, 'Important note', name: _person.name)]);
    final start = DateTime(2026, 12, 15, 9);
    final extra = long ? List.filled(14, 'Extra line').join('\n') : '';
    phone.messages[id] = [
      for (var i = count; i > 0; i--)
        {
          'thread': id,
          'kind': 'sms',
          'id': i,
          'body': i == 1 ? 'Important note' : 'Message $i $extra',
          'address': _person.address,
          'date': start.add(Duration(minutes: i)).millisecondsSinceEpoch,
          'outgoing': false,
          'state': 'received',
        },
    ];
    phone.install();
    final sheet = await loadSheet(t);
    final tokens = transcript
        ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : sheet;
    await pumpScreen(
      t,
      tokens,
      ThreadScreen(thread: id, people: const [_person], showMessage: 'sms:1'),
      AppState(),
      size: const Size(540, 540),
    );
  }

  testWidgets('Dial-Up reveals the requested original line and clears its highlight', (t) async {
    await open(t, id: 51, count: 28, transcript: true);
    final original = find.byWidgetPredicate((w) => w is MessageLine && w.body == 'Important note');
    await settle(t);
    expect(original, findsOneWidget);
    expect(t.widget<MessageLine>(original).highlighted, isTrue);
    expect(t.widget<ChatRail>(find.byType(ChatRail)).controller.offset, greaterThan(0));
    expect(t.getCenter(original).dy, inExclusiveRange(0, 540));
    await t.pump(const Duration(seconds: 3));
    await settle(t);
    expect(t.widget<MessageLine>(original).highlighted, isFalse);
    expect(find.textContaining('too far back'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('A reminder far beyond the loaded viewport reports the navigation limit once', (t) async {
    await open(t, id: 52, count: 220, long: true);
    for (var frame = 0; frame < 130 && find.textContaining('too far back').evaluate().isEmpty; frame++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    await settle(t);
    expect(find.textContaining('That message is too far back to find'), findsOneWidget);
    expect(t.widget<ChatRail>(find.byType(ChatRail)).controller.offset, greaterThan(0));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
