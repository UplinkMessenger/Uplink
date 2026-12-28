import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/chat/chat_list.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:uplink_core/uplink_core.dart' show ListMotion;

void main() {
  test('a displayed conversation reflects edits to its existing people list', () {
    final people = [const Person(address: '+12125551001', name: 'Maya')];
    final row = Conversation(
      id: 1, date: DateTime(2026), people: people, snippet: 'Hello',
      unread: false, error: false, archived: false,
    );
    expect(row.title, 'Maya');
    expect(row.group, isFalse);
    people[0] = const Person(address: '+12125551001', name: 'Maya Chen');
    expect(row.title, 'Maya Chen');
    people.add(const Person(address: '+12125551002', name: 'Sam'));
    expect(row.group, isTrue);
    expect(row.title, contains('Sam'));
    people.removeLast();
    expect(row.group, isFalse);
    expect(row.title, 'Maya Chen');
  });

  test('the initial empty list and unchanged badges do not redraw the screen', () async {
    final app = AppCore();
    final list = ChatList(app.running, archived: false);
    addTearDown(() async {
      list.dispose();
      await app.end();
    });
    var changes = 0;
    list.addListener(() => changes++);
    Future<void> show(List<Conversation> rows) async {
      list.show(
        section: null, typed: '', open: null, floor: null, kinds: const [], others: true,
        texts: rows, textTags: (_) => const [], chatTags: (_) => const [], networks: const [], spaces: const [],
      );
      await app.running.settled;
    }

    await show([]);
    expect(changes, 0);
    final row = Conversation(
      id: 1, date: DateTime(2026), people: const [], snippet: 'Hello',
      unread: false, error: false, archived: false,
    );
    await show([row]);
    expect(list.rows, [row]);
    expect(changes, 1, reason: 'the row is new, the unread count is unchanged');
    await show([row.copyWith(unread: true)]);
    expect(list.unread(null), 1);
    await show([row]);
    expect(list.unread(null), 0);
    final beforeRemoval = changes;
    await show([]);
    expect(list.rows, isEmpty);
    expect(changes, beforeRemoval + 1);
  });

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
