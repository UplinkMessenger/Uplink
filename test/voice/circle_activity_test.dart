import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circle_keys.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel, VoiceRoute;

import '../support/space_store.dart';

// Only observe the call that starts the circle's renewal clock. No keys,
// signer, connection or actual renewal are needed.
class _Activity extends Fake implements CircleKeys {
  final noted = <String>[];

  @override
  bool lacking(String circle) => false;

  @override
  void noteSaid(String circle) => noted.add(circle);
}

class _Offline extends Fake implements VoiceRoute {
  @override
  String get me => '1' * 32;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final seed = 'a' * 64, writer = '2' * 32;
  final channel = VoiceChannel(seed: 'b' * 64, circle: seed, name: 'General');
  late _Activity activity;
  late MemoryHangoutStore store;
  late HangoutRoom room;
  late List<String> fresh;
  late int before;

  setUp(() {
    store = MemoryHangoutStore();
    activity = _Activity();
    fresh = [];
    before = DateTime.now().subtract(const Duration(hours: 3)).millisecondsSinceEpoch;
  });

  Future<void> begin() async {
    room = HangoutRoom(channel: channel, route: _Offline(), store: store, name: 'Me')
      ..circleKeys = activity
      ..onFresh = (messages) => fresh.addAll(messages.map((it) => it.id));
    addTearDown(() async {
      room.dispose();
      await pumpEventQueue();
      await store.seat.end();
    });
    await room.debugHear(const []);
    expect(room.isRead, isTrue);
  }

  Future<void> hear(Map<String, Object?> packet) async {
    await room.debugHear([(writer, packet)]);
    await store.seat.running.settled;
  }

  // v0.16.6 lib/voice/hangout.dart, the 'msg' branch of _heard calls
  // _noteSaid after _admit. The message timestamp never gates that call.
  test('a first message delivered hours late counts as circle activity', () async {
    await begin();
    await hear({'t': 'msg', 'id': 'first', 'at': before, 'n': 'Bee', 'x': 'Hello'});
    expect(room.messages.single.text, 'Hello');
    expect(fresh, ['first']);
    expect(activity.noted, [seed]);
  });

  // v0.16.6 reads stored rows directly in the constructor. _heardHistory
  // admits a writer's own history but does not call _noteSaid.
  test('restoring a circle and taking history do not count as another message', () async {
    store.keepMessages(channel.chatRoom, [HangoutMessage(id: 'stored', from: writer, name: 'Bee', text: 'Earlier', at: before)]);
    await begin();
    expect(room.messages.single.id, 'stored');
    expect(fresh, isEmpty);
    expect(activity.noted, isEmpty);

    final now = DateTime.now().millisecondsSinceEpoch;
    await hear({
      't': 'hist',
      'm': [
        {'id': 'past', 'f': writer, 'n': 'Bee', 'at': now, 'x': 'A recent copy'},
      ],
    });
    expect(room.messages.map((it) => it.id), ['stored', 'past']);
    expect(fresh, ['past']);
    expect(activity.noted, isEmpty);

    // Even a message older than the last row just drawn counts when delivered.
    await hear({'t': 'msg', 'id': 'late', 'at': before + 1, 'n': 'Bee', 'x': 'Delayed'});
    expect(room.messages.map((it) => it.id), ['stored', 'late', 'past']);
    expect(fresh, ['past', 'late']);
    expect(activity.noted, [seed]);
  });
}
