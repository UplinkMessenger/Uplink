import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/me.dart' show tidyHandle;
import 'package:ghost_messaging/net/net.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/friends/presence.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart' show UsernameChats;
import 'package:ghost_messaging/ui/common/common.dart';

import '../support/list_harness.dart';

// The sixth performance audit, batch "presence": what a face costs to ask who is on (lib/friends/presence.dart, and how
// Avatar listens to it).
//
// - convlist3 (and the second half of lens-state5): Presence.of('@name') went through the whole friends list, with a
//   new map and set, for every face at every build and every presence event; so did the look for a friend by id.
// - convlist4 (and the first half of lens-state5): Presence.changes was a new merged listenable at every read, so
//   every face left and joined every network's presence notifier each time it was built.
//
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. Counts are exact; the "ns" lines are timings on a
// busy machine and only say roughly.

void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// A network's presence notifier that counts who joins and leaves it.
class _Counted extends PresenceChanges {
  int adds = 0, removes = 0;
  @override
  void addListener(VoidCallback listener) {
    adds++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    removes++;
    super.removeListener(listener);
  }
}

/// A network that says who is on, by its own id or by a phone number's digits, and counts how often it is asked.
class _Net extends InboxNetwork {
  final counted = _Counted();
  final online = <String>{};
  int asked = 0;
  @override
  PresenceChanges get presenceChanges => counted;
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
  InboxPresence? presenceOf(String id) {
    asked++;
    return InboxPresence(network: 'Telegram', online: online.contains(id), lastSeen: online.contains(id) ? null : DateTime(2026, 11, 17, 9));
  }

  @override
  InboxPresence? presenceOfNumber(String digits) => presenceOf(digits);
}

/// Friends kept nowhere and sent nowhere: the list is put in by the test ([Buddies.all]).
class _NoPort implements BuddiesPort {
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: '');
  @override
  String? get username => 'me';
  @override
  String get displayName => '';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => '[]';
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => true;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

/// [n] people a request has passed with, most of them friends, with what a real list has here and there: one person
/// twice under two ids (the later record second, the later first, both at the same moment), a username kept in
/// capitals, someone who only asked or is blocked under a friend's username, two records under one id, and a friend
/// on another relay. Each plain username carries seven digits, so a network can be asked of it by number.
List<Buddy> _crowd([int n = 200]) {
  final list = <Buddy>[];
  for (var i = 0; i < n; i++) {
    var name = 'pal${1000000 + i}', state = 'yes', id = 'id-$i', at = 1000 + i;
    switch (i) {
      case 11:
        name = 'pal1000010';
        at = 5000;
      case 12:
        at = 6000;
      case 13:
        name = 'pal1000012';
        at = 10;
      case 14:
        at = 77;
      case 15:
        name = 'pal1000014';
        at = 77;
      case 16:
        name = 'Pal1000016';
      case 17:
        name = 'PAL1000016';
        at = 9000;
      case 20:
        state = 'invited';
      case 21:
        name = 'pal1000022';
        state = 'invited';
        at = 99999;
      case 23:
        state = 'blocked';
      case 24:
        name = 'pal1000025';
        state = 'blocked';
        at = 99999;
      case 26:
        state = 'asked';
      case 31:
        id = 'id-30';
      case 40:
        name = 'pal1000040@b.example';
    }
    list.add(Buddy(username: name, id: id, key: 'k', name: 'Pal $i', state: state, at: at));
  }
  return list;
}

/// [Buddies.standingFor] and [Buddies.byId] as they were before this audit, word for word: what the answers are
/// held to.
Buddy? _standingForAsItWas(Buddies b, String username) {
  final name = tidyHandle(username);
  return Buddies.onePerUsername(b.friends).where((b) => b.username.toLowerCase() == name).firstOrNull;
}

Buddy? _byIdAsItWas(Buddies b, String id) {
  for (final o in b.all) {
    if (o.id == id) return o;
  }
  return null;
}

