import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/inbox/contact_search.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/people.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/fake_friends.dart';
import '../../support/list_harness.dart';

/// The frontend performance audit's Contacts batch: what the Contacts page costs while it is open, counted.
///
/// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`.

/// A linked network whose people are its chats (no address book of its own), as the account helpers' are.
class _Net extends FakeNetwork {
  _Net(this.held) : super('fake', 'Fake', held, {});

  /// The chats, to change under the network's feet; [tell] says they changed.
  final List<InboxChat> held;

  /// How many times the people here were walked ([directory]).
  int walks = 0;
  bool online = true;

  @override
  InboxState get state => online ? InboxState.ready : InboxState.signedOut;

  @override
  List<InboxContact> get directory {
    walks++;
    return super.directory;
  }

  /// Anything a network says while it runs: someone typing, a receipt, a message in the chat already on top.
  void tell() => notifyListeners();

  @override
  Future<void> signOut() async {
    online = false;
    notifyListeners();
  }
}

/// A linked network with an address book of its own, as Telegram's and Signal's are.
class _Book extends FakeNetwork {
  _Book(this.people) : super('fake', 'Fake', const [], {});
  final List<InboxContact> people;

  @override
  List<InboxContact> get contacts => people;

  void tell() => notifyListeners();
}

InboxChat _chat(int i, {String? title, String? avatar}) =>
    InboxChat(network: 'fake', id: 'c$i', title: title ?? 'Person ${'$i'.padLeft(2, '0')}', date: DateTime(2026, 11, 20, 10, 59 - i), avatar: avatar);

