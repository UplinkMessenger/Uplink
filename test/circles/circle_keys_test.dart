import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/claude.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import '../support/space_store.dart';
import '../support/circle_devices.dart';
import '../support/circle_records.dart';

/// What is said in a circle's spaces and calls as its key changes (docs/security/forward-secrecy.md), on a stand-in for
/// the relay's rooms, with a listener that keeps hearing what is said after a ban, as a changed app could. The keys
/// themselves are the core's (native/core/src/circles/keys.rs).

class _Hub {
  final Map<String, List<_Route>> rooms = {};
}

class _Route implements VoiceRoute {
  _Route(this.hub, this.me);
  final _Hub hub;
  @override
  final String me;
  final _events = StreamController<RoomEvent>.broadcast();
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast();
  final _looks = StreamController<({String room, List<String> members})>.broadcast();

  /// Everything this route heard, by room: what a listener that never leaves keeps.
  final Map<String, List<Uint8List>> heard = {};

  @override
  Future<List<String>> join(String room, String token) async {
    final r = hub.rooms[room] ??= [];
    final first = !r.any((o) => o.me == me);
    final others = {for (final o in r) if (o.me != me) o.me}.toList();
    if (!r.contains(this)) r.add(this);
    if (first) {
      for (final o in r) {
        if (o.me != me) scheduleMicrotask(() => o._events.add(RoomEvent(room, came: me)));
      }
    }
    return others;
  }

  @override
  void leave(String room) {
    final r = hub.rooms[room];
    if (r == null || !r.remove(this)) return;
    if (r.any((o) => o.me == me)) return;
    for (final o in r) {
      scheduleMicrotask(() => o._events.add(RoomEvent(room, went: me)));
    }
  }

