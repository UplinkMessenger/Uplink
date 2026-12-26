// A loaded machine takes its time over a whole window and an answer of a megabyte.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/agents/agent.dart' show AgentRevocation;
import 'package:ghost_messaging/agents/agents.dart' show AgentsManager;
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_signed.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/paid_circle.dart';
import 'package:ghost_messaging/files/files_model.dart';
import 'package:ghost_messaging/friends/groups.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutChat;
import 'package:ghost_messaging/ui/spaces/open_space_view.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show AppHangoutStore, Voice;
import 'package:ghost_messaging/files/chat_uploads.dart' show ChatUploads, OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/open_space.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_moderation.dart';
import 'package:ghost_messaging/voice/space_seals.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/voice/web_roster.dart';
import 'package:ghost_messaging/wallet/chains.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

import '../support/list_harness.dart';
import '../support/open_space_fakes.dart';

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
/// devices, where [one].
class _Hub {
  _Hub({this.one = true, this.counted = false});
  final bool one;
  final Map<String, List<_Route>> rooms = {};

  /// Where [counted]: everything said, in order, by whom, to whom alone (null: to everyone in the room), and in which
  /// turn of the event loop.
  final bool counted;
  final List<({String from, String? to, Uint8List bytes, int turn})> said = [];
  int _turn = 0;
  bool _turning = false;

  void _say(String room, _Route by, String? to, Uint8List bytes) {
    if (counted) {
      if (!_turning) {
        _turning = true;
        Timer.run(() {
          _turn++;
          _turning = false;
        });
      }
      said.add((from: by.me, to: to, bytes: bytes, turn: _turn));
    }
    for (final o in [...?rooms[room]]) {
      if (o == by || (to != null && o.me != to)) continue;
      if (counted) o.got.add(bytes);
      scheduleMicrotask(() => o._packets.add((room: room, from: by.me, bytes: bytes)));
    }
  }
}

class _Route implements VoiceRoute, OneRoute {
  _Route(this.hub, this.me);
  final _Hub hub;
  @override
  final String me;

  /// What came to this device, where the hub counts.
  final List<Uint8List> got = [];
  final _events = StreamController<RoomEvent>.broadcast(sync: true);
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast(sync: true);

  @override
  bool get takesOne => hub.one;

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

