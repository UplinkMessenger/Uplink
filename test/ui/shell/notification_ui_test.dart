// What a new message looks and sounds like: the sound previews in Settings, the desktop notice with and without its
// words, and the island in the sidebar (lib/app/island_notice.dart).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/notices.dart';
import 'package:ghost_messaging/app/island_notice.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/ui/chat/message_banner.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

class _Desktop implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

Finder _key(String name) => find.byKey(ValueKey(name));

void main() {
  late AppState app;
  late List<MethodCall> played;
  final local = Sms.calls;
  setUp(() {
    ListPhone(const []).install();
    app = AppState();
    played = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost/sound'), (call) async {
      played.add(call);
      return null;
    });
    Sounds.instance.start(app);
  });
  tearDown(() {
    Sms.calls = local;
    Sounds.instance.stopPreview();
    DeskNotices.use(null);
    IslandNotices.latest.value = null;
  });

  testWidgets('all 17 cues can be previewed, including a muted event, without looping', (tester) async {
    final h = await SpaceHarness.load(tester);
    await tester.runAsync(() => Future.wait(UiSound.values.map(Sounds.instance.waveform)));
    await pumpScreen(tester, h.sheet, const SettingsSectionScreen('alerts'), app, size: const Size(345, 1250));
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/ui-sounds-phone.png'));

    Future<void> press(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pump();
      await tester.tap(target);
      await tester.pump();
    }

    await press(_key('notification-sample-play'));
    expect(played.last.arguments['name'], 'new-message');
    await settle(tester);
    await press(_key('enable-new-message'));
    expect(app.flag('sound_new-message'), isFalse);
    expect(_key('notification-sample-play'), findsNothing);
    final found = <UiSound>{};
    for (final group in ['Messages', 'Calls', 'Controls']) {
      if (group != 'Messages') await press(find.text(group).last);
      await settle(tester);
      for (final sound in UiSound.values) {
        final button = _key('preview-${sound.file}');
        if (button.evaluate().isEmpty) continue;
        expect(found.add(sound), isTrue);
        await press(button);
        expect(played.last.arguments['name'], sound.file);
        expect(played.last.arguments['loop'], isFalse);
        expect(played.last.arguments['preview'], isTrue);
      }
    }
    expect(found, UiSound.values.toSet());
    expect(app.flag('sound_new-message'), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(Sounds.instance.previewing.value, isNull);
  });

  testWidgets('desktop preview and the actual notification both follow privacy changes', (tester) async {
    final h = await SpaceHarness.load(tester);
    Sms.calls = _Desktop();
    await tester.runAsync(() => Sounds.instance.waveform(UiSound.messageIn));
    await pumpScreen(
      tester,
      h.sheet,
      const SettingsSectionScreen('alerts'),
      app,
      size: const Size(750, 950),
      platform: 'desktop',
      theme: 'dark',
    );
    await settle(tester);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/ui-sounds-desktop.png'));
    final sample = _key('settings-notification-preview');
    expect(find.descendant(of: sample, matching: find.text('The desktop version is ready.')), findsOneWidget);
    app.setFlag('notif_preview', false);
    await settle(tester);
    expect(find.descendant(of: sample, matching: find.text('New message')), findsOneWidget);
    app.setFlag('notif_preview', true);

    final opened = <int>[];
    final notices = DeskNotices(
      show: (_, {required title, required body}) async => false,
      clear: (_) async {},
      words: () => app.flag('notif_preview'),
      open: opened.add,
    );
    DeskNotices.use(notices);
    await pumpScreen(
      tester,
      h.sheet,
      const Stack(children: [PositionedDirectional(start: 0, top: 0, end: 0, child: MessageBanner(hasIsland: false))]),
      app,
      size: const Size(320, 640),
      direction: TextDirection.rtl,
    );
    void receive() => notices.friend({'thread': 17, 'who': 'Maya Chen', 'body': 'See you at 7', 'unread': 4});
    receive();
    await settle(tester);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('See you at 7'), findsOneWidget);
    app.setFlag('notif_preview', false);
    await settle(tester);
    expect(find.text('See you at 7'), findsNothing);
    expect(find.text('New message'), findsOneWidget);
    notices.read(9);
    await settle(tester);
    await tester.tap(_key('message-banner-open'));
    await settle(tester);
    expect(opened, [17]);
    expect(_key('message-banner'), findsNothing);
    receive();
    await settle(tester);
    notices.read(17);
    await settle(tester);
    expect(_key('message-banner'), findsNothing);
    receive();
    await settle(tester);
    await tester.tap(_key('message-banner-dismiss'));
    await settle(tester);
    expect(opened, [17]);
    expect(_key('message-banner'), findsNothing);
    receive();
    await settle(tester);
    await tester.pump(const Duration(seconds: 7));
    // It leaves the way it came.
    await settle(tester);
    expect(_key('message-banner'), findsNothing);
  });

  testWidgets('the light sidebar shows the message in its island once, until read or expired', (tester) async {
    final h = await SpaceHarness.load(tester);
    app
      ..setTheme('light')
      ..set('look', 'ghost')
      ..set(NavStyle.pref, NavStyle.rail.name);
    await pumpScreen(tester, h.sheet, const AppShell(), app, size: const Size(1050, 760), platform: 'desktop');
    void receive() => IslandNotices.say(
      1,
      'Maya Chen',
      'Meet at six?',
      people: const [Person(address: '1', name: 'Maya Chen')],
      unread: 3,
    );
    receive();
    await settle(tester);
    expect(_key('island-said'), findsOneWidget);
    expect(_key('message-banner'), findsNothing);
    expect(find.text('Meet at six?'), findsOneWidget);
    app.setFlag('notif_preview', false);
    await settle(tester);
    expect(find.text('Meet at six?'), findsNothing);
    IslandNotices.clear('chat:1');
    await settle(tester);
    expect(_key('island-said'), findsNothing);
    receive();
    await settle(tester);
    await tester.pump(IslandNotices.duration);
    await settle(tester);
    expect(_key('island-said'), findsNothing);
  });
}
