// Closing Telegram's real library, TDLib, with two clients open (lib/inbox/td_json.dart). No account is needed.
// It is skipped unless tool/build/build-tdlib.sh has built the library on this Mac.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/td_json.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('two native TDLib clients close and final events are drained without a sign-in', () async {
    if (!Platform.isMacOS || !File('build/tdlib/mac/libtdjson.dylib').existsSync()) {
      markTestSkipped('TDLib is not built on this computer (sh tool/build/build-tdlib.sh mac)');
      return;
    }
    final clients = [for (var i = 0; i < 2; i++) (await TdJson.start())!];
    final events = <String>[];
    final updates = <Future<void>>[];
    for (final c in clients) {
      final wait = Completer<void>();
      updates.add(wait.future);
      c.heard.listen((line) {
        final m = jsonDecode(line) as Map;
        if (m['@type'] == 'updateAuthorizationState') {
          final type = (m['authorization_state'] as Map)['@type'] as String;
          events.add(type);
          if (!wait.isCompleted) wait.complete();
        }
      });
      c.say(jsonEncode({'@type': 'getAuthorizationState'}));
    }
    await Future.wait(updates).timeout(const Duration(seconds: 3));
    unawaited(clients.first.close());
    await Future.wait([TdJson.shutdown(), TdJson.shutdown()]).timeout(const Duration(seconds: 5));
    expect(events.where((e) => e == 'authorizationStateClosed').length, 2);
    expect(await TdJson.start(), isNull);
  });
}