  /// The way to the relay lost, and found again with [members] in the room.
  void drop(String room) => _events.add(RoomEvent(room, closed: true));
  void back(String room, List<String> members) => _events.add(RoomEvent(room, members: members));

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
  _answers();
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
    CirclePay terms({NetKeys? by, int price = 2, bool signed = true}) {
      final t = CirclePay(owner: wallet.account.address, tag: '0x${'5a' * 32}', chain: OwnChain.chain.id, contract: OwnChain.circlePass!, price: unit * BigInt.from(price), periodDays: 30, postPrice: BigInt.zero);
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
      circles.join(circle);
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
      expect(room.reactionsOn(shown).single.count, 1);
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
      final circle = circles.join(await paid(terms()));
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
        circles.mayHaveKey(circle.seed, id);
      }
      // Asked of the chain, which says yes.
      await _turns();
      final keyed = await checked(() {
        for (final id in people.keys) {
          expect(circles.mayHaveKey(circle.seed, id), isTrue);
        }
      });
      _perf('circles21', 'signature checks as a paid circle\'s new key is handed to 225 members', keyed, 'checks');
      expect(keyed, 0);
      // Someone put out is given none, whatever they paid.
      expect(circles.paidMay(circle.manifest, owner.id), isTrue);
    });

    test('whose terms they are, and whether this build pays through them, come out as they did', () async {
      final contract = OwnChain.circlePass;
      addTearDown(() => OwnChain.circlePass = contract);
      final good = terms();
      final m = manifest(good.toJson());
      expect(m.pay, good);
      expect(m.payClaimed, good);
      expect(m.payBroken, isFalse);

      // Where this build has no contract, or another one, they are terms nobody can pay; and theirs again after.
      OwnChain.circlePass = null;
      expect(m.pay, isNull);
      expect(m.payBroken, isTrue);
      expect(m.payClaimed, good);
      OwnChain.circlePass = '0x${'11' * 20}';
      expect(m.pay, isNull);
      expect(m.payBroken, isTrue);
      OwnChain.circlePass = contract;
      expect(m.pay, good);
      expect(m.payBroken, isFalse);

      // An admin's signature, none, and the owner's over other terms: none of them the owner's word.
      final others = {'an admin signed': terms(by: admin), 'nobody signed': terms(signed: false), 'the owner signed another price of': terms(price: 9).signedWith(good.sig!)};
      for (final o in others.entries) {
        final b = manifest(o.value.toJson());
        expect(b.pay, isNull, reason: 'terms ${o.key}');
        expect(b.payClaimed, o.value, reason: 'terms ${o.key}');
        expect(b.payBroken, isTrue, reason: 'terms ${o.key}');
        // Paid with no way to pay: only who reads it free does.
        expect(circles.paidMay(b, owner.id), isTrue);
        expect(circles.paidMay(b, member.id), isFalse);
      }
      expect(manifest(good.toJson()).pay, good, reason: 'and a wrong one asked between spoils nothing for the right one');

      // Not terms at all, and none.
      expect(manifest('free').payClaimed, isNull);
      expect(manifest('free').pay, isNull);
      expect(manifest('free').payBroken, isTrue);
      expect(manifest(null).pay, isNull);
      expect(manifest(null).payClaimed, isNull);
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
      final space = circles.join(Circle(seed: 'e6' * 32, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', spaces: [CircleSpace(seed: 'e5' * 32, name: 'Plaza', kind: SpaceKind.open)]))).channels.first;
      final f = await scene(tester, others: 2, space: space);
      var may = true;
      f.room.mayPost = (_) => may;
      final box = find.byKey(const ValueKey('open-say'));
      expect(box, findsOneWidget);

      /// The circle's roles say otherwise, everyone on the floor standing where they stood.
      Future<void> says(bool on) async {
        may = on;
        // Any change of any circle is told to whoever listens to them.
        circles.join(Circle(seed: (on ? 'e7' : 'e8') * 32, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Another')));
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
      final circle = circles.join(Circle(seed: 'e9' * 32, owner: ownerKey, manifest: await list.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b))));
      final f = await scene(tester, others: 2, space: circle.channels.single);
      circles.wirePaidPosts(f.room);
      final box = find.byKey(const ValueKey('open-say'));

      /// [what] done, the others standing where they stood and saying so once more ([OpenSpace.beatEvery]).
      Future<void> after(void Function() what) async {
        what();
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

// --- circles23 -------------------------------------------------------------------------------------------------------

/// The words an answer to someone coming in (`sync?`) is said in.
const _answerWords = {'hist', 'votes', 'reacts', 'dels', 'agrevs', 'roster', 'about', 'pin', 'automod', 'amoks'};

/// A circle's keys where the newest is not here yet: nothing is sealed until [come].
class _Locked extends Fake implements CircleKeys {
  bool locked = true;
  final _taken = StreamController<String>.broadcast(sync: true);
  void come(String circle) {
    locked = false;
    _taken.add(circle);
  }

  @override
  Stream<String> get taken => _taken.stream;
  @override
  bool lacking(String seed) => locked;
  @override
  void missing(String seed) {}
  @override
  void noteSaid(String seed) {}
  @override
  Uint8List? seal(String seed, List<int> base, String purpose, List<int> clear) => locked ? null : NetCrypto.seal(Uint8List.fromList(base), clear);
  @override
  ({Uint8List? clear, bool unknown, bool stale}) open(String seed, List<int> base, String purpose, List<int> bytes) => (clear: NetCrypto.open(Uint8List.fromList(base), Uint8List.fromList(bytes)), unknown: false, stale: false);
}

void _answers() {
  group('circles23: what someone who comes into a space lacks', () {
    final owner = _keys(31), me = _keys(32), ann = _keys(33), ben = _keys(34);
    final ownerKey = NetCrypto.hex(owner.public);
    const start = 1700000000000;
    late AgentsManager priorAgents;

    setUp(() {
      priorAgents = AgentsManager.instance;
      AgentsManager.instance = AgentsManager.forTest();
    });
    tearDown(() {
      AgentsManager.instance = priorAgents;
      SpaceSeals.checker = core.verifyAll;
    });

    /// A seal of [by]'s as long as a real one: whoever hands a message on doesn't check it again.
    String seal(NetKeys by, int n) => SpaceSeals.pack(by.public, Uint8List(64)..buffer.asByteData().setUint32(0, n));
    String idOf(int i) => i.toRadixString(16).padLeft(12, '0').padRight(16, 'e');
    String goneId(int i) => 'f${i.toRadixString(16).padLeft(11, '0')}dead';
    String mark(String id) => id.substring(0, 12);

    /// The [i]th message of a space's sixty: signed and not, edited and not, this person's and others', one in ten a
    /// poll and one in ten in a thread. Of those this person didn't write, only what is signed whole is handed on.
    HangoutMessage message(int i) {
      final text = 'Message $i. ${'Words said in this space. ' * 50}'.trim(), at = start + i * 60000, words = SpaceSeals.packHash(List.filled(32, 5));
      HangoutMessage by(NetKeys who, String name, {bool signed = true, int? edited, bool editSigned = false, PollSpec? poll, SpaceReply? reply, String? thread}) => HangoutMessage(
            id: idOf(i),
            from: who.id,
            name: name,
            text: poll == null ? text : 'Question $i?',
            at: at,
            poll: poll,
            reply: reply,
            thread: thread,
            edited: edited,
            seal: signed ? seal(who, i) : null,
            sealedWords: signed && edited != null ? words : null,
            editSeal: editSigned ? seal(who, 1000 + i) : null,
          );
      return switch (i % 10) {
        0 => by(ann, 'Ann'),
        1 => by(ben, 'Ben', reply: SpaceReply(id: idOf(i - 1), from: ann.id, name: 'Ann', text: 'Message ${i - 1}')),
        2 => by(me, 'Matt'),
        3 => by(me, 'Matt', signed: false),
        4 => by(ann, 'Ann', signed: false),
        5 => by(ben, 'Ben', edited: at + 5, editSigned: true),
        6 => by(ann, 'Ann', edited: at + 6),
        7 => by(me, 'Matt', edited: at + 7),
        8 => by(ann, 'Ann', poll: const PollSpec(options: ['Yes', 'No'])),
        _ => by(ben, 'Ben', thread: idOf(i - 9)),
      };
    }

    /// [c] as a device keeps it that has been in it for long: sixty messages, votes and reactions signed and not, what
    /// was taken away, who runs it, its description, its pin, its automod's rules and what a moderator let through.
    /// [busy]: 250 voters in one poll and ten people's reactions on forty messages, more than goes in one packet; else
    /// a few of each.
    Future<MemoryHangoutStore> kept(VoiceChannel c, {bool busy = true}) async {
      final s = MemoryHangoutStore(), room = c.chatRoom, o = KeysSigner(owner);
      Future<Uint8List> sign(List<int> b) async => NetCrypto.sign(owner, b);
      final all = [for (var i = 0; i < 60; i++) message(i)];
      s.keepMessages(room, all);
      final voters = busy ? 250 : 3, polls = [for (final m in all) if (m.poll != null) m.id];
      s.keepVotes(room, jsonEncode({
        for (final p in polls) p: {me.id: [[0], start], ben.id: [[1], start + 1], ann.id: [[1], start + 2]},
        polls.first: {me.id: [[1], start], for (var v = 0; v < voters; v++) 'v$v'.padRight(32, 'a'): [[v % 2], start + v]},
      }));
      s.keepVotes('$room:vs', jsonEncode({
        for (final (i, p) in polls.indexed) p: {ann.id: seal(ann, 2000 + i)},
        polls.first: {for (var v = 0; v < voters; v++) 'v$v'.padRight(32, 'a'): seal(ann, 3000 + v)},
      }));
      final reacted = [for (var i = 0; i < 60; i += busy ? 1 : 15) if (i % 3 != 2) idOf(i)], reactors = busy ? 10 : 2;
      s.keepVotes('$room:r', jsonEncode({
        for (final m in reacted) m: {me.id: {'👍': [1, start]}, ben.id: {'🎉': [1, start]}, for (var r = 0; r < reactors; r++) 'r$r'.padRight(32, 'b'): {'👍': [1, start + r], '❤️': [0, start + r]}},
      }));
      s.keepVotes('$room:rs', jsonEncode({
        for (final (i, m) in reacted.indexed) m: {for (var r = 0; r < reactors; r++) 'r$r'.padRight(32, 'b'): {'👍': seal(ann, 4000 + i * 20 + r), '❤️': seal(ann, 9000 + i * 20 + r)}},
      }));
      // 250 of them signed: more than one packet's worth. One is not, and is told to nobody.
      s.keepVotes('$room:d', jsonEncode([for (var i = 0; i < 260; i++) {'id': goneId(i), 'by': ann.id, if (i != 7) 'sl': seal(ann, 20000 + i), 'of': ann.id}]));
      if (c.web != null) {
        // The circle's alone: what was said in a thread, and every fifth of the rest. Shown to be a member's: Ben's.
        s.keepVotes('$room:i', jsonEncode([for (final m in all) if (m.thread != null || int.parse(mark(m.id), radix: 16) % 5 == 2) m.id, goneId(3)]));
        s.keepVotes('$room:p', jsonEncode([for (final m in all) if (m.from == ben.id) m.id]));
        final web = await WebRoster.byOwner(o, owner: ownerKey, room: room, held: null, admins: {ann.id}, moderators: {ben.id}, removed: {_keys(39).id}, roles: Role.defaultsFor(SpaceKind.text));
        s.keepVotes('$room:w', jsonEncode({'r': web.json, 'at': start}));
      }
      final roster = await Roster.first(ownerKey, kind: SpaceKind.text).next(assigned: {ann.id: Role.moderator}, banned: {'zz-banned'}).signedBy(owner.id, owner.public, sign);
      s.keepRoster(room, roster);
      s.keepAbout(room, jsonEncode((await SpaceAbout.sign(room, 'What this space is for.', 2, owner.id, owner.public, sign)).toJson()));
      s.keepPin(room, jsonEncode((await SpacePin.sign(room, idOf(0), 4, owner.id, owner.public, sign)).toJson()));
      s.keepAutomod(room, 'r', jsonEncode((await SpaceAutomod.sign(room, const AutomodRules(level: AutomodLevel.relaxed, block: ['mixtape']), 1, owner.id, owner.public, sign, epoch: 5, epochSig: NetCrypto.hex(await sign(SpaceAutomod.epochMessage(ownerKey, room, 5))))).toJson()));
      s.keepAutomod(room, 'a', jsonEncode([for (final i in [0, 2, 5]) (await AutomodApproval.sign(room, idOf(i), 0, automodTextOf(all[i]), owner.id, owner.public, sign)).toJson()]));
      return s;
    }

    /// Of someone who has nothing of the space but what was taken away from it since.
    Map<String, Object> lacksAll() => {'t': 'sync?', 'since': 0, 'from': 0, 'have': [for (var i = 0; i < 250; i++) mark(goneId(i))], 'v': 0, 'av': 0, 'pv': 0, 'amv': 0, 'ame': 0};

    /// This person's device in [c]'s chat with what is [kept] of it, [others] in it too, and [asker]'s come in after.
    Future<({_Hub hub, HangoutRoom room, _Route asker, _Route mine})> scene(VoiceChannel c, HangoutStore store, {bool one = true, String asker = 'zz9', List<String> others = const ['zz1', 'zz2'], void Function(HangoutRoom room)? set}) async {
      final hub = _Hub(one: one, counted: true), mine = _Route(hub, me.id);
      final room = HangoutRoom(channel: c, route: mine, name: 'Matt', signer: KeysSigner(me), store: store);
      set?.call(room);
      addTearDown(room.close);
      await room.open();
      for (final id in others) {
        await _Route(hub, id).join(c.chatRoom, c.chatToken);
      }
      final by = _Route(hub, asker);
      await by.join(c.chatRoom, c.chatToken);
      await _turns();
      hub.said.clear();
      return (hub: hub, room: room, asker: by, mine: mine);
    }

    /// Until nothing more is said.
    Future<void> quiet(_Hub hub) async {
      for (var had = -1; had != hub.said.length;) {
        had = hub.said.length;
        await _turns(10);
      }
    }

    /// What was said since [asker] asked (the first thing said), in order: its word, with a * where it is sealed for a
    /// circle alone and not for pages; to whom alone; how many turns after the question; and all of it.
    List<({String word, String? to, int turn, List<int> clear})> said(_Hub hub, VoiceChannel c) {
      final inside = c.circle == null ? null : NetCrypto.hkdf(salt: NetCrypto.unhex(c.circle!), ikm: c.key, info: utf8.encode('ghost-circle web space v1|inside'));
      return [
        for (final s in hub.said.skip(1))
          if (NetCrypto.open(c.key, s.bytes) case final open?)
            (word: '${(jsonDecode(utf8.decode(open)) as Map)['t']}', to: s.to, turn: s.turn - hub.said.first.turn, clear: open)
          else if (NetCrypto.open(inside!, s.bytes) case final open?)
            (word: '${(jsonDecode(utf8.decode(open)) as Map)['t']}*', to: s.to, turn: s.turn - hub.said.first.turn, clear: open),
      ];
    }

    /// [got]'s words, and a mark of all that is in them.
    (String, String) told(List<({String word, String? to, int turn, List<int> clear})> got) => (
          [for (final g in got) g.word].join(' '),
          NetCrypto.hex(NetCrypto.sha256([for (final g in got) ...[...utf8.encode('${g.word} ${g.clear.length}|'), ...g.clear]])).substring(0, 16),
        );

    final ordinary = VoiceChannel(seed: 'd1' * 32, name: 'General', kind: SpaceKind.text, owner: ownerKey);
    final open = VoiceChannel(seed: 'd3' * 32, name: 'Website', kind: SpaceKind.text, owner: ownerKey, circle: 'd4' * 32, web: 1);
    final circled = VoiceChannel(seed: 'd5' * 32, name: 'Lounge', kind: SpaceKind.text, owner: ownerKey, circle: 'd6' * 32);

    /// The answer in each case, as it was made before it went to the one who asked alone and a lot a turn: word for
    /// word the same after.
    const answers = <String, (String, String)>{
      'nothing held': ('hist hist votes votes reacts reacts reacts reacts dels dels agrevs roster about pin automod amoks', 'd4359b3937ae78bc'),
      'little lacked': ('hist votes reacts dels pin amoks', '0696b2f64d0d5c46'),
      'a reader is first': ('hist hist votes reacts dels dels roster about pin automod amoks', 'd10adecdbfce02ca'),
      'another answers': ('roster about pin automod', 'b9b68552858128d3'),
      'a page with nothing': ('roster hist votes votes reacts reacts reacts automod amoks', 'c9922493b5a9b26c'),
      'a page with the newest list': ('hist votes votes reacts reacts reacts dels automod amoks', 'a142333a134435db'),
      'one of the circle': ('hist* hist* votes* votes* reacts* reacts* reacts* reacts* dels* dels* roster about* pin* automod amoks*', 'bc1bd1371a4881aa'),
      'the second device': ('hist hist votes reacts dels dels roster about pin automod amoks', '289df69b53217114'),
      'the key came': ('hist hist votes votes reacts reacts reacts reacts dels dels roster about pin automod amoks', 'a36502c2dd1e5b35'),
    };

    /// And who it goes to: [to] alone, or everyone in the room where the relay can't do that (null). What little there
    /// is goes in the turn they ask, and of more a packet a turn after the first, unless it is all to go [atOnce].
    void same(String what, List<({String word, String? to, int turn, List<int> clear})> got, {String? to = 'zz9', bool atOnce = false}) {
      expect(told(got), answers[what], reason: what);
      expect([for (final g in got) g.to], everyElement(to), reason: what);
      if (atOnce) return;
      final first = [for (final g in got) if (g.turn == 0) g.clear.length];
      expect(first.take(first.length - 1).fold(0, (a, b) => a + b), lessThan(16 * 1024), reason: what);
      final later = [for (final g in got) if (g.turn > 0) g.turn];
      expect(later.toSet(), hasLength(later.length), reason: what);
    }

    Future<void> revoked() async {
      for (final by in [owner, ben]) {
        expect(AgentsManager.instance.hearRevocation(await AgentRevocation.sign(signer: KeysSigner(by), agentId: 'ab' * 16, at: 5)), isTrue);
      }
    }

    for (final one in [true, false]) {
      test('one who has nothing of it is handed all there is${one ? '' : ', at a relay that hands nothing to one alone'}', () async {
        await revoked();
        final f = await scene(ordinary, await kept(ordinary), one: one);
        f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
        await quiet(f.hub);
        same('nothing held', said(f.hub, ordinary), to: one ? 'zz9' : null);
      });
    }

    test('two who come in together are each handed all of it, a packet at a time between them', () async {
      await revoked();
      final f = await scene(ordinary, await kept(ordinary));
      final other = _Route(f.hub, 'zz8');
      await other.join(ordinary.chatRoom, ordinary.chatToken);
      await _turns();
      f.hub.said.clear();
      f.asker.got.clear();
      other.got.clear();
      for (final by in [f.asker, other]) {
        by.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
      }
      await quiet(f.hub);
      final got = [for (final g in said(f.hub, ordinary)) if (g.to != null) g];
      same('nothing held', [for (final g in got) if (g.to == 'zz9') g]);
      same('nothing held', [for (final g in got) if (g.to == 'zz8') (word: g.word, to: 'zz9', turn: g.turn, clear: utf8.encode(utf8.decode(g.clear).replaceFirst('"to":"zz8"', '"to":"zz9"')))]);
      final later = [for (final g in got) if (g.turn > 0) g.turn];
      expect(later.toSet(), hasLength(later.length));
      for (final by in [f.asker, other]) {
        final heard = [for (final b in by.got) (jsonDecode(utf8.decode(NetCrypto.open(ordinary.key, b)!)) as Map)['to']];
        expect(heard.whereType<String>(), everyElement(by.me), reason: 'neither is handed what the other is told');
      }
    });

    test('an answer begun is said to its end as the room is closed', () async {
      await revoked();
      final f = await scene(ordinary, await kept(ordinary));
      f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
      await _turns(1);
      expect(said(f.hub, ordinary), hasLength(1));
      await f.room.close();
      same('nothing held', said(f.hub, ordinary), atOnce: true);
      final all = f.hub.said.length;
      await quiet(f.hub);
      expect(f.hub.said, hasLength(all));
    });

    test('in a browser\'s page that nobody is looking at, all of an answer goes in the turn they ask', () async {
      await revoked();
      AppSeen.follow();
      addTearDown(() {
        HangoutRoom.pageForTest = null;
        AppSeen.set(true);
      });
      final f = await scene(ordinary, await kept(ordinary));
      Future<List<({String word, String? to, int turn, List<int> clear})>> answer({void Function()? begun}) async {
        f.hub.said.clear();
        f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
        if (begun != null) {
          await _turns(1);
          begun();
        }
        await quiet(f.hub);
        return said(f.hub, ordinary);
      }

      // The app put away has its turns as ever.
      AppSeen.set(false);
      same('nothing held', await answer());
      // A page is given one a second then, and after some minutes one a minute.
      HangoutRoom.pageForTest = true;
      final away = await answer();
      same('nothing held', away, atOnce: true);
      expect([for (final g in away) g.turn], everyElement(0));
      // One that is looked at says a packet a turn; put behind another halfway, the rest at the next turn it is given.
      AppSeen.set(true);
      same('nothing held', await answer());
      final halfway = await answer(begun: () => AppSeen.set(false));
      same('nothing held', halfway, atOnce: true);
      expect({for (final g in halfway) g.turn}, hasLength(2));
    });

    for (final (what, space) in [('this device falls out of the room', ordinary), ('they are banned', ordinary), ('they are put out of the circle', ordinary), ('the space is closed to websites, to a page', open)]) {
      test('no more of an answer is said once $what', () async {
        var out = false;
        final f = await scene(space, await kept(space), set: (r) => r.shut = (id) => out && id == 'zz9');
        final banned = await f.room.roster.next(banned: {...f.room.roster.banned, 'zz9'}).signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
        final by = _Route(f.hub, 'zz3');
        await by.join(space.chatRoom, space.chatToken);
        await _turns();
        f.hub.said.clear();
        List<String> heard() => [for (final g in said(f.hub, space)) if (g.to == 'zz9') g.word];
        f.asker.send(space.chatRoom, NetCrypto.seal(space.key, utf8.encode(jsonEncode(space == open ? {'t': 'sync?', 'since': 0, 'e': 0, 'v': 0} : lacksAll()))));
        await _turns(1);
        final begun = heard();
        expect(begun, space == open ? ['roster', 'hist'] : ['hist'], reason: 'and there is more to say');
        switch (what) {
          case 'this device falls out of the room':
            f.mine.drop(space.chatRoom);
          case 'they are banned':
            by.send(space.chatRoom, NetCrypto.seal(space.key, utf8.encode(jsonEncode({'t': 'roster', 'r': banned.toJson()}))));
          case 'they are put out of the circle':
            out = true;
          default:
            f.room.updateChannel(VoiceChannel(seed: space.seed, name: space.name, kind: space.kind, owner: space.owner, circle: space.circle, web: 0));
        }
        await quiet(f.hub);
        if (what == 'they are banned') expect(f.room.roster.banned, contains('zz9'));
        // What was on its way as the ban was is all there is.
        expect(heard().length - begun.length, lessThanOrEqualTo(what == 'they are banned' ? 1 : 0));
        // Back in the room, it is for them to ask again.
        final before = heard().length;
        if (what == 'this device falls out of the room') f.mine.back(space.chatRoom, ['zz9']);
        await quiet(f.hub);
        expect(heard(), hasLength(before));
      });
    }

    test('what is taken away while an answer is said is not handed on after', () async {
      final f = await scene(ordinary, await kept(ordinary));
      f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
      await _turns(1);
      List<String> handed() => [
            for (final g in said(f.hub, ordinary))
              if (g.word == 'hist') for (final x in (jsonDecode(utf8.decode(g.clear)) as Map)['m'] as List) '${(x as Map)['id']}',
          ];
      final first = handed(), all = [for (var i = 0; i < 60; i++) if (i % 10 != 4 && i % 10 != 6) idOf(i)];
      expect(first.length, lessThan(all.length));
      // This person's own, in what is still to come.
      expect(first, isNot(contains(idOf(52))));
      f.room.delete(f.room.messages.firstWhere((m) => m.id == idOf(52)));
      await quiet(f.hub);
      expect(handed(), [for (final id in all) if (id != idOf(52)) id]);
      expect([for (final g in said(f.hub, ordinary)) if (g.word == 'del') (jsonDecode(utf8.decode(g.clear)) as Map)['id']], [idOf(52)], reason: 'and they hear it said, as everyone does');
    });

    for (final (what, space) in [('the circle\'s', open), ('any other', ordinary)]) {
      test('what is changed while a page in $what space is answered is there in the words it has now', () async {
        // Of a hundred messages: more than one packet's worth for a page too.
        final store = await kept(space);
        store.keepMessages(space.chatRoom, [for (var i = 0; i < 100; i++) message(i)]);
        final f = await scene(space, store);
        f.asker.send(space.chatRoom, NetCrypto.seal(space.key, utf8.encode(jsonEncode({'t': 'sync?', 'since': 0, 'e': 0, 'v': 0}))));
        await _turns(1);
        // As the page reads it (uplink-sdk, js/src/chat.ts): of what is handed on, the answerer's own, the first it gets of
        // each; and a change to one it hasn't got yet is passed over.
        Map<String, (Object?, Object?)> page() {
          final held = <String, (Object?, Object?)>{};
          for (final g in said(f.hub, space)) {
            final p = jsonDecode(utf8.decode(g.clear)) as Map;
            if (g.word == 'hist') {
              for (final x in (p['m'] as List).cast<Map<dynamic, dynamic>>()) {
                if (x['f'] == me.id) held.putIfAbsent('${x['id']}', () => (x['x'], x['ed']));
              }
            } else if (g.word == 'edit' && held.containsKey(p['id'])) {
              held['${p['id']}'] = (p['x'], p['ed']);
            }
          }
          return held;
        }

        // Signed, not signed, and changed before.
        const mine = [92, 93, 97];
        expect(page(), isNotEmpty);
        for (final i in mine) {
          expect(page().keys, isNot(contains(idOf(i))), reason: 'still to come');
          expect(f.room.edit(f.room.messages.firstWhere((m) => m.id == idOf(i)), 'Other words $i'), isTrue);
        }
        await quiet(f.hub);
        final now = {for (final m in f.room.messages) m.id: m}, got = page();
        for (final i in mine) {
          expect(got[idOf(i)], ('Other words $i', now[idOf(i)]!.edited));
        }
        // (Those that are the circle's alone are told to no page.)
        expect(got.keys, unorderedEquals([for (var i = 0; i < 100; i++) if (const {2, 3, 7}.contains(i % 10) && (space == ordinary || i >= 60 || i % 5 != 2)) idOf(i)]));
      });
    }

    test('a vote or a reaction changed while an answer is said is still handed on whole, with the seal on it', () async {
      await revoked();
      final f = await scene(ordinary, await kept(ordinary));
      // Two whose words are in what is said last of each.
      final voter = _Route(f.hub, 'v249'.padRight(32, 'a')), reactor = _Route(f.hub, 'r9'.padRight(32, 'b'));
      for (final by in [voter, reactor]) {
        await by.join(ordinary.chatRoom, ordinary.chatToken);
      }
      await _turns();
      f.hub.said.clear();
      f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
      List<({String word, String? to, int turn, List<int> clear})> answer() => [for (final g in said(f.hub, ordinary)) if (g.to == 'zz9') g];
      Future<void> since(String word, _Route by, Map<String, Object> what) async {
        while (!answer().any((g) => g.word == word)) {
          await _turns(1);
        }
        by.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(what))));
      }

      await since('votes', voter, {'t': 'vote', 'p': idOf(8), 'c': [0], 'at': start + 9000000});
      await since('reacts', reactor, {'t': 'react', 'id': idOf(58), 'e': '👍', 'on': false, 'at': start + 9000000});
      expect(answer().map((g) => g.word), isNot(contains('dels')), reason: 'and there is more to say');
      await quiet(f.hub);
      bool held(int at) => f.room.reactions.holds(idOf(58), reactor.me, '👍', at, sealed: false);
      expect([held(start + 9000000), held(start + 9000001)], [true, false], reason: 'the word said last is held');
      same('nothing held', answer());
    });

    test('one who lacks little is handed it at once, and what they have not taken away since', () async {
      final f = await scene(ordinary, await kept(ordinary, busy: false));
      f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode({...lacksAll(), 'since': start + 57 * 60000, 'have': [for (var i = 0; i < 58; i++) mark(idOf(i)), mark(goneId(4)), mark(goneId(7))], 'v': 1, 'av': 2, 'pv': 3, 'ame': 5, 'amv': 1}))));
      await quiet(f.hub);
      final got = said(f.hub, ordinary);
      same('little lacked', got);
      expect([for (final g in got) g.turn], everyElement(0), reason: 'in the turn they asked');
      expect([for (final g in got) g.to], everyElement('zz9'));
    });

    test('where only some may post, whoever may answers, and a reader before them keeps nobody from it', () async {
      final f = await scene(ordinary, await kept(ordinary, busy: false), others: ['0' * 32, 'zz1'], set: (r) => r.mayPost = (id) => id == me.id || id == 'zz1');
      f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
      await quiet(f.hub);
      same('a reader is first', said(f.hub, ordinary));
    });

    test('where another answers, this device says only who runs the space and its automod\'s rules', () async {
      final f = await scene(ordinary, await kept(ordinary, busy: false), others: ['0' * 32, 'zz1']);
      f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
      await quiet(f.hub);
      same('another answers', said(f.hub, ordinary));
    });

    test('someone banned, or put out of the circle, is answered nothing', () async {
      for (final (asker, shut) in [('zz-banned', false), ('zz9', true)]) {
        final f = await scene(ordinary, await kept(ordinary, busy: false), asker: asker, set: (r) => r.shut = (id) => shut && id == asker);
        f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
        await quiet(f.hub);
        expect(said(f.hub, ordinary), isEmpty, reason: asker);
        await f.room.close();
      }
    });

    test('a website\'s page is handed what pages may read, and one of the circle all of it', () async {
      final inside = NetCrypto.hkdf(salt: NetCrypto.unhex(open.circle!), ikm: open.key, info: utf8.encode('ghost-circle web space v1|inside'));
      for (final (what, key, ask) in [
        ('a page with nothing', open.key, {'t': 'sync?', 'since': 0, 'e': 0, 'v': 0}),
        ('a page with the newest list', open.key, {'t': 'sync?', 'since': start + 50 * 60000, 'e': 1, 'v': 1, 'have': [for (var i = 50; i < 55; i++) mark(idOf(i)), mark(goneId(3)), mark(goneId(4))], 'from': start + 50 * 60000}),
        ('one of the circle', inside, lacksAll()),
      ]) {
        final f = await scene(open, await kept(open));
        f.asker.send(open.chatRoom, NetCrypto.seal(key, utf8.encode(jsonEncode(ask))));
        await quiet(f.hub);
        same(what, said(f.hub, open));
        await f.room.close();
      }
    });

    test('this person\'s second device is answered as anyone is', () async {
      final f = await scene(ordinary, await kept(ordinary, busy: false), asker: me.id);
      f.asker.send(ordinary.chatRoom, NetCrypto.seal(ordinary.key, utf8.encode(jsonEncode(lacksAll()))));
      await quiet(f.hub);
      same('the second device', said(f.hub, ordinary), to: me.id);
    });

    test('where the circle\'s new key isn\'t here yet, the answer waits for it', () async {
      final keys = _Locked();
      final f = await scene(circled, await kept(circled), set: (r) => r.circleKeys = keys);
      f.asker.send(circled.chatRoom, NetCrypto.seal(circled.key, utf8.encode(jsonEncode(lacksAll()))));
      await _turns();
      expect(said(f.hub, circled), isEmpty);
      expect(f.room.waitingForKey, isTrue);
      keys.come(circled.circle!);
      await quiet(f.hub);
      // Who this is, asked and said as the room was joined, waited too. What waited is said to everyone, as ever.
      same('the key came', [for (final g in said(f.hub, circled)) if (_answerWords.contains(g.word)) g], to: null, atOnce: true);
    });

    for (final one in [true, false]) {
      test('someone new comes into a space five are in, of 400 messages with four signed reactions each${one ? '' : ', at a relay that hands nothing to one alone'}', () async {
        SpaceSeals.forget();
        SpaceSeals.checker = (jobs) async {
          await Future<void>.delayed(Duration.zero);
          return List.filled(jobs.length, true);
        };
        final hub = _Hub(one: one, counted: true), c = VoiceChannel(seed: 'd7' * 32, name: 'General', kind: SpaceKind.text);
        final people = [for (var i = 0; i < 5; i++) _keys(40 + i)];
        final messages = [
          for (var i = 0; i < 400; i++)
            HangoutMessage(id: idOf(i), from: people[i % 5].id, name: 'Person ${i % 5}', text: 'Message $i of a conversation that went on for quite a while, as these ones will.', at: start + i * 60000, seal: seal(people[i % 5], i)),
        ];
        HangoutRoom device(NetKeys who, String name, HangoutStore store) {
          final r = HangoutRoom(channel: c, route: _Route(hub, who.id), name: name, signer: KeysSigner(who), store: store);
          addTearDown(r.close);
          return r;
        }

        final here = [
          for (final (n, p) in people.indexed)
            device(p, 'Person $n', MemoryHangoutStore()
              ..keepMessages(c.chatRoom, messages)
              ..keepVotes('${c.chatRoom}:r', jsonEncode({for (final m in messages) m.id: {for (var r = 1; r < 5; r++) people[r].id: {'👍': [1, m.at + r]}}}))
              ..keepVotes('${c.chatRoom}:rs', jsonEncode({for (final (i, m) in messages.indexed) m.id: {for (var r = 1; r < 5; r++) people[r].id: {'👍': seal(people[r], 1000 + i * 4 + r)}}}))),
        ];
        for (final r in here) {
          await r.open();
          await quiet(hub);
        }
        final eve = device(_keys(49), 'Eve', MemoryHangoutStore());
        hub.said.clear();
        for (final r in here) {
          (r.route as _Route).got.clear();
        }
        await eve.open();
        await quiet(hub);

        // The answer's packets, among all that was said as Eve came in.
        final lots = [
          for (final s in hub.said)
            if (s.from != eve.me && _answerWords.contains((jsonDecode(utf8.decode(NetCrypto.open(c.key, s.bytes)!)) as Map)['t'])) s,
        ];
        final asked = hub.said.firstWhere((s) => s.from == eve.me && (jsonDecode(utf8.decode(NetCrypto.open(c.key, s.bytes)!)) as Map)['t'] == 'sync?').turn;
        final own = Set<Uint8List>.identity()..addAll([for (final s in lots) s.bytes]);
        final idle = [for (final r in here) if (r.me != lots.first.from) (r.route as _Route).got.where(own.contains).length];
        final atOnce = [for (final s in lots) if (s.turn == asked) s];
        final where = one ? '' : ' (a relay that hands nothing to one alone)';
        expect({for (final s in lots) s.from}, hasLength(1), reason: 'one of them answers');
        _perf('circles23', 'packets of the answer to someone new in a space of five that go to everyone in it$where', lots.where((s) => s.to == null).length, 'packets');
        _perf('circles23', 'packets of the answer to someone new in a space of five that go to them alone$where', lots.where((s) => s.to == eve.me).length, 'packets');
        _perf('circles23', 'packets of the answer handed to the four others, who open each and drop it$where', idle.fold(0, (a, b) => a + b), 'packets');
        _perf('circles23', 'packets of the answer made, sealed and said in the turn the question is heard$where', atOnce.length, 'packets');
        _perf('circles23', 'kilobytes of the answer sealed in the turn the question is heard$where', atOnce.fold(0, (a, s) => a + s.bytes.length) ~/ 1024, 'KB');
        expect(lots.length, greaterThan(4));
        expect(lots.map((s) => s.to), everyElement(one ? eve.me : null));
        expect(idle.fold(0, (a, b) => a + b), one ? 0 : 4 * lots.length);
        expect(atOnce, hasLength(1), reason: 'the first lot, and the rest a turn each');

        // And they have what they came for: the newest that a device here keeps, with every reaction.
        expect([for (final m in eve.messages) m.id], [for (final m in messages.skip(messages.length - HangoutRoom.keep)) m.id]);
        for (final m in messages) {
          expect(eve.reactionsOn(m).single.count, 4);
        }
      });
    }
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
    SpaceModeration moderation() {
      final parts = <String, String>{};
      return SpaceModeration(room: 'e9' * 16, readPart: (p) => parts[p], writePart: (p, words) => parts[p] = words);
    }

    /// How many names were checked against the words while [during] ran.
    int checked(void Function() during) {
      final before = SpaceModeration.nameChecks;
      during();
      return SpaceModeration.nameChecks - before;
    }

    test('ten people who say a thousand things have their names checked', () {
      final m = moderation();
      final said = [for (var i = 0; i < 1000; i++) HangoutMessage(id: 'm$i', from: 'person-${i % 10}', name: 'Person ${i % 10}', text: 'Message $i', at: i)];
      // The rules as a circle's list has them, read for each message.
      final wire = const AutomodRules(level: AutomodLevel.strict, block: ['mixtape']).toJson();
      void hear(Map<String, Object> rules) {
        for (final x in said) {
          expect(identical(m.fitMessage(x, exempt: false, activeRules: AutomodRules.fromJson(rules), findQuoted: (_) => null), x), isTrue);
        }
      }

      final first = checked(() => hear(wire));
      _perf('circles25', 'names checked against the automod\'s words as 10 people say 1,000 things', first, 'names');
      final more = checked(() => hear(wire));
      _perf('circles25', 'names checked as they say 1,000 more', more, 'names');
      final others = const AutomodRules(level: AutomodLevel.strict, block: ['cassette']).toJson();
      final under = checked(() => hear(others));
      _perf('circles25', 'names checked as they say 1,000 more under other rules', under, 'names');
      expect((first, more, under), (10, 0, 10));
    });

    test('of a crowd\'s names the newest are remembered, and one forgotten is read again as it was', () {
      final m = moderation();
      const rules = AutomodRules(level: AutomodLevel.strict, block: ['mixtape']);
      String shown(int i) => m.shownName('person', i == 0 ? 'Mixtape' : 'Person $i', exempt: false, activeRules: rules);
      const most = SpaceModeration.namesKept;
      expect(checked(() {
        for (var i = 0; i <= most; i++) {
          expect(shown(i), i == 0 ? SpaceModeration.standInName('person') : 'Person $i');
        }
      }), most + 1);
      expect(checked(() => expect(shown(most), 'Person $most')), 0);
      expect(checked(() => expect(shown(0), SpaceModeration.standInName('person'))), 1, reason: 'the oldest went as the last came');
    });

    test('a name is shown or stood in for as the rules in force say, asked once or again', () {
      final vectors = (jsonDecode(File('test/automod_vectors.json').readAsStringSync()) as Map)['names'] as List;
      expect(vectors, hasLength(greaterThan(40)));
      final m = moderation();
      // Twice over, so every name is asked under its own rules, then others', then its own again.
      for (var i = 0; i < 2; i++) {
        for (final v in vectors.cast<Map<String, Object?>>()) {
          final name = v['name']! as String, rules = AutomodRules.fromJson(v['rules']);
          for (var again = 0; again < 2; again++) {
            final shown = m.shownName('abcdefgh', name, exempt: false, activeRules: rules);
            expect(shown, v['ok'] == true ? name : SpaceModeration.standInName('abcdefgh'), reason: '"$name" under ${v['rules']}');
          }
          expect(m.shownName('abcdefgh', name, exempt: true, activeRules: rules), name, reason: 'whoever moderates is shown as they are');
        }
      }
      // The stand-in is each person's own, though they call themselves the same.
      final bad = vectors.cast<Map<String, Object?>>().firstWhere((v) => v['ok'] == false && v['rules'] == null)['name']! as String;
      expect(m.shownName('aaaa1', bad, exempt: false, activeRules: AutomodRules.defaults), SpaceModeration.standInName('aaaa1'));
      expect(m.shownName('bbbb2', bad, exempt: false, activeRules: AutomodRules.defaults), SpaceModeration.standInName('bbbb2'));
      // And in a quote, where what is quoted isn't here to say what they were called.
      final quoting = HangoutMessage(id: 'q', from: 'cccc3', name: 'Cat', text: 'Yes', at: 1, reply: SpaceReply(id: 'gone', from: 'dddd4', name: bad, text: 'A question'));
      for (var again = 0; again < 2; again++) {
        expect(m.fitMessage(quoting, exempt: false, activeRules: AutomodRules.defaults, findQuoted: (_) => null).reply!.name, SpaceModeration.standInName('dddd4'));
      }
    });

    test('a circle\'s rules are its list\'s, and the new ones as soon as they are set', () async {
      final circles = Circles.instance, owner = _keys(51);
      circles.signerOverride = KeysSigner(owner);
      addTearDown(() async {
        circles.signerOverride = null;
        await circles.clear();
      });
      final key = NetCrypto.hex(owner.public);
      const first = AutomodRules(level: AutomodLevel.strict, block: ['mixtape']), second = AutomodRules(level: AutomodLevel.relaxed, hold: ['cassette']);
      final c = circles.join(Circle(seed: '5a' * 32, owner: key, manifest: await CircleManifest(owner: key, version: 1, name: 'Studio', extra: {'am': first.toJson()}).signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b))));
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
    late AppState app;

    setUp(() {
      // What a device keeps of its spaces, and its way to the relay, before it is in any.
      voice.testApp = app = AppState();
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

    /// How often a room's rules were looked at again for each time the circles said that something changed, as one more
    /// circle is joined.
    Future<double> looks() async {
      var told = 0;
      void tell() => told++;
      circles.addListener(tell);
      final other = await circle(0), before = HangoutRoom.rulesLookedAt;
      circles.join(other);
      await _turns();
      circles.removeListener(tell);
      expect(told, greaterThan(0));
      return (HangoutRoom.rulesLookedAt - before) / told;
    }

    test('left, and what of them is still gone through at each change of any circle', () async {
      // Those of the circles that the tests before were in, which were looked at for good: none now.
      final others = await looks();
      final here = circles.join(await circle(1)), left = circles.join(await circle(5));
      await _turns();
      final rooms = [for (final c in left.channels) voice.heldHangout(c)!];
      expect(rooms.where((r) => r.opened), hasLength(5));
      expect(await looks() - others, 6, reason: 'each space\'s rules are looked at once');
      await circles.leave(left);
      await _turns();
      expect(rooms.where((r) => r.opened), isEmpty, reason: 'none is listened to any more');
      final still = left.channels.where((c) => voice.heldHangout(c) != null).length, again = await looks() - others - 1;
      _perf('circles26', 'times a left circle\'s five spaces have their rules looked at again at each change of any circle', again, 'times');
      expect((others, still, again), (0, 0, 0));
      expect(voice.heldHangout(here.channels.single)!.opened, isTrue);
    });

    test('joined again, their chats are there as they were left', () async {
      final c = await circle(2);
      circles.join(c);
      await _turns();
      expect(voice.heldHangout(c.channels.first)!.send('Before I go'), isTrue);
      await circles.leave(c);
      await _turns();
      expect(voice.lastMessage(c.channels.first)?.text, 'Before I go', reason: 'kept with the device');
      circles.join(c);
      await _turns();
      final room = voice.heldHangout(c.channels.first)!;
      expect(room.opened, isTrue);
      expect([for (final m in room.messages) m.text], ['Before I go']);
      expect(room.send('Back again'), isTrue);
      expect(voice.lastMessage(c.channels.first)?.text, 'Back again');
      // And left as soon as joined, or joined as soon as left, the last said is what counts.
      unawaited(circles.leave(c));
      circles.join(c);
      await _turns();
      expect(voice.heldHangout(c.channels.first)!.opened, isTrue);
      expect([for (final m in voice.heldHangout(c.channels.first)!.messages) m.text], ['Before I go', 'Back again']);
      circles.join(c);
      unawaited(circles.leave(c));
      await _turns();
      expect(voice.heldHangout(c.channels.first)?.opened ?? false, isFalse);
    });

    test('joined again, what was under way in one as it was left ends in it, and nothing taken away since is back', () async {
      final up = _Uploads(), file = File('${Directory.systemTemp.createTempSync('circles26').path}/notes.txt')..writeAsBytesSync([1, 2, 3]);
      addTearDown(() => file.parent.deleteSync(recursive: true));
      final c = await circle(1), space = c.channels.single;
      circles.join(c);
      await _turns();
      final room = voice.heldHangout(space)!;
      for (final words in ['One', 'Two']) {
        expect(room.send(words), isTrue);
      }
      expect(room.sendFiles([(path: file.path, owned: false)], up, text: 'A file'), isNotNull);
      await _turns();
      await circles.leave(c);
      await _turns();
      expect((room.opened, voice.heldHangout(space)), (false, null));
      circles.join(c);
      await _turns();
      final now = voice.heldHangout(space)!;
      expect(now, same(room), reason: 'two rooms over one store would each write over what the other kept');
      expect(now.outgoing, hasLength(1), reason: 'it is still on its way');
      expect(now.send('Three'), isTrue);
      now.delete(now.messages.firstWhere((m) => m.text == 'One'));
      await _turns();
      up.done.complete();
      await _turns();
      expect(now.outgoing, isEmpty);
      expect([for (final m in now.messages) m.text], unorderedEquals(['Two', 'Three', 'A file']));
      // As the app finds it when it is started again.
      expect([for (final m in AppHangoutStore(app).messages(space.chatRoom)) m.text], unorderedEquals(['Two', 'Three', 'A file']));
    });

    test('a page still open on one keeps it until it is closed', () async {
      final c = await circle(2), space = c.channels.first;
      circles.join(c);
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
      final d = circles.join(await circle(1));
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
      circles.join(c);
      await _turns();
      final room = await voice.hold(space);
      await circles.leave(c);
      await _turns();
      circles.join(c);
      await _turns();
      await voice.release(space);
      expect(voice.heldHangout(space), same(room));
      expect(room!.opened, isTrue);
    });

    test('a space of two circles is kept until both are left', () async {
      final a = await circle(1);
      final m = CircleManifest(owner: ownerKey, version: 1, name: 'The other', spaces: a.manifest.spaces);
      final b = Circle(seed: '7b' * 32, owner: ownerKey, manifest: await m.signedBy(owner.id, owner.public, (x) async => NetCrypto.sign(owner, x)));
      circles.join(a);
      circles.join(b);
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
      final c = circles.join(await circle(3, rules: const AutomodRules(hold: ['mixtape'])));
      final other = circles.join(await circle(1, rules: const AutomodRules(hold: ['mixtape'])));
      await _turns();
      final rooms = [for (final x in [...c.channels, ...other.channels]) voice.heldHangout(x)!];
      for (final (i, r) in rooms.indexed) {
        final hub = (r.route as _Route).hub, them = _Route(hub, _keys(70 + i).id);
        await them.join(r.channel.chatRoom, r.channel.chatToken);
        them.send(r.channel.chatRoom, NetCrypto.seal(r.channel.key, utf8.encode(jsonEncode({'t': 'msg', ...HangoutMessage(id: 'held-$i', from: them.me, name: 'Them', text: 'My new mixtape', at: 1000 + i).toJson()}))));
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
