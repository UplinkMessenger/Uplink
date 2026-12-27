import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/chat/chat_list.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:uplink_core/uplink_core.dart' show ListMotion;

void main() {
  test('the list shows each change and reopens from the same rows', () async {
    final app = AppCore();
    final list = ChatList(app.running, archived: false);
    addTearDown(() async {
      list.dispose();
      await app.end();
    });
    Conversation text(int id, {bool unread = false, bool muted = false, bool pinned = false}) => Conversation(
      id: id,
      date: DateTime.fromMillisecondsSinceEpoch(100 - id),
      people: const [],
      snippet: 'text $id',
      unread: unread,
      error: false,
      archived: false,
      muted: muted,
      pinned: pinned,
    );
    Future<void> show(List<Conversation> rows, {String typed = ''}) async {
      list.show(
        section: null,
        typed: typed,
        open: null,
        floor: null,
        kinds: const [],
        others: true,
        texts: rows,
        textTags: (_) => const [],
        chatTags: (_) => const [],
        networks: const [],
        spaces: const [],
      );
      await app.running.settled;
    }

    List<int> order() => [for (final c in list.rows.cast<Conversation>()) c.id];
    await show([text(1), text(2, unread: true, muted: true), text(3, pinned: true), text(4, unread: true)]);
    expect(order(), [3, 4, 1, 2]);
    expect(list.unread(null), 2);
    expect((list.pinnedStart, list.pinnedEnd), (0, 1));
    list.press(text(4));
    await show([text(1), text(2), text(3, pinned: true), text(4)]);
    expect(order(), [3, 4, 1, 2]);
    list.motion(ListMotion.settle);
    await app.running.settled;
    expect(order(), [3, 1, 2, 4]);
    await show([text(2), text(4, unread: true)], typed: 'text 2');
    expect(order(), [2]);
    expect((await list.readAll(null)).map(listKey), ['t:4']);
    await expectLater(app.running.debugFail(), throwsA(anything));
    await app.running.settled;
    expect(order(), [2]);
    expect(list.unread(null), 1);
    await show([text(4), text(2)]);
    expect(order(), [2, 4]);
  });
}
