
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/own_links.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:ghost_messaging/net/moves.dart';
import 'package:ghost_messaging/net/own_room.dart' show OwnRoom;
import 'package:uplink_crypto/packet.dart';

import '../support/vouch_world.dart';

/// The profile was put in place once, as a
/// device signed in; a change on one device was told to friends and never to the account's others. Now each part
/// changed is told to them and taken where it is newer (Me.takeOwn).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<Me> device() async {
    final me = Me.forTest();
    await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
    return me;
  }

  Map<String, Object> joined(List<Map<String, Object>> pieces) => {for (final p in pieces) ...p};

  test('callsign changes and undo sync independently and cannot cross accounts', () async {
    final first = MemoryMeStore()..set('acct_address', 'ACCOUNT-one');
    final other = MemoryMeStore()..set('acct_address', 'account-one');
    final mac = Me.forTest(), phone = Me.forTest();
    await mac.start(first, ValueNotifier(0), () => null);
    await phone.start(other, ValueNotifier(0), () => null);
    final changed = <String>[];
    mac.ownChanged.listen(changed.add);
    final owner = mac.callsignOwner;
    mac.setCallsignKey(owner, 'orbit-42');
    await pumpEventQueue();
    expect(changed, ['callsign']);
    final at = mac.ownAt('callsign'), sign = joined(mac.ownPieces('callsign'));
    expect(sign, {'key': 'orbit-42'});
    expect(phone.takeOwn('callsign', at, sign), isTrue);
    expect(phone.callsignKey(owner), 'orbit-42');
    expect(phone.takeOwn('callsign', at + 1, {'key': 'invalid'}), isFalse);
    expect(phone.takeOwn('callsign', at + 1, {}), isFalse);
    expect(phone.ownAt('callsign'), at);
    phone.setCallsignKey(owner, owner);
    expect(phone.takeOwn('callsign', at, sign), isFalse);
    expect(mac.takeOwn('callsign', phone.ownAt('callsign'), joined(phone.ownPieces('callsign'))), isTrue);
    expect(mac.callsignKey(owner), owner);
    expect(mac.ownAt('words'), 0);
    final simultaneous = mac.ownAt('callsign') + 1;
    for (final (device, first, second) in [(mac, 'orbit-17', 'orbit-55'), (phone, 'orbit-55', 'orbit-17')]) {
      device.takeOwn('callsign', simultaneous, {'key': first});
      device.takeOwn('callsign', simultaneous, {'key': second});
      expect(device.callsignKey(owner), 'orbit-55');
    }
    first.set('acct_address', 'account-two');
    mac.setCallsignKey(owner, 'orbit-100');
    expect(mac.ownAt('callsign'), 0);
    expect(mac.callsignKey(owner), 'orbit-55');
    expect(mac.callsignKey(mac.callsignOwner), 'account-two');
  });

  test('a picture, banner and status changed on the Mac are taken on the phone, and an older telling is not', () async {
    final mac = await device(), phone = await device();
    final changed = <String>[];
    mac.ownChanged.listen(changed.add);
    mac.setPicture(const ProfilePicture(sharp: 'c2hhcnA=', small: 'c21hbGw=', full: 'ZnVsbA=='));
    mac.setBanner('YmFubmVy');
    mac.setProfile(displayName: 'Sam', bio: 'hi', status: 'Out walking');
    mac.setOwnLinks([const OwnLink('Site', 'https://example.com')]);
    await pumpEventQueue();
    expect(changed, containsAll(['picture', 'banner', 'words']));

    // The picture goes in two pieces: the small one and the sharp one apart.
    expect(mac.ownPieces('picture'), hasLength(2));
    for (final part in changed.toSet()) {
      expect(phone.takeOwn(part, mac.ownAt(part), joined(mac.ownPieces(part))), isTrue, reason: part);
    }
    expect((phone.picture, phone.pictureSharp), ('c21hbGw=', 'c2hhcnA='));
    expect(phone.pictureOwn, 'c2hhcnA=', reason: 'the larger one stays the Mac\'s own');
    expect(phone.banner, 'YmFubmVy');
    expect((phone.displayName, phone.bio, phone.status), ('Sam', 'hi', 'Out walking'));
    expect(phone.ownLinks.single.address, 'https://example.com');

    // Told again: nothing new.
    expect(phone.takeOwn('picture', mac.ownAt('picture'), joined(mac.ownPieces('picture'))), isFalse);
    // The phone changes its status after: the Mac's older words don't take it back.
    final before = mac.ownAt('words');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    phone.setProfile(status: 'Home');
    expect(phone.ownAt('words'), greaterThan(before));
    expect(phone.takeOwn('words', before, joined(mac.ownPieces('words'))), isFalse);
    expect(phone.status, 'Home');
    // And the picture taken away on the Mac is taken away on the phone.
    mac.setPicture(null);
    expect(mac.ownPieces('picture'), [
      {'p': ''},
    ]);
    expect(phone.takeOwn('picture', mac.ownAt('picture'), joined(mac.ownPieces('picture'))), isTrue);
    expect(phone.pictureOwn, isEmpty);
    expect(phone.picturesPast, contains('c2hhcnA='), reason: 'still there to go back to');
  });

  test('a picture from before changes were timed is offered; words that are only the backup\'s are not', () async {
    final store = MemoryMeStore()
      ..set('me_picture', 'c21hbGw=')
      ..set('me_display', 'Sam');
    final old = Me.forTest(), other = await device();
    await old.start(store, ValueNotifier(0), () => null);
    expect((old.ownAt('picture'), old.ownAt('banner'), old.ownAt('words')), (1, 0, 0));
    expect(other.takeOwn('picture', 1, joined(old.ownPieces('picture'))), isTrue);
    expect(old.takeOwn('picture', 1, {'p': 'b3RoZXI='}), isFalse, reason: 'neither is known to be the newer');
    store.set('me_status', 'Out');
    expect(old.ownAt('words'), 1);
  });

  test('saving the profile page with nothing changed tells nobody', () async {
    final me = await device();
    me.setProfile(displayName: 'Sam', bio: '', status: '');
    final changed = <String>[];
    me.ownChanged.listen(changed.add);
    me.setProfile(displayName: 'Sam', bio: '', status: '');
    me.setBanner(me.banner);
    await pumpEventQueue();
    expect(changed, isEmpty);
  });

  test('what cannot be one is passed over', () async {
    final me = await device();
    expect(me.takeOwn('banner', 5, {'bp': 'not base64!'}), isFalse);
    expect(me.takeOwn('picture', 5, {'p': 42}), isFalse);
    expect(me.takeOwn('nothing', 5, {}), isFalse);
    expect(me.ownAt('banner'), 0);
  });

  group('between devices', () {
    late Me me;
    setUp(() async {
      me = Me.instance;
      await me.start(MemoryMeStore(), ValueNotifier(0), () => null);
    });

    test('only a device of the same account can update the live callsign', () async {
      await me.start(MemoryMeStore()..set('acct_address', 'sam-account'), ValueNotifier(0), () => null);
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya'), phone = _Device(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      addTearDown(() { for (final x in b.values) { x.dispose(); } });
      Envelope update() => Envelope(kind: 'profile-mine', body: {'m': 'callsign', 't': 100, 'i': 0, 'of': 1, 'key': 'orbit-107'});
      maya.deliver(phone, update());
      await pumpEventQueue();
      expect(me.callsignKey(me.callsignOwner), 'sam-account');
      phone.deliver(phone, update());
      await pumpEventQueue();
      expect(me.callsignKey(me.callsignOwner), 'orbit-107');
    });

    test('pieces from the account\'s own devices are taken once all are here; a friend\'s are not', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = _Device(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      final at = DateTime.now().millisecondsSinceEpoch + 1000;
      Envelope piece(int i, Map<String, Object> body) => Envelope(kind: 'profile-mine', body: {'m': 'picture', 't': at, 'i': i, 'of': 2, ...body});

      // A friend sends the kind: not this account's.
      maya.deliver(phone, piece(0, {'p': 'bWF5YQ=='}));
      maya.deliver(phone, piece(1, {'pp': 'bWF5YQ=='}));
      await pumpEventQueue();
      expect(me.picture, isNot('bWF5YQ=='));

      // From the Mac: the first piece alone is held, both are taken.
      phone.deliver(phone, piece(0, {'p': 'c21hbGw='}));
      await pumpEventQueue();
      expect(me.picture, isNot('c21hbGw='));
      phone.deliver(phone, piece(1, {'pp': 'c2hhcnA='}));
      await pumpEventQueue();
      expect((me.picture, me.pictureSharp), ('c21hbGw=', 'c2hhcnA='));
      expect(me.ownAt('picture'), at);
      for (final x in b.values) {
        x.dispose();
      }
    });

    // The room hands a device that comes in what it kept: asked before all of that is in, the others would be asked for it again.
    test('another device of the account saying it is here is asked again, kept, once what the room hands after the word is in; at most once a minute; a friend saying so asks nothing', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = _Device(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await w.clock.pass(const Duration(minutes: 2));
      phone.mine.clear();
      Envelope here(String device) => Envelope(kind: OwnRoom.helloKind, body: {'d': device}, ack: false);
      maya.deliver(phone, here('desk'));
      await w.clock.pass(const Duration(minutes: 1));
      expect(phone.mine, isEmpty, reason: 'a friend saying so asks nothing');

      // The room hands the phone what it kept, oldest first: the Mac's word that it is here, then a picture told after it.
      final at = DateTime.now().millisecondsSinceEpoch + 1000;
      Envelope piece(int i, Map<String, Object> body) => Envelope(kind: 'profile-mine', body: {'m': 'picture', 't': at, 'i': i, 'of': 2, ...body});
      phone.deliver(phone, here('desk'));
      phone.deliver(phone, piece(0, {'p': 'c21hbGw='}));
      phone.deliver(phone, piece(1, {'pp': 'c2hhcnA='}));
      await pumpEventQueue();
      expect(me.ownAt('picture'), at);
      expect(phone.mine, isEmpty, reason: 'not asked as the word came');
      // And a vouch list a little later, while the asking waits: it waits on.
      await w.clock.pass(const Duration(seconds: 6));
      phone.deliver(phone, Envelope(kind: 'vouch-mine', body: const {'v': []}));
      await w.clock.pass(const Duration(seconds: 6));
      expect(phone.mine, isEmpty, reason: 'put off by the vouch list');
      await w.clock.pass(const Duration(seconds: 6));
      expect(phone.mine, hasLength(2));
      final gave = phone.mine.singleWhere((e) => e.kind == 'vouch-mine'), asked = phone.mine.singleWhere((e) => e.kind == 'profile-mine');
      expect(gave.body['q'], 1, reason: 'asked what it gave, and told what this one gave');
      expect((asked.body['q'] as Map)['picture'], at, reason: 'asked with the picture handed after the word, not the one before it');
      expect(phone.toKeep, containsAll([gave.id, asked.id]), reason: 'kept for the Mac where it is away again');
      // A device coming into the room is handed every word of the others' that they are here, at once: asked once.
      phone.deliver(phone, here('tablet'));
      await w.clock.pass(const Duration(seconds: 20));
      expect(phone.mine, hasLength(2));
      for (final x in b.values) {
        x.dispose();
      }
    });

    test('a device that asks is told the parts it is behind on, and one that is ahead is asked back', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = _Device(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      me.setBanner('YmFubmVy');
      // The phone is told it is behind on the banner only.
      phone.deliver(phone, Envelope(kind: 'profile-mine', body: {'q': {'words': me.ownAt('words'), 'picture': me.ownAt('picture') + 99999999, 'banner': 0}}));
      await pumpEventQueue();
      final told = phone.mine.where((e) => e.kind == 'profile-mine').map((e) => e.body).toList();
      expect(told.where((t) => t['m'] == 'banner').single['bp'], 'YmFubmVy');
      expect(told.where((t) => t['m'] == 'words'), isEmpty);
      expect(told.where((t) => t['q'] is Map), hasLength(1), reason: 'the asker has a newer picture: asked for it');
      // What it is told is kept for the devices that are away; the asking back goes to those in the room now.
      final sent = phone.mine.where((e) => e.kind == 'profile-mine');
      // Asked as the Mac started (no 'k'): it is in the room now, and nothing of it is kept.
      expect([for (final e in sent) (e.body['m'] ?? 'asked', phone.toKeep.contains(e.id))], unorderedEquals([('banner', false), ('asked', false)]));

      for (final x in b.values) {
        x.dispose();
      }
    });

    test('a device asked by one that heard it is here, kept for it, answers kept; asked as the other started, it answers live', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = _Device(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      me.setBanner('YmFubmVy');
      phone.deliver(phone, Envelope(kind: 'profile-mine', body: {'q': {'words': me.ownAt('words'), 'picture': me.ownAt('picture'), 'banner': 0}, 'k': 1}));
      phone.deliver(phone, Envelope(kind: 'vouch-mine', body: const {'v': [], 'q': 1, 'k': 1}));
      await pumpEventQueue();
      final banner = phone.mine.singleWhere((e) => e.body['m'] == 'banner');
      expect(phone.toKeep, contains(banner.id));
      for (final x in b.values) {
        x.dispose();
      }
    });

    test('disposing friends lets go of what was to be told and of the listeners', () async {
      final previous = Moves.instance;
      final moves = _ObservedMoves();
      Moves.instance = moves;
      addTearDown(() => Moves.instance = previous);
      final world = VouchWorld();
      final phone = _Device(world, 'sam'), friends = phone.open();
      await friends.start();
      await world.clock.pass(const Duration(minutes: 1));
      expect(moves.observed, isTrue);
      phone.mine.clear();
      me.setBanner('Zmlyc3Q=');
      await world.clock.pass(const Duration(seconds: 3));
      expect(phone.mine.single.kind, 'profile-mine');
      expect(phone.mine.single.body['m'], 'banner');
      phone.mine.clear();
      me.setBanner('cGVuZGluZw==');
      await pumpEventQueue();
      friends.dispose();
      expect(moves.observed, isFalse);
      await world.clock.pass(const Duration(minutes: 1));
      expect(phone.mine, isEmpty);
    });

    test('closing friends while storage is opening does not reattach the old account', () async {
      final world = VouchWorld();
      final phone = _Device(world, 'sam'), friends = phone.open();
      final opening = friends.start();
      friends.dispose();
      await opening;
      expect(friends.started, isFalse);
      await world.clock.pass(const Duration(minutes: 1));
      expect(phone.mine, isEmpty);
    });

    test('a picture changed with the network away is told once it is back, also after a restart', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya'), phone = _Device(w, 'sam')..up = false;
      final b = await makeFriends([(maya, phone)]);
      me.setPicture(const ProfilePicture(sharp: 'c2hhcnA=', small: 'c21hbGw='));
      await w.clock.pass(const Duration(seconds: 3));
      Iterable<Envelope> told() => phone.mine.where((e) => e.kind == 'profile-mine' && e.body['m'] == 'picture');
      expect(told(), isEmpty);
      b[phone]!.dispose();
      phone.up = true;
      final again = phone.open();
      await again.start();
      await w.clock.pass(const Duration(minutes: 1));
      expect(told(), hasLength(2));
      expect(told().every((e) => phone.toKeep.contains(e.id)), isTrue);
      phone.mine.clear();
      await w.clock.pass(const Duration(hours: 1));
      expect(told(), isEmpty, reason: 'told once');
      for (final x in [b[maya]!, again]) {
        x.dispose();
      }
    });

    test('another device asking during handover suppresses a duplicate profile request', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = _Device(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await w.clock.pass(const Duration(minutes: 2));
      phone.mine.clear();
      phone.handingOver = true;
      phone.deliver(phone, Envelope(kind: OwnRoom.helloKind, body: const {'d': 'desk'}, ack: false));
      await w.clock.pass(const Duration(seconds: 40));
      expect(phone.mine.where(_asking), isEmpty, reason: 'the room is still handing over');
      // The desk asks what the phone holds of the profile before the phone asks it: only the vouches are asked.
      phone.deliver(phone, Envelope(kind: 'profile-mine', body: {'q': {for (final p in Me.ownParts) p: me.ownAt(p)}}));
      phone.handingOver = false;
      await w.clock.pass(const Duration(seconds: 20));
      expect([for (final e in phone.mine.where(_asking)) e.kind], ['vouch-mine']);
      for (final x in b.values) {
        x.dispose();
      }
    });

    test('what the app asks as it starts goes live, not kept; and not where another device\'s word that it is here has it asking already', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = _Device(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await w.clock.pass(const Duration(seconds: 30));
      final asked = phone.mine.where(_asking).toList();
      expect([for (final e in asked) e.kind], unorderedEquals(['vouch-mine', 'profile-mine']));
      expect(asked.where((e) => phone.toKeep.contains(e.id) || e.body['k'] != null), isEmpty);
      for (final x in b.values) {
        x.dispose();
      }

      // Started again, with another device's word that it is here heard before the asking was due.
      final again = _Device(VouchWorld(), 'sam');
      final c = await makeFriends([(VouchPort(again.world, 'maya'), again)]);
      again.deliver(again, Envelope(kind: OwnRoom.helloKind, body: const {'d': 'desk'}, ack: false));
      await again.world.clock.pass(const Duration(seconds: 50));
      final kept = again.mine.where(_asking).toList();
      expect(kept, hasLength(2), reason: 'asked once, by the word, not again as it started');
      expect(kept.every((e) => again.toKeep.contains(e.id) && e.body['k'] == 1), isTrue);
      for (final x in c.values) {
        x.dispose();
      }
    });
  });
}

/// Whether the account's other devices are asked what they have.
bool _asking(Envelope e) => (e.kind == 'vouch-mine' && e.body['q'] == 1) || (e.kind == 'profile-mine' && e.body['q'] is Map);

class _ObservedMoves extends Moves {
  bool get observed => hasListeners;
}

/// One device of an account that has others: what it tells them is written down, with whether it was to be kept for
/// the devices that are away ([toKeep], by id).
class _Device extends VouchPort implements BuddiesMine {
  _Device(super.world, super.name);
  final mine = <Envelope>[];
  final toKeep = <String>{};

  /// Whether the account's own room is still handing this device what it kept.
  @override
  bool handingOver = false;

  /// Whether the network is there.
  bool up = true;

  @override
  Future<bool> sendMine(Envelope envelope, {bool keep = true}) async {
    if (!up) return false;
    mine.add(envelope);
    if (keep) toKeep.add(envelope.id);
    return true;
  }
}
