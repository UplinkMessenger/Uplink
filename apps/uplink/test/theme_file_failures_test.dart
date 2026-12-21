import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/appearance/look_file.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/ui/custom_theme_editor.dart';

import 'support/chat_saves.dart';
import 'support/list_harness.dart';

void main() {
  const theme = CustomTheme(
    name: 'Dusk',
    dark: true,
    paper: Color(0xff101418),
    surface: Color(0xff1c222b),
    ink: Color(0xffe6eaf0),
    accent: Color(0xff7aa2f7),
  );
  late AppState app;
  setUp(() {
    ListPhone([]).install();
    app = AppState();
  });

  for (final rejected in [true, false]) {
    testWidgets('the editor exports the draft name without changing the saved looks and removes its temporary file (rejected: $rejected)', (
      t,
    ) async {
      final saves = ChatSaves()
        ..install()
        ..reject = rejected;
      await pumpScreen(
        t,
        await loadSheet(t),
        CustomThemeEditor(app: app, start: theme),
        app,
        size: const Size(700, 1860),
      );
      final name = find.descendant(of: find.byKey(const ValueKey('custom-theme-name')), matching: find.byType(EditableText));
      await t.enterText(name, 'Twilight');
      await settle(t);
      final export = find.byKey(const ValueKey('custom-theme-export'));
      await t.ensureVisible(export);
      await t.tap(export);
      await waitForSave(t, find.textContaining(rejected ? "Couldn't save the look" : "Saved to"));
      await settle(t);
      if (rejected) {
        expect(saves.files, isEmpty);
        expect(find.textContaining('Save denied'), findsWidgets);
      } else {
        expect(saves.files.single.path, endsWith('.uplinklook'));
        expect(LookFile.read(saves.files.single.readAsStringSync()).file!.theme, theme.copyWith(name: 'Twilight'));
      }
      expect(saves.root.listSync().map((entry) => entry.path), [saves.folder.path]);
      expect(CustomTheme.saved(app), isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 7));
    });
  }

  for (final oversized in [true, false]) {
    testWidgets('look import refuses an ${oversized ? "oversized" : "unreadable"} file without changing the current appearance', (t) async {
      final saves = ChatSaves()..install();
      final source = File('${saves.root.path}/large.uplinklook');
      if (oversized) source.writeAsStringSync('x' * (LookFile.mostBytes + 1));
      final previous = FilePlatform.runPicker;
      FilePlatform.runPicker = (command, args) async {
        if (!oversized) throw const FileSystemException('Unable to pick');
        return ProcessResult(1, 0, source.path, '');
      };
      addTearDown(() => FilePlatform.runPicker = previous);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_desktop/system'),
        (c) async => c.method == 'pickFiles' ? [source.path] : null,
      );
      await pumpScreen(t, await loadSheet(t), const Text('Appearance'), app);
      final context = t.element(find.text('Appearance'));
      await t.runAsync(() => importLook(context, app));
      await settle(t);
      expect(find.textContaining(oversized ? 'That file is too large to be a look' : "Couldn't open the file"), findsOneWidget);
      expect(find.byType(CustomThemeEditor), findsNothing);
      expect(CustomTheme.saved(app), isEmpty);
      expect(source.existsSync(), oversized);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 7));
    });
  }
}
