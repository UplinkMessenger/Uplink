import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import '../support/space_store.dart';
import '../support/circle_records.dart';
import '../support/recorded_circle.dart';

/// A circle's members: whoever added a file is one, and everyone once seen stays one after they have gone.
void main() {
  test('someone who only added a file is a member, and is still one when the file list is not at hand', () async {
    final circles = Circles.instance;
    addTearDown(circles.clear);
    final me = KeysSigner(NetKeys.generate());
    final c = Circle(
      seed: 'c' * 64,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', spaces: [CircleSpace(seed: 'd' * 64, name: 'Drop', kind: SpaceKind.files)]),
    );
    await circles.join(c);
    final drop = c.channels.single;
    final file = SpaceFile(id: '1' * 32, name: 'cat.heic', size: 10, mime: FileKind.mimeOf('cat.heic'), sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'kevin1', byName: 'Kevin', at: 1);
    final entry = LoggedOp(seq: 1, by: file.by, at: file.at, op: FileOp.add(file));
    expect(await circles.running.filesBegin(
      space: 1, room: (seed: drop.seed, owner: drop.owner, key: me.publicKey, own: false, roster: null, circle: c.seed, roomHash: null),
      held: jsonEncode({'log': [entry.toJson()]}), restored: 0,
    ), isTrue);
    await circles.settled;
    expect(circlePeople(c).map((p) => p.name), contains('Kevin'));
    // The list of files gone from this device (another start of the app, before it is read): Kevin is still a member.
    await circles.running.filesEnd(1);
    await circles.settled;
    expect(circles.seenIn(c)['kevin1'], 'Kevin');
    expect(circlePeople(c).map((p) => p.name), contains('Kevin'));
  });

  test('someone of another circle in a blend is listed while it lasts, and gone with it', () async {
    final keys = NetKeys.generate();
    final circles = Circles.instance;
    addTearDown(() async {
      Voice.instance.clearHangouts();
      await circles.clear();
    });
    final ended = recordedCircle();
    final lounge = ended.spaces.single.withBlendHost(newBlend());
    final blended = Circle(
      seed: ended.seed,
      owner: ended.owner,
      manifest: CircleManifest(owner: ended.owner, version: 1, name: 'Night Owls', spaces: [lounge]),
    );
    await circles.join(blended);
    final ch = blended.channels.single;
    expect(ch.blend, isTrue);
    const rockets = BlendTag(id: '0123456789ab', name: 'Rockets', hue: 'coral');
    final store = MemoryHangoutStore(circles.seat)
      ..keepMessages(ch.chatRoom, [
        const HangoutMessage(id: '1', from: 'ava1', name: 'Ava', text: 'hi', at: 1, circle: BlendTag(id: blendHostId, name: 'Night Owls')),
        const HangoutMessage(id: '2', from: 'ben1', name: 'Ben', text: 'hello from Rockets', at: 2, circle: rockets),
      ]);
    Voice.instance.putHangout(HangoutRoom(channel: ch, route: _NoRoute(keys.id), name: 'Me', signer: KeysSigner(keys), store: store));
    await pumpEventQueue();
    await circles.settled;

    expect(circlePeople(circles.bySeed(blended.seed)!).map((p) => p.name), containsAll(['Ava', 'Ben']), reason: 'in the blend now');
    expect(circles.seenIn(blended).keys, contains('ava1'));
    expect(circles.seenIn(blended).keys, isNot(contains('ben1')), reason: 'not kept as one of its own');

    // An earlier build kept Ben as seen; then the blend ended, its messages kept, the space the host's alone again.
    circles.noteSeen(blended, {'ben1': 'Ben'});
    expect(ended.channels.single.blend, isFalse);
    await circles.fromAccount([ended.toJson()]);
    await circles.settled;
    expect(circles.bySeed(ended.seed)!.manifest.version, ended.manifest.version);
    expect(circles.bySeed(ended.seed)!.channels.single.blend, isFalse);
    final names = circlePeople(ended).map((p) => p.name);
    expect(names, contains('Ava'));
    expect(names, isNot(contains('Ben')), reason: 'the blend ended: no longer listed');
    expect(circles.seenIn(blended).keys, isNot(contains('ben1')), reason: 'and no longer kept as seen');
    expect(circles.seenIn(blended).keys, contains('ava1'));
  });
}

class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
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