/// Every way each username in [b]'s list is asked for, and a few nobody has.
List<String> _asked(Buddies b) => [
      for (final o in b.all) ...[o.username, '@${o.username}', o.username.toUpperCase(), '  @${o.username.toUpperCase()} ', '@@${o.username}'],
      'nobody', '@nobody', '', '@',
    ];

void _expectAsItWas(Buddies b, String when) {
  for (final name in _asked(b)) {
    expect(identical(b.standingFor(name), _standingForAsItWas(b, name)), isTrue, reason: 'standingFor("$name"), $when');
  }
  for (final id in [for (final o in b.all) o.id, 'missing', '']) {
    expect(identical(b.byId(id), _byIdAsItWas(b, id)), isTrue, reason: 'byId("$id"), $when');
  }
}

/// A list's faces under a parent that builds them anew each time it is told to, as a list of conversations does.
class _Faces extends StatefulWidget {
  const _Faces(this.people);
  final List<Person> people;
  @override
  State<_Faces> createState() => _FacesState();
}

class _FacesState extends State<_Faces> {
  void again() => setState(() {});
  @override
  Widget build(BuildContext context) => Wrap(children: [for (final p in widget.people) Avatar(people: [p], size: 24)]);
}

Future<void> _rebuild(WidgetTester tester, int times) async {
  for (var i = 0; i < times; i++) {
    tester.state<_FacesState>(find.byType(_Faces)).again();
    await tester.pump();
  }
}

/// The middle of [rounds] timings of [calls] calls of [body], in ns a call.
int _nsPerCall(void Function() body, {int calls = 5000, int rounds = 7}) {
  final took = <int>[];
  for (var r = 0; r < rounds; r++) {
    final watch = Stopwatch()..start();
    for (var i = 0; i < calls; i++) {
      body();
    }
    took.add(watch.elapsedMicroseconds * 1000 ~/ calls);
  }
  took.sort();
  return took[rounds ~/ 2];
}

