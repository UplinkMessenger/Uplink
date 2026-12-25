import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/appearance/look_file.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/ui/look/custom_theme_editor.dart';

import '../support/chat_saves.dart';
import '../support/list_harness.dart';

// A system indexer can leave its own file in a temporary directory before
// the editor finishes saving. Cleanup must never erase unrelated files.
final class _IndexedExport extends IOOverrides {
  _IndexedExport(this.saves);
  final ChatSaves saves;
  File? index;

  @override
  Directory getSystemTempDirectory() => saves.root;

  @override
  Directory createDirectory(String path) => saves.createDirectory(path);

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    if (index == null && path.startsWith('${saves.root.path}${Platform.pathSeparator}ghost-export') && path.endsWith('.uplinklook')) {
      index = super.createFile('${file.parent.path}${Platform.pathSeparator}.index')..writeAsStringSync('indexed');
    }
    return file;
  }
}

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

  for (final save in [false, true]) {
    testWidgets('an iPhone refuses an unsupported look ${save ? 'export' : 'import'} before opening a file', (t) async {
      final previous = NativeClient.overrideForTest;
      NativeClient.overrideForTest = NativeClient.iphone;
      addTearDown(() => NativeClient.overrideForTest = previous);
      expect(lookFilesHere, isFalse);
      final requests = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (call) async {
        requests.add(call.method);
        return null;
      });
      await pumpScreen(t, await loadSheet(t), const Text('Appearance'), app);
      final context = t.element(find.text('Appearance'));
      if (save) {
        await exportLook(context, app, theme);
      } else {
        await importLook(context, app);
      }
      await settle(t);
      expect(find.text(save ? "This device can't save files yet" : "This device can't open files yet"), findsOneWidget);
      expect(requests, isEmpty);
      expect(CustomTheme.saved(app), isEmpty);
      await t.pump(const Duration(seconds: 7));
    });
  }

  for (final missing in [false, true]) {
    test('import releases every temporary look and leaves the original untouched (missing first copy $missing)', () async {
      final dir = Directory.systemTemp.createTempSync('picked-looks-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final source = File('${dir.path}/original')..writeAsStringSync('theme');
      final copy = File('${dir.path}/first');
      if (!missing) source.copySync(copy.path);
      final extra = source.copySync('${dir.path}/second');
      final reading = readPickedLook([
        (path: copy.path, owned: true),
        (path: source.path, owned: false),
        (path: extra.path, owned: true),
      ]);
      if (missing) {
        await expectLater(reading, throwsA(isA<FileSystemException>()));
      } else {
        expect(await reading, 'theme');
      }
      expect(source.readAsStringSync(), 'theme');
      expect(copy.existsSync(), isFalse);
      expect(extra.existsSync(), isFalse);
    });
  }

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
      expect(t.widget<CustomThemeEditor>(find.byType(CustomThemeEditor)).usagePage, 'settings/theme-editor');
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

  testWidgets('a saved look remains a success if a temporary directory cannot be removed', (t) async {
    final saves = ChatSaves()..install();
    final indexed = _IndexedExport(saves);
    await pumpScreen(t, await loadSheet(t), const Text('Appearance'), app);
    final context = t.element(find.text('Appearance'));
    IOOverrides.global = indexed;
    try {
      await t.runAsync(() => exportLook(context, app, theme));
    } finally {
      IOOverrides.global = saves;
    }
    await settle(t);
    expect(find.textContaining('Saved to'), findsWidgets);
    expect(find.textContaining("Couldn't save the look"), findsNothing);
    expect(LookFile.read(saves.files.single.readAsStringSync()).file!.theme, theme);
    expect(indexed.index!.readAsStringSync(), 'indexed');
    expect(indexed.index!.parent.listSync().map((entry) => entry.path), [indexed.index!.path]);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 7));
  });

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
