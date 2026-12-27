
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/friends.dart' show Friends;
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/own_links.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:ghost_messaging/net/own_room.dart' show OwnRoom;
import 'package:ghost_messaging/standalone/chats.dart' show UsernameChats;
import 'package:uplink_crypto/packet.dart';

import '../support/fake_friends.dart' show FakePort;
import '../support/vouch_world.dart';

/// Friends shares this phone's running core and connection with its profile.
class _OnPhone extends FakePort {
  _OnPhone(this.phone, UsernameChats chats) : super(phone.name, chats: chats, keys: phone.keys);
  final VouchDevice phone;

  @override
  AppCore get seat => phone.seat;
  @override
  Listenable get changed => phone.hub.state;
}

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

  test('switching profiles cancels a background words merge and reports an interrupted request', () async {
    final me = await device();
    final merge = me.syncOwnWords();
    final lookup = expectLater(me.heldName(), throwsA(isA<MeError>().having((e) => e.unheard, 'unheard', isTrue)));
    await me.start(MemoryMeStore()..set('me_username', 'sam'), ValueNotifier(0), () => null);
    await merge;
    await lookup;
    expect(me.username, 'sam');
  });

  test('the username kept here is known from the first moment, before the core has read the profile', () async {
    final me = Me.forTest();
    final starting = me.start(MemoryMeStore()..set('me_username', 'sam'), ValueNotifier(0), () => null);
    expect(me.started, isTrue);
    expect(me.username, 'sam');
    await starting;
    expect(me.username, 'sam');
  });

  test('callsign changes and undo sync independently and cannot cross accounts', () async {
    final first = MemoryMeStore()..set('acct_address', 'ACCOUNT-one');
    final other = MemoryMeStore()..set('acct_address', 'account-one');
    final mac = Me.forTest(), phone = Me.forTest();
    await mac.start(first, ValueNotifier(0), () => null);
    await phone.start(other, ValueNotifier(0), () => null);
    final changed = <String>[];
    mac.ownChanged.listen(changed.add);
    final owner = mac.callsignOwner;
    await mac.setCallsignKey(owner, 'orbit-42');
    await pumpEventQueue();
    expect(changed, ['callsign']);
    final at = mac.ownAt('callsign'), sign = joined(await mac.ownPieces('callsign'));
    expect(sign, {'key': 'orbit-42'});
    expect(await phone.takeOwn('callsign', at, sign), isTrue);
    expect(phone.callsignKey(owner), 'orbit-42');
    expect(await phone.takeOwn('callsign', at + 1, {'key': 'invalid'}), isFalse);
    expect(await phone.takeOwn('callsign', at + 1, {}), isFalse);
    expect(phone.ownAt('callsign'), at);
    await phone.setCallsignKey(owner, owner);
    expect(await phone.takeOwn('callsign', at, sign), isFalse);
    expect(await mac.takeOwn('callsign', phone.ownAt('callsign'), joined(await phone.ownPieces('callsign'))), isTrue);
    expect(mac.callsignKey(owner), owner);
    expect(mac.ownAt('words'), 0);
    final simultaneous = mac.ownAt('callsign') + 1;
    for (final (device, first, second) in [(mac, 'orbit-17', 'orbit-55'), (phone, 'orbit-55', 'orbit-17')]) {
      await device.takeOwn('callsign', simultaneous, {'key': first});
      await device.takeOwn('callsign', simultaneous, {'key': second});
      expect(device.callsignKey(owner), 'orbit-55');
    }
    first.set('acct_address', 'account-two');
    await mac.setCallsignKey(owner, 'orbit-100');
    expect(mac.ownAt('callsign'), 0);
    expect(mac.callsignKey(owner), 'orbit-55');
    expect(mac.callsignKey(mac.callsignOwner), 'account-two');
  });

  test('a picture, banner and status changed on the Mac are taken on the phone, and an older telling is not', () async {
    final mac = await device(), phone = await device();
    final changed = <String>[];
    mac.ownChanged.listen(changed.add);
    await mac.setPicture(const ProfilePicture(sharp: 'c2hhcnA=', small: 'c21hbGw=', full: 'ZnVsbA=='));
    await mac.setBanner('YmFubmVy');
    await mac.setProfile(displayName: 'Sam', bio: 'hi', status: 'Out walking');
    await mac.setOwnLinks([const OwnLink('Site', 'https://example.com')]);
    await pumpEventQueue();
    expect(changed, containsAll(['picture', 'banner', 'words']));

    // The picture goes in two pieces: the small one and the sharp one apart.
    expect(await mac.ownPieces('picture'), hasLength(2));
    for (final part in changed.toSet()) {
      expect(await phone.takeOwn(part, mac.ownAt(part), joined(await mac.ownPieces(part))), isTrue, reason: part);
    }
    expect((phone.picture, phone.pictureSharp), ('c21hbGw=', 'c2hhcnA='));
    expect(phone.pictureOwn, 'c2hhcnA=', reason: 'the larger one stays the Mac\'s own');
    expect(phone.banner, 'YmFubmVy');
    expect((phone.displayName, phone.bio, phone.status), ('Sam', 'hi', 'Out walking'));
    expect(phone.ownLinks.single.address, 'https://example.com');

    // Told again: nothing new.
    expect(await phone.takeOwn('picture', mac.ownAt('picture'), joined(await mac.ownPieces('picture'))), isFalse);
    // The phone changes its status after: the Mac's older words don't take it back.
    final before = mac.ownAt('words');
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await phone.setProfile(status: 'Home');
    expect(phone.ownAt('words'), greaterThan(before));
    expect(await phone.takeOwn('words', before, joined(await mac.ownPieces('words'))), isFalse);
    expect(phone.status, 'Home');
    // And the picture taken away on the Mac is taken away on the phone.
    await mac.setPicture(null);
    expect(await mac.ownPieces('picture'), [
      {'p': ''},
    ]);
    expect(await phone.takeOwn('picture', mac.ownAt('picture'), joined(await mac.ownPieces('picture'))), isTrue);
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
    expect(await other.takeOwn('picture', 1, joined(await old.ownPieces('picture'))), isTrue);
    expect(await old.takeOwn('picture', 1, {'p': 'b3RoZXI='}), isFalse, reason: 'neither is known to be the newer');
    // A legacy status is read from disk at startup, before any edits.
    store.set('me_status', 'Out');
    await old.start(store, ValueNotifier(0), () => null);
    expect(old.ownAt('words'), 1);
  });

  test('saving the profile page with nothing changed tells nobody', () async {
    final me = await device();
    await me.setProfile(displayName: 'Sam', bio: '', status: '');
    final changed = <String>[];
    me.ownChanged.listen(changed.add);
    await me.setProfile(displayName: 'Sam', bio: '', status: '');
    await me.setBanner(me.banner);
    await pumpEventQueue();
    expect(changed, isEmpty);
  });

  test('what cannot be one is passed over', () async {
    final me = await device();
    expect(await me.takeOwn('banner', 5, {'bp': 'not base64!'}), isFalse);
    expect(await me.takeOwn('picture', 5, {'p': 42}), isFalse);
    expect(await me.takeOwn('nothing', 5, {}), isFalse);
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
      final maya = VouchPort(w, 'maya'), phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await phone.hears('desk');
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
      final phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await phone.hears('desk');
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
      final phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await phone.hears('desk');
      await w.clock.pass(const Duration(minutes: 2));
      phone.went.clear();
      Envelope here(String device) => Envelope(kind: OwnRoom.helloKind, body: {'d': device}, ack: false);
      maya.deliver(phone, here('desk'));
      await w.clock.pass(const Duration(minutes: 1));
      expect(phone.told, isEmpty, reason: 'a friend saying so asks nothing');

      // The room hands the phone what it kept, oldest first: the Mac's word that it is here, then a picture told after it.
      final at = DateTime.now().millisecondsSinceEpoch + 1000;
      Envelope piece(int i, Map<String, Object> body) => Envelope(kind: 'profile-mine', body: {'m': 'picture', 't': at, 'i': i, 'of': 2, ...body});
      phone.deliver(phone, here('desk'));
      phone.deliver(phone, piece(0, {'p': 'c21hbGw='}));
      phone.deliver(phone, piece(1, {'pp': 'c2hhcnA='}));
      await pumpEventQueue();
      expect(me.ownAt('picture'), at);
      expect(phone.told, isEmpty, reason: 'not asked as the word came');
      // And a vouch list a little later, while the asking waits: it waits on.
      await w.clock.pass(const Duration(seconds: 6));
      phone.deliver(phone, Envelope(kind: 'vouch-mine', body: const {'v': []}));
      await w.clock.pass(const Duration(seconds: 6));
      expect(phone.told, isEmpty, reason: 'put off by the vouch list');
      await w.clock.pass(const Duration(seconds: 6));
      expect(phone.told, hasLength(2));
      final gave = phone.told.singleWhere((e) => e.kind == 'vouch-mine'), asked = phone.told.singleWhere((e) => e.kind == 'profile-mine');
      expect(gave.body['q'], 1, reason: 'asked what it gave, and told what this one gave');
      expect((asked.body['q'] as Map)['picture'], at, reason: 'asked with the picture handed after the word, not the one before it');
      expect(phone.toKeep, containsAll([gave.id, asked.id]), reason: 'kept for the Mac where it is away again');
      // A device coming into the room is handed every word of the others' that they are here, at once: asked once.
      phone.deliver(phone, here('tablet'));
      await w.clock.pass(const Duration(seconds: 20));
      expect(phone.told, hasLength(2));
      for (final x in b.values) {
        x.dispose();
      }
    });

    test('a device that asks is told the parts it is behind on, and one that is ahead is asked back', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await phone.hears('desk');
      await me.setBanner('YmFubmVy');
      // The phone is told it is behind on the banner only.
      phone.deliver(phone, Envelope(kind: 'profile-mine', body: {'q': {'words': me.ownAt('words'), 'picture': me.ownAt('picture') + 99999999, 'banner': 0}}));
      await pumpEventQueue();
      final told = phone.told.where((e) => e.kind == 'profile-mine').map((e) => e.body).toList();
      expect(told.where((t) => t['m'] == 'banner').single['bp'], 'YmFubmVy');
      expect(told.where((t) => t['m'] == 'words'), isEmpty);
      expect(told.where((t) => t['q'] is Map), hasLength(1), reason: 'the asker has a newer picture: asked for it');
      // What it is told is kept for the devices that are away; the asking back goes to those in the room now.
      final sent = phone.told.where((e) => e.kind == 'profile-mine');
      // Asked as the Mac started (no 'k'): it is in the room now, and nothing of it is kept.
      expect([for (final e in sent) (e.body['m'] ?? 'asked', phone.toKeep.contains(e.id))], unorderedEquals([('banner', false), ('asked', false)]));

      for (final x in b.values) {
        x.dispose();
      }
    });

    test('a device asked by one that heard it is here, kept for it, answers kept; asked as the other started, it answers live', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await phone.hears('desk');
      await me.setBanner('YmFubmVy');
      phone.deliver(phone, Envelope(kind: 'profile-mine', body: {'q': {'words': me.ownAt('words'), 'picture': me.ownAt('picture'), 'banner': 0}, 'k': 1}));
      phone.deliver(phone, Envelope(kind: 'vouch-mine', body: const {'v': [], 'q': 1, 'k': 1}));
      await pumpEventQueue();
      final banner = phone.told.singleWhere((e) => e.body['m'] == 'banner');
      expect(phone.toKeep, contains(banner.id));
      for (final x in b.values) {
        x.dispose();
      }
    });

    test('disposing friends lets go of what was to be told', () async {
      final world = VouchWorld();
      final phone = VouchDevice(world, 'sam'), friends = phone.open();
      await friends.start();
      await world.clock.pass(const Duration(minutes: 1));
      phone.went.clear();
      await me.setBanner('Zmlyc3Q=');
      await world.clock.pass(const Duration(seconds: 3));
      expect(phone.told.single.kind, 'profile-mine');
      expect(phone.told.single.body['m'], 'banner');
      phone.went.clear();
      await me.setBanner('cGVuZGluZw==');
      await pumpEventQueue();
      friends.dispose();
      await world.clock.pass(const Duration(minutes: 1));
      expect(phone.told, isEmpty);
    });

    test('closing friends while storage is opening does not reattach the old account', () async {
      final world = VouchWorld();
      final phone = VouchDevice(world, 'sam'), friends = phone.open();
      final opening = friends.start();
      friends.dispose();
      await opening;
      expect(friends.started, isFalse);
      await world.clock.pass(const Duration(minutes: 1));
      expect(phone.told, isEmpty);
    });

    test('a picture changed with the network away is told once it is back, also after a restart', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya'), phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await phone.hears('desk');
      await phone.hub.stop();
      await me.setPicture(const ProfilePicture(sharp: 'c2hhcnA=', small: 'c21hbGw='));
      await w.clock.pass(const Duration(seconds: 3));
      Iterable<Envelope> told() => phone.told.where((e) => e.kind == 'profile-mine' && e.body['m'] == 'picture');
      expect(told(), isEmpty);
      b[phone]!.dispose();
      final again = phone.open();
      await again.start();
      await w.clock.pass(const Duration(minutes: 1));
      expect(told(), hasLength(2));
      expect(told().every((e) => phone.toKeep.contains(e.id)), isTrue);
      phone.went.clear();
      await w.clock.pass(const Duration(hours: 1));
      expect(told(), isEmpty, reason: 'told once');
      for (final x in [b[maya]!, again]) {
        x.dispose();
      }
    });

    test('another device asking during handover suppresses a duplicate profile request', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      // A device's greeting goes to Friends too. The room cannot finish
      // handing over until the conversations can take their copy.
      final chats = UsernameChats(buddies: () => b[phone]!.all, seat: phone.seat);
      await chats.open();
      addTearDown(chats.close);
      final friends = Friends(_OnPhone(phone, chats));
      await friends.start();
      addTearDown(friends.shutdown);
      await phone.hears('desk');
      await w.clock.pass(const Duration(minutes: 2));
      phone.went.clear();
      final done = await phone.handedMore();
      phone.deliver(phone, Envelope(kind: OwnRoom.helloKind, body: const {'d': 'desk'}, ack: false));
      await w.clock.pass(const Duration(seconds: 40));
      expect(phone.told.where(_asking), isEmpty, reason: 'the room is still handing over');
      // The desk asks what the phone holds of the profile before the phone asks it: only the vouches are asked.
      phone.deliver(phone, Envelope(kind: 'profile-mine', body: {'q': {for (final p in Me.ownParts) p: me.ownAt(p)}}));
      done();
      await w.clock.pass(const Duration(seconds: 20));
      expect(phone.own!.handingOver, isFalse);
      expect([for (final e in phone.told.where(_asking)) e.kind], ['vouch-mine']);
      for (final x in b.values) {
        x.dispose();
      }
    });

    test('what the app asks as it starts goes live, not kept; and not where another device\'s word that it is here has it asking already', () async {
      final w = VouchWorld();
      final maya = VouchPort(w, 'maya');
      final phone = VouchDevice(w, 'sam');
      final b = await makeFriends([(maya, phone)]);
      await phone.hears('desk');
      await w.clock.pass(const Duration(seconds: 30));
      final asked = phone.told.where(_asking).toList();
      expect([for (final e in asked) e.kind], unorderedEquals(['vouch-mine', 'profile-mine']));
      expect(asked.where((e) => phone.toKeep.contains(e.id) || e.body['k'] != null), isEmpty);
      for (final x in b.values) {
        x.dispose();
      }

      // Started again, with another device's word that it is here heard before the asking was due.
      final again = VouchDevice(VouchWorld(), 'sam');
      final c = await makeFriends([(VouchPort(again.world, 'maya'), again)]);
      await again.hears('desk');
      again.deliver(again, Envelope(kind: OwnRoom.helloKind, body: const {'d': 'desk'}, ack: false));
      await again.world.clock.pass(const Duration(seconds: 50));
      final kept = again.told.where(_asking).toList();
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