void _perf(String id, String what, Object n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

void main() {
  late _Net net;

  /// A phone with [contacts] people in its address book and a network with fifty chats.
  void world({required int contacts}) {
    ListPhone(const [])
      ..contacts.addAll([for (var i = 0; i < contacts; i++) {'name': 'Phone ${'$i'.padLeft(3, '0')}', 'address': '+1555010${'$i'.padLeft(4, '0')}'}])
      ..install();
    net = _Net([for (var i = 0; i < 50; i++) _chat(i)])..listStore = AppState();
    Inbox.instance = Inbox.of([net]);
  }

  tearDown(() {
    Inbox.instance = null;
    Friends.instance = null;
  });

  group('convlist6: Contacts and a network that says something', () {
    testWidgets('fifty things said by a network that change nobody', (tester) async {
      world(contacts: 200);
      final search = ContactSearch();
      addTearDown(search.dispose);
      var told = 0;
      search.addListener(() => told++);
      await settle(tester);
      final before = [for (final s in search.people) s.name];
      expect(before, hasLength(250));

      told = 0;
      ContactSearch.gathered = 0;
      net.walks = 0;
      for (var i = 0; i < 50; i++) {
        net.tell();
        // As the page's builder does, each time it is drawn.
        search.people;
      }
      _perf('convlist6', 'times the Contacts page is told to draw again, for 50 network events that change nobody', told, 'notifications');
      _perf('convlist6', 'times the whole list is put together again (merge, keys, sort), for the same 50 events', ContactSearch.gathered, 'gathers');
      _perf('convlist6', 'times the network\'s people are walked to see whether they changed, for the same 50 events', net.walks, 'walks');
      expect(told, 0, reason: 'nobody changed: nothing to draw');
      expect(ContactSearch.gathered, 0, reason: 'nobody changed: the list as it was');
      expect(net.walks, 50, reason: 'the network is still asked who is there, once an event');
      expect([for (final s in search.people) s.name], before);
      await tester.pump();
      expect(told, 0, reason: 'nor at the frame that looks at what was said');
    });

    testWidgets('a change to someone is told once and shown', (tester) async {
      world(contacts: 200);
      final search = ContactSearch();
      addTearDown(search.dispose);
      var told = 0;
      search.addListener(() => told++);
      await settle(tester);
      search.people;

      /// One event after [change]: how many times listeners were told by the next frame and the list was put together
      /// for one reading.
      Future<(int, int)> after(void Function() change) async {
        told = 0;
        ContactSearch.gathered = 0;
        change();
        net.tell();
        await tester.pump();
        search.people;
        return (told, ContactSearch.gathered);
      }

      // A new name.
      expect(await after(() => net.held[3] = _chat(3, title: 'Zed Renamed')), (1, 1));
      expect(search.people.map((s) => s.name), contains('Zed Renamed'));
      expect(search.people.map((s) => s.name), isNot(contains('Person 03')));
      expect(search.people.last.name, 'Zed Renamed', reason: 'sorted again by the new name');

      // A picture that has just come down.
      expect(await after(() => net.held[4] = _chat(4, avatar: '/tmp/face-4.jpg')), (1, 1));
      expect(search.people.firstWhere((s) => s.name == 'Person 04').photo, '/tmp/face-4.jpg');

      // Someone new.
      expect(await after(() => net.held.add(_chat(50, title: 'New Person'))), (1, 1));
      expect(search.people, hasLength(251));
      expect(search.people.map((s) => s.name), contains('New Person'));

      // Someone gone.
      expect(await after(() => net.held.removeWhere((c) => c.id == 'c50')), (1, 1));
      expect(search.people, hasLength(250));

      // The same people in another order (a message in a chat lower down): two of one name could change places.
      expect(await after(() => net.held.insert(0, net.held.removeAt(7))), (1, 1));
      expect(search.people, hasLength(250));

      // A chat that became a group is no longer someone to write to.
      expect(await after(() => net.held[0] = InboxChat(network: 'fake', id: net.held[0].id, title: net.held[0].title, date: net.held[0].date, group: true)), (1, 1));
      expect(search.people, hasLength(249));

      // Nothing at all: as it was, however often it is read.
      final same = search.people;
      expect(await after(() {}), (0, 0));
      expect(identical(search.people, same), isTrue);

      // A page drawn again for a reason of its own still sees a network gone that told nobody.
      net.online = false;
      expect(search.people, hasLength(200));
      net.online = true;
      expect(search.people, hasLength(249));

      // Read before the frame that looks, it is right already, and the page is told all the same.
      told = 0;
      net.held[5] = InboxChat(network: 'fake', id: net.held[5].id, title: 'Read Early', date: net.held[5].date);
      net.tell();
      expect(search.people.map((s) => s.name), contains('Read Early'));
      await tester.pump();
      expect(told, 1);

      // Gone before that frame, it is told nothing.
      net.held[5] = InboxChat(network: 'fake', id: net.held[5].id, title: 'Too Late', date: net.held[5].date);
      final gone = ContactSearch()..people;
      net.tell();
      gone.dispose();
      await settle(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('each thing a network says of someone is looked at', (tester) async {
      world(contacts: 0);
      const was = InboxContact(network: 'fake', id: '7', name: 'Jo Lane', number: '+15551112222', avatar: '/tmp/jo.jpg', handle: '@jo', workspace: 'T1', workspaceName: 'Acme');
      InboxContact but({String network = 'fake', String id = '7', String name = 'Jo Lane', String? number = '+15551112222', String? avatar = '/tmp/jo.jpg', String? handle = '@jo', String? workspace = 'T1', String? workspaceName = 'Acme', bool fromLookup = false}) =>
          InboxContact(network: network, id: id, name: name, number: number, avatar: avatar, handle: handle, workspace: workspace, workspaceName: workspaceName, fromLookup: fromLookup);
      final book = _Book([was]);
      Inbox.instance = Inbox.of([book]);
      final search = ContactSearch();
      addTearDown(search.dispose);
      var told = 0;
      search.addListener(() => told++);
      await settle(tester);
      for (final (what, now) in [
        ('network', but(network: 'other')),
        ('id', but(id: '8')),
        ('name', but(name: 'Jo Moss')),
        ('number', but(number: '+15553334444')),
        ('no number', but(number: null)),
        ('avatar', but(avatar: '/tmp/jo-2.jpg')),
        ('handle', but(handle: '@jolane')),
        ('workspace', but(workspace: 'T2')),
        ('workspaceName', but(workspaceName: 'Acme Ltd')),
        ('fromLookup', but(fromLookup: true)),
      ]) {
        book.people[0] = was;
        book.tell();
        await tester.pump();
        search.people;
        told = 0;
        book.people[0] = but();
        book.tell();
        await tester.pump();
        expect(told, 0, reason: 'the same person made anew');
        book.people[0] = now;
        book.tell();
        await tester.pump();
        expect(told, 1, reason: '$what is another');
        expect(identical(search.people.single.reaches.last.contact, now), isTrue);
      }
    });

    testWidgets('blocking someone, a friend made and signing out are told and shown', (tester) async {
      final port = FakePort('+15551239999');
      Friends.instance = Friends(port);
      await Friends.instance.start();
      world(contacts: 20);
      final search = ContactSearch();
      addTearDown(search.dispose);
      var told = 0;
      search.addListener(() => told++);
      await settle(tester);
      expect(search.people, hasLength(70));
      expect(search.people.where((s) => s.friend), isEmpty);

      // Blocked: gone from the list at once.
      told = 0;
      await net.block('c5', name: 'Person 05');
      expect(told, greaterThanOrEqualTo(1));
      await settle(tester);
      expect(search.people, hasLength(69));
      expect(search.people.map((s) => s.name), isNot(contains('Person 05')));

      // Unblocked: back.
      told = 0;
      await net.block('c5', name: 'Person 05', on: false);
      expect(told, greaterThanOrEqualTo(1));
      await settle(tester);
      expect(search.people.map((s) => s.name), contains('Person 05'));

      // A friend on Uplink: first, and marked.
      told = 0;
      ContactSearch.gathered = 0;
      port.stand('+15550100007', friend: 'yes');
      await tester.pump(const Duration(milliseconds: 200));
      expect(told, greaterThanOrEqualTo(1));
      final first = search.people.first;
      expect(first.name, 'Phone 007');
      expect(first.friend, isTrue);
      expect(ContactSearch.gathered, 1);

      // A search, then its answers: each is shown as it comes.
      search.type('Person 1');
      await settle(tester);
      expect(search.people.map((s) => s.name), [for (var i = 10; i < 20; i++) 'Person $i']);
      search.select('fake');
      await settle(tester);
      expect(search.people, hasLength(10));
      search.select('phone');
      await settle(tester);
      expect(search.people, isEmpty);
      search.select('fake');
      search.type('');
      await settle(tester);
      expect(search.people, hasLength(50));

      // Signed out: its people go, and so does the filter that was theirs.
      told = 0;
      await net.signOut();
      expect(told, greaterThanOrEqualTo(1));
      await settle(tester);
      expect(search.filter, 'all');
      expect(search.networks, isEmpty);
      expect(search.people, hasLength(20));
      expect(search.people.first.friend, isTrue);
    });

    testWidgets('the page is not drawn again for what changes nobody, and is for what does', (tester) async {
      world(contacts: 3);
      await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState());
      expect(find.text('Person 00'), findsOneWidget);
      expect(find.byKey(const ValueKey('contacts-source-fake')), findsOneWidget, reason: 'the network\'s filter');

      var built = 0, rows = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        built++;
        if ('${e.widget.runtimeType}' == '_ContactTile') rows++;
      };
      try {
        for (var i = 0; i < 50; i++) {
          net.tell();
          await tester.pump();
        }
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      _perf('convlist6', 'widgets built again on the Contacts page, for 50 network events that change nobody', built, 'widget builds');
      _perf('convlist6', 'of those, contact rows built again', rows, 'row builds');
      expect(built, 0, reason: 'nobody changed: nothing drawn again');

      // A new name is on the page at the next frame.
      net.held[0] = _chat(0, title: 'Aaron Renamed');
      net.tell();
      await tester.pump();
      expect(find.text('Aaron Renamed'), findsOneWidget);
      expect(find.text('Person 00'), findsNothing);

      // Signed out: its filter and its people leave the page.
      await net.signOut();
      await settle(tester);
      expect(find.text('Person 01'), findsNothing);
      expect(find.byKey(const ValueKey('contacts-source-fake')), findsNothing);
      expect(find.text('Phone 000'), findsOneWidget);
    });

    testWidgets('what a network says between two frames is looked at once, and with the window hidden not at all', (tester) async {
      world(contacts: 3);
      await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState());
      expect(find.text('Person 00'), findsOneWidget);

      // Back online, a network says a great many things before the next frame, each on its own.
      net.walks = 0;
      ContactSearch.gathered = 0;
      for (var i = 0; i < 50; i++) {
        net.tell();
        await tester.idle();
      }
      await tester.pump();
      final walks = net.walks, gathers = ContactSearch.gathered;
      _perf('convlist6', 'times the network\'s people are walked with the Contacts page open, for 50 network events between two frames that change nobody', walks, 'walks');
      _perf('convlist6', 'times the whole list is put together again, for the same 50 events', gathers, 'gathers');

      // Out of sight, where nothing is drawn.
      [AppLifecycleState.inactive, AppLifecycleState.hidden].forEach(tester.binding.handleAppLifecycleStateChanged);
      net.walks = 0;
      for (var i = 0; i < 50; i++) {
        if (i == 49) net.held[0] = _chat(0, title: 'Aaron Renamed');
        net.tell();
        await tester.pump();
      }
      final hidden = net.walks;
      _perf('convlist6', 'times the network\'s people are walked with the Contacts page open in a hidden window, for 50 network events', hidden, 'walks');
      [AppLifecycleState.inactive, AppLifecycleState.resumed].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pump();
      expect(find.text('Aaron Renamed'), findsOneWidget, reason: 'drawn as it is now, once seen again');
      expect(find.text('Person 00'), findsNothing);

      expect(walks, 1, reason: 'once a frame, however much was said');
      expect(gathers, 0, reason: 'nobody changed');
      expect(hidden, 0, reason: 'nobody is looking');
    });

    testWidgets('a change a network speaks of before it is in place is on the page at the next frame', (tester) async {
      world(contacts: 3);
      await pumpScreen(tester, await loadSheet(tester), const ContactsScreen(), AppState());
      net.tell();
      net.held[0] = _chat(0, title: 'Aaron Renamed');
      await tester.pump();
      expect(find.text('Aaron Renamed'), findsOneWidget);
      expect(find.text('Person 00'), findsNothing);
      // Signed out so, too.
      net.tell();
      net.online = false;
      await tester.pump();
      expect(find.text('Aaron Renamed'), findsNothing);
      expect(find.byKey(const ValueKey('contacts-source-fake')), findsNothing);
      expect(find.text('Phone 000'), findsOneWidget);
    });

    test('what one gathering costs (a noisy timing)', () {
      final phoneBook = [for (var i = 0; i < 2000; i++) PhoneContact(address: '+1555${'$i'.padLeft(7, '0')}', name: 'Phone Contact $i')];
      final contacts = [
        for (var i = 0; i < 1000; i++)
          InboxContact(network: i.isEven ? 'telegram' : 'signal', id: '$i', name: i % 10 == 0 ? 'Phone Contact $i' : 'Net Person $i', number: i % 7 == 0 ? '+1555${'$i'.padLeft(7, '0')}' : null),
      ];
      final times = <int>[];
      for (var i = 0; i < 200; i++) {
        final watch = Stopwatch()..start();
        final people = friendsFirst(gather(phoneBook, contacts));
        watch.stop();
        expect(people, isNotEmpty);
        times.add(watch.elapsedMicroseconds);
      }
      times.sort();
      _perf('convlist6', 'one gathering of 2,000 phone and 1,000 network contacts, saved per skipped event (noisy timing, median of 200)', (times[100] / 1000).toStringAsFixed(2), 'ms');
    });
  });
}
