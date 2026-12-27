import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/remote_call.dart';

class _Starting extends FriendCalls {
  final ringing = Completer<void>();
  final ready = Completer<void>();

  @override
  Future<void> start() {
    ringing.complete();
    return ready.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('shared choices can read and apply people while ringing starts', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    final app = AppState();
    const kept = '{"v":{"amy":0.5},"m":["ben"]}';
    app.keep('voice_people', kept);
    final before = FriendCalls.instance, calls = _Starting();
    FriendCalls.instance = calls;
    addTearDown(() async {
      FriendCalls.instance = before;
      RemoteCall.instance.dispose();
      await AppCore.of(app).end();
    });

    final starting = Voice.instance.start(app);
    try {
      final people = sharedParts(app).singleWhere((part) => part.id == 'silenced');
      expect(people.ready, isFalse, reason: 'the list must not sync as empty while the first snapshot is pending');
      // Voice loads the core's space list before it starts ringing.
      await calls.ringing.future;
      expect(calls.ready.isCompleted, isFalse);
      expect(people.ready, isTrue);
      expect(people.read(), {'ben': true});
      people.apply({'ben': true});
      expect(app.choice('voice_people', ''), kept);
      people.apply({'ben': true, 'cy': true});
    } finally {
      calls.ready.complete();
      await starting;
    }
    expect(Voice.instance.volumeOf('amy'), 0.5);
    expect(Voice.instance.silencedIds, {'ben', 'cy'});
    expect(jsonDecode(app.choice('voice_people', '')), {
      'v': {'amy': 0.5},
      'm': ['ben', 'cy'],
    });
  });
}
