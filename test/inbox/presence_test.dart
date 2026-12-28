import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/presence.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart';

import '../support/list_harness.dart';
import 'inbox_telegram_test.dart' as td show settle;
import 'inbox_telegram_test.dart' show FakeTd, signedInTo;

/// Who is on Telegram now.
class _Net extends InboxNetwork {
  final online = <String>{};
  final numbers = <String, String>{};
  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => null;
  @override
  List<InboxChat> get chats => const [];
  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
  @override
  InboxPresence? presenceOf(String id) => InboxPresence(network: 'Telegram', online: online.contains(id), lastSeen: online.contains(id) ? null : DateTime(2026, 11, 17, 9));
  @override
  InboxPresence? presenceOfNumber(String digits) => numbers[digits] == null ? null : presenceOf(numbers[digits]!);
}

void main() {
  test('phone presence ages and disappearing choices keep the released boundaries', () {
    final now = DateTime.utc(2026, 11, 17);
    String? label(int micros) => InboxPresence(network: 'phone', lastSeen: now.subtract(Duration(microseconds: micros))).words(now: now);
    expect(label(59999999), 'last seen just now');
    expect(label(60000000), 'last seen 1 min ago');
    expect(label(86399999999), 'last seen 23 h ago');
    expect(label(86400000000), 'last seen 1 d ago');
    expect(label(604800000000), 'last seen a long time ago');
    expect(disappearingTimers, [
      (0, 'Off'), (30, '30 seconds'), (300, '5 minutes'), (3600, '1 hour'),
      (28800, '8 hours'), (86400, '1 day'), (604800, '1 week'), (2419200, '4 weeks'),
    ]);
  });

  test('Telegram\'s statuses: online until it lapses, last seen when, or only roughly', () async {
    final lib = FakeTd(), tg = await signedInTo(lib), now = DateTime.now();
    int at(Duration from) => now.add(from).millisecondsSinceEpoch ~/ 1000;
    Future<InboxPresence?> said(Map<String, Object?> status) async {
      lib.say({'@type': 'updateUserStatus', 'user_id': 42, 'status': status});
      await td.settle();
      return tg.presenceOf('42');
    }

    expect(await said({'@type': 'userStatusEmpty'}), isNull);
    expect((await said({'@type': 'userStatusOnline', 'expires': at(const Duration(minutes: 1))}))!.online, isTrue);
    final lapsed = (await said({'@type': 'userStatusOnline', 'expires': at(const Duration(minutes: -3))}))!;
    expect(lapsed.online, isFalse);
    expect(lapsed.words(now: now), 'last seen 3 min ago');
    expect((await said({'@type': 'userStatusOffline', 'was_online': at(const Duration(hours: -5))}))!.words(now: now), 'last seen 5 h ago');
    expect((await said({'@type': 'userStatusRecently'}))!.words(), 'last seen recently');
    expect((await said({'@type': 'userStatusLastWeek'}))!.words(), 'last seen within a week');
    expect(const InboxPresence(network: 'Telegram', online: true).words(), 'online');
  });

  test('found by a network\'s own id, or by a phone number on any network signed in', () {
    final net = _Net()
      ..online.add('42')
      ..numbers['15551230001'] = '42';
    final inbox = Inbox.of([net]);
    expect(inbox.presenceOfAddress('telegram:42')!.online, isTrue);
    expect(inbox.presenceOfAddress('telegram:7')!.online, isFalse);
    expect(inbox.presenceOfAddress('+1 (555) 123-0001')!.online, isTrue, reason: 'a text\'s person, on Telegram by their number');
    expect(inbox.presenceOfAddress('+15559990000'), isNull);
    expect(inbox.presenceOfAddress('signal:abc'), isNull, reason: 'a network not here');
  });

  test('a previously unknown number gains and loses a live network answer', () {
    final net = _Net();
    Inbox.instance = Inbox.of([net]);
    addTearDown(() => Inbox.instance = null);
    const number = '+1 (555) 123-0001';
    expect(Presence.of(number), isNull);
    net.numbers['15551230001'] = '42';
    expect(Presence.of(number)?.online, isFalse);
    net.online.add('42');
    expect(Presence.of(number)?.online, isTrue);
    net.numbers.clear();
    expect(Presence.of(number), isNull);
  });

  testWidgets('a face shows a dot while its person is online, and loses it when they go', (tester) async {
    final net = _Net();
    Inbox.instance = Inbox.of([net]);
    addTearDown(() => Inbox.instance = null);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const Center(child: Avatar(people: [Person(address: 'telegram:42', name: 'Jo Park')])), AppState());
    expect(find.bySemanticsLabel('Online on Telegram'), findsNothing);
    net.online.add('42');
    net.presenceChanges.changed();
    await tester.pump();
    expect(find.bySemanticsLabel('Online on Telegram'), findsOneWidget);
    net.online.remove('42');
    net.presenceChanges.changed();
    await tester.pump();
    expect(find.bySemanticsLabel('Online on Telegram'), findsNothing);
    // A third smaller than it was: 0.58 of the face, 0.3 and a quarter having been too small, at every size with no
    // least or most, just in from the face's bottom end corner.
    net.online.add('42');
    for (final (face, dot) in [(20.0, 11.6), (44.0, 25.52), (80.0, 46.4), (120.0, 69.6)]) {
      await pumpScreen(tester, sheet, Center(child: Avatar(people: const [Person(address: 'telegram:42', name: 'Jo Park')], size: face)), AppState());
      final f = tester.getRect(find.byType(Avatar)), d = tester.getRect(find.byType(PresenceDot));
      expect(d.width, moreOrLessEquals(dot), reason: 'a $face face');
      final at = face * 0.02 - dot / 6;
      expect(d.center.dx, moreOrLessEquals(f.right - at - dot / 2), reason: 'a $face face');
      expect(d.center.dy, moreOrLessEquals(f.bottom - at - dot / 2), reason: 'a $face face');
    }
    // In the list of conversations a little smaller, 0.44 of the face, at the same corner.
    for (final face in [24.0, 52.0]) {
      final dot = face * 0.44;
      await pumpScreen(tester, sheet, Center(child: Avatar(people: const [Person(address: 'telegram:42', name: 'Jo Park')], size: face, inSidebar: true)), AppState());
      final f = tester.getRect(find.byType(Avatar)), d = tester.getRect(find.byType(PresenceDot));
      expect(d.width, moreOrLessEquals(dot), reason: 'a $face face in the sidebar');
      expect(d.center.dx, moreOrLessEquals(f.right - (face * 0.02 - dot / 6) - dot / 2), reason: 'a $face face in the sidebar');
    }
    // With a network's mark too: the mark behind the dot, a third of the dot showing past it toward the start, and slid
    // out beside it while the pointer is on the face.
    const face = 44.0, dot = face * 0.58;
    await pumpScreen(tester, sheet, Center(child: Avatar(people: const [Person(address: 'telegram:42', name: 'Jo Park')], size: face, badge: const SizedBox.square(dimension: 16))), AppState());
    final mark = find.byKey(const ValueKey('face-network-mark'));
    double gap() => tester.getRect(find.byType(PresenceDot)).right - tester.getRect(mark).right;
    expect(gap(), moreOrLessEquals(dot / 3));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(Avatar)));
    await tester.pumpAndSettle();
    expect(gap(), moreOrLessEquals(dot + 2));
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(gap(), moreOrLessEquals(dot / 3));
    // A mark alone sits where it always did.
    net.online.remove('42');
    net.presenceChanges.changed();
    await tester.pump();
    expect(find.byType(PresenceDot), findsNothing);
    expect(tester.getRect(mark).right, moreOrLessEquals(tester.getRect(find.byType(Avatar)).right + 3));
    net.online.add('42');
    net.presenceChanges.changed();
    await tester.pump();
    // A group's face has none.
    net.online.remove('42');
    net.presenceChanges.changed();
    await pumpScreen(tester, sheet, const Center(child: Avatar(people: [Person(address: 'telegram:42'), Person(address: 'telegram:43')])), AppState());
    net.online.add('42');
    net.presenceChanges.changed();
    await tester.pump();
    expect(find.bySemanticsLabel('Online on Telegram'), findsNothing);
  });
}
