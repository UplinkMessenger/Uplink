// Choosing a chat's background (lib/ui/look/background_picker.dart): pictures, and sending it to the other person, which
// happens once, on leaving the page, and has to be turned on first for someone not known to use Uplink.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/look/background_picker.dart';
import 'package:glacier/glacier.dart';

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sky = Person(address: '5550101', name: 'Sky');
  const max = Person(address: '5550102', name: 'Max');
  const thread = BackgroundPicker(thread: 44, who: 'Sky', people: [sky]);
  const picture = 'content://photos/1';
  final calls = <MethodCall>[];
  List<dynamic> sent(String method) => [
    for (final c in calls)
      if (c.method == method) c.arguments,
  ];
  late AppState app;
  bool? known;
  bool failSend = false, failImport = false;
  Future<List<String>>? selection;
  Future<String?>? imported;

  setUp(() {
    known = true;
    failSend = failImport = false;
    selection = null;
    imported = null;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (
      call,
    ) async {
      calls.add(call);
      switch (call.method) {
        case 'ghostPeers':
          return known ?? (throw PlatformException(code: 'unknown'));
        case 'pickImages':
          return selection ?? [picture, 'content://photos/2'];
        case 'importBackground':
          if (failImport) throw PlatformException(code: 'denied');
          return imported;
        case 'shareBackground':
          if (failSend) throw PlatformException(code: 'carrier');
      }
      return null;
    });
    app = AppState();
  });

  Future<void> open(WidgetTester tester, [Widget child = thread]) async {
    await drawSettings(tester, const Text('Chats'), app: app, size: const Size(560, 1900));
    unawaited(Navigator.of(tester.element(find.text('Chats'))).push<void>(PageRouteBuilder(pageBuilder: (_, _, _) => child)));
    await settle(tester);
  }

  testWidgets('changing a known contact’s background only sends the final choice on leaving', (tester) async {
    await open(tester);
    expect(sent('ghostPeers'), [
      {
        'addresses': [sky.address],
      },
    ]);
    await selectText(tester, chatPresets.first.name);
    expect(ChatBackground.own(app, 44)?.value, chatPresets.first.id);
    await press(tester, find.bySemanticsLabel('Colour ${chatColors.first}'));
    expect(ChatBackground.own(app, 44)?.value, chatColors.first);
    await press(tester, find.byType(GlacierSwitch).last);
    final picker = tester.widget<GlacierColorPicker>(find.byType(GlacierColorPicker));
    expect(picker.defaultValue, chatColors.first);
    picker.onChangeEnd!('#0055FF');
    await settle(tester);
    expect(ChatBackground.own(app, 44)?.raw, 'color:#0055FF');
    expect(sent('shareBackground'), isEmpty);
    await popPage(tester);
    expect(sent('shareBackground'), [
      {
        'addresses': [sky.address],
        'thread': 44,
        'raw': 'color:#0055FF',
      },
    ]);
    expect(find.text('Background sent to Sky'), findsOneWidget);
  });

  testWidgets('unknown group members require opt-in, and carrier failure is visible after returning', (tester) async {
    known = null;
    failSend = true;
    app.set('chat_bg', 'preset:${chatPresets.last.id}');
    await open(tester, const BackgroundPicker(thread: 44, people: [sky, max]));
    expect(find.textContaining('Not everyone here is known'), findsOneWidget);
    expect(tester.widget<GlacierSwitch>(find.byType(GlacierSwitch).first).checked, isFalse);
    await press(tester, find.byType(GlacierSwitch).first);
    expect(app.flag('chat_bg_sync_44'), isTrue);
    await popPage(tester);
    expect(sent('shareBackground'), [
      {
        'addresses': [sky.address, max.address],
        'thread': 44,
        'raw': 'preset:${chatPresets.last.id}',
      },
    ]);
    expect(find.textContaining("Couldn't send the background"), findsOneWidget);
    expect(find.textContaining('Background sent'), findsNothing);
  });

  testWidgets('a previously shared background is not sent again', (tester) async {
    app.set('chat_bg_synced_44', 'preset:${chatPresets.first.id}');
    await open(tester);
    await selectText(tester, chatPresets.first.name);
    await popPage(tester);
    expect(sent('shareBackground'), isEmpty);
  });

  testWidgets('imports only the first picture and removes its private copy when replaced', (tester) async {
    imported = Future.value('/offline/t44.jpg');
    await open(tester);
    await selectText(tester, 'Choose a picture');
    expect(sent('importBackground'), [
      {'uri': picture, 'name': 't44'},
    ]);
    expect(ChatBackground.own(app, 44)?.raw, 'image:/offline/t44.jpg');
    expect(find.text('Choose another picture'), findsOneWidget);
    await selectText(tester, chatPresets.first.name);
    expect(sent('deleteBackground'), [
      {'name': 't44'},
    ]);
    await press(tester, find.byType(GlacierSwitch).first);
    await popPage(tester);
    expect(sent('shareBackground'), isEmpty);
  });

  testWidgets('cancelling a selection and unreadable or denied pictures preserve the default', (tester) async {
    await open(tester, const BackgroundPicker());
    await selectText(tester, chatPresets.last.name);
    selection = Future.value([]);
    await selectText(tester, 'Choose a picture');
    expect(sent('importBackground'), isEmpty);
    selection = null;
    await selectText(tester, 'Choose a picture');
    expect(sent('importBackground'), [
      {'uri': picture, 'name': 'all'},
    ]);
    expect(find.text("That picture couldn't be read."), findsOneWidget);
    failImport = true;
    await selectText(tester, 'Choose a picture');
    expect(find.textContaining("Couldn't use that picture"), findsOneWidget);
    expect(ChatBackground.everyChat(app).value, chatPresets.last.id);
  });

  testWidgets('closing the conversation while choosing does not replace its saved picture', (tester) async {
    final pending = Completer<List<String>>();
    selection = pending.future;
    await open(tester);
    await selectText(tester, 'Choose a picture');
    await selectText(tester, 'Choose a picture');
    expect(sent('pickImages'), hasLength(1));
    await popPage(tester);
    pending.complete([picture]);
    await settle(tester);
    expect(sent('importBackground'), isEmpty);
    expect(sent('shareBackground'), isEmpty);
  });

  testWidgets('a slow picture import cannot overwrite a more recent choice', (tester) async {
    final pending = Completer<String?>();
    imported = pending.future;
    await open(tester);
    await selectText(tester, 'Choose a picture');
    expect(sent('importBackground'), hasLength(1));
    await selectText(tester, chatPresets.first.name);
    pending.complete('/offline/stale.jpg');
    await settle(tester);
    expect(sent('deleteBackground'), [
      {'name': 't44'},
    ]);
    expect(ChatBackground.own(app, 44)?.value, chatPresets.first.id);
    await popPage(tester);
    expect(sent('shareBackground').single['raw'], 'preset:${chatPresets.first.id}');
  });
}
