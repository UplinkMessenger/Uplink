// Introducing two friends to each other (lib/friends/introductions.dart), played by three people in memory. They can
// write to each other only after both have said yes with a signature. See docs/app/friends.md.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/ui/people/add_friend_drawer.dart';
import 'package:ghost_messaging/ui/people/username_friends.dart';

import '../support/fake_friends.dart';
import '../support/list_harness.dart' show ListPhone, loadSheet, pumpScreen, settle;
import '../support/vouch_world.dart';

const question = 'Does anyone know a drummer?';
const note = 'Plays jazz and is free on Sundays.';

class _Person extends VouchPort implements IntroductionPort {
  _Person(super.world, super.name);
  final store = <String, String>{};
  bool allowed = true;
  String? renamed;
  _Person? replacement;
  String? missingName;
  Completer<void>? delay;
  late Buddies book;
  String get id => keys.id;
  Introductions get intros => book.introductions;
  late final chats = UsernameChats(buddies: () => book.all);

  @override
  String get username => renamed ?? name;
  @override
  Future<({String id, String key})> me() => replacement?.me() ?? super.me();
  @override
  String recall(String key) => store[key] ?? '';
  @override
  void remember(String key, String value) => store[key] = value;
  @override
  Future<bool> allowsIntroduction(String id) async {
    expect(id, this.id);
    await delay?.future;
    return allowed;
  }

  @override
  Future<({String id, String key})?> whois(String username) async {
    if (missingName == username) return null;
    final p = world.byId.values.where((p) => p.username == username).firstOrNull;
    return p?.me();
  }

  List<Envelope> packets(String op) => [
    for (final s in sent)
      if (s.envelope.kind == Introductions.kind && s.envelope.body['op'] == op) s.envelope,
  ];
}

class _Trio {
  final world = VouchWorld();
  late final a = _Person(world, 'alice'), b = _Person(world, 'blair'), c = _Person(world, 'casey');
  String get request => a.intros.items.single.id;

  Future<void> start() async {
    final books = await makeFriends([(a, b), (b, c)]);
    for (final p in [a, b, c]) {
      p.book = books[p]!;
      await p.chats.open();
    }
  }

  Future<void> ask() async {
    await a.intros.ask(question, [b.id, b.id]);
    await pumpEventQueue();
  }

  Future<void> offer() async {
    await ask();
    await b.intros.offer(request, c.id, note);
    await pumpEventQueue();
  }

  void noChat() {
    expect(a.chats.friends.stateOf('@casey')['state'], 'none');
    expect(c.chats.friends.stateOf('@alice')['state'], 'none');
    expect(a.chats.all, isEmpty);
    expect(c.chats.all, isEmpty);
  }
}

