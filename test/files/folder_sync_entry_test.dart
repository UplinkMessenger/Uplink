// "Sync a folder" in My files on a computer (GMFB-38: "Sync a folder on your computer with a drive"): the entry's
// words, the folder chosen shown with its path and state line, a refused folder said why, and Stop syncing.
import 'dart:async';
import 'dart:io';
import 'package:uplink_core/uplink_core.dart' as core;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/files/folder_sync.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/files/ui/files_screen.dart';
import 'package:ghost_messaging/files/ui/folder_sync_entry.dart';
import 'package:ghost_messaging/files/ui/my_files.dart';

import '../support/list_harness.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

class _NoDrive implements SyncDrive {
  @override
  String get id => 'none';
  @override
  int get maxFile => 0;
  @override
  int? get free => null;
  @override
  Future<List<DriveFile>?> list() async => const [];
  @override
  Future<DriveFile?> upload(String local, String? folder, String name) async => null;
  @override
  Future<String> fetch(DriveFile f) async => throw const SyncSkip('none');
  @override
  Future<bool> delete(DriveFile f) async => true;
}

/// Files the test lists, removed when the sync says so.
class _ListDrive extends _NoDrive {
  final Map<String, DriveFile> files = {};
  @override
  Future<List<DriveFile>?> list() async => files.values.toList();
  @override
  Future<DriveFile?> upload(String local, String? folder, String name) async {
    final bytes = File(local).readAsBytesSync();
    final f = DriveFile(id: 'f${files.length + 1}-$name', path: folder == null ? name : '$folder/$name', size: bytes.length, sha: crypto.sha256.convert(bytes).toString(), at: files.length + 1);
    return files[f.id] = f;
  }

  @override
  Future<bool> delete(DriveFile f) async {
    files.remove(f.id);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final drive = Drive.channelOf(Me.mineKeyOf(AccountCrypto.newWords()));
  late Directory dir;
  late FilesStore store;

  setUp(() {
    ListPhone([]).install();
    dir = Directory(Directory.systemTemp.createTempSync('ghost-folder-sync-entry').resolveSymbolicLinksSync());
    store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: Directory('${dir.path}/store'));
  });
  tearDown(() async {
    await store.clear();
    dir.deleteSync(recursive: true);
  });

  FolderSync sync() => FolderSync(data: () => Directory('${dir.path}/app/folder-sync'), drive: () async => _NoDrive(), home: () => '${dir.path}/home', own: () => ['${dir.path}/app'], quiet: Duration.zero);

  group('desktop folder chooser', () {
    test('the current desktop uses its own folder dialog and respects cancellation', () async {
      final tools = <String>[];
      final choice = await pickSyncFolder('Work', null, (
        system: null,
        run: (tool, args) async {
          tools.add(tool);
          return ProcessResult(10, 1, '', '');
        },
      ));
      expect(choice, isNull);
      expect(tools.single, endsWith(PlatformInfo.isMacOS ? 'osascript' : PlatformInfo.isLinux ? 'zenity' : 'powershell.exe'));
    });

    for (final system in ['macos', 'windows', 'linux']) {
      test('$system preserves a selected path, including spaces at the end of its name', () async {
        final calls = <String>[];
        final path = system == 'windows' ? r'C:\Team Files' : '/home/test/Team Files ';
        final result = await pickSyncFolder('Équipe 2', null, (
          system: system,
          run: (tool, args) async {
            calls.add(tool);
            expect(args.join(' '), contains('Équipe 2'));
            return ProcessResult(10, 0, system == 'windows' ? path : '$path\n', '');
          },
        ));
        expect(result, path);
        expect(
          calls.single,
          endsWith(switch (system) {
            'windows' => 'powershell.exe',
            'linux' => 'zenity',
            _ => 'osascript',
          }),
        );
      });
    }
    test('a missing Linux picker tries KDE, while an explicit cancel ends the selection', () async {
      for (final missing in [true, false]) {
        final calls = <String>[];
        final result = await pickSyncFolder('Team', 'Select folder', (
          system: 'linux',
          run: (tool, args) async {
            calls.add(tool);
            if (tool == 'zenity') {
              if (missing) throw ProcessException(tool, args);
              return ProcessResult(10, 1, '/cancelled', '');
            }
            expect(args.last, 'Select folder');
            return ProcessResult(11, 0, '/temporary/project\n', '');
          },
        ));
        expect(calls, missing ? ['zenity', 'kdialog'] : ['zenity']);
        expect(result, missing ? '/temporary/project' : null);
      }
    });
    test('missing tools, an empty reply or an unexpected failure leave the selection empty', () async {
      for (final system in ['unavailable', 'macos', 'windows']) {
        final path = await pickSyncFolder('Team', null, (
          system: system,
          run: (tool, args) async {
            if (system == 'windows') throw StateError('unavailable');
            return ProcessResult(12, 0, '\n', '');
          },
        ));
        expect(path, isNull);
      }
    });
  });