// Two pictures, each one pixel, as a friend's picture is kept (base64).
const _pictureA = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
const _pictureB = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  late Buddies buddies;
  setUp(() {
    buddies = Buddies(_NoPort());
    Buddies.instance = buddies;
  });
  tearDown(() {
    Buddies.instance = null;
    Inbox.instance = null;
  });

  group('convlist3: a friend found by username or id', () {
    test('is the one it always was, for every way of asking, and follows the list as it changes', () {
      buddies.all = _crowd();
      _expectAsItWas(buddies, 'at first');
      // The rules the list holds, by name: the later record stands; the first of two at one moment; never someone who
      // only asked or is blocked, however late; capitals aside; the first record under an id.
      expect(buddies.standingFor('@pal1000010')?.id, 'id-11');
      expect(buddies.standingFor('@pal1000012')?.id, 'id-12');
      expect(buddies.standingFor('@pal1000014')?.id, 'id-14');
      expect(buddies.standingFor('@PAL1000016')?.id, 'id-17');
      expect(buddies.standingFor('@pal1000020'), isNull);
      expect(buddies.standingFor('@pal1000022')?.id, 'id-22');
      expect(buddies.standingFor('@pal1000025')?.id, 'id-25');
      expect(buddies.standingFor('@pal1000040@b.example')?.id, 'id-40');
      expect(buddies.byId('id-30')?.username, 'pal1000030');
      expect(Presence.ghostIdOf('@pal1000050'), 'id-50');

      // Someone unfriended: nobody stands for the username any more.
      buddies.all = [for (final b in buddies.all) if (b.id != 'id-50') b];
      expect(Presence.ghostIdOf('@pal1000050'), isNull);
      expect(buddies.byId('id-50'), isNull);
      _expectAsItWas(buddies, 'after someone was unfriended');
      // They come again with a new key: the new id is theirs.
      buddies.all = [...buddies.all, const Buddy(username: 'pal1000050', id: 'id-50-again', key: 'k', at: 20000)];
      expect(Presence.ghostIdOf('@pal1000050'), 'id-50-again');
      _expectAsItWas(buddies, 'after they came again');
      // A friend blocked: kept, but standing for nothing.
      buddies.all = [for (final b in buddies.all) b.id == 'id-60' ? b.copyWith(state: 'blocked') : b];
      expect(Presence.ghostIdOf('@pal1000060'), isNull);
      expect(buddies.byId('id-60')?.state, 'blocked');
      _expectAsItWas(buddies, 'after one was blocked');
      // A request answered: they stand for their username from then on.
      buddies.all = [for (final b in buddies.all) b.id == 'id-20' ? b.copyWith(state: 'yes') : b];
      expect(Presence.ghostIdOf('@pal1000020'), 'id-20');
      _expectAsItWas(buddies, 'after a request was answered');
      // What a friend says of themselves changed: the record found by id is the new one.
      buddies.all = [for (final b in buddies.all) b.id == 'id-70' ? b.copyWith(name: 'Renamed') : b];
      expect(buddies.byId('id-70')?.name, 'Renamed');
      expect(buddies.standingFor('pal1000070')?.name, 'Renamed');
      _expectAsItWas(buddies, 'after a friend changed their name');
      // Nobody left.
      buddies.all = [];
      expect(Presence.ghostIdOf('@pal1000010'), isNull);
      expect(buddies.byId('id-10'), isNull);
      _expectAsItWas(buddies, 'with nobody');
    });

    test('each list of friends answers for itself', () {
      buddies.all = _crowd();
      expect(Presence.ghostIdOf('@pal1000050'), 'id-50');
      final other = Buddies(_NoPort())..all = const [Buddy(username: 'pal1000050', id: 'theirs', key: 'k')];
      Buddies.instance = other;
      expect(Presence.ghostIdOf('@pal1000050'), 'theirs');
      expect(Presence.ghostIdOf('@pal1000051'), isNull);
      expect(other.byId('id-50'), isNull);
      expect(buddies.standingFor('pal1000050')?.id, 'id-50');
    });

    test('1,000 lookups of a friend among 200 do not go through the list 1,000 times', () {
      buddies.all = _crowd();
      final names = [for (final b in buddies.friends) '@${b.username}'];
      Buddies.debugPasses = 0;
      for (var i = 0; i < 1000; i++) {
        buddies.standingFor(names[i % names.length]);
      }
      final passes = Buddies.debugPasses;
      _perf('convlist3', 'whole passes of 200 friends for 1,000 lookups by username (Buddies.standingFor)', passes, 'passes');
      Buddies.debugIdScans = 0;
      for (var i = 0; i < 1000; i++) {
        buddies.byId('id-${i % 200}');
      }
      final scans = Buddies.debugIdScans;
      _perf('convlist3', 'walks of the list for 1,000 lookups by id (Buddies.byId)', scans, 'walks');
      // A changed list is gone through once more, and no more than that.
      Buddies.debugPasses = 0;
      Buddies.debugIdScans = 0;
      buddies.all = [...buddies.all];
      for (var i = 0; i < 1000; i++) {
        buddies.standingFor(names[i % names.length]);
        buddies.byId('id-${i % 200}');
      }
      _perf('convlist3', 'whole passes for 1,000 lookups by username after the list changed', Buddies.debugPasses, 'passes');
      _perf('convlist3', 'walks for 1,000 lookups by id after the list changed', Buddies.debugIdScans, 'walks');
      // Once for the list, however often it is asked (1,000 of each before the audit).
      expect(passes, 1);
      expect(scans, 1);
      expect(Buddies.debugPasses, 1);
      expect(Buddies.debugIdScans, 1);
    });

    test('how long asking whose install a username is takes (a timing, on a busy machine)', () {
      for (final n in [20, 200]) {
        buddies.all = _crowd(250).sublist(50, 50 + n);
        final names = [for (final b in buddies.friends) '@${b.username}'];
        var i = 0;
        final ns = _nsPerCall(() => Presence.ghostIdOf(names[i++ % names.length]));
        _perf('convlist3', 'Presence.ghostIdOf("@name") with $n friends, middle of 7 rounds of 5,000', ns, 'ns per call (noisy)');
      }
    });

    testWidgets('30 faces of friends among 200: a presence event asks each face again, and goes through the list for none', (tester) async {
      final net = _Net();
      Inbox.instance = Inbox.of([net]);
      buddies.all = _crowd();
      final sheet = await loadSheet(tester);
      final people = [for (var i = 50; i < 80; i++) Person(address: '@pal${1000000 + i}', name: 'Pal $i', photo: '${UsernameChats.photoPrefix}id-$i')];

      Buddies.debugPasses = 0;
      Buddies.debugIdScans = 0;
      await pumpScreen(tester, sheet, _Faces(people), AppState());
      expect(find.byType(Avatar), findsNWidgets(30));
      _perf('convlist3', 'whole passes of 200 friends as 30 faces are first drawn', Buddies.debugPasses, 'passes');
      _perf('convlist3', 'walks of the list by id as 30 faces are first drawn', Buddies.debugIdScans, 'walks');
      // Once for the list, whoever asks first (30 and 60 before the audit).
      expect(Buddies.debugPasses, lessThanOrEqualTo(1));
      expect(Buddies.debugIdScans, lessThanOrEqualTo(1));

      // One presence event on our own system (someone came or went): every face asks again.
      Buddies.debugPasses = 0;
      Buddies.debugIdScans = 0;
      net.asked = 0;
      Net.instance.presence.value++;
      await tester.pump();
      final onePasses = Buddies.debugPasses, oneScans = Buddies.debugIdScans;
      _perf('lens-state5', 'whole passes of 200 friends for one presence event, 30 faces', onePasses, 'passes');
      _perf('lens-state5', 'walks of the list by id for one presence event, 30 faces', oneScans, 'walks');
      expect(net.asked, 30, reason: 'each face asked who is on, once');
      // 30 of each before the audit.
      expect(onePasses, 0);
      expect(oneScans, 0);

      // Ten more.
      Buddies.debugPasses = 0;
      Buddies.debugIdScans = 0;
      net.asked = 0;
      for (var i = 0; i < 10; i++) {
        Net.instance.presence.value++;
        await tester.pump();
      }
      final tenPasses = Buddies.debugPasses, tenScans = Buddies.debugIdScans;
      _perf('convlist3', 'whole passes of 200 friends for 10 presence events, 30 faces', tenPasses, 'passes');
      _perf('convlist3', 'walks of the list by id for 10 presence events, 30 faces', tenScans, 'walks');
      _perf('convlist3', 'times the faces asked who is on for 10 presence events, 30 faces (must stay 300)', net.asked, 'asks');
      expect(net.asked, 300);
      // 300 of each before the audit.
      expect(tenPasses, 0);
      expect(tenScans, 0);

      // The list built again ten times (a message came, a row moved).
      Buddies.debugPasses = 0;
      Buddies.debugIdScans = 0;
      await _rebuild(tester, 10);
      final listPasses = Buddies.debugPasses, listScans = Buddies.debugIdScans;
      _perf('convlist3', 'whole passes of 200 friends for 10 rebuilds of a list of 30 faces', listPasses, 'passes');
      _perf('convlist3', 'walks of the list by id for 10 rebuilds of a list of 30 faces', listScans, 'walks');
      // 300 and 600 before the audit.
      expect(listPasses, 0);
      expect(listScans, 0);

      // And what a face shows still follows: someone comes on, a presence event says so, their face wears the dot.
      expect(find.byType(PresenceDot), findsNothing);
      net.online.add('1000055');
      Net.instance.presence.value++;
      await tester.pump();
      expect(find.byType(PresenceDot), findsOneWidget);
      expect(find.bySemanticsLabel('Online on Telegram'), findsOneWidget);
      net.online.remove('1000055');
      Net.instance.presence.value++;
      await tester.pump();
      expect(find.byType(PresenceDot), findsNothing);
    });

    testWidgets('a friend\'s picture on their face follows the list: a new picture, then none', (tester) async {
      Inbox.instance = Inbox.of([_Net()]);
      buddies.all = [..._crowd(), const Buddy(username: 'maya', id: 'maya-id', key: 'k', name: 'Maya', picture: _pictureA)];
      final sheet = await loadSheet(tester);
      const person = Person(address: '@maya', name: 'Maya', photo: '${UsernameChats.photoPrefix}maya-id');
      await pumpScreen(tester, sheet, const _Faces([person]), AppState());
      MemoryImage shown() {
        final image = tester.widget<Image>(find.byType(Image)).image;
        return (image is ResizeImage ? image.imageProvider : image) as MemoryImage;
      }

      final first = shown().bytes;
      // They chose another picture: the list is a new list, and the face built again draws the new one.
      buddies.all = [for (final b in buddies.all) b.id == 'maya-id' ? b.copyWith(picture: _pictureB) : b];
      await _rebuild(tester, 1);
      expect(shown().bytes, isNot(equals(first)));
      // And took it away: their letters again.
      buddies.all = [for (final b in buddies.all) b.id == 'maya-id' ? b.copyWith(picture: '') : b];
      await _rebuild(tester, 1);
      expect(find.byType(Image), findsNothing);
      expect(find.text('M'), findsOneWidget);
    });
  });

  group('convlist4: who a face listens to for presence', () {
    test('is one thing from one read to the next, and another once the networks are other networks', () {
      final first = Inbox.of([_Net()]);
      Inbox.instance = first;
      final a = Presence.changes;
      final reads = Set<Listenable>.identity()..addAll([for (var i = 0; i < 100; i++) Presence.changes]);
      _perf('convlist4', 'merged listenables made by 100 reads of Presence.changes', reads.length, 'objects');
      final inner = Set<Listenable>.identity()..addAll([for (var i = 0; i < 100; i++) first.presenceChanges]);
      _perf('convlist4', 'merged listenables made by 100 reads of Inbox.presenceChanges', inner.length, 'objects');
      // 100 of each before the audit.
      expect(reads.length, 1);
      expect(inner.length, 1);
      expect(identical(a, reads.single), isTrue);
      // Other networks (as every test's are): what is listened to is theirs, never the ones before.
      final net = _Net();
      Inbox.instance = Inbox.of([net]);
      final b = Presence.changes;
      expect(identical(a, b), isFalse);
      var told = 0;
      void hear() => told++;
      b.addListener(hear);
      net.presenceChanges.changed();
      expect(told, 1, reason: 'the new networks are heard');
      Net.instance.presence.value++;
      expect(told, 2, reason: 'and our own system');
      b.removeListener(hear);
      expect(net.counted.adds, net.counted.removes);
      // Back to the first: heard again.
      Inbox.instance = first;
      final c = Presence.changes;
      c.addListener(hear);
      first.networks.first.presenceChanges.changed();
      expect(told, 3);
      net.presenceChanges.changed();
      expect(told, 3, reason: 'the networks put away are not');
      c.removeListener(hear);
    });

    testWidgets('30 faces built again 10 times join each network\'s presence once, and still hear it', (tester) async {
      final net = _Net();
      Inbox.instance = Inbox.of([net]);
      final sheet = await loadSheet(tester);
      final people = [for (var i = 0; i < 30; i++) Person(address: 'telegram:$i', name: 'Jo $i')];
      await pumpScreen(tester, sheet, _Faces(people), AppState());
      expect(find.byType(Avatar), findsNWidgets(30));
      final mountAdds = net.counted.adds, mountRemoves = net.counted.removes;
      _perf('convlist4', 'listeners added to one network\'s presence as 30 faces are first drawn', mountAdds, 'adds');
      _perf('convlist4', 'listeners removed from one network\'s presence as 30 faces are first drawn', mountRemoves, 'removes');
      expect(mountAdds - mountRemoves, 30, reason: 'each face listens once');
      expect(mountAdds, 30);

      await _rebuild(tester, 10);
      final adds = net.counted.adds - mountAdds, removes = net.counted.removes - mountRemoves;
      _perf('convlist4', 'listeners added to one network\'s presence by 10 rebuilds of a list of 30 faces', adds, 'adds');
      _perf('convlist4', 'listeners removed from one network\'s presence by 10 rebuilds of a list of 30 faces', removes, 'removes');
      _perf('lens-state5', 'listener adds and removes on one notifier by 10 rebuilds of 30 faces (15 such notifiers in the app)', adds + removes, 'operations');
      expect(net.counted.adds - net.counted.removes, 30, reason: 'each face still listens once');
      // 300 of each before the audit: a face built again goes on listening as it was.
      expect(adds, 0);
      expect(removes, 0);

      // A network says someone's presence changed: every face asks once, and the one it is about shows it.
      net.asked = 0;
      net.online.add('7');
      net.presenceChanges.changed();
      await tester.pump();
      _perf('convlist4', 'times 30 faces asked who is on for one presence event (must stay 30)', net.asked, 'asks');
      expect(net.asked, 30);
      expect(find.byType(PresenceDot), findsOneWidget);
      expect(find.bySemanticsLabel('Online on Telegram'), findsOneWidget);
      net.online.remove('7');
      net.presenceChanges.changed();
      await tester.pump();
      expect(find.byType(PresenceDot), findsNothing);
      // Our own system's too.
      net.asked = 0;
      net.online.add('9');
      Net.instance.presence.value++;
      await tester.pump();
      expect(net.asked, 30);
      expect(find.byType(PresenceDot), findsOneWidget);

      // Other networks while the faces are up (a test's stand-ins swapped; never in the app): faces built again
      // listen to the new ones and leave the old.
      final next = _Net();
      Inbox.instance = Inbox.of([next]);
      await _rebuild(tester, 1);
      expect(net.counted.adds - net.counted.removes, 0, reason: 'nobody is left listening to the networks put away');
      expect(next.counted.adds - next.counted.removes, 30);
      expect(find.byType(PresenceDot), findsNothing);
      next.online.add('3');
      next.presenceChanges.changed();
      await tester.pump();
      expect(find.byType(PresenceDot), findsOneWidget);

      // The faces gone: nobody listens.
      await tester.pumpWidget(const SizedBox());
      expect(next.counted.adds - next.counted.removes, 0);
      _perf('convlist4', 'listeners left on a network\'s presence once the faces are gone', next.counted.adds - next.counted.removes, 'listeners');
    });
  });

  group('lens-state5: a number looked for on the networks', () {
    test('is found as before, however it is written (and a timing of it, on a busy machine)', () {
      final net = _Net()..online.add('15551230001');
      final inbox = Inbox.of([net]);
      expect(inbox.presenceOfAddress('+1 (555) 123-0001')!.online, isTrue);
      expect(inbox.presenceOfAddress('1-555-123-0001')!.online, isTrue);
      expect(inbox.presenceOfAddress('+1 555 123 0002')!.online, isFalse);
      expect(inbox.presenceOfAddress('555-12'), isNull, reason: 'too short to be a number');
      expect(inbox.presenceOfAddress('@maya'), isNull);
      expect(inbox.presenceOfAddress('telegram:15551230001')!.online, isTrue);
      final ns = _nsPerCall(() => inbox.presenceOfAddress('+1 (555) 123-0001'));
      _perf('lens-state5', 'Inbox.presenceOfAddress("+1 (555) 123-0001"), middle of 7 rounds of 5,000', ns, 'ns per call (noisy)');
    });
  });
}
