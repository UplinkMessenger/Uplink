// A and B are disposable installs. Only the OS preferences are in memory.
// The UI drives the request and acceptance. DMs use both clients' real stores.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:uplink_core/uplink_core.dart' show OwnHow;
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../tool/ci/journey_step.dart';
import '../support/list_harness.dart';
import '../support/relay_pairs.dart';
import '../support/request_journey.dart';
import 'friends_live_kit.dart';
import 'live_kit.dart';

void _step(JourneyStep step) => debugPrintSynchronously(step.marker);

void main() {
  setUp(friendsSetUpAll);
  for (final (left, right) in relayPairs(Platform.environment['UPLINK_LIVE_RELAYS'] ?? '')) {
    testWidgets(
      '${left.code} ↔ ${right.code} request, accept, DMs, receipts and video call declined from the ring card',
      (tester) async {
        _step(JourneyStep.startSender);
        final a = await networkStep(tester, () => LiveFriend.up(left));
        _step(JourneyStep.startReceiver);
        final b = await networkStep(tester, () => LiveFriend.up(right));
        try {
          _step(JourneyStep.lookup);
          await requestThroughUi(tester, a: a.buddies, b: b.buddies, from: a.username, to: b.username, address: b.username, receivedAs: a.username, recordStep: _step);
          _step(JourneyStep.verifyContacts);
          expect(a.buddies.friends.single.id, b.id);
          expect(b.buddies.friends.single.id, a.id);
          await networkStep(tester, () async {
            await until(
              () => a.friends.isFriend('@${b.username}') && b.friends.isFriend('@${a.username}'),
              () => 'DM service missed the accepted request',
            );
            for (final (sender, receiver) in [(a, b), (b, a)]) {
              _step(sender == a ? JourneyStep.outboundMessageAndReceipt : JourneyStep.replyAndReceipt);
              final words = 'A/B ${sender.relay.code} → ${receiver.relay.code} 🌍';
              final to = '@${receiver.username}', from = '@${sender.username}';
              expect(await sender.friends.sendText(to, words), isTrue);
              await until(
                () => receiver.said(from).contains((words, false)) && sender.rows(to).any((r) => r.body == words && r.state == 'delivered'),
                () => '$words missing from receiver or never marked delivered',
              );
            }
            expect(a.rows('@${b.username}'), hasLength(2));
            expect(b.rows('@${a.username}'), hasLength(2));
          });
          debugPrint('${left.code} ↔ ${right.code}: both messages delivered');
          _step(JourneyStep.dial);
          await _ringAndDecline(tester, a, b);
          _step(JourneyStep.releaseNames);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.runAsync(() async {
            try {
              final released = await Future.wait([a.releaseName(), b.releaseName()]);
              expect(released, [true, true], reason: 'Both disposable usernames should be released');
            } finally {
              await Future.wait([a.stop(), b.stop()]);
            }
          });
          await tester.pump(const Duration(seconds: 5));
        }
      },
      skip: !live,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}

class _CallPort implements FriendCallsPort {
  _CallPort(this.device, this.network);
  final LiveFriend device;
  final Zone network;

  @override
  String get myId => device.id;
  @override
  Peer? peerOf(String id) => device.byId(id);
  @override
  Future<bool> send(Peer peer, Envelope envelope, {bool urgent = false}) =>
      network.run(() async => (await device.board.send(peer, envelope, urgent: urgent)).sent);
  @override
  Future<void> sendMine(Envelope envelope) async {
    if (device.mine case final key?) await device.board.sendToOwn(envelope, key: key, hubOnly: true, room: OwnHow.kept);
  }
}

/// The two devices share a test isolate. Switch the foreground contact list
/// only after A has dialled. Deliver the actual packets the switchboards
/// received. The Chrome test covers joining media in a separate call.
Future<void> _ringAndDecline(WidgetTester tester, LiveFriend a, LiveFriend b) async {
  // The Decline button invokes send from the widget clock. Keep transport
  // work on the real clock, including the background work after the tap.
  final network = (await tester.runAsync(() async => Zone.current))!;
  final caller = FriendCalls(port: _CallPort(a, network)), callee = FriendCalls(port: _CallPort(b, network));
  final saved = FriendCalls.instance;
  final voice = Voice.instance;
  final incoming = <Received>[], replies = <Received>[];
  final sa = network.run(() => a.board.received.where((r) => r.peer.id == b.id && r.envelope.kind == 'voice').listen(replies.add));
  final sb = network.run(() => b.board.received.where((r) => r.peer.id == a.id && r.envelope.kind == 'voice').listen(incoming.add));
  VoiceChannel? joined;
  try {
    final sheet = await loadSheet(tester);
    Buddies.instance = a.buddies;
    final sent = await tester.runAsync(
      () => caller
          .call(
            a.buddies.friends.single,
            video: true,
            join: (c, video) async {
              expect(video, isTrue);
              joined = c;
            },
          )
          .timeout(const Duration(seconds: 20)),
    );
    expect(sent, isTrue);
    await waitForUi(tester, 'incoming call', () => incoming.isNotEmpty);
    _step(JourneyStep.ringCard);
    Buddies.instance = b.buddies;
    FriendCalls.instance = callee;
    expect(await callee.received(incoming.single, mine: false), isTrue);
    expect(voice.ringing?.callId, caller.ringingOut);
    expect(voice.ringing?.channel.room, joined!.room);
    debugPrint('${b.relay.code}: incoming call received');
    await pumpScreen(tester, sheet, const RingCard(), AppState());
    expect(find.text('Video call'), findsOneWidget);
    _step(JourneyStep.decline);
    await tester.tap(find.byKey(const ValueKey('ring-decline')));
    await waitForUi(tester, 'decline returned to caller', () => replies.isNotEmpty && find.text('Video call').evaluate().isEmpty);
    expect(voice.ringing, isNull);
    Buddies.instance = a.buddies;
    expect(await tester.runAsync(() => caller.received(replies.single, mine: false)), isTrue);
    expect(caller.ringingOut, isNull);
    expect(caller.ended.value, endsWith(' declined'));
    debugPrint('${a.relay.code}: decline received');
  } finally {
    if (voice.ringing case final ring?) voice.clearRing(ring);
    FriendCalls.instance = saved;
    Buddies.instance = null;
    await tester.runAsync(() async {
      if (joined != null) await caller.left(joined!);
      await caller.close();
      await callee.close();
      await sa.cancel();
      await sb.cancel();
    });
  }
}
