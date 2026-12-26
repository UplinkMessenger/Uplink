import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/signal.dart';

import 'inbox_signal_test.dart' show FakeHelper, settle;

/// Signal's @mentions: each U+FFFC the helper's words hold, named, with its place in the words now shown.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
  });
  const a = '5c6c3c8e-3b0f-4b5a-9a0e-1f2a3b4c5d6e';
  const b = '8a1c2b3d-0000-4000-8000-000000000001';

  /// A message with these [words], as it shows.
  Future<InboxMessage> said(String words, List<Map<String, Object?>>? mentions) async {
    final dir = Directory.systemTemp.createTempSync('signal-mentions');
    addTearDown(() => dir.deleteSync(recursive: true));
    final helper = FakeHelper()..linked = true;
    helper.answer = (r) => r['op'] == 'contacts' ? [{'aci': a, 'name': 'Esther'}, {'aci': b, 'name': '', 'number': '+15550100'}] : null;
    final s = Signal(link: () async => helper.lines, folder: dir.path);
    addTearDown(s.dispose);
    await s.start(AppState());
    await settle();
    helper.event({'ev': 'message', 'chat': 'g1', 'group': true, 'from': b, 'mine': false, 'ts': 1763200000000, 'text': words, 'media': const [], 'mentions': ?mentions});
    await settle();
    s.messagesOf('g1');
    await settle();
    return s.messagesOf('g1').single;
  }

  String at(InboxMessage got, int i) => got.text.substring(got.mentions[i].start, got.mentions[i].start + got.mentions[i].length);

  test('each placeholder named, later places moved by what the names add', () async {
    final got = await said('hi ￼ and ￼!', [
      {'start': 9, 'length': 1, 'aci': b},
      {'start': 3, 'length': 1, 'aci': a},
    ]);
    expect(got.text, 'hi @Esther and @+15550100!');
    expect(got.mentions.map((m) => m.user), [a, b]);
    expect(at(got, 0), '@Esther');
    expect(at(got, 1), '@+15550100');
  });

  test('someone nothing names is @Someone', () async {
    final got = await said('￼ look', [
      {'start': 0, 'length': 1, 'aci': 'c0ffee00-0000-4000-8000-000000000000'},
    ]);
    expect(got.text, '@Someone look');
    expect(got.mentions.single, const InboxMention(start: 0, length: 8, user: 'c0ffee00-0000-4000-8000-000000000000'));
  });

  test('offsets are UTF-16: an emoji before a mention', () async {
    final got = await said('😀 ￼', [
      {'start': 3, 'length': 1, 'aci': a},
    ]);
    expect(got.text, '😀 @Esther');
    expect(at(got, 0), '@Esther');
  });

  test('an older helper (no mentions) leaves the words as they are', () async {
    final got = await said('hi ￼', null);
    expect(got.text, 'hi ￼');
    expect(got.mentions, isEmpty);
  });

  test('a range over words, not a placeholder, is kept as it stands; a broken one is left out', () async {
    final got = await said('hi Esther', [
      {'start': 3, 'length': 6, 'aci': a},
      {'start': 8, 'length': 5, 'aci': b},
    ]);
    expect(got.text, 'hi Esther');
    expect(got.mentions.single, const InboxMention(start: 3, length: 6, user: a));
  });
}
