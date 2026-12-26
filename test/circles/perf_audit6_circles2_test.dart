// A loaded machine takes its time over a whole window.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/friends/groups.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/spaces/open_space_view.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/files/chat_uploads.dart' show ChatUploads, OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/open_space.dart';
import 'package:ghost_messaging/voice/space_facts.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../support/circle_records.dart';
import '../support/list_harness.dart';
import '../support/open_space_fakes.dart';
import '../support/space_store.dart';

// The sixth performance audit, batch "circles2": what circles, their spaces and an open space's floor did again and
// again.
//
// - circles21: a paid circle's terms had their owner's signature checked at every asking: for every row of a chat, every
//   message that came, twice for each member handed a key.
// - circles22: an open space's people say where they stand every three seconds, standing still too, and each of those
//   drew the floor again until everyone had "arrived".
// - circles23: what someone coming into a space lacks was handed to everyone in it, all of it in one turn.
// - circles24: a group's channel was hashed from its id at every reading of the list, and every answer to who is in a
//   call was told to the whole app, nobody in it the same as nobody before.
// - circles25: the same few names were checked against the word list at each of their messages, and a circle's rules read
//   from its list's words at each look at them.
// - circles26: the spaces of a circle left were looked at again at every change of any circle, for good.
//
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`: a count every time, never a time.
void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// A relay of one process: what one says, everyone else in the room hears; and what is said to one alone, that person's
/// devices.
class _Hub {
  final Map<String, List<_Route>> rooms = {};

  void _say(String room, _Route by, String? to, Uint8List bytes) {
    for (final o in [...?rooms[room]]) {
      if (o == by || (to != null && o.me != to)) continue;
      scheduleMicrotask(() => o._packets.add((room: room, from: by.me, bytes: bytes)));
    }
  }
}

class _Route implements VoiceRoute, OneRoute {
  _Route(this.hub, this.me);
  final _Hub hub;
  @override
  final String me;

  final _events = StreamController<RoomEvent>.broadcast(sync: true);
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast(sync: true);

  @override
  bool get takesOne => true;

  @override
  Future<List<String>> join(String room, String token) async {
    final r = hub.rooms[room] ??= [], others = {for (final o in r) o.me};
    // Someone's second device is announced to nobody, as the relay has it.
    if (!others.contains(me)) {
      for (final o in [...r]) {
        scheduleMicrotask(() => o._events.add(RoomEvent(room, came: me)));
      }
    }
    r.add(this);
    return [for (final o in others) if (o != me) o];
  }

  @override
  void leave(String room) {
    final r = hub.rooms[room];
    if (r == null || !r.remove(this) || r.any((o) => o.me == me)) return;
    for (final o in [...r]) {
      scheduleMicrotask(() => o._events.add(RoomEvent(room, went: me)));
    }
  }

  @override
  void send(String room, Uint8List bytes) => hub._say(room, this, null, bytes);
  @override
  void sendTo(String room, String to, Uint8List bytes) => hub._say(room, this, to, bytes);

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// Lets what waits for a turn of its own have it.
Future<void> _turns([int n = 40]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// [what] done by someone else, and the frames after it.
Future<void> _does(WidgetTester tester, void Function() what) async {
  await tester.runAsync(() async {
    what();
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });
  await settle(tester);
}

/// Keys that are the same in every run, so what they sign is too.
NetKeys _keys(int n) => NetKeys.fromScalar(List.filled(32, n));

/// A paid circle's member's wallet, for its address alone: nothing is paid with it here.
class _Wallet extends Wallet {
  final account = OwnWallet.fromSeed(List.filled(64, 7));

  /// Whether it has been read yet.
  bool here = true;
  @override
  OwnWallet? get own => here ? account : null;
  @override
  bool get usingOwn => false;
  @override
  void hold() {}
  @override
  void release() {}
  @override
  Future<bool> wake() async => false;
  @override
  void cancelConnecting() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
    for (final name in ['ghost_messaging/sms', 'ghost/sound', 'ghost/voicefx']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
  });

  _paidTerms();
  _standingStill();
  _groupsAndLooks();
  _names();
  _spacesLeft();
}

// --- circles21 -------------------------------------------------------------------------------------------------------

void _paidTerms() {
  group('circles21: a paid circle\'s terms', () {
    final circles = Circles.instance;
    final owner = _keys(21), member = _keys(22), admin = _keys(23);
    final ownerKey = NetCrypto.hex(owner.public);
    final unit = BigInt.from(10).pow(18);
    const now = 1800000000;
    late Wallet priorWallet;
    late PaidAccess priorAccess;
    late PaidPosts priorPosts;
    late _Wallet wallet;

    setUp(() {
      priorWallet = Wallet.instance;
      priorAccess = PaidAccess.instance;
      priorPosts = PaidPosts.instance;
      Wallet.instance = wallet = _Wallet();
      // The chain says everyone's time is bought, for good.
      PaidAccess.instance = PaidAccess(clock: () => now * 1000, call: (_, _, _) async => [...List.filled(32, 255), ...List.filled(96, 0)]);
      PaidPosts.instance = PaidPosts();
      circles.signerOverride = KeysSigner(member);
    });
    tearDown(() async {
      circles.signerOverride = null;
      await circles.clear();
      PaidAccess.instance.dispose();
      PaidAccess.instance = priorAccess;
      PaidPosts.instance = priorPosts;
      Wallet.instance = priorWallet;
      wallet.account.forget();
      wallet.dispose();
    });

    /// Terms for reading the circle, [price] Stardust a month, signed [by] its owner unless told otherwise.
    CirclePay terms({NetKeys? by, int price = 2, bool signed = true, String? contract}) {
      final t = CirclePay(owner: wallet.account.address, tag: '0x${'5a' * 32}', chain: OwnChain.chain.id, contract: contract ?? OwnChain.circlePass!, price: unit * BigInt.from(price), periodDays: 30, postPrice: BigInt.zero);
      return signed ? t.signedWith(NetCrypto.hex(NetCrypto.sign(by ?? owner, t.signedText))) : t;
    }

    CircleManifest manifest(Object? pay, {int version = 1, Map<String, Object?> more = const {}}) => CircleManifest(
          owner: ownerKey,
          version: version,
          name: 'Studio',
          spaces: [for (final (i, s) in ['General', 'Lounge', 'Games', 'Music', 'Pets'].indexed) CircleSpace(seed: 'c${'abcde'[i]}' * 32, name: s, kind: SpaceKind.text, order: i)],
          extra: {...more, 'pay': ?pay},
        );

    Future<Circle> paid(CirclePay pay) async => Circle(seed: 'c4' * 32, owner: ownerKey, manifest: await manifest(pay.toJson()).signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b)));

    /// How many signatures were checked in full while [during] ran.
    Future<int> checked(FutureOr<void> Function() during) async {
      final before = NetCrypto.verifications;
      await during();
      return NetCrypto.verifications - before;
    }

    testWidgets('a member reads a space of it, and the terms\' signature is asked for again only where it is another', (tester) async {
      ListPhone(const []).install();
      final circle = await paid(terms());
      await circles.join(circle);
      PaidAccess.instance.hold(circle.manifest.pay!, member.id, until: now + 30 * 86400);
      final hub = _Hub();
      Voice.instance.testRoute = _Route(hub, member.id);
      final general = circle.channels.first;
      // Twelve more people, whose words go unsigned: every signature checked below is another matter's.
      final people = [for (var i = 0; i < 12; i++) HangoutRoom(channel: general, route: _Route(hub, _keys(60 + i).id), name: 'Person $i', store: MemoryHangoutStore())];
      addTearDown(() async {
        for (final p in people) {
          await p.close();
        }
        for (final c in circle.channels) {
          await Voice.instance.heldHangout(c)?.close();
        }
        Voice.instance.clearHangouts();
        Voice.instance.testRoute = null;
      });
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), AppState(), size: const Size(1400, 900), platform: 'desktop');
      final room = Voice.instance.hangoutFor(general)!;
      await tester.runAsync(() async {
        await room.open();
        for (final p in people) {
          await p.open();
        }
        for (var i = 0; i < 60; i++) {
          people[i % 12].send('Message number $i');
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await settle(tester);
      expect(room.messages, hasLength(60), reason: 'everyone\'s time is bought: all they said is shown');

      final opened = await checked(() async {
        AppShellState.live!.openCircle(circle);
        await settle(tester);
        await settle(tester);
      });
      final rows = find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key! as ValueKey).value}'.startsWith('row-'));
      expect(find.byType(HangoutChat), findsOneWidget);
      expect(rows, findsWidgets);
      _perf('circles21', 'signature checks as a paid circle\'s space of 60 messages is opened in the app\'s window', opened, 'checks');
      expect(opened, 0, reason: 'the terms are the very ones found to be the owner\'s as the circle was joined');

      final shown = room.messages.last;
      final reacted = await checked(() => _does(tester, () => people[3].react(people[3].messages.last, '👍')));
      expect(room.reactionsOn(shown).single.who.length, 1);
      _perf('circles21', 'signature checks as one reaction comes to the open space of a paid circle', reacted, 'checks');
      expect(reacted, 0);

      final heard = await checked(() => _does(tester, () => people[5].send('One more')));
      expect(room.messages, hasLength(61));
      _perf('circles21', 'signature checks as one message comes to the open space of a paid circle', heard, 'checks');
      expect(heard, 0);

      final scrolled = await checked(() async {
        await tester.drag(find.byType(HangoutChat), const Offset(0, 1500));
        await settle(tester);
      });
      _perf('circles21', 'signature checks as older messages of a paid circle\'s space are scrolled into view', scrolled, 'checks');
      expect(scrolled, 0);
      expect(tester.takeException(), isNull);
    });

    test('a history of a hundred messages, and 225 members a new key may go to', () async {
      final circle = await circles.join(await paid(terms()));
      Voice.instance.testRoute = _Route(_Hub(), member.id);
      addTearDown(() async {
        await Voice.instance.heldHangout(circle.channels.first)?.close();
        Voice.instance.clearHangouts();
        Voice.instance.testRoute = null;
      });
      final room = Voice.instance.hangoutFor(circle.channels.first)!;
      final said = [for (var i = 0; i < 100; i++) HangoutMessage(id: 'm$i', from: _keys(60 + i % 12).id, name: 'Person', text: 'Message $i', at: 1000 + i)];
      final history = await checked(() async {
        for (final m in said) {
          expect(await room.pays!(m), isTrue);
        }
      });
      _perf('circles21', 'signature checks as a paid circle\'s history of 100 messages comes in', history, 'checks');
      expect(history, lessThanOrEqualTo(1));

      final people = {for (var i = 0; i < 225; i++) i.toRadixString(16).padLeft(32, '0'): 'Member $i'};
      circles.noteSeen(circle, people);
      for (final id in people.keys) {
        circles.paidMay(circle.manifest, id);
      }
      // Asked of the chain, which says yes.
      await _turns();
      final keyed = await checked(() {
        for (final id in people.keys) {
          expect(circles.paidMay(circle.manifest, id), isTrue);
        }
      });
      _perf('circles21', 'signature checks as a paid circle\'s new key is handed to 225 members', keyed, 'checks');
      expect(keyed, 0);
      // Someone put out is given none, whatever they paid.
      expect(circles.paidMay(circle.manifest, owner.id), isTrue);
    });

    test('whose terms they are, and whether this build pays through them, come out as they did', () async {
      final good = terms();
      final m = manifest(good.toJson());
      expect(m.pay, good);
      expect(m.payBroken, isFalse);

      // An admin's signature, none, and the owner's over other terms, are not the owner's word; and a contract that this
      // app does not pay through is nobody's.
      final others = {'the owner signed for another contract': terms(contract: '0x${'11' * 20}'), 'an admin signed': terms(by: admin), 'nobody signed': terms(signed: false), 'the owner signed another price of': terms(price: 9).signedWith(good.sig!)};
      for (final o in others.entries) {
        final b = manifest(o.value.toJson());
        expect(b.pay, isNull, reason: 'terms ${o.key}');
        expect(b.payBroken, isTrue, reason: 'terms ${o.key}');
        // Paid with no way to pay: only who reads it free does.
        expect(circles.paidMay(b, owner.id), isTrue);
        expect(circles.paidMay(b, member.id), isFalse);
      }
      expect(manifest(good.toJson()).pay, good, reason: 'and a wrong one asked between spoils nothing for the right one');

      // Not terms at all, and none.
      expect(manifest('free').pay, isNull);
      expect(manifest('free').payBroken, isTrue);
      expect(manifest(null).pay, isNull);
      expect(manifest(null).payBroken, isFalse);
      expect(circles.paidMay(manifest(null), member.id), isTrue);

      // Other terms are another list: each says its own.
      final dearer = terms(price: 5);
      final next = m.next(extra: m.withPay(dearer));
      expect(next.pay, dearer);
      expect(m.pay, good);
      expect(m.next(extra: m.withPay(null)).pay, isNull);
      // Whoever the owner lets in reads it free, before the terms are looked at.
      expect(circles.paidMay(manifest(good.toJson(), more: {'pc': [member.id]}), member.id), isTrue);
    });
  });
}

// --- circles22 -------------------------------------------------------------------------------------------------------

/// Frames drawn since the tests began.
int _frames = 0;
bool _countingFrames = false;

void _standingStill() {
  group('circles22: an open space', () {
    setUp(() {
      ListPhone(const []).install();
      if (_countingFrames) return;
      _countingFrames = true;
      WidgetsBinding.instance.addPersistentFrameCallback((_) => _frames++);
    });
    tearDown(() async {
      Voice.instance.clearHangouts();
      await Circles.instance.clear();
    });

    const me = 'me-id';
    VoiceChannel plaza() => VoiceChannel(seed: 'e5' * 32, name: 'Plaza', kind: SpaceKind.open);

    /// The floor of [space]'s call on a computer's screen, [others] more people on it, each standing somewhere of their
    /// own and having said so ([OpenSpace.beatEvery]'s words, which each says again below).
    Future<({OpenSpace floor, VoiceSession session, HangoutRoom room, Map<String, Map<String, Object>> words, Future<void> Function() end})> scene(WidgetTester tester, {required int others, VoiceChannel? space}) async {
      final ch = space ?? plaza();
      final s = VoiceSession(channel: ch, route: FakeRoute(FakeHub(), me), media: FakeMedia(), name: 'Matt');
      await tester.runAsync(s.join);
      final floor = OpenSpace(s, store: FakeStore(), random: math.Random(3), now: () => tester.binding.clock.now());
      final room = HangoutRoom(channel: ch, route: FakeRoute(FakeHub(), me), name: 'Matt', store: MemoryHangoutStore());
      Voice.instance.putHangout(room);
      final words = {for (var i = 0; i < others; i++) 'p$i': <String, Object>{'t': 'os', 'x': 860 + 60 * (i % 8), 'y': 640 + 90 * (i ~/ 8), 'd': 15 * i}};
      for (final (i, id) in words.keys.indexed) {
        s.members[id] = VoiceMember(id, name: 'Person $i');
      }
      s.notifyListeners();
      for (final w in words.entries) {
        s.onPlace!(w.key, {...w.value});
      }
      await pumpScreen(tester, await loadSheet(tester), OpenSpaceView(session: s, floor: floor, sayBeside: 12), AppState(), size: const Size(1100, 760), platform: 'desktop');
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return (
        floor: floor,
        session: s,
        room: room,
        words: words,
        end: () async {
          // The page goes first, as it does in the app when a call is left.
          await tester.pumpWidget(const SizedBox.shrink());
          floor.dispose();
          await tester.runAsync(s.leave);
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
    }

    /// Ten seconds in which each of [words] is said again every three, one person after another.
    Future<({int frames, int builds})> tenSeconds(WidgetTester tester, VoiceSession s, Map<String, Map<String, Object>> words) async {
      final ids = words.keys.toList(), apart = OpenSpace.beatEvery.inMilliseconds / ids.length;
      final due = [for (var i = 0; i < ids.length; i++) i * apart];
      final before = _frames;
      var builds = 0;
      debugOnRebuildDirtyWidget = (_, _) => builds++;
      try {
        for (var at = 0; at < 10000; at += 16) {
          for (var i = 0; i < ids.length; i++) {
            if (at < due[i]) continue;
            due[i] += OpenSpace.beatEvery.inMilliseconds;
            s.onPlace!(ids[i], {...words[ids[i]]!});
          }
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      return (frames: _frames - before, builds: builds);
    }

    for (final others in [11, 24]) {
      testWidgets('$others more people standing still on its floor for ten seconds, and one who then takes a step', (tester) async {
        final f = await scene(tester, others: others);
        for (final id in f.words.keys) {
          expect(f.floor.placeOf(id).at.x, f.words[id]!['x']);
        }
        final still = await tenSeconds(tester, f.session, f.words);
        _perf('circles22', 'frames drawn in ten seconds of an open space where $others others stand still', still.frames, 'frames');
        _perf('circles22', 'widgets built in ten seconds of an open space where $others others stand still', still.builds, 'widgets');
        expect(still.frames, lessThanOrEqualTo(2), reason: 'nobody moved: there is nothing to draw');
        expect(still.builds, lessThanOrEqualTo(2));

        Offset stands(String id) => tester.getCenter(find.byKey(ValueKey('open-person-$id')));
        final was = stands('p3'), other = stands('p4');
        f.session.onPlace!('p3', {...f.words['p3']!, 'x': (f.words['p3']!['x']! as int) + 40});
        final before = _frames;
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(_frames - before, greaterThan(5), reason: 'a step is drawn as it was, eased over the frames it takes');
        expect(stands('p3').dx, greaterThan(was.dx + 20));
        expect(stands('p4'), other);
        await f.end();
      });
    }

    test('where someone stands is told once for each time it is somewhere else', () async {
      final hub = FakeHub();
      final s = VoiceSession(channel: plaza(), route: FakeRoute(hub, me), media: FakeMedia(), name: 'Matt');
      await s.join();
      final store = FakeStore();
      final floor = OpenSpace(s, store: store, random: math.Random(3));
      await _turns();
      s.members['a'] = const VoiceMember('a', name: 'Maya');
      s.notifyListeners();
      var told = 0;
      floor.addListener(() => told++);
      int says(Map<String, Object> w) {
        told = 0;
        s.onPlace!('a', {'t': 'os', ...w});
        return told;
      }

      expect(says({'x': 900, 'y': 700, 'd': 0}), 1);
      final media = s.media as FakeMedia;
      final gain = media.gains['a'];
      final again = says({'x': 900, 'y': 700, 'd': 0});
      _perf('circles22', 'times the floor is told that someone stands where they stood', again, 'times');
      expect(again, 0);
      expect(media.gains['a'], gain, reason: 'as loud as they were');
      // Each of what they say, changed alone, is news: across, down, which way they face, whether they walk.
      expect(says({'x': 910, 'y': 700, 'd': 0}), 1);
      expect(says({'x': 910, 'y': 720, 'd': 0}), 1);
      expect(says({'x': 910, 'y': 720, 'd': 90}), 1);
      expect(floor.placeOf('a').facing, closeTo(math.pi / 2, 1e-9));
      expect(says({'x': 910, 'y': 720, 'd': 90, 'w': 1}), 1);
      expect(floor.placeOf('a').walking, isTrue);
      expect(says({'x': 910, 'y': 720, 'd': 90}), 1);
      expect(floor.placeOf('a').walking, isFalse);
      // Words that are no place are passed over, as ever.
      expect(says({'x': 'far', 'y': 720}), 0);
      expect(says({'x': double.infinity, 'y': 720}), 0);
      expect(floor.placeOf('a').at.x, 910);

      // Gone and come back to the same spot: where they stand is told again, since it was forgotten with them.
      s.members.remove('a');
      s.notifyListeners();
      expect(floor.placeOf('a').at.x, isNot(910));
      s.members['a'] = const VoiceMember('a', name: 'Maya');
      s.notifyListeners();
      expect(says({'x': 910, 'y': 720, 'd': 90}), 1);
      expect(floor.placeOf('a').at.x, 910);
      // A place heard before they are heard to come counts once they are here, their next words the same.
      s.onPlace!('b', {'t': 'os', 'x': 905, 'y': 705, 'd': 0});
      s.members['b'] = const VoiceMember('b', name: 'Kevin');
      s.notifyListeners();
      expect(media.gains['b'], floor.gainOf('b'));
      expect(floor.gainOf('b'), greaterThan(0));
      // A group made meanwhile takes in those who stand in it, whatever they say after.
      final g = floor.addGroup('Game')!;
      floor.moveGroupHere(g.id);
      s.onPlace!('b', {'t': 'os', 'x': floor.me.at.x.round(), 'y': floor.me.at.y.round(), 'd': 0});
      expect(floor.groupOf('b'), g.id);
      s.onPlace!('b', {'t': 'os', 'x': floor.me.at.x.round(), 'y': floor.me.at.y.round(), 'd': 0});
      expect(floor.groupOf('b'), g.id);
      floor.dispose();
      await s.leave();
    });

    testWidgets('who may write in its chat has the box on the floor, and who no longer may has not', (tester) async {
      final circles = Circles.instance;
      final space = (await circles.join(Circle(seed: 'e6' * 32, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', spaces: [CircleSpace(seed: 'e5' * 32, name: 'Plaza', kind: SpaceKind.open)])))).channels.first;
      final f = await scene(tester, others: 2, space: space);
      var may = true;
      f.room.facts = () => factsOf(open: may);
      final box = find.byKey(const ValueKey('open-say'));
      expect(box, findsOneWidget);

      /// The circle's roles say otherwise, everyone on the floor standing where they stood.
      Future<void> says(bool on) async {
        may = on;
        // Any change of any circle is told to whoever listens to them.
        await circles.join(Circle(seed: (on ? 'e7' : 'e8') * 32, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Another')));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
      }

      await says(false);
      expect(box, findsNothing);
      await says(true);
      expect(box, findsOneWidget);
      await f.end();
    });

    testWidgets('where a post costs, the box comes with what one is paid with and goes with the last of it', (tester) async {
      final circles = Circles.instance, owner = _keys(51), member = _keys(52), unit = BigInt.from(10).pow(18);
      final priorWallet = Wallet.instance, priorAccess = PaidAccess.instance, priorPosts = PaidPosts.instance;
      final wallet = _Wallet()..here = false;
      var asked = 0;
      Wallet.instance = wallet;
      PaidAccess.instance = PaidAccess(clock: () => 1800000000000, call: (_, _, _) async {
        asked++;
        throw StateError('offline');
      });
      PaidPosts.instance = PaidPosts();
      circles.signerOverride = KeysSigner(member);
      addTearDown(() {
        circles.signerOverride = null;
        PaidAccess.instance = priorAccess;
        PaidPosts.instance = priorPosts;
        Wallet.instance = priorWallet;
      });
      final terms = CirclePay(owner: wallet.account.address, tag: '0x${'5b' * 32}', chain: OwnChain.chain.id, contract: OwnChain.circlePass!, price: BigInt.zero, periodDays: 0, postPrice: unit);
      final pay = terms.signedWith(NetCrypto.hex(NetCrypto.sign(owner, terms.signedText))), ownerKey = NetCrypto.hex(owner.public);
      final list = CircleManifest(owner: ownerKey, version: 1, name: 'Studio', spaces: [CircleSpace(seed: 'e5' * 32, name: 'Plaza', kind: SpaceKind.open)], extra: {'pay': pay.toJson()});
      final circle = await circles.join(Circle(seed: 'e9' * 32, owner: ownerKey, manifest: await list.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b))));
      final f = await scene(tester, others: 2, space: circle.channels.single);
      circles.wirePaidPosts(f.room);
      f.room.facts = () => factsFrom(circles, f.room.channel);
      final box = find.byKey(const ValueKey('open-say'));

      /// [what] done, the others standing where they stood and saying so once more ([OpenSpace.beatEvery]).
      Future<void> after(void Function() what) async {
        what();
        f.room.tellFacts();
        for (final w in f.words.entries) {
          f.session.onPlace!(w.key, {...w.value});
        }
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
      }

      await after(() => circles.join(Circle(seed: 'e7' * 32, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Another'))));
      expect(box, findsNothing, reason: 'there is no wallet to pay from');
      expect(asked, 0);
      // Read a moment after the app started.
      wallet.here = true;
      await after(wallet.notifyListeners);
      expect(asked, greaterThan(0), reason: 'what a post costs is asked of the chain');
      expect(box, findsNothing);
      final before = asked;
      await tester.pump(const Duration(minutes: 1));
      await after(() {});
      expect(asked, greaterThan(before), reason: 'the chain didn\'t answer: it is asked again');
      await after(() => PaidAccess.instance.hold(
            pay,
            member.id,
            wallet: wallet.account.address,
            account: PassAccount(deposited: unit, collected: BigInt.zero, leavingAt: 0, epoch: 1),
            terms: PassTerms(payee: wallet.account.address, price: BigInt.zero, periodDays: 0, postPrice: unit),
          ));
      expect(box, findsOneWidget, reason: 'there is one post in it');
      // Written in another of the circle's spaces.
      await after(() => PaidPosts.instance.next(pay, member.id, 'elsewhere/1', wallet.account.address, wallet.account.signDigest));
      expect(box, findsNothing);
      await f.end();
    });
  });
}

// --- circles24 -------------------------------------------------------------------------------------------------------

class _Port extends Fake implements GroupsPort {}

/// The person's groups of friends, as their phone holds them.
class _Groups extends Groups {
  _Groups(this.held) : super(_Port());
  final List<Group> held;
  @override
  List<Group> get all => held;
}

void _groupsAndLooks() {
  group('circles24: the calls a device knows of', () {
    test('a group\'s channel is hashed out of its id once, however often the list of them is read', () {
      final groups = Groups.instance = _Groups([for (var i = 0; i < 10; i++) Group(id: 'group-$i-of-circles24', name: 'Group $i', v: 1, thread: i, members: const [])]);
      addTearDown(() {
        Groups.instance = null;
        groups.dispose();
      });
      final before = VoiceChannel.groupSeedsMade;
      // Each word said in any space has the list of conversations and the files' store read them all.
      for (var i = 0; i < 100; i++) {
        for (var reader = 0; reader < 2; reader++) {
          expect([for (final c in Voice.instance.channels) if (c.group != null) c.name], [for (final g in groups.all) g.name]);
        }
      }
      _perf('circles24', 'group ids hashed as 100 things are said in the spaces of someone in 10 groups', VoiceChannel.groupSeedsMade - before, 'hashes');
      expect(VoiceChannel.groupSeedsMade - before, 10);
    });

    test('a group\'s channel is the one every phone in it makes, under the name it is given', () {
      for (final (id, name) in [('a1' * 16, 'Film club'), ('a2' * 16, 'Film club'), ('a1' * 16, 'Film club, renamed'), ('a1' * 16, 'Film club')]) {
        final c = VoiceChannel.ofGroup(id, name);
        expect(c.seed, NetCrypto.hex(NetCrypto.sha256(utf8.encode('ghost-voice group|$id'))));
        expect((c.name, c.group, c.kind, c.owner, c.mine), (name, id, SpaceKind.voice, '', false));
      }
    });

    test('who is in a call is told as someone comes or goes', () {
      final voice = Voice.instance;
      var told = 0;
      void tell() => told++;
      voice.addListener(tell);
      addTearDown(() {
        voice.removeListener(tell);
        for (final room in ['call', for (var i = 0; i < 60; i++) 'empty-$i']) {
          voice.putLook(room, const []);
        }
      });
      int looked(String room, List<String> members, {int signedInAt = 1}) {
        final before = told;
        voice.lookAnswered(room, members, signedInAt: signedInAt);
        return told - before;
      }

      // A device signs in, and the relay answers for each of its sixty voice spaces: nobody is in any.
      final empty = [for (var i = 0; i < 60; i++) looked('empty-$i', const [])];
      _perf('circles24', 'times the whole app is told as the relay answers that 60 calls are empty, as they were', empty.fold(0, (a, b) => a + b), 'times');
      expect(empty, [1, for (var i = 1; i < 60; i++) 0], reason: 'the first says that the relay is there, to whoever waits for it');
      expect(looked('call', const ['a']), 1, reason: 'someone came');
      expect(looked('call', const ['a', 'b']), 1, reason: 'another did');
      expect(looked('call', const ['a', 'b']), 1, reason: 'after a reconnect the same two are news: until then nobody was known to be there');
      expect(looked('call', const ['b']), 1, reason: 'one left');
      expect(looked('call', const []), 1, reason: 'the last left');
      expect(looked('call', const []), 0, reason: 'still nobody');
      // Signed in anew after a while without the relay: the first answer is told whatever it says, and the rest as before.
      expect(looked('empty-0', const [], signedInAt: 2), 1);
      expect(looked('empty-1', const [], signedInAt: 2), 0);
      expect(looked('call', const ['c'], signedInAt: 2), 1);
      // Those who were there before it was lost are gone when it is back: told, however late the answer comes.
      expect(looked('empty-0', const [], signedInAt: 3), 1);
      expect(looked('call', const [], signedInAt: 3), 1);
      expect(looked('call', const [], signedInAt: 3), 0);
    });
  });
}

// --- circles25 -------------------------------------------------------------------------------------------------------

void _names() {
  group('circles25: a space\'s automod', () {
    test('a circle\'s rules are its list\'s, and the new ones as soon as they are set', () async {
      final circles = Circles.instance, owner = _keys(51);
      circles.signerOverride = KeysSigner(owner);
      addTearDown(() async {
        circles.signerOverride = null;
        await circles.clear();
      });
      final key = NetCrypto.hex(owner.public);
      const first = AutomodRules(level: AutomodLevel.strict, block: ['mixtape']), second = AutomodRules(level: AutomodLevel.relaxed, hold: ['cassette']);
      final c = await circles.join(Circle(seed: '5a' * 32, owner: key, manifest: await CircleManifest(owner: key, version: 1, name: 'Studio', extra: {'am': first.toJson()}).signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b))));
      final read = Set<AutomodRules>.identity();
      for (var i = 0; i < 100; i++) {
        read.add(circles.automodOf(c));
      }
      expect(read.toSet(), everyElement(first));
      _perf('circles25', 'times a circle\'s rules are read out of its list as they are looked at 100 times', read.length, 'readings');
      expect(read, hasLength(1));
      expect(await circles.setAutomod(c, second), isTrue);
      expect(circles.automodOf(c), second);
      expect(await circles.setAutomod(c, first), isTrue);
      expect(circles.automodOf(c), first);
      // Said by nobody, or not rules at all: the ones everyone starts with.
      Circle plain(Map<String, Object?> extra) => Circle(seed: '5b' * 32, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Plain', extra: extra));
      expect(circles.automodOf(plain(const {})), AutomodRules.defaults);
      expect(circles.automodOf(plain(const {'am': 'off'})), AutomodRules.defaults);
      expect(circles.automodOf(plain(const {'am': {}})), AutomodRules.defaults);
    });
  });
}

// --- circles26 -------------------------------------------------------------------------------------------------------

/// The files server: what goes up is there once [done].
class _Uploads implements ChatUploads {
  final done = Completer<void>();

  @override
  Future<SpaceFile> uploadForChat(VoiceChannel c, OutgoingFile f, {required String byName, required int thumbMost, required void Function() moved}) async {
    await done.future;
    return SpaceFile(id: 'ab' * 16, name: f.name, size: f.size, mime: f.mime, sha: '', key: Uint8List(32), prefix: Uint8List(8), by: c.owner, byName: byName, at: 0);
  }

  @override
  void drop(OutgoingFile f) {}
}

void _spacesLeft() {
  group('circles26: a circle\'s spaces', () {
    final circles = Circles.instance, voice = Voice.instance;
    final me = _keys(61), owner = _keys(62);
    final ownerKey = NetCrypto.hex(owner.public);

    setUp(() {
      // What a device keeps of its spaces, and its way to the relay, before it is in any.
      voice.testApp = AppState();
      voice.testRoute = _Route(_Hub(), me.id);
      circles.signerOverride = KeysSigner(me);
    });
    tearDown(() async {
      circles.signerOverride = null;
      await circles.clear();
      await _turns();
      voice.clearHangouts();
      voice.clearRead();
      voice.testRoute = null;
      voice.testApp = null;
    });

    var made = 0;

    /// A circle of [spaces] spaces.
    Future<Circle> circle(int spaces, {AutomodRules? rules}) async {
      final n = (++made).toRadixString(16).padLeft(2, '0');
      final m = CircleManifest(owner: ownerKey, version: 1, name: 'Circle $n', spaces: [for (var i = 0; i < spaces; i++) CircleSpace(seed: '6$i$n' * 16, name: 'Space $i', kind: SpaceKind.text, order: i)], extra: {if (rules != null) 'am': rules.toJson()});
      return Circle(seed: '7a$n' * 16, owner: ownerKey, manifest: await m.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b)));
    }

    test('left, none of them is held or listened to any more', () async {
      final here = await circles.join(await circle(1)), left = await circles.join(await circle(5));
      await _turns();
      final rooms = [for (final c in left.channels) voice.heldHangout(c)!];
      expect(rooms.where((r) => r.opened), hasLength(5));
      await circles.leave(left);
      await _turns();
      expect(rooms.where((r) => r.opened), isEmpty, reason: 'none is listened to any more');
      expect(left.channels.where((c) => voice.heldHangout(c) != null), isEmpty);
      expect(voice.heldHangout(here.channels.single)!.opened, isTrue);
    });

    test('joined again, their chats are there as they were left', () async {
      final c = await circle(2);
      await circles.join(c);
      await _turns();
      expect(await voice.heldHangout(c.channels.first)!.send('Before I go'), isTrue);
      await circles.leave(c);
      await _turns();
      expect(voice.lastMessage(c.channels.first)?.text, 'Before I go', reason: 'kept with the device');
      await circles.join(c);
      await _turns();
      final room = voice.heldHangout(c.channels.first)!;
      expect(room.opened, isTrue);
      expect([for (final m in room.messages) m.text], ['Before I go']);
      expect(await room.send('Back again'), isTrue);
      expect(voice.lastMessage(c.channels.first)?.text, 'Back again');
      // And left as soon as joined, or joined as soon as left, the last said is what counts.
      unawaited(circles.leave(c));
      await circles.join(c);
      await _turns();
      expect(voice.heldHangout(c.channels.first)!.opened, isTrue);
      expect([for (final m in voice.heldHangout(c.channels.first)!.messages) m.text], ['Before I go', 'Back again']);
      await circles.join(c);
      unawaited(circles.leave(c));
      await _turns();
      expect(voice.heldHangout(c.channels.first)?.opened ?? false, isFalse);
    });

    test('joined again, what was under way in one as it was left ends in it, and nothing taken away since is back', () async {
      final up = _Uploads(), file = File('${Directory.systemTemp.createTempSync('circles26').path}/notes.txt')..writeAsBytesSync([1, 2, 3]);
      addTearDown(() => file.parent.deleteSync(recursive: true));
      final c = await circle(1), space = c.channels.single;
      await circles.join(c);
      await _turns();
      final room = voice.heldHangout(space)!;
      for (final words in ['One', 'Two']) {
        expect(await room.send(words), isTrue);
      }
      expect(room.sendFiles([(path: file.path, owned: false)], up, text: 'A file'), isNotNull);
      await _turns();
      await circles.leave(c);
      await _turns();
      expect((room.opened, voice.heldHangout(space)), (false, null));
      await circles.join(c);
      await _turns();
      final now = voice.heldHangout(space)!;
      expect(now, same(room), reason: 'two rooms over one store would each write over what the other kept');
      expect(now.outgoing, hasLength(1), reason: 'it is still on its way');
      expect(await now.send('Three'), isTrue);
      now.delete(now.messages.firstWhere((m) => m.text == 'One'));
      await _turns();
      up.done.complete();
      await _turns();
      expect(now.outgoing, isEmpty);
      expect([for (final m in now.messages) m.text], unorderedEquals(['Two', 'Three', 'A file']));
      // As the app finds it when it is started again.
      voice.clearHangouts();
      final again = voice.hangoutFor(space)!;
      await _turns();
      expect([for (final m in again.messages) m.text], unorderedEquals(['Two', 'Three', 'A file']));
    });

    test('a page still open on one keeps it until it is closed', () async {
      final c = await circle(2), space = c.channels.first;
      await circles.join(c);
      await _turns();
      final room = await voice.hold(space);
      await circles.leave(c);
      await _turns();
      expect(voice.heldHangout(space), same(room));
      expect(room!.opened, isTrue);
      await voice.release(space);
      expect(room.opened, isFalse);
      expect(voice.heldHangout(space), isNull);
      // A page opened and closed on a space this device is still in lets go of nothing.
      final d = await circles.join(await circle(1));
      await _turns();
      final kept = await voice.hold(d.channels.single);
      await voice.release(d.channels.single);
      expect(voice.heldHangout(d.channels.single), same(kept));
      expect(kept!.opened, isTrue);
      // Nor does one shown once more after it is closed: a space nobody was let go of stays, as ever.
      final own = VoiceChannel(seed: '6f' * 32, name: 'Mine', kind: SpaceKind.text);
      final shown = await voice.hold(own);
      await voice.release(own);
      expect(shown!.opened, isFalse);
      expect(voice.heldHangout(own), same(shown));
    });

    test('left while a page is open and joined again, it is held as any space is', () async {
      final c = await circle(1), space = c.channels.single;
      await circles.join(c);
      await _turns();
      final room = await voice.hold(space);
      await circles.leave(c);
      await _turns();
      await circles.join(c);
      await _turns();
      await voice.release(space);
      expect(voice.heldHangout(space), same(room));
      expect(room!.opened, isTrue);
    });

    test('a space of two circles is kept until both are left', () async {
      final a = await circle(1);
      final m = CircleManifest(owner: ownerKey, version: 1, name: 'The other', spaces: a.manifest.spaces);
      final b = Circle(seed: '7b' * 32, owner: ownerKey, manifest: await m.signedBy(owner.id, owner.public, (x) async => NetCrypto.sign(owner, x)));
      await circles.join(a);
      await circles.join(b);
      await _turns();
      final space = a.channels.single, room = voice.heldHangout(space);
      expect(room!.opened, isTrue);
      await circles.leave(a);
      await _turns();
      expect(voice.heldHangout(space), same(room));
      expect(room.opened, isTrue);
      await circles.leave(b);
      await _turns();
      expect(room.opened, isFalse);
      expect(voice.heldHangout(space), isNull);
    });

    test('a change of a circle\'s rules reaches each of its spaces, and what they held back is shown', () async {
      // Moderated by nobody here: what is held stays so until the rules let it through.
      circles.signerOverride = KeysSigner(owner);
      final c = await circles.join(await circle(3, rules: const AutomodRules(hold: ['mixtape'])));
      final other = await circles.join(await circle(1, rules: const AutomodRules(hold: ['mixtape'])));
      await _turns();
      final rooms = [for (final x in [...c.channels, ...other.channels]) voice.heldHangout(x)!];
      for (final (i, r) in rooms.indexed) {
        final hub = (r.route as _Route).hub, them = _Route(hub, _keys(70 + i).id);
        await them.join(r.channel.chatRoom, r.channel.chatToken);
        them.send(r.channel.chatRoom, NetCrypto.seal(r.channel.key, utf8.encode(jsonEncode({'t': 'msg', ...HangoutMessage(id: 'held-$i', from: them.me, name: 'Them', text: 'My new mixtape', at: 1000 + i).toStored()}))));
      }
      await _turns();
      expect([for (final r in rooms) r.messages.length], [0, 0, 0, 0]);
      expect([for (final r in rooms) r.heldMessages.length], [1, 1, 1, 1]);
      expect(await circles.setAutomod(c, const AutomodRules(names: false)), isTrue);
      await _turns();
      expect([for (final r in rooms) r.messages.length], [1, 1, 1, 0], reason: 'the other circle\'s rules are as they were');
      expect([for (final r in rooms) r.heldMessages.length], [0, 0, 0, 1]);
    });
  });
}
