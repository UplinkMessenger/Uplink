// Only the media devices are silent substitutes. The app makes and receives
// ring, answer and cancellation envelopes, negotiates the call and publishes mute state.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart' as route;

import 'calls_device.dart';
import 'calls_peer.dart';
import 'peer.dart';

class _Quiet extends AppState {
  @override
  bool flag(String key, {bool fallback = true}) => key != 'sounds' && fallback;
}

class _Media implements VoiceMedia {
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {});
  final setup = <String>[];
  bool stopped = false;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async => stopped = true;
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => _Link(setup);
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

class _Link implements VoicePeer {
  _Link(this.setup);
  final List<String> setup;
  static const _opus = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\n';
  @override
  Future<String> makeOffer() async {
    setup.add('offer');
    return _opus;
  }

  @override
  Future<String> takeOffer(String sdp) async {
    expect(sdp, contains('opus/48000/2'));
    setup.add('answer');
    return _opus;
  }

  @override
  Future<void> takeAnswer(String sdp) async {
    expect(sdp, contains('opus/48000/2'));
    setup.add('accepted');
  }

  @override
  Future<void> addCandidate(Map<String, dynamic> candidate) async {}
  @override
  Future<void> close() async {}
}

class _Calls implements FriendCallsPort, CallNotes {
  _Calls(this.phone);
  final SignalPhone phone;
  final sent = <String>[], received = <String>[], notes = <String>[];
  final ids = <String>[];
  @override
  String get myId => phone.keys.id;
  @override
  route.Peer? peerOf(String id) => phone.byId(id);
  @override
  void note(String address, String words, {required bool out}) => notes.add('$address $out $words');

  @override
  Future<bool> send(route.Peer peer, Envelope envelope, {bool urgent = false}) async {
    sent.add(envelope.body['t'] as String);
    final result = await phone.board.send(peer, envelope, urgent: urgent, only: const {'hub'});
    return result.sent;
  }

  @override
  Future<void> sendMine(Envelope envelope) async {
    expect(await send(phone.self, envelope), isTrue);
  }
}