void main() {
  test('the normal DM sender refuses a single yes, then routes directly to the verified friend', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    final id = t.request;
    await t.a.intros.accept(id);
    await pumpEventQueue();
    final from = FakePort('@alice'), to = FakePort('@casey');
    from.other = to;
    to.other = from;
    final sender = Friends(from), receiver = Friends(to);
    addTearDown(sender.shutdown);
    addTearDown(receiver.shutdown);
    void read(FakePort port, _Person p) {
      port.book.clear();
      for (final state in p.chats.friends.states().map(E2eState.from)) {
        port.book[state.address] = state;
      }
    }

    read(from, t.a);
    read(to, t.c);
    await sender.start();
    await receiver.start();
    expect(await sender.sendText('@casey', 'Too soon'), isFalse);
    expect(from.sent, isEmpty);
    await t.c.intros.accept(id);
    await pumpEventQueue();
    read(from, t.a);
    read(to, t.c);
    await sender.refresh();
    await receiver.refresh();
    expect(await sender.sendText('@casey', 'Want to play Sunday?'), isTrue);
    final packet = from.sent.singleWhere((s) => s.envelope.kind == 'text');
    expect(packet.id, t.c.id);
    expect(packet.sealed, isTrue);
    to.arriveFrom(t.a.id, '@alice', packet.envelope);
    await pumpEventQueue();
    expect(to.came.single, (address: '@alice', words: 'Want to play Sunday?'));
  });

  test('retry after a dropped approval delivers one match', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    final id = t.request;
    t.a.cut.add(t.b.id);
    await t.a.intros.accept(id);
    await t.c.intros.accept(id);
    await pumpEventQueue();
    t.noChat();
    t.a.cut.clear();
    final later = DateTime.now().add(const Duration(minutes: 6)).millisecondsSinceEpoch;
    t.a.intros.now = () => later;
    t.a.intros.retry();
    await pumpEventQueue();
    expect(t.a.intros.chatPeer(id)?.id, t.c.id);
    expect(t.c.intros.chatPeer(id)?.id, t.a.id);
    expect(t.b.packets('open'), hasLength(2));
  });

  test('one hop, private previews, two independent signed approvals and one writable username chat', () async {
    final t = _Trio();
    await t.start();
    final a = t.a, b = t.b, c = t.c;
    await t.ask();
    expect(b.book.waiting, 1);
    expect(c.intros.items, isEmpty);
    expect(a.packets('ask'), hasLength(1));
    expect(a.sent.where((s) => s.envelope.kind == Introductions.kind).single.to, b.id);
    await b.intros.offer(t.request, c.id, note);
    await b.intros.offer(t.request, c.id, note);
    await pumpEventQueue();
    expect(b.packets('offer'), hasLength(1));
    expect(b.packets('invite'), hasLength(1));
    expect(a.book.waiting, 1);
    expect(c.book.waiting, 1);
    expect(c.intros.items.single.note, note);
    for (final s in b.sent.where((s) => s.envelope.kind == Introductions.kind)) {
      expect(s.sealed, isTrue);
      final body = jsonEncode(s.envelope.body);
      for (final p in [a, c]) {
        expect(body, isNot(contains(p.id)));
        expect(body, isNot(contains(p.key)));
        expect(body, isNot(contains(p.name)));
      }
    }
    await expectLater(c.intros.offer(t.request, b.id, note), throwsA(isA<MeError>()));
    await a.intros.accept(t.request);
    await a.intros.accept(t.request);
    await pumpEventQueue();
    expect(a.packets('yes'), hasLength(1));
    expect(b.packets('check'), isEmpty);
    expect(c.intros.items.single.approved, isFalse);
    expect(c.intros.items.single.username, isEmpty);
    t.noChat();

    await c.intros.accept(t.request);
    await pumpEventQueue();
    expect(a.intros.items.single.username, 'casey');
    expect(c.intros.items.single.username, 'alice');
    expect(b.intros.items, isEmpty);
    expect(a.chats.friends.stateOf('@casey')['id'], c.id);
    expect(c.chats.friends.stateOf('@alice')['id'], a.id);
    final thread = await a.chats.threadWith('@casey');
    for (final s in b.sent.where((s) => s.envelope.kind == Introductions.kind)) {
      b.deliver(s.to == a.id ? a : c, s.envelope);
    }
    c.deliver(b, c.packets('yes').single);
    await pumpEventQueue();
    expect(a.book.friends.where((f) => f.id == c.id), hasLength(1));
    expect(await a.chats.threadWith('@casey'), thread);
    expect(a.chats.all, hasLength(1));
    expect(b.intros.items, isEmpty);
    expect(a.book.requests, isEmpty);
    expect(c.book.asked, isEmpty);
    expect(a.sent.where((s) => s.to == c.id), isEmpty);
  });

  for (final action in ['decline', 'withdraw approval', 'withdraw offer', 'block', 'unfriend']) {
    test('$action quietly closes for everyone, replay cannot reopen', () async {
      final t = _Trio();
      await t.start();
      await t.offer();
      final id = t.request;
      await t.c.intros.accept(id);
      await pumpEventQueue();
      switch (action) {
        case 'decline':
          await t.a.intros.close(id);
        case 'withdraw approval':
          await t.c.intros.close(id);
        case 'withdraw offer':
          await t.b.intros.close(id);
        case 'block':
          await t.c.book.block(t.a.id, username: t.a.name);
        case 'unfriend':
          await t.b.book.remove(t.b.book.byId(t.a.id)!);
      }
      await pumpEventQueue();
      t.b.deliver(t.c, t.b.packets('invite').first);
      t.a.deliver(t.b, t.a.packets('ask').first);
      t.c.deliver(t.b, t.c.packets('yes').single);
      await pumpEventQueue();
      for (final p in [t.a, t.b, t.c]) {
        expect(p.intros.items, isEmpty);
        expect(p.book.waiting, 0);
        expect(p.packets('stop').every((e) => e.nobodyWrote && e.body.keys.length == 3), isTrue);
      }
      await expectLater(t.a.intros.accept(id), throwsA(isA<MeError>()));
      t.noChat();
    });
  }

  test('an existing block prevents even the guest preview and is never removed', () async {
    final t = _Trio();
    await t.start();
    await t.c.book.block(t.a.id);
    await t.offer();
    expect(t.c.intros.items, isEmpty);
    expect(t.b.packets('offer'), isEmpty);
    expect(t.a.intros.items.single.offered, isFalse);
    expect(t.c.book.isBlocked(t.a.id), isTrue);
    t.noChat();
  });

  test('the question never reaches someone the asker blocked', () async {
    final t = _Trio();
    await t.start();
    await t.a.book.block(t.c.id);
    await t.offer();
    expect(t.b.packets('invite'), isEmpty);
    expect(t.b.sent.where((s) => s.to == t.c.id && s.envelope.kind == Introductions.kind), isEmpty);
    expect(t.c.intros.items, isEmpty);
    expect(t.a.book.isBlocked(t.c.id), isTrue);
    t.noChat();
  });

  test('each selected friend sees only an independent question', () async {
    final t = _Trio();
    await t.start();
    await t.b.intros.ask(question, [t.a.id, t.c.id, t.a.id]);
    await t.b.intros.ask(question, [t.c.id]);
    await pumpEventQueue();
    expect(t.b.packets('ask'), hasLength(2));
    expect(t.a.intros.items.single.id, isNot(t.c.intros.items.single.id));
    for (final packet in t.b.packets('ask')) {
      expect(packet.body.keys, unorderedEquals(['op', 'id', 'at', 'q']));
    }
    await t.a.intros.close(t.a.intros.items.single.id);
    await pumpEventQueue();
    expect(t.b.intros.items.single.friend, t.c.id);
    expect(t.c.intros.waiting, 1);
  });

  test('message permission is checked again after a yes and before the match', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    t.c.allowed = false;
    await expectLater(t.c.intros.accept(t.request), throwsA(isA<MeError>()));
    t.c.allowed = true;
    await t.c.intros.accept(t.request);
    t.c.allowed = false;
    await t.a.intros.accept(t.request);
    await pumpEventQueue();
    expect(t.b.packets('open'), isEmpty);
    t.noChat();
  });

  test('a stale request, renamed guest or different signing account cannot be used', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    final id = t.request;
    t.a.replacement = t.b;
    await expectLater(t.a.intros.accept(id), throwsA(isA<MeError>()));
    t.c.renamed = 'another';
    expect(t.c.intros.items, isEmpty);
    await expectLater(t.c.intros.accept(id), throwsA(isA<MeError>()));
    t.a.replacement = null;
    final expiry = t.a.intros.items.single.until;
    t.a.intros.now = () => expiry;
    expect(t.a.intros.items, isEmpty);
    await expectLater(t.a.intros.accept(id), throwsA(isA<MeError>()));
    t.noChat();
  });

  test('a signature copied across seats and a forged open never count', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    await t.a.intros.accept(t.request);
    await pumpEventQueue();
    final yes = t.a.packets('yes').single;
    t.c.deliver(t.b, yes);
    t.b.deliver(t.a, Envelope(kind: Introductions.kind, body: {...yes.body, 'op': 'open', 'round': t.request}));
    await pumpEventQueue();
    expect(t.b.packets('check'), isEmpty);
    t.noChat();
  });

  test('a restart retains approval and a withdrawn approval stays closed', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    final id = t.request;
    await t.c.intros.accept(id);
    await pumpEventQueue();
    Future<void> restart() async {
      t.c.book.dispose();
      t.c.book = Buddies(t.c);
      await t.c.book.start();
    }

    await restart();
    expect(t.c.intros.items.single.approved, isTrue);
    await t.c.intros.close(id);
    await pumpEventQueue();
    await restart();
    t.b.deliver(t.c, t.b.packets('invite').first);
    await pumpEventQueue();
    expect(t.c.intros.items, isEmpty);
    t.noChat();
  });

  test('a block during an asynchronous permission check wins', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    t.a.delay = Completer<void>();
    final attempt = t.a.intros.accept(t.request);
    await pumpEventQueue();
    await t.a.book.block(t.c.id);
    t.a.delay!.complete();
    await expectLater(attempt, throwsA(isA<MeError>()));
    expect(t.a.packets('yes'), isEmpty);
    t.noChat();
  });

  test('a renamed account in the directory prevents the match on both sides', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    await t.a.intros.accept(t.request);
    // The local profile is unchanged but the directory has lost its entry.
    t.c.missingName = t.a.name;
    await t.c.intros.accept(t.request);
    await pumpEventQueue();
    expect(t.b.packets('check'), hasLength(2));
    expect(t.b.packets('open'), isEmpty);
    t.noChat();
  });

  test('a paired desktop acts as its phone, with no signing data in the snapshot', () async {
    final t = _Trio();
    await t.start();
    await t.offer();
    final id = t.request;
    final action = {'op': 'introductions', 'action': 'accept', 'id': id, 'mine': t.c.name, 'owner': t.c.id};
    await expectLater(t.c.book.forComputer({...action, 'owner': t.a.id}), throwsA(isA<MeError>()));
    final snapshot = (await t.c.book.forComputer(action) as Map)['introductions'] as Map;
    expect((snapshot['items'] as List).single['approved'], isTrue);
    expect(jsonEncode(snapshot), isNot(contains('signatures')));
    expect(jsonEncode(snapshot), isNot(contains(t.a.name)));
    await pumpEventQueue();
    t.noChat();
    await t.a.intros.accept(t.request);
    await pumpEventQueue();
    expect(t.c.intros.chatPeer(id)?.id, t.a.id);
    await t.c.book.block(t.a.id);
    expect(t.c.intros.chatPeer(id), isNull);
  });

  testWidgets('with nothing asked yet, Contacts has no row for them and Add a friend leads to them', (tester) async {
    final t = _Trio();
    await tester.runAsync(t.start);
    final store = MemoryMeStore()..set('me_username', 'alice');
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    ListPhone([]).install();
    late BuildContext page;
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(
        builder: (context) {
          page = context;
          return UsernameFriends(buddies: t.a.book);
        },
      ),
      AppState(),
    );
    final row = find.byKey(const ValueKey('introductions'));
    expect(row, findsNothing);
    unawaited(showAddFriendDrawer(page, buddies: t.a.book));
    await settle(tester);
    expect(row, findsOneWidget);
    await tester.enterText(find.byType(EditableText), '@k');
    await settle(tester);
    expect(row, findsNothing, reason: 'out of the way of what is typed');
    await tester.enterText(find.byType(EditableText), '');
    await settle(tester);
    await tester.tap(row);
    await settle(tester);
    expect(find.byType(AddFriendDrawer), findsNothing);
    expect(find.byType(IntroductionsPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  for (final size in [const Size(340, 680), const Size(1200, 800)]) {
    testWidgets('Contacts, review and two private decisions at ${size.width}', (tester) async {
      final sheet = await loadSheet(tester);
      final phone = ListPhone([ListPhone.conversation(901, '@casey', '')])..install();
      final t = _Trio();
      await tester.runAsync(t.start);
      Future<void> show(_Person p) async {
        // Among the requests in Contacts while there is an introduction; else from Add a friend.
        final row = p.intros.items.isNotEmpty;
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpScreen(
          tester,
          sheet,
          row ? ListView(children: [UsernameFriends(buddies: p.book)]) : IntroductionsPage(buddies: p.book),
          AppState(),
          size: size,
          platform: size.width > 600 ? 'desktop' : 'mobile',
        );
        if (!row) return;
        await tester.tap(find.byKey(const ValueKey('introductions')));
        await settle(tester);
      }

      Future<void> press(String words) async {
        final label = find.text(words);
        await tester.ensureVisible(label);
        await tester.tap(label);
        await settle(tester);
        await tester.runAsync(pumpEventQueue);
        await settle(tester);
      }

      Future<void> compose(String text, _Person friend) async {
        await tester.enterText(find.byType(EditableText), text);
        await tester.pump();
        await tester.tap(find.byKey(ValueKey('intro-friend-${friend.id}')));
        await settle(tester);
        await press('Review');
        expect(find.text(text), findsOneWidget);
      }

      await show(t.a);
      await press('Ask friends');
      await compose(question, t.b);
      expect(t.b.intros.items, isEmpty);
      await press('Send question');
      await show(t.b);
      await press('Offer an introduction');
      await compose(note, t.c);
      expect(t.c.intros.items, isEmpty);
      await press('Send offer');
      await show(t.c);
      expect(find.textContaining('@casey'), findsOneWidget);
      expect(find.textContaining('@alice'), findsNothing);
      await press('Accept introduction');
      expect(find.text('Open chat'), findsNothing);
      t.noChat();
      await show(t.a);
      expect(find.textContaining('@alice'), findsOneWidget);
      expect(find.textContaining('@casey'), findsNothing);
      await press('Accept introduction');
      expect(find.text('Open chat'), findsOneWidget);
      expect(t.a.intros.chatPeer(t.request)?.id, t.c.id);
      expect(phone.threads, isEmpty);
      await press('Open chat');
      expect(phone.threads, ['@casey']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
