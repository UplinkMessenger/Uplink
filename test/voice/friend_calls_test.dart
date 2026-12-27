import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/voice.dart';

// Calling one friend (lib/voice/friend_calls.dart; GMFB-28, from the Uplink gap review: "Ring one friend with a voice
// or video call, the way you would a phone, without making a space first"). Two devices, each with its own stand-in for
// the routes; what one sends reaches the other as Voice would pass it on.

const _me = 'aaaa0000aaaa0000aaaa0000aaaa0000', _maya = 'bbbb1111bbbb1111bbbb1111bbbb1111';

class _Kept implements BuddiesPort {
  _Kept(this.list);
  final List<Map<String, Object>> list;
  @override
  Future<({String id, String key})> me() async => (id: _me, key: 'k');
  @override
  String? get username => 'me';
  @override
  String get displayName => 'Me';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => jsonEncode(list);
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => true;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

class _Port implements FriendCallsPort {
  _Port(this.myId);
  @override
  final String myId;
  final sent = <({String to, Envelope envelope, bool urgent})>[];
  final mine = <Envelope>[];
  bool reachable = true, sends = true;

  @override
  Peer? peerOf(String id) => reachable ? Peer(id: id, key: Uint8List(32)) : null;
  @override
  Future<bool> send(Peer peer, Envelope envelope, {bool urgent = false}) async {
    sent.add((to: peer.id, envelope: envelope, urgent: urgent));
    return sends;
  }

  @override
  Future<void> sendMine(Envelope envelope) async => mine.add(envelope);
}

class _Notes implements CallNotes {
  final lines = <({String address, String words, bool out})>[];
  @override
  void note(String address, String words, {required bool out}) => lines.add((address: address, words: words, out: out));
}

Received _from(String id, Envelope e) => Received(Peer(id: id, key: Uint8List(32)), e, 'hub');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Port port;
  late _Notes notes;
  late FriendCalls calls;

  setUp(() async {
    Buddies.instance = Buddies(_Kept([
      {'u': 'maya', 'i': _maya, 'k': 'k', 'n': 'Maya Chen', 's': 'yes'},
    ]));
    await Buddies.instance.start();
    port = _Port(_me);
    notes = _Notes();
    calls = FriendCalls(port: port, notes: notes);
    FriendCalls.instance = calls;
  });

  tearDown(() async {
    await calls.close();
    final r = Voice.instance.ringing;
    if (r != null) Voice.instance.clearRing(r);
    Buddies.instance = null;
    FriendCalls.instance = FriendCalls();
  });

  test('both sides work out the same call, and it is nobody\'s space', () {
    final a = FriendCalls.channelWith(_me, _maya, 'Maya'), b = FriendCalls.channelWith(_maya, _me, 'Me');
    expect(a.room, b.room);
    expect(a.key, b.key);
    expect(FriendCalls.isCall(a), isTrue);
    expect(a.hangout, isFalse, reason: 'no chat or roles of its own: the conversation is the chat');
    expect(FriendCalls.channelWith(_me, 'cccc', 'X').room, isNot(a.room));
  });

  test('calling: in the call, and the friend rung, urgently', () async {
    final events = <String>[];
    Analytics.heard = events.add;
    addTearDown(() => Analytics.heard = null);
    final maya = Buddies.instance.byId(_maya)!;
    VoiceChannel? joined;
    bool? withVideo;
    final rang = await calls.call(maya, video: true, join: (c, v) async {
      joined = c;
      withVideo = v;
    });
    expect(rang, isTrue);
    expect(joined!.room, FriendCalls.channelWith(_me, _maya, '').room);
    expect(withVideo, isTrue);
    final ring = port.sent.single;
    expect(ring.to, _maya);
    expect(ring.urgent, isTrue);
    expect(ring.envelope.body['t'], 'call');
    expect(ring.envelope.body['v'], true);
    expect(calls.ringingOut, ring.envelope.body['i']);
    expect(calls.rung.value, (buddy: maya, channel: joined!, video: true, ringing: true), reason: 'the call\'s page shows her');

    // Maya came in: answered, no line kept.
    expect(events, [UsageEvent.callStarted]);
    await calls.joined(joined!);
    await calls.joined(joined!);
    expect(events, [UsageEvent.callStarted, UsageEvent.callAnswered]);
    expect(calls.ringingOut, isNull);
    expect(calls.rung.value, isNull);
    await calls.left(joined!);
    expect(port.sent.length, 1, reason: 'an answered call is not called off');
    expect(notes.lines, isEmpty);
  });

  test('hanging up before an answer calls it off: the friend is told, and a line kept', () async {
    final maya = Buddies.instance.byId(_maya)!;
    late VoiceChannel c;
    await calls.call(maya, join: (ch, _) async => c = ch);
    final id = port.sent.single.envelope.body['i'];
    await calls.left(c);
    expect(port.sent.last.envelope.body, {'t': 'cancel', 'i': id});
    expect(notes.lines.single, (address: '@maya', words: 'Cancelled call', out: true));
  });

