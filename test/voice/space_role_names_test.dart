
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys, NetCrypto;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/ui/circles/new_circle.dart' show circleAdminInk, circleHueInk;
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/space_designs/space_design.dart' show SpaceCall, SpacePerson;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import '../support/circle_records.dart';
import '../support/space_call_harness.dart';
import '../support/space_store.dart';

/// Names in a circle's space take the colour of their highest coloured role in the circle: the chat had coloured them
/// by the space's own roles, so a role given in the circle never showed there.
class _Route implements VoiceRoute {
  _Route(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

const _maya = 'a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1';
const _theo = 'b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2';
const _sam = 'c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3';

Color? _inkOf(WidgetTester tester, String name) {
  final text = tester.widget<Text>(find.text(name).first);
  return text.style?.color;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));
  tearDown(() async {
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
  });

  testWidgets('space names follow role colours and reassignment without sharing mutable permissions', (tester) async {
    final h = await SpaceHarness.load(tester);
    final owner = NetKeys.generate();
    final channel = VoiceChannel.make('General', owner: NetCrypto.hex(owner.public));
    final store = MemoryHangoutStore()
      ..keepMessages(channel.chatRoom, [
        const HangoutMessage(id: '1', from: _maya, name: 'Maya Chen', text: 'Welcome all', at: 1),
        const HangoutMessage(id: '2', from: _theo, name: 'Theo Park', text: 'Thanks!', at: 2),
      ]);
    final room = HangoutRoom(channel: channel, route: _Route(owner.id), name: 'Me', signer: KeysSigner(owner), store: store);
    addTearDown(room.close);
    await room.open();
    await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'space-role-colour');
    final t = tester.element(find.byType(HangoutChat)).tokens;
    final before = room.roster;
    expect(before.nameColorOf(_maya), isNull);
    expect(before.nameColorOf(_theo), isNull);
    before.roleOf(_maya).perms.clear();
    expect(before.roleOf(_maya).perms, contains(Perm.chat));
    expect(before.can(_maya, Perm.chat), isTrue);

    final member = before.roleById(Role.member)!;
    expect(await room.saveRole(member.copyWith(color: '#1abc9c')), isTrue);
    await tester.pump();
    expect(_inkOf(tester, 'Maya Chen'), t.colorOf('#1abc9c'));
    expect(_inkOf(tester, 'Theo Park'), t.colorOf('#1abc9c'));
    expect(before.nameColorOf(_maya), isNull);

    expect(await room.setRole(_maya, Role.moderator), isTrue);
    await tester.pump();
    expect(_inkOf(tester, 'Maya Chen'), t.colorOf('#3498db'));
    expect(_inkOf(tester, 'Theo Park'), t.colorOf('#1abc9c'));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a name in a circle\'s chat is its highest coloured circle role\'s, and changes when a role is given', (tester) async {
    final h = await SpaceHarness.load(tester);
    final me = NetKeys.generate(), owner = NetKeys.generate();
    Circles.instance.signerOverride = KeysSigner(me);
    final leads = CircleRole.make('Leads', hue: 'rose');
    final readers = CircleRole.make('Readers', hue: 'amber');
    final general = CircleSpace(seed: '7b' * 32, name: 'General', kind: SpaceKind.text);
    final base = CircleManifest(owner: NetCrypto.hex(owner.public), version: 1, name: 'Book club', spaces: [general]);
    final first = base.next(extra: base.withRoles(roles: [leads, readers], assignments: {_maya: [leads.id, readers.id], _theo: [readers.id]}));
    final c = Circle(seed: '7' * 64, owner: NetCrypto.hex(owner.public), manifest: first);
    await Circles.instance.join(c);
    final channel = Circles.instance.bySeed(c.seed)!.channelOf(general);
    final at = DateTime(2026, 11, 19, 9).millisecondsSinceEpoch;
    final store = MemoryHangoutStore()
      ..keepRoster(channel.chatRoom, Roster.first(channel.owner))
      ..keepMessages(channel.chatRoom, [
        HangoutMessage(id: '1', from: _maya, name: 'Maya Chen', text: 'Welcome all', at: at),
        HangoutMessage(id: '2', from: _theo, name: 'Theo Park', text: 'Thanks!', at: at + 60000),
        HangoutMessage(id: '3', from: _sam, name: 'Sam Rivera', text: 'Hi', at: at + 120000),
      ]);
    final room = HangoutRoom(channel: channel, route: _Route(me.id), name: 'Me', signer: KeysSigner(me), store: store);
    await room.open();
    await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'space-role-names');
    final t = tester.element(find.byType(HangoutChat)).tokens;
    expect(_inkOf(tester, 'Maya Chen'), circleHueInk(t, 'rose'), reason: 'her highest coloured role, Leads');
    expect(_inkOf(tester, 'Theo Park'), circleHueInk(t, 'amber'));
    expect(_inkOf(tester, 'Sam Rivera'), isNot(circleHueInk(t, 'amber')), reason: 'no role, no colour');

    // Sam is made a Lead in the circle: his name changes, without the chat being opened again.
    final next = first.next(extra: first.withRoles(roles: [leads, readers], assignments: {_maya: [leads.id, readers.id], _theo: [readers.id], _sam: [leads.id]}));
    final said = await next.signedBy(owner.id, owner.public, (words) async => NetCrypto.sign(owner, words));
    await Circles.instance.heard(c, owner.id, {'t': 'circle', 'm': said.toJson()});
    await tester.pump();
    expect(_inkOf(tester, 'Sam Rivera'), circleHueInk(t, 'rose'));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an admin who holds a lower coloured role too is in the admins\' colour, in the chat and in the call', (tester) async {
    final h = await SpaceHarness.load(tester);
    final me = NetKeys.generate(), owner = NetKeys.generate();
    final ownerHex = NetCrypto.hex(owner.public);
    Circles.instance.signerOverride = KeysSigner(me);
    final leads = CircleRole.make('Leads', hue: 'rose'), readers = CircleRole.make('Readers', hue: 'amber');
    final general = CircleSpace(seed: '7c' * 32, name: 'General', kind: SpaceKind.text);
    final base = CircleManifest(owner: ownerHex, version: 1, name: 'Book club', spaces: [general], adminGrants: {_maya: NetCrypto.hex(NetCrypto.sign(owner, grantMessage(ownerHex, _maya)))});
    final manifest = base.next(extra: base.withRoles(roles: [leads, readers], assignments: {
      _maya: [readers.id],
      owner.id: [readers.id],
      // Given the lower role first.
      _theo: [readers.id, leads.id],
      _sam: [readers.id],
    }));
    await Circles.instance.join(Circle(seed: '8' * 64, owner: ownerHex, manifest: manifest));
    final channel = Circles.instance.bySeed('8' * 64)!.channelOf(general);
    final at = DateTime(2026, 12, 18, 9).millisecondsSinceEpoch;
    final names = {_maya: 'Maya Chen', owner.id: 'Jordan Lee', _theo: 'Theo Park', _sam: 'Sam Rivera'};
    final store = MemoryHangoutStore()
      ..keepRoster(channel.chatRoom, Roster.first(channel.owner))
      ..keepMessages(channel.chatRoom, [
        for (final (i, e) in names.entries.indexed) HangoutMessage(id: '$i', from: e.key, name: e.value, text: 'Hi', at: at + i * 60000),
      ]);
    final room = HangoutRoom(channel: channel, route: _Route(me.id), name: 'Me', signer: KeysSigner(me), store: store);
    await room.open();
    await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'space-role-names-admin');
    final t = tester.element(find.byType(HangoutChat)).tokens;
    final people = [for (final e in names.entries) SpacePerson(id: e.key, name: e.value)];
    final call = SpaceCall(channel: channel, people: people, levels: ValueNotifier(const {}), changes: room, room: room);
    final wanted = {_maya: circleAdminInk(t), owner.id: circleAdminInk(t), _theo: circleHueInk(t, 'rose'), _sam: circleHueInk(t, 'amber')};
    for (final p in people) {
      expect(_inkOf(tester, p.name), wanted[p.id], reason: '${p.name} in the chat');
      expect(callNameInk(t, call, p), wanted[p.id], reason: '${p.name} in the call');
    }
    await tester.pump(const Duration(seconds: 1));
  });
}