  testWidgets('replacing the sync target in place reads the new folder choice', (t) async {
    final picked = Directory('${dir.path}/NewFolder')..createSync();
    final first = sync();
    final next = sync();
    final current = ValueNotifier(first);
    addTearDown(() {
      current.dispose();
      first.stop();
      next.stop();
    });
    await pumpScreen(t, await loadSheet(t), ValueListenableBuilder(
      valueListenable: current,
      builder: (_, s, _) => FolderSyncEntry(sync: s),
    ), AppState(), size: const Size(1100, 800), platform: 'desktop');
    expect(first.root, isNull);
    final folder = Directory('${dir.path}/app/folder-sync')..createSync(recursive: true);
    File('${folder.path}/${core.folderChoiceFile(null)!}').writeAsStringSync(core.folderChoiceWrite(picked.path, null));
    current.value = next;
    await t.pump();
    expect(next.root, picked.path);
    expect(first.root, isNull);
    expect(_key('folder-sync'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a folder picked for one space cannot be attached to a replacement space', (t) async {
    final choice = Completer<String?>();
    final target = Directory('${dir.path}/home/Example')..createSync(recursive: true);
    final first = sync();
    final second = FolderSync(
      data: () => Directory('${dir.path}/app/second'),
      drive: () async => _NoDrive(),
      home: () => '${dir.path}/home',
      own: () => ['${dir.path}/app'],
      quiet: Duration.zero,
      space: 'team',
      driveName: 'Team files',
    );
    final current = ValueNotifier(first);
    addTearDown(() {
      current.dispose();
      first.stop();
      second.stop();
    });
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: ValueListenableBuilder(
          valueListenable: current,
          builder: (_, sync, _) => FilesSpaceScreen(key: ObjectKey(sync), channel: drive, store: store, sync: sync, pickFolder: () => choice.future),
        ),
      ),
      AppState(),
      size: const Size(800, 660),
      platform: 'desktop',
    );
    await t.tap(_key('folder-sync-choose'));
    await settle(t);
    await t.tap(_key('folder-sync-pick'));
    await t.pump();
    current.value = second;
    await settle(t);
    choice.complete(target.path);
    await settle(t);
    expect(first.root, isNull);
    expect(second.root, isNull);
    expect(find.text(target.path), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a test\'s store alone shows no entry; with a sync it offers a folder, shows it, and stops', (tester) async {
    store.put(drive, [SpaceFile(id: '1'.padLeft(32, '0'), name: 'a.pdf', size: 9, mime: 'application/pdf', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: Drive.signerOf(drive)!.id, byName: 'Matt', at: 1)], info: const FilesInfo(used: 9, quota: 1 << 30));
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, MyFilesScreen(drive: () async => drive, store: store), AppState(), size: const Size(1100, 800), platform: 'desktop');
    expect(_key('folder-sync'), findsNothing);

    Directory('${dir.path}/home').createSync();
    final picked = Directory('${dir.path}/home/Synced')..createSync();
    var answer = '${dir.path}/home';
    final s = sync();
    await pumpScreen(tester, sheet, MyFilesScreen(key: const ValueKey('second'), drive: () async => drive, store: store, sync: s, pickFolder: () async => answer), AppState(), size: const Size(1100, 800), platform: 'desktop');
    expect(_key('folder-sync'), findsNothing, reason: 'nothing stands over the files until a folder is chosen');

    // What a sync does is said before the folder is chosen, for it starts at once.
    await tester.tap(_key('folder-sync-choose'));
    await settle(tester);
    expect(find.textContaining('A changed file replaces the older one in My files. A file removed from My files is moved into the hidden folder .ghost-deleted'), findsOneWidget);
    expect(find.textContaining('Everyone in the space'), findsNothing);

    // The home folder itself is refused, and said why.
    await tester.tap(_key('folder-sync-pick'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(s.root, isNull);
    expect(find.textContaining('home folder can\'t be synced'), findsOneWidget);

    answer = picked.path;
    await settle(tester);
    await tester.tap(_key('folder-sync-choose'));
    await settle(tester);
    await tester.tap(_key('folder-sync-pick'));
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && (s.root == null || s.running); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(s.root, picked.path);
    expect(find.text(picked.path), findsOneWidget);
    expect(tester.widget<Text>(_key('folder-sync-line')).data, 'In step.');
    expect(_key('folder-sync-choose'), findsNothing);

    await tester.tap(_key('folder-sync-stop'));
    await tester.pump();
    expect(s.root, isNull);
    expect(_key('folder-sync'), findsNothing);
    expect(_key('folder-sync-choose'), findsOneWidget);
    expect(picked.existsSync(), isTrue);
    expect(tester.takeException(), isNull);
    // Let the toast go before the test ends.
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 1));
  });

  // GMFB-38, "a Files space or the personal drive": the same entry in a Files space, in the space's name.
  testWidgets('for a Files space the asking names the space, who gets the files, and what a sync never does', (tester) async {
    final sheet = await loadSheet(tester);
    final picked = Directory('${dir.path}/Team')..createSync();
    final s = FolderSync(data: () => Directory('${dir.path}/app/folder-sync'), drive: () async => _NoDrive(), home: () => '${dir.path}/home', own: () => ['${dir.path}/app'], quiet: Duration.zero, space: 'abc123', driveName: 'Team files');
    await pumpScreen(tester, sheet, FolderSyncEntry(sync: s), AppState(), size: const Size(1100, 800), platform: 'desktop');
    unawaited(chooseSyncFolder(tester.element(find.byType(FolderSyncEntry)), s, pick: () async => picked.path));
    await settle(tester);
    expect(find.textContaining('Everyone in the space gets what is in the folder.'), findsOneWidget);
    expect(find.textContaining('A changed file replaces the older one in Team files. A file removed from Team files is moved into the hidden folder .ghost-deleted on this computer, never deleted.'), findsOneWidget);
    await tester.tap(_key('folder-sync-pick'));
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && (s.root == null || s.running); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(find.text(picked.path), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // GMFB-38: many files gone at once are asked about, not removed.
  testWidgets('many files gone at once ask before anything is removed, and Remove them removes them', (tester) async {
    final sheet = await loadSheet(tester);
    final picked = Directory('${dir.path}/Many')..createSync();
    for (var i = 0; i < 6; i++) {
      File('${picked.path}/f$i.txt').writeAsStringSync('$i');
    }
    final d = _ListDrive();
    final s = FolderSync(data: () => Directory('${dir.path}/app/folder-sync'), drive: () async => d, home: () => '${dir.path}/home', own: () => ['${dir.path}/app'], quiet: Duration.zero);
    Future<void> settle() => tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          for (var i = 0; i < 200 && s.running; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        });
    await tester.runAsync(() async {
      // Old enough not to be "still being written".
      for (final f in picked.listSync()) {
        (f as File).setLastModifiedSync(DateTime.now().subtract(const Duration(minutes: 5)));
      }
    });
    await pumpScreen(tester, sheet, FolderSyncEntry(sync: s), AppState(), size: const Size(1100, 800), platform: 'desktop');
    expect(s.choose(picked.path), isNull);
    await settle();
    await tester.pump();
    expect(d.files.length, 6);
    expect(_key('folder-sync-held'), findsNothing);
    for (var i = 0; i < 4; i++) {
      File('${picked.path}/f$i.txt').deleteSync();
    }
    await tester.runAsync(s.pass);
    await tester.pump();
    expect(tester.widget<Text>(_key('folder-sync-held')).data, '4 files are gone from this folder. Remove them from My files too?');
    expect(tester.widget<Text>(_key('folder-sync-line')).data, 'Waiting for you: 4 files are gone.');
    expect(d.files.length, 6, reason: 'nothing removed while asked');
    await tester.tap(_key('folder-sync-remove-held'));
    await settle();
    await tester.pump();
    expect(_key('folder-sync-held'), findsNothing);
    expect(d.files.length, 2);
    expect(tester.widget<Text>(_key('folder-sync-line')).data, 'In step.');
    expect(tester.takeException(), isNull);
  });
}
