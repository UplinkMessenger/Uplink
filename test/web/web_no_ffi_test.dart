import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/td_json_web.dart' as web_td;
import 'package:ghost_messaging/inbox/telegram.dart';

/// What reaches C through `dart:ffi` is in two halves each: a build for a browser can't
/// so much as name `dart:ffi`, so the browser's half says "not here" the way a build without the library always has.
/// That nothing else names `dart:ffi` is one of the release guards (test/source_guards_test.dart).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
  });

  test('TDLib in a browser: no library, so Telegram says it isn\'t in this build', () async {
    expect(await web_td.TdJson.start(), isNull);
    final tg = Telegram(apiId: 12345, apiHash: 'hash', folder: '/tmp/tg', transport: web_td.TdJson.start);
    await tg.start(AppState());
    expect(tg.state, InboxState.signedOut);
    await tg.begin();
    expect(tg.state, InboxState.unavailable);
    expect(tg.error, 'Telegram isn\'t in this build of the app.');
  });
}