Future<void> calls(Peer p) async {
  final caller = p.role == 'a', answering = p.role == 'b';
  final phone = SignalPhone(p, account: caller ? 11 : 22, friend: caller ? 22 : 11);
  final name = caller ? 'Alex' : 'Maya', other = caller ? 'Maya' : 'Alex';
  final friend = Buddy(username: other.toLowerCase(), id: phone.other.id, key: base64Encode(phone.other.public), name: other);
  final list = contactList(friend, name.toLowerCase(), phone.keys.id);
  Buddies.instance = list;
  final port = _Calls(phone);
  final client = FriendCalls(port: port, notes: port);
  FriendCalls.instance = client;
  final silent = _Quiet();
  Sounds.instance.start(silent);
  final media = _Media();
  VoiceSession? session;
  final voice = Voice.instance;
  Future<void> join(VoiceChannel room, bool video) async {
    expect(video, isFalse);
    final call = session = VoiceSession(channel: room, route: HubVoiceRoute(phone.hub), media: media, name: name);
    await call.join();
  }

  final input = phone.board.received.listen((message) async {
    final e = message.envelope;
    if (e.kind != 'voice') return;
    expect(message.via, 'hub');
    expect(message.sealed, isTrue);
    final mine = message.peer.id == phone.keys.id;
    expect(mine, e.body['t'] == 'answered');
    expect(await Future<bool>.sync(() => client.received(message, mine: mine)), isTrue);
    port.ids.add(e.body['i'] as String);
    port.received.add(e.body['t'] as String);
  });
  try {
    await list.start();
    await phone.start();
    await p.barrier('phones');
    final known = list.byId(friend.id)!;
    if (caller) {
      expect(await client.call(known, join: join), isTrue);
      expect(client.ringingOut, isNotNull);
    } else {
      await waitForSignal('incoming call', () => voice.ringing != null && port.received.isNotEmpty);
      final ring = voice.ringing!;
      expect(ring.from, other);
      expect(ring.caller, friend.id);
      expect(ring.callId, port.ids.single);
      expect(ring.video, isFalse);
      expect(ring.channel.room, FriendCalls.channelWith(phone.keys.id, friend.id, '').room);
    }
    p.record('ring', caller ? client.rung.value?.ringing : voice.ringing?.from);
    await p.barrier('ringing');
    if (answering) {
      final ring = voice.ringing!;
      await joinRinging(client, ring);
      await join(ring.channel, ring.video);
    }
    if (caller || answering) {
      final call = session!;
      await waitForSignal('remote peer', () => call.members[friend.id]?.name == other);
      expect(call.members.length, 1);
      await Future<void>.sync(() => client.joined(call.channel));
      await waitForSignal('offer and answer', () => media.setup.contains(caller ? 'answer' : 'accepted'));
      expect(media.setup, caller ? ['answer'] : ['offer', 'accepted']);
      p.record('setup', media.setup.toList());
      p.record('members', call.members.values.map((m) => m.name).toList());
    } else {
      await waitForSignal('other device answered', () => port.received.contains('answered') && voice.ringing == null);
      expect(port.ids.last, port.ids.first);
      expect(media.setup, isEmpty);
    }
    await p.barrier('connected');
    expect(voice.ringing, isNull);
    expect(client.ringingOut, isNull);
    expect(port.notes, isEmpty);
    p.record('answered', [session?.joined ?? false, voice.ringing == null, port.notes.length]);

    // Both peers must see the other mute and unmute. Hold each state until
    // the far end has observed it, even on a busy machine.
    for (final muted in [true, false]) {
      if (session case final call?) {
        await Future<void>.sync(() => call.setMuted(muted, quiet: true));
        await waitForSignal('remote mute $muted', () => call.members[friend.id]?.muted == muted);
        expect(call.muted, muted);
        p.record('muted-$muted', [call.muted, call.members[friend.id]!.muted]);
      }
      await p.barrier('muted-$muted');
    }
    if (caller || answering) {
      final call = session!;
      if (caller) await waitForSignal('other peer left', () => call.members.isEmpty);
      await call.leave();
      await Future<void>.sync(() => client.left(call.channel));
      expect(call.joined, isFalse);
      expect(media.stopped, isTrue);
      session = null;
    }
    await p.barrier('left');
    p.record('left', [session == null, port.notes.length, media.stopped]);
    expect(port.notes, isEmpty);

    // A different call, cancelled by the caller before either device answers.
    late VoiceChannel pending;
    if (caller) {
      expect(await client.call(known, video: true, join: (room, video) async => pending = room), isTrue);
    } else {
      await waitForSignal('second incoming call', () => voice.ringing?.video == true);
    }
    await p.barrier('second');
    if (caller) {
      await Future<void>.sync(() => client.left(pending));
      await waitForSignal('cancel sent', () => port.sent.contains('cancel') && port.notes.isNotEmpty);
      expect(port.notes, ['@maya true Cancelled video call']);
    } else {
      await waitForSignal('cancel delivered', () => port.received.contains('cancel') && voice.ringing == null);
      expect(port.ids.last, port.ids[port.ids.length - 2]);
      expect(port.ids.last, isNot(port.ids.first));
      expect(port.notes, ['@alex false Missed video call']);
    }
    await p.barrier('cancelled');
    expect(
      port.sent,
      caller
          ? ['call', 'call', 'cancel']
          : answering
          ? ['answered']
          : <String>[],
    );
    expect(port.received, caller ? <String>[] : ['call', if (!answering) 'answered', 'call', 'cancel']);
    p.record('sent', port.sent);
    p.record('received', port.received);
    p.record('notes', port.notes);
  } finally {
    await input.cancel();
    await session?.leave();
    if (voice.ringing case final ring?) voice.clearRing(ring);
    await stopCalls(client);
    FriendCalls.instance = FriendCalls();
    list.dispose();
    Buddies.instance = null;
    await closePhone(phone);
    silent.dispose();
  }
}
