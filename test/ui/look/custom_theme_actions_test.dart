// Making and sharing a theme of one's own (lib/ui/look/custom_theme_editor.dart), as a pasted code or as a file
// (lib/appearance/look_file.dart). Nothing changes until it is saved.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/appearance/look_file.dart';
import 'package:ghost_messaging/ui/look/custom_theme_editor.dart';

import '../../support/list_harness.dart';

void main() {
  const dusk = CustomTheme(
    name: 'Dusk',
    dark: true,
    paper: Color(0xFF101418),
    surface: Color(0xFF1C222B),
    ink: Color(0xFFE6EAF0),
    accent: Color(0xFF7AA2F7),
  );
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late AppState app;
  late String clipboard;
  late bool rejected;
  setUp(() {
    app = AppState();
    clipboard = '';
    rejected = false;
    ListPhone(const []).install();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (rejected && call.method.startsWith('Clipboard.')) throw PlatformException(code: 'unavailable');
      if (call.method == 'Clipboard.getData') return {'text': clipboard};
      if (call.method == 'Clipboard.setData') clipboard = call.arguments['text'] as String;
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

  Future<BuildContext> show(WidgetTester t) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      const CustomThemePreview(theme: dusk, width: 200),
      app,
      size: const Size(640, 1300),
    );
    expect(find.text('Free?'), findsOneWidget);
    expect(find.text('Yes!'), findsOneWidget);
    return t.element(find.byType(CustomThemePreview));
  }

  Future<void> press(WidgetTester t, String label) async {
    final f = find.text(label).first;
    await t.ensureVisible(f);
    await settle(t);
    await t.tap(f);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  CustomTheme preview(WidgetTester t) =>
      t.widget<CustomThemePreview>(find.byKey(const ValueKey('custom-theme-preview'))).theme;

  testWidgets('the menu shares a copy, editor changes only take effect on save, and removal clears the selected look', (
    t,
  ) async {
    CustomTheme.save(app, dusk);
    final context = await show(t);
    themeMenu(context, app, dusk);
    await settle(t);
    await press(t, 'Copy its code to share');
    expect(clipboard, dusk.code);
    await t.pump(const Duration(seconds: 4));
    await settle(t);
    themeMenu(context, app, dusk);
    await settle(t);
    await press(t, 'Edit');
    expect(preview(t), dusk);
    await press(t, 'Light');
    await press(t, 'Mono');
    expect(preview(t).dark, isFalse);
    expect(preview(t).font, 'mono');
    expect(CustomTheme.used(app), dusk);
    await press(t, 'Remove it');
    expect(CustomTheme.saved(app), isEmpty);
    expect(CustomTheme.used(app), isNull);
    await close(t);
  });

  testWidgets('pasted codes are validated and open a preview without replacing the current theme', (t) async {
    final context = await show(t);
    pasteTheme(context, app);
    await settle(t);
    expect(find.textContaining("Copy a look's code first"), findsOneWidget);
    clipboard = 'a regular message';
    pasteTheme(context, app);
    await settle(t);
    expect(find.textContaining("That isn't a look's code"), findsOneWidget);
    expect(find.byType(CustomThemeEditor), findsNothing);
    clipboard = dusk.code;
    pasteTheme(context, app);
    await settle(t);
    expect(preview(t), dusk);
    expect(CustomTheme.saved(app), isEmpty);
    await close(t);
  });

  testWidgets('failed clipboard operations offer recovery and never report a successful copy', (t) async {
    final context = await show(t);
    rejected = true;
    shareTheme(context, dusk);
    await settle(t);
    expect(find.textContaining('Copied Dusk'), findsNothing);
    expect(find.text("Couldn't copy to the clipboard"), findsOneWidget);
    pasteTheme(context, app);
    await settle(t);
    expect(find.text("Couldn't read the clipboard"), findsOneWidget);
    expect(find.byType(CustomThemeEditor), findsNothing);
    expect(CustomTheme.saved(app), isEmpty);
    await close(t);
  });

  testWidgets('a new look starts unnamed and a saved look can be removed directly from its menu', (t) async {
    await pumpScreen(t, await loadSheet(t), CustomThemeEditor(app: app), app);
    expect(preview(t).name, isEmpty);
    await t.pumpWidget(const SizedBox());
    CustomTheme.save(app, dusk);
    final context = await show(t);
    themeMenu(context, app, dusk);
    await settle(t);
    await press(t, 'Remove');
    expect(CustomTheme.saved(app), isEmpty);
    await close(t);
  });

  testWidgets('unsupported fonts fall back without losing colours, invalid files never open the editor', (t) async {
    final context = await show(t);
    takeLookFile(context, app, '{}');
    await settle(t);
    expect(find.text("That file isn't a look"), findsOneWidget);
    expect(find.byType(CustomThemeEditor), findsNothing);
    final data = jsonDecode(LookFile.write(dusk)) as Map;
    data['font'] = 'unknown';
    takeLookFile(context, app, jsonEncode(data));
    await settle(t);
    expect(preview(t), dusk);
    expect(preview(t).font, isNull);
    expect(CustomTheme.used(app), isNull);
    await close(t);
  });

  test('look text is bounded in bytes before decoding', () async {
    final root = Directory.systemTemp.createTempSync('look-text-');
    addTearDown(() => root.deleteSync(recursive: true));
    final source = File('${root.path}/a.uplinklook')..writeAsStringSync('a' * LookFile.mostBytes);
    expect((await readLookText(source.path))!.length, LookFile.mostBytes);
    source.writeAsStringSync('x', mode: FileMode.append);
    expect(await readLookText(source.path), isNull);
  });

  if (Platform.isMacOS) {
    testWidgets('saving then choosing a look previews the saved copy and keeps the user file', (t) async {
      final dir = Directory.systemTemp.createTempSync('look-actions-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final saved = File('${dir.path}/Dusk.uplinklook');
      messenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (call) async {
        if (call.method == 'saveFile') return saved.path;
        if (call.method == 'pickFiles') return [saved.path];
        return null;
      });
      final context = await show(t);
      await t.runAsync(() => exportLook(context, app, dusk));
      await settle(t);
      expect(LookFile.read(saved.readAsStringSync()).file!.theme, dusk);
      await t.runAsync(() async {
        importLook(context, app);
        for (var i = 0; i < 200 && find.byType(CustomThemeEditor).evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await t.pump();
        }
      });
      await settle(t);
      expect(preview(t), dusk);
      expect(saved.existsSync(), isTrue);
      expect(CustomTheme.saved(app), isEmpty);
      await close(t);
    });
  }
}