  @override
  void send(String room, Uint8List bytes) {
    for (final o in [...?hub.rooms[room]]) {
      if (!identical(o, this)) {
        scheduleMicrotask(() {
          (o.heard[room] ??= []).add(bytes);
          o._packets.add((room: room, from: me, bytes: bytes));
        });
      }
    }
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => _looks.stream;
}

class _NoMedia implements VoiceMedia {
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {});
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => throw UnimplementedError();
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

Future<void> _until(bool Function() ok, {int seconds = 5}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> _settle([int ms = 60]) => Future<void>.delayed(Duration(milliseconds: ms));

Circle _copy(Circle c) => circleOf(jsonDecode(jsonEncode(c.toJson())))!;

/// The key changed longer ago than what was on its way under the one before is still taken.
DateTime _later() => DateTime.now().add(const Duration(minutes: 2, seconds: 1));

/// Whether [bytes] opens for anyone holding only the seeds (what a banned member keeps): the circle's own key or a
/// space's.
bool _opensWithSeedsOnly(Circle c, Uint8List bytes) {
  if (NetCrypto.open(c.key, bytes) != null) return true;
  for (final s in c.spaces) {
    if (NetCrypto.open(c.channelOf(s).key, bytes) != null) return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  group('in circles', () {
    late _Hub hub;
    late NetKeys owner, maya, sam;
    late Circles mine, hers, his;
    late Circle c;
    final closing = <Future<void> Function()>[];

    setUp(() async {
      hub = _Hub();
      owner = NetKeys.generate();
      maya = NetKeys.generate();
      sam = NetKeys.generate();
      mine = Circles.forTest(signer: KeysSigner(owner), route: _Route(hub, owner.id));
      c = (await mine.make(name: 'Book club'))!;
      // Calls open packets inside Maya's running core. Advance its clock
      // together with the one used to open packets in her text spaces.
      // The core also asks for the time while the fixture is still being constructed.
      CircleKeys? clock;
      hers = Circles.forTest(signer: KeysSigner(maya), route: _Route(hub, maya.id), seat: AppCore(now: () => clock?.clock() ?? DateTime.now()));
      clock = hers.keys;
      his = Circles.forTest(signer: KeysSigner(sam), route: _Route(hub, sam.id));
      await hers.join(_copy(mine.bySeed(c.seed)!));
      await his.join(_copy(mine.bySeed(c.seed)!));
      await _until(() => mine.presentIn(c).length == 2);
      expect(mine.presentIn(c), {maya.id, sam.id});
    });

    tearDown(() async {
      for (final f in closing.reversed) {
        await f();
      }
      closing.clear();
      for (final x in [mine, hers, his]) {
        await x.clear();
      }
    });

    /// A listener in [c]'s rooms under Sam's name that never leaves: what a changed app of his could keep hearing.
    Future<_Route> eavesdropper() async {
      final ear = _Route(hub, sam.id);
      await ear.join(c.room, c.token);
      for (final s in c.spaces) {
        await ear.join(c.channelOf(s).chatRoom, c.channelOf(s).chatToken);
      }
      return ear;
    }

    Future<HangoutRoom> space(Circles device, NetKeys who, String name) async {
      final text = mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.text);
      final room = HangoutRoom(channel: mine.bySeed(c.seed)!.channelOf(text), route: _Route(hub, who.id), name: name, signer: KeysSigner(who))..circleKeys = device.keys;
      await room.open();
      closing.add(room.close);
      return room;
    }

    /// Maya's computer, which knows that there is a newer key than it has, until that is handed to it.
    Future<(Circles, Future<void> Function())> computer() async {
      final it = await deviceBehind(KeysSigner(maya), owner: mine, seed: c.seed);
      return (it.circles, it.handed);
    }

    test('banned: everyone else gets the new key, and nothing said after opens for him, in the circle\'s room or its spaces', () async {
      final ear = await eavesdropper();
      final ownerSpace = await space(mine, owner, 'Owner'), hersSpace = await space(hers, maya, 'Maya');
      expect(await ownerSpace.send('before the ban'), isTrue);
      await _until(() => hersSpace.messages.any((m) => m.text == 'before the ban'));

      expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
      await _until(() => his.bySeed(c.seed) == null);
      expect(his.bySeed(c.seed), isNull, reason: 'his own app left, as before');
      await _until(() => hers.keyOf(c) > 0);
      expect(hers.keyOf(c), 1);

      final heardBefore = {for (final e in ear.heard.entries) e.key: e.value.length};
      await mine.edit(mine.bySeed(c.seed)!, name: 'Book club (new)');
      await _until(() => hers.bySeed(c.seed)!.name == 'Book club (new)');
      expect(hers.bySeed(c.seed)!.name, 'Book club (new)', reason: 'the manifest under the new key reaches her');
      expect(await ownerSpace.send('after the ban'), isTrue);
      await _until(() => hersSpace.messages.any((m) => m.text == 'after the ban'));
      expect(hersSpace.messages.map((m) => m.text), contains('after the ban'));
      await _settle();

      final after = [
        for (final e in ear.heard.entries)
          ...e.value.skip(heardBefore[e.key] ?? 0),
      ];
      expect(after, isNotEmpty, reason: 'he still hears the packets');
      // The key's own messages (inboxes, boxes) are sealed with the seed's key: what he can open of those says nothing.
      final opened = [
        for (final b in after)
          if (_opensWithSeedsOnly(c, b)) jsonDecode(utf8.decode(NetCrypto.open(c.key, b) ?? [])) as Map,
      ];
      // The circle's own business (its manifest, joins, asking) goes under the seed's key so a member behind on the key
      // isn't stuck (B5); its spaces' words never.
      expect(opened.map((m) => m['t']).toSet().difference({'ik', 'k?', 'kb', 'rk', 'circle', 'sync?', 'joined'}), isEmpty, reason: 'no message: only the circle\'s own business');
      expect(opened.any((m) => jsonEncode(m).contains('after the ban')), isFalse);
    });

    // What was said under a key since changed comes to a device only in another device's history, sealed under the
    // newest: since 0aed7901 only the answerer's own words were taken from one, so the rest was lost to a member who
    // came in after the change. Signed by their writers, they come again.
    test('what was said under an older key reaches a member who comes in after the change, from another member\'s history, signed by its writer', () async {
      final ownerSpace = await space(mine, owner, 'Owner'), hersSpace = await space(hers, maya, 'Maya');
      expect(await ownerSpace.send('said under the first key'), isTrue);
      await _until(() => hersSpace.messages.any((m) => m.text == 'said under the first key'));
      expect(await mine.renewKeyNow(mine.bySeed(c.seed)!), isTrue);
      await _until(() => hers.keyOf(c) > 0 && his.keyOf(c) > 0);
      expect(his.keyOf(c), 1);
      expect(await ownerSpace.send('said under the second'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      expect(await hersSpace.send('and Maya\'s'), isTrue);
      await _until(() => hersSpace.messages.length == 3);
      // The owner goes; Sam's device comes in, and Maya's is the one that answers it, under the newest key.
      await ownerSpace.close();
      final hisSpace = await space(his, sam, 'Sam');
      await _until(() => hisSpace.messages.length == 3);
      expect(hisSpace.messages.map((m) => (m.text, m.from)), [('said under the first key', owner.id), ('said under the second', owner.id), ('and Maya\'s', maya.id)]);
    });

    test('a member without the new key waits to post, and posts under it once it comes; the banned one reads neither', () async {
      final ear = await eavesdropper();
      expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
      final (computers, keyComes) = await computer();
      final text = mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.text);
      final channel = mine.bySeed(c.seed)!.channelOf(text);
      final later = HangoutRoom(channel: channel, route: _Route(hub, maya.id), name: 'Maya too', signer: KeysSigner(maya))..circleKeys = computers.keys;
      await later.open();
      closing.add(later.close);
      final ownerSpace = await space(mine, owner, 'Owner');
      final heardBefore = ear.heard[channel.chatRoom]?.length ?? 0;
      later.send('written while waiting');
      await _settle();
      expect(later.waitingForKey, isTrue);
      expect(ownerSpace.messages.any((m) => m.text == 'written while waiting'), isFalse);
      for (final b in (ear.heard[channel.chatRoom] ?? const <Uint8List>[]).skip(heardBefore)) {
        expect(_opensWithSeedsOnly(c, b), isFalse, reason: 'nothing under a key the banned one holds');
      }
      // Something said now under the new key can't be opened yet: kept.
      ownerSpace.send('said before the key came');
      await _settle();
      expect(later.messages.any((m) => m.text == 'said before the key came'), isFalse);
      // The owner's space is gone before the key comes, so nobody answers a sync: only what was kept can be read.
      await ownerSpace.close();
      final heardMid = ear.heard[channel.chatRoom]?.length ?? 0;
      // The key comes: what waited goes, and what was kept is read.
      await keyComes();
      await _until(() => later.messages.any((m) => m.text == 'said before the key came'));
      expect(later.messages.map((m) => m.text), contains('said before the key came'));
      await _settle();
      final out = [
        for (final b in (ear.heard[channel.chatRoom] ?? const <Uint8List>[]).skip(heardMid))
          if (mine.keys.open(c.seed, channel.key, 'space', b).clear case final clear?) utf8.decode(clear),
      ];
      expect(out.any((w) => w.contains('written while waiting')), isTrue, reason: 'it went once the key came, under it');
      expect(later.waitingForKey, isFalse);
    });

    // B6: "Renew this circle's key", pressed by the owner or an admin, whatever the schedule says.
    test('the owner renews the key with a press: Maya takes it, reads under it, and may not press herself', () async {
      final ownerSpace = await space(mine, owner, 'Owner'), hersSpace = await space(hers, maya, 'Maya');
      expect(await ownerSpace.send('before'), isTrue);
      await _until(() => hersSpace.messages.any((m) => m.text == 'before'));
      final was = mine.keyOf(c);
      expect(mine.mayRenewKey(mine.bySeed(c.seed)!), isTrue);
      expect(hers.mayRenewKey(hers.bySeed(c.seed)!), isFalse, reason: 'not the owner or an admin');
      expect(await hers.renewKeyNow(hers.bySeed(c.seed)!), isFalse);
      final pressed = mine.renewKeyNow(mine.bySeed(c.seed)!);
      expect(await mine.renewKeyNow(mine.bySeed(c.seed)!), isFalse, reason: 'one at a time');
      expect(await pressed, isTrue);
      expect(mine.renewingKey(c), isFalse);
      expect(mine.keyOf(c), was + 1);
      await _until(() => hers.keyOf(c) == was + 1);
      await _until(() => !hersSpace.waitingForKey);
      expect(await ownerSpace.send('after the press'), isTrue);
      await _until(() => hersSpace.messages.any((m) => m.text == 'after the press'));
      expect(hersSpace.messages.map((m) => m.text), containsAll(['before', 'after the press']));
      // And what she says goes under it too, which the owner reads.
      expect(await hersSpace.send('her answer'), isTrue);
      await _until(() => ownerSpace.messages.any((m) => m.text == 'her answer'));
      expect(ownerSpace.messages.map((m) => m.text), contains('her answer'));
    });

    test('a circle is given a new key in its time where something was said in one of its spaces, and none where nothing was', () async {
      // Whatever its core waits for comes at once.
      final circles = Circles.forTest(signer: KeysSigner(owner), route: _Route(hub, owner.id), seat: AppCore(timer: (_, then) => Timer(Duration.zero, then)));
      closing.add(circles.clear);
      final quiet = (await circles.make(name: 'Quiet'))!, talking = (await circles.make(name: 'Talking'))!;
      final room = HangoutRoom(channel: talking.channels.first, route: _Route(hub, owner.id), name: 'Owner', signer: KeysSigner(owner))..circleKeys = circles.keys;
      await room.open();
      closing.add(room.close);
      expect(await room.send('first words'), isTrue);
      await _until(() => circles.keyOf(talking) > 0);
      expect((circles.keyOf(talking), circles.keyOf(quiet)), (1, 0));
    });

    test('what waits for the key is kept across a restart, and goes once the key comes', () async {
      expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
      final (computers, keyComes) = await computer();
      final text = mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.text);
      final channel = mine.bySeed(c.seed)!.channelOf(text);
      final store = MemoryHangoutStore();
      final first = HangoutRoom(channel: channel, route: _Route(hub, maya.id), name: 'Maya', signer: KeysSigner(maya), store: store)..circleKeys = computers.keys;
      await first.open();
      for (var i = 0; i < 105; i++) {
        first.send('waiting $i');
      }
      await first.close();
      first.dispose();
      // The app starts again: the same store, a new room.
      final again = HangoutRoom(channel: channel, route: _Route(hub, maya.id), name: 'Maya', signer: KeysSigner(maya), store: store)..circleKeys = computers.keys;
      final ownerSpace = await space(mine, owner, 'Owner');
      await again.open();
      closing.add(again.close);
      await keyComes();
      await _until(() => ownerSpace.messages.any((m) => m.text == 'waiting 104'));
      final got = [for (final m in ownerSpace.messages) if (m.text.startsWith('waiting ')) m.text];
      expect(got, [for (var i = 0; i < 105; i++) 'waiting $i']);
    });

    // GMFB-26, step 2 of "How it came on": the gaps for chat and calls.

    // The page is a room opened from the space's link alone, as the SDK opens it.
    group('a space open to websites', () {
      void mirror(HangoutRoom r, {AutomodRules rules = AutomodRules.defaults}) {
        final m = mine.bySeed(c.seed)!.manifest;
        // One badly formed id among those put out has no page refuse them all.
        r.knows(factsOf(admins: [...m.adminGrants.keys], removed: [...m.removed, 'not an id', 'A' * 32], automod: rules));
      }

      Future<HangoutRoom> room(Circles device, String seed, NetKeys who, String name, {AutomodRules? rules}) async {
        final r = HangoutRoom(channel: device.bySeed(c.seed)!.channelOf(device.bySeed(c.seed)!.space(seed)!), route: _Route(hub, who.id), name: name, signer: KeysSigner(who))..circleKeys = device.keys;
        if (rules != null) mirror(r, rules: rules);
        await r.open();
        closing.add(r.close);
        return r;
      }

      Future<HangoutRoom> page(String link, NetKeys who) async {
        final r = HangoutRoom(channel: VoiceChannel.fromLink(link)!, route: _Route(hub, who.id), name: 'Visitor', signer: KeysSigner(who))..circleKeys = null;
        await r.open();
        closing.add(r.close);
        return r;
      }

      CircleSpace texting() => mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.text);

      /// Opens the circle's texting space, and answers its new seed.
      Future<String> opened() async {
        final was = texting();
        expect(await mine.setWeb(mine.bySeed(c.seed)!, was.seed, true), isTrue);
        final now = texting();
        expect(now.seed, isNot(was.seed), reason: 'a seed of its own: the relay holds a month of what was said under the old one');
        await _until(() => hers.bySeed(c.seed)!.space(now.seed)?.webOpen ?? false);
        expect(hers.bySeed(c.seed)!.space(was.seed), isNull);
        return now.seed;
      }

      test('a page and the circle read each other; who the members are, and what came as the circle\'s alone, never reaches it', () async {
        expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
        await _until(() => hers.keyOf(c) > 0);
        mine.keys.clock = hers.keys.clock = _later;
        const rules = AutomodRules(level: AutomodLevel.strict);
        final seed = await opened();
        final ownerSpace = await room(mine, seed, owner, 'Owner', rules: rules), hersSpace = await room(hers, seed, maya, 'Maya');
        final visitor = NetKeys.generate();
        final ear = _Route(hub, sam.id);
        await ear.join(ownerSpace.channel.chatRoom, ownerSpace.channel.chatToken);
        await _settle();

        // An app from before this is in it too: what it says goes under the circle's key, for the circle.
        final old = hersSpace.channel;
        final words = {'t': 'msg', 'id': 'a' * 32, 'x': 'from an older app', 'at': DateTime.now().millisecondsSinceEpoch, 'n': 'Maya'};
        final older = _Route(hub, maya.id);
        await older.join(old.chatRoom, old.chatToken);
        older.send(old.chatRoom, hers.keys.seal(c.seed, old.key, 'space', utf8.encode(jsonEncode(sealed(words, old.chatRoom, maya))))!);
        await _until(() => ownerSpace.messages.any((m) => m.text == 'from an older app'));
        expect(ownerSpace.messages.map((m) => m.text), contains('from an older app'));

        final web = await page(ownerSpace.channel.link, visitor);
        await _settle(200);
        expect(web.messages, isEmpty);
        expect(web.present.values.where((x) => x.name.isNotEmpty), isEmpty, reason: 'members who have not written there are not named');

        expect(await web.send('hello from the website'), isTrue);
        await _until(() => ownerSpace.messages.any((m) => m.text == 'hello from the website') && hersSpace.messages.any((m) => m.text == 'hello from the website'));
        expect(hersSpace.messages.map((m) => m.text), contains('hello from the website'));
        expect(await hersSpace.send('hello from the app'), isTrue);
        await _until(() => web.messages.any((m) => m.text == 'hello from the app') && ownerSpace.messages.any((m) => m.text == 'hello from the app'));
        expect(web.messages.map((m) => m.text), ['hello from the website', 'hello from the app']);
        await _until(() => web.present[maya.id]?.name == 'Maya');
        expect(web.present[maya.id]?.name, 'Maya', reason: 'named once she has written');
        expect(web.present[owner.id]?.name ?? '', '');

        // Only those in the circle are taken for it: what its Claude answers, which its owner pays for.
        HangoutMessage at(HangoutRoom r, String text) => r.messages.firstWhere((m) => m.text == text);
        expect(ownerSpace.fromCircle(at(ownerSpace, 'hello from the app')), isTrue);
        expect(ownerSpace.fromCircle(at(ownerSpace, 'hello from the website')), isFalse);

        // A reply to what is the circle's alone carries its words.
        expect(await hersSpace.sendWith(text: 'about the older one', reply: SpaceReply.of(at(ownerSpace, 'from an older app'))), isTrue);
        await _until(() => ownerSpace.messages.any((m) => m.text == 'about the older one'));
        expect(ownerSpace.messages.map((m) => m.text), contains('about the older one'));

        // Claude, on a connection of its own that came since: asked by the circle alone it answers so, and asked where
        // pages read, it goes by what they read (lib/circles/claude.dart).
        final asked = at(ownerSpace, 'from an older app');
        expect(ownerSpace.circleOnly(asked), isTrue);
        final publicly = ClaudeHost.historyFor(ownerSpace, at(ownerSpace, 'hello from the app')).join('\n');
        expect(publicly, contains('hello from the website'));
        expect(publicly, isNot(contains('from an older app')));
        final claude = await room(hers, seed, NetKeys.generate(), 'Claude');
        claude.keepForCircle(asked.id);
        expect(await claude.sendWith(text: 'an answer for the circle', reply: SpaceReply.of(asked), thread: asked.id), isTrue);
        await _until(() => ownerSpace.messages.any((m) => m.text == 'an answer for the circle'));
        expect(ownerSpace.circleOnly(at(ownerSpace, 'an answer for the circle')), isTrue);
        // Gone before anyone new comes: the lowest id there answers them, and it has only what was said since it came.
        await claude.close();
        await _settle(100);

        // A page come later is handed what pages may read; one of the circle come new, all of it.
        final late = await page(ownerSpace.channel.link, NetKeys.generate());
        final phone = await room(hers, seed, maya, 'Maya');
        await _until(() => ['from an older app', 'hello from the website', 'hello from the app', 'about the older one'].every((w) => phone.messages.any((m) => m.text == w)) && late.messages.any((m) => m.text == 'hello from the app'));
        expect(phone.messages.map((m) => m.text), containsAll(['from an older app', 'hello from the website', 'hello from the app', 'about the older one']));
        expect(late.messages.map((m) => m.text), contains('hello from the app'));
        await _settle(200);
        for (final p in [web, late]) {
          expect(p.messages.map((m) => m.text), everyElement(isNot(anyOf('from an older app', 'about the older one'))));
        }
        final read = [for (final b in ear.heard[ownerSpace.channel.chatRoom] ?? const <Uint8List>[]) if (NetCrypto.open(ownerSpace.channel.key, b) case final clear?) utf8.decode(clear)].join();
        expect(read, contains('hello from the app'));
        for (final secret in ['from an older app', 'an answer for the circle', 'about the older one', '"ph"', '"st":', '"u":']) {
          expect(read, isNot(contains(secret)));
        }

        // A vote, a reaction, an edit and an approval each name what they are about: inside, where that is the circle's.
        final mineOnly = at(hersSpace, 'about the older one');
        expect(await hersSpace.sendPoll('a poll for everyone', const PollSpec(options: ['yes', 'no'])), isTrue);
        await hersSpace.edit(mineOnly, 'about the older one, changed');
        await hersSpace.react(mineOnly, '👍');
        await _until(() => ownerSpace.messages.any((m) => m.text == 'about the older one, changed'));
        expect(await hersSpace.sendWith(text: 'you loser', reply: SpaceReply.of(at(ownerSpace, 'from an older app'))), isTrue);
        await _until(() => ownerSpace.heldMessages.isNotEmpty);
        final waited = ownerSpace.heldMessages.single;
        expect(await ownerSpace.approve(waited), isTrue);
        final asks = await page(ownerSpace.channel.link, NetKeys.generate());
        await _until(() => asks.messages.any((m) => m.text == 'hello from the app'));
        await _settle(200);
        final since = [for (final b in ear.heard[ownerSpace.channel.chatRoom] ?? const <Uint8List>[]) if (NetCrypto.open(ownerSpace.channel.key, b) case final clear?) utf8.decode(clear)].join();
        expect(since, contains('a poll for everyone'));
        expect(since, isNot(contains(mineOnly.id)));
        expect(since, isNot(contains(waited.message.id)));

        // Its deletion too, told to a page that already knows its id's first letters, as the reviewer tried.
        ownerSpace.delete(at(ownerSpace, 'from an older app'));
        final probe = _Route(hub, sam.id);
        await probe.join(ownerSpace.channel.chatRoom, ownerSpace.channel.chatToken);
        final nosy = NetKeys.generate(), asking = _Route(hub, nosy.id);
        await asking.join(ownerSpace.channel.chatRoom, ownerSpace.channel.chatToken);
        asking.send(ownerSpace.channel.chatRoom, NetCrypto.seal(ownerSpace.channel.key, utf8.encode(jsonEncode({'t': 'sync?', 'since': 0, 'have': ['a' * 12]}))));
        await _settle(200);
        final told = [for (final b in probe.heard[ownerSpace.channel.chatRoom] ?? const <Uint8List>[]) if (NetCrypto.open(ownerSpace.channel.key, b) case final clear?) utf8.decode(clear)].join();
        expect(told, contains('hello from the app'));
        expect(told, isNot(contains('a' * 32)));
        expect(since, isNot(contains('a' * 32)));

        // What a page goes by: whoever the circle put out is banned, and the automod is the circle's.
        List<Map> rosters() => [
          for (final b in ear.heard[ownerSpace.channel.chatRoom] ?? const <Uint8List>[])
            if (NetCrypto.open(ownerSpace.channel.key, b) case final clear?)
              if (jsonDecode(utf8.decode(clear)) case {'r': final Map it} when it['sv'] == 2) it,
        ];
        expect(rosters().last['b'], [sam.id]);
        expect(rosters().last['e'], 1);
        expect(web.automod.level, AutomodLevel.strict);
        // Said again, nothing having changed, it is the same one.
        mirror(ownerSpace, rules: rules);
        await _settle();
        expect({for (final it in rosters()) it['s']}, hasLength(1));
      });

      test('closed, it keeps its chat and a page reads nothing more nor is heard; opened again, the old link opens nothing', () async {
        // The circle has no key of its own yet: an app from before this would say all it says under the key the link gives.
        expect(mine.keyOf(c), 0);
        final seed = await opened();
        await _until(() => mine.keyOf(c) > 0 && hers.keyOf(c) > 0);
        expect((mine.keyOf(c), hers.bySeed(c.seed)!.manifest.extra['ke']), (1, 1), reason: 'a device without the key yet knows there is one');
        final ownerSpace = await room(mine, seed, owner, 'Owner'), hersSpace = await room(hers, seed, maya, 'Maya');
        final link = ownerSpace.channel.link;
        final web = await page(link, NetKeys.generate());
        expect(await ownerSpace.send('while it was open'), isTrue);
        await _until(() => web.messages.isNotEmpty && hersSpace.messages.isNotEmpty);
        expect(web.messages.map((m) => m.text), ['while it was open']);

        expect(await mine.setWeb(mine.bySeed(c.seed)!, seed, false), isTrue);
        await _until(() => !(hers.bySeed(c.seed)!.space(seed)!.webOpen));
        ownerSpace.updateChannel(mine.bySeed(c.seed)!.channelOf(mine.bySeed(c.seed)!.space(seed)!));
        hersSpace.updateChannel(hers.bySeed(c.seed)!.channelOf(hers.bySeed(c.seed)!.space(seed)!));
        expect(ownerSpace.channel.web, 0);
        expect(await ownerSpace.send('just us again'), isTrue);
        await _until(() => hersSpace.messages.any((m) => m.text == 'just us again'));
        expect(hersSpace.messages.map((m) => m.text), ['while it was open', 'just us again']);
        web.send('still there?');
        await _settle(200);
        expect(web.messages.map((m) => m.text), isNot(contains('just us again')));
        expect(ownerSpace.messages.map((m) => m.text), isNot(contains('still there?')));

        final again = await opened();
        final fresh = await room(mine, again, owner, 'Owner');
        expect(fresh.channel.link, isNot(link));
        expect(fresh.channel.chatRoom, isNot(ownerSpace.channel.chatRoom));
      });

      test('someone put out who comes back by the link, holding the seed and the keys from before, is taken for a page\'s visitor', () async {
        final seed = await opened();
        final o = await room(mine, seed, owner, 'Owner');
        await _until(() => his.keyOf(c) > 0);
        final again = NetKeys.generate();
        final back = await room(his, seed, again, 'Sam');
        expect(await back.send('while still in the circle'), isTrue);
        await _until(() => o.messages.isNotEmpty);
        expect(o.fromCircle(o.messages.single), isTrue);

        expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
        mine.keys.clock = _later;
        expect(await back.send('after being put out'), isTrue);
        await _until(() => o.messages.length == 2);
        expect(o.fromCircle(o.messages.last), isFalse);
        expect(o.fromCircle(o.messages.first), isTrue, reason: 'shown as it came, whatever the key is now');
        final kept = HangoutRoom(channel: o.channel, route: _Route(hub, owner.id), name: 'Owner', store: o.store)..circleKeys = mine.keys;
        await _settle();
        expect([for (final m in kept.messages) kept.fromCircle(m)], [true, false], reason: 'and after a restart');
      });

      test('marked open by hand over the seed it had, what this device held before is never handed to a page', () async {
        final s = texting();
        final o = await room(mine, s.seed, owner, 'Owner');
        expect(await o.send('said before'), isTrue);
        final at = o.channel;
        o.updateChannel(VoiceChannel(seed: at.seed, name: at.name, kind: at.kind, owner: at.owner, circle: at.circle, web: 1));
        expect(await o.send('said since'), isTrue);
        final p = await page(at.link, NetKeys.generate());
        await _until(() => p.messages.isNotEmpty);
        await _settle(200);
        expect(p.messages.map((m) => m.text), ['said since']);
      });

      test('only whoever manages spaces opens one, and every device checks it; never one with a call, read-only, or an old list put back', () async {
        final text = texting(), voice = mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.voice);
        expect(await hers.setWeb(hers.bySeed(c.seed)!, text.seed, true), isFalse, reason: 'a member');
        expect(await mine.setWeb(mine.bySeed(c.seed)!, voice.seed, true), isFalse, reason: 'it has a call');
        // A member's own list with the mark in it, signed with her key: no list at all to anyone.
        final m = mine.bySeed(c.seed)!.manifest;
        final forged = await m.next(spaces: [for (final s in m.spaces) s.seed == text.seed ? s.copyWith(extra: {...s.extra, 'web': 1}) : s]).signedBy(maya.id, maya.public, (b) async => NetCrypto.sign(maya, b));
        await mine.heard(c, maya.id, {'t': 'circle', 'm': forged.toJson()});
        expect(mine.bySeed(c.seed)!.space(text.seed)!.webOpen, isFalse);

        // The list from before it was opened, and the one from while it was, put back by a relay: neither is taken.
        final before = m;
        final seed = await opened();
        final during = mine.bySeed(c.seed)!.manifest;
        await hers.heard(c, sam.id, {'t': 'circle', 'm': before.toJson()});
        expect(hers.bySeed(c.seed)!.space(seed)!.webOpen, isTrue);
        expect(await mine.setWeb(mine.bySeed(c.seed)!, seed, false), isTrue);
        await _until(() => !(hers.bySeed(c.seed)!.space(seed)!.webOpen));
        await hers.heard(c, sam.id, {'t': 'circle', 'm': during.toJson()});
        expect(hers.bySeed(c.seed)!.space(seed)!.webOpen, isFalse);

        // Made read-only while open: nothing more goes under the key its link gives.
        final open = await opened();
        expect(await mine.setReadOnly(mine.bySeed(c.seed)!, open, true), isTrue);
        final shut = mine.bySeed(c.seed)!;
        expect(shut.space(open)!.webOpen, isFalse);
        expect(shut.channelOf(shut.space(open)!).web, 0);
      });
    });

    test('past the moments after a change, the seed\'s key is not taken in a space: someone holding it can\'t write there', () async {
      final hersSpace = await space(hers, maya, 'Maya');
      expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
      await _until(() => hers.keyOf(c) > 0);
      // Someone with the seeds who never came in openly (Sam under a new key, say), writing with a build that seals the
      // old way.
      final eve = NetKeys.generate();
      final text = mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.text);
      final evesRoom = HangoutRoom(channel: mine.bySeed(c.seed)!.channelOf(text), route: _Route(hub, eve.id), name: 'Eve', signer: KeysSigner(eve))..circleKeys = null;
      await evesRoom.open();
      closing.add(evesRoom.close);
      // In the moments after the change, what was on its way under the old key is still taken.
      evesRoom.send('just before she heard');
      await _until(() => hersSpace.messages.any((m) => m.text == 'just before she heard'));
      expect(hersSpace.messages.map((m) => m.text), contains('just before she heard'));
      // Later, nothing under it.
      hers.keys.clock = _later;
      evesRoom.send('written later under the seed');
      await _settle(200);
      expect(hersSpace.messages.any((m) => m.text == 'written later under the seed'), isFalse);
    });

    test('a call in a circle\'s space is set up under its newest key: what is said under the seed later is not heard', () async {
      expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
      await _until(() => hers.keyOf(c) > 0);
      final voice = mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.voice);
      final channel = mine.bySeed(c.seed)!.channelOf(voice);
      final ear = _Route(hub, sam.id);
      await ear.join(channel.room, channel.token);
      final call = VoiceSession(channel: channel, route: _Route(hub, maya.id), media: _NoMedia(), name: 'Maya')..circleKeys = hers.keys
        // The listener in the room is Sam, whom the call refuses as it does anyone banned: no connection is offered him.
        ..refuse = ((id) => id == sam.id);
      await call.join();
      closing.add(call.leave);
      await _settle();
      // What she says opens under the circle's newest key for the call, and with nothing Sam holds.
      final said = ear.heard[channel.room] ?? const <Uint8List>[];
      expect(said, isNotEmpty);
      for (final b in said) {
        expect(NetCrypto.open(channel.key, b), isNull, reason: 'not under the seed');
        expect(mine.keys.open(c.seed, channel.key, 'call', b).clear, isNotNull, reason: 'under the newest key, for a call');
      }
      // Someone with the seed says who they are in the call, the old way: in the moments after the change, heard.
      void sayAs(String id, String name) => _Route(hub, id).send(channel.room, NetCrypto.seal(channel.key, utf8.encode(jsonEncode({'t': 'me', 'n': name}))));
      sayAs(NetKeys.generate().id, 'Early');
      await _until(() => call.members.values.any((m) => m.name == 'Early'));
      expect(call.members.values.map((m) => m.name), contains('Early'));
      hers.keys.clock = _later;
      sayAs(NetKeys.generate().id, 'Late');
      await _settle(200);
      expect(call.members.values.any((m) => m.name == 'Late'), isFalse, reason: 'not heard, so nothing is offered to them');
    });