  test('a friend that can\'t be reached is not rung', () async {
    final events = <String>[];
    Analytics.heard = events.add;
    addTearDown(() => Analytics.heard = null);
    port.reachable = false;
    expect(await calls.call(Buddies.instance.byId(_maya)!, join: (_, _) async {}), isFalse);
    expect(events, [UsageEvent.callRingFailed]);
    expect(port.sent, isEmpty);
    expect(calls.rung.value, isNull);
  });

  test('where the ring could not be sent, the call stops showing them as rung', () async {
    port.sends = false;
    final shown = <bool>[];
    calls.rung.addListener(() => shown.add(calls.rung.value != null));
    expect(await calls.call(Buddies.instance.byId(_maya)!, join: (c, v) async {}), isFalse);
    expect(shown, [true, false]);
    expect(calls.ringingOut, isNull);
  });

  test('rung by a friend: it rings here; declined, the caller and this account\'s other devices are told', () async {
    final v = Voice.instance;
    expect(await calls.received(_from(_maya, Envelope(kind: 'voice', body: {'t': 'call', 'i': 'c1', 'v': false, 'n': 'Maya'})), mine: false), isTrue);
    final ring = v.ringing!;
    expect(ring.callId, 'c1');
    expect(ring.caller, _maya);
    expect(ring.from, 'Maya Chen', reason: 'the name kept for the friend here');
    expect(ring.channel.room, FriendCalls.channelWith(_me, _maya, '').room);

    await v.dismissRing();
    expect(v.ringing, isNull);
    expect(port.sent.single.to, _maya);
    expect(port.sent.single.envelope.body, {'t': 'decline', 'i': 'c1'});
    expect(port.mine.single.body, {'t': 'answered', 'i': 'c1'});
    expect(notes.lines, isEmpty, reason: 'declined here is not missed');
    expect(calls.rung.value, isNull);

    // Answered here, the call's page shows them until they are heard from; another call's end is not theirs.
    await calls.answered(ring);
    expect(calls.rung.value, (buddy: Buddies.instance.byId(_maya)!, channel: ring.channel, video: false, ringing: false));
    await calls.left(FriendCalls.channelWith(_me, 'cccc', 'X'));
    expect(calls.rung.value, isNotNull);
    await calls.left(ring.channel);
    expect(calls.rung.value, isNull);
  });

  test('called off by the friend before an answer: a missed call', () async {
    final v = Voice.instance;
    await calls.received(_from(_maya, Envelope(kind: 'voice', body: {'t': 'call', 'i': 'c2', 'v': true})), mine: false);
    await calls.received(_from(_maya, Envelope(kind: 'voice', body: {'t': 'cancel', 'i': 'c2'})), mine: false);
    expect(v.ringing, isNull);
    expect(notes.lines.single, (address: '@maya', words: 'Missed video call', out: false));
  });

  test('answered on another device of this account: it stops ringing here, with nothing missed', () async {
    final v = Voice.instance;
    await calls.received(_from(_maya, Envelope(kind: 'voice', body: {'t': 'call', 'i': 'c3'})), mine: false);
    // Only this account's own devices may say so.
    await calls.received(_from(_maya, Envelope(kind: 'voice', body: {'t': 'answered', 'i': 'c3'})), mine: false);
    expect(v.ringing?.callId, 'c3');
    await calls.received(_from(_me, Envelope(kind: 'voice', body: {'t': 'answered', 'i': 'c3'})), mine: true);
    expect(v.ringing, isNull);
    expect(notes.lines, isEmpty);
  });

  test('declined by the friend: the caller\'s call ends, and a line kept', () async {
    final maya = Buddies.instance.byId(_maya)!;
    await calls.call(maya, join: (_, _) async {});
    final id = port.sent.single.envelope.body['i'];
    // Someone else can't decline it.
    await calls.received(_from('cccc2222cccc2222cccc2222cccc2222', Envelope(kind: 'voice', body: {'t': 'decline', 'i': id})), mine: false);
    expect(calls.ringingOut, id);
    await calls.received(_from(_maya, Envelope(kind: 'voice', body: {'t': 'decline', 'i': id})), mine: false);
    expect(calls.ringingOut, isNull);
    expect(calls.ended.value, 'Maya Chen declined');
    expect(notes.lines.single, (address: '@maya', words: 'Declined · call', out: true));
  });

  test('a call from someone who is not a friend does not ring', () async {
    await calls.received(_from('dddd3333dddd3333dddd3333dddd3333', Envelope(kind: 'voice', body: {'t': 'call', 'i': 'c4'})), mine: false);
    expect(Voice.instance.ringing, isNull);
  });
}