    test('in a call, a device without the circle\'s newest key says nothing, and says who it is once the key comes', () async {
      expect(await mine.removeMember(mine.bySeed(c.seed)!, sam.id), isTrue);
      await _until(() => hers.keyOf(c) > 0);
      final (computers, keyComes) = await computer();
      final voice = mine.bySeed(c.seed)!.spaces.firstWhere((s) => s.kind == SpaceKind.voice);
      final channel = mine.bySeed(c.seed)!.channelOf(voice);
      final ear = _Route(hub, sam.id);
      await ear.join(channel.room, channel.token);
      final call = VoiceSession(channel: channel, route: _Route(hub, maya.id), media: _NoMedia(), name: 'Maya too')..circleKeys = computers.keys
        // The listener in the room is Sam, whom the call refuses as it does anyone banned: no connection is offered him.
        ..refuse = ((id) => id == sam.id);
      await call.join();
      closing.add(call.leave);
      await _settle();
      expect(ear.heard[channel.room] ?? const <Uint8List>[], isEmpty, reason: 'nothing said under an older key or the seed');
      await keyComes();
      await _until(() => (ear.heard[channel.room] ?? const <Uint8List>[]).isNotEmpty);
      final said = [
        for (final b in ear.heard[channel.room] ?? const <Uint8List>[])
          if (mine.keys.open(c.seed, channel.key, 'call', b).clear case final clear?) jsonDecode(utf8.decode(clear)) as Map,
      ];
      expect(said.any((m) => m['t'] == 'me' && m['n'] == 'Maya too'), isTrue, reason: 'said once the key came, under it');
    });
  });

  group('on a device with no circle keys (its secret store can\'t be read)', () {
    test('what was left waiting for a key in a space goes, under the seed\'s key', () async {
      final hub = _Hub();
      final owner = NetKeys.generate(), maya = NetKeys.generate();
      final mine = Circles.forTest(signer: KeysSigner(owner), route: _Route(hub, owner.id));
      addTearDown(mine.clear);
      final c = (await mine.make(name: 'Book club'))!;
      final text = c.spaces.firstWhere((s) => s.kind == SpaceKind.text);
      final channel = c.channelOf(text);
      final store = MemoryHangoutStore()..keepVotes('${channel.chatRoom}:u', jsonEncode([
            {'w': {'t': 'msg', 'id': 'm-left', 'x': 'left waiting', 'at': 1, 'n': 'Maya'}, 'k': true, 'r': false},
          ]));
      final theirs = HangoutRoom(channel: channel, route: _Route(hub, owner.id), name: 'Owner', signer: KeysSigner(owner));
      await theirs.open();
      addTearDown(theirs.close);
      final hers = HangoutRoom(channel: channel, route: _Route(hub, maya.id), name: 'Maya', signer: KeysSigner(maya), store: store);
      expect(hers.circleKeys, isNull);
      await hers.open();
      addTearDown(hers.close);
      await _until(() => theirs.messages.any((m) => m.text == 'left waiting'));
      expect(theirs.messages.map((m) => m.text), contains('left waiting'));
      expect(hers.waitingForKey, isFalse);
    });
  });
}
