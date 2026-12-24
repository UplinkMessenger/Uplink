// Choosing files on a computer (lib/files/file_platform.dart) keeps to the number allowed, even if the system's dialog
// returns more. On Linux that dialog is zenity or kdialog (lib/desktop/linux_dialogs.dart).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/linux_dialogs.dart';
import 'package:ghost_messaging/files/file_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late List<String> paths;
  final requested = <(String, List<String>)>[];
  final calls = <MethodCall>[];

  setUp(() {
    folder = Directory.systemTemp.createTempSync('uplink-picker-limits-');
    paths = [
      for (final name in ['A PDF.pdf', 'B.PNG', 'C.mp3']) (File('${folder.path}/$name')..writeAsStringSync(name)).path,
    ];
    requested.clear();
    calls.clear();
    final run = FilePlatform.runPicker;
    FilePlatform.runPicker = (command, args) async {
      requested.add((command, args));
      return ProcessResult(1, 0, paths.join('\n'), '');
    };
    const channel = MethodChannel('ghost_desktop/system');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return paths;
    });
    addTearDown(() {
      FilePlatform.runPicker = run;
      messenger.setMockMethodCallHandler(channel, null);
      folder.deleteSync(recursive: true);
    });
  });

  test('a two-file upload forwards the limit and keeps at most two even if the chooser returns more', () async {
    final selected = await FilePlatform.pick(most: 2);
    expect(selected, [(path: paths[0], owned: false), (path: paths[1], owned: false)]);
    if (Platform.isLinux) {
      expect(requested.single.$1, 'zenity');
      expect(requested.single.$2, contains('--multiple'));
      expect(calls, isEmpty);
    } else {
      expect(calls.single.method, 'pickFiles');
      expect(calls.single.arguments, {'most': 2});
      expect(requested, isEmpty);
    }
    expect(paths.every((p) => File(p).existsSync()), isTrue);
  });

  test('no available slots leaves the chooser closed', () async {
    expect(await FilePlatform.pick(most: 0), isEmpty);
    expect(await FilePlatform.pickPaths(most: -1), isEmpty);
    expect(requested, isEmpty);
    expect(calls, isEmpty);
  });

  test('a single-file Linux chooser retains its filter on KDE fallback and ignores missing files', () async {
    final selected = await linuxPick(
      most: 1,
      pictures: true,
      run: (command, args) async {
        requested.add((command, args));
        if (command == 'zenity') throw ProcessException(command, args, 'Missing');
        return ProcessResult(3, 0, '${folder.path}/missing.png\n${paths.last}\n${paths.first}\n', '');
      },
    );
    expect(requested.map((r) => r.$1), ['zenity', 'kdialog']);
    for (final (_, args) in requested) {
      expect(args, isNot(contains('--multiple')));
      expect(args.any((a) => a.contains('*.apng')), isTrue);
    }
    expect(selected, [paths.last]);
  });

  test('a Linux selection never substitutes a different file whose name has no trailing space', () async {
    final actual = File('${paths.first} ')..writeAsStringSync('selected');
    final selected = await linuxPick(run: (_, _) async => ProcessResult(1, 0, '${actual.path}\n', ''));
    expect(selected, [actual.path]);
    expect(File(selected.single).readAsStringSync(), 'selected');
  });

  test('cancelling a Linux chooser leaves the selection empty without opening another one', () async {
    final selected = await linuxPick(
      run: (command, args) async {
        requested.add((command, args));
        return ProcessResult(1, 1, paths.first, '');
      },
    );
    expect(selected, isEmpty);
    expect(requested.single.$1, 'zenity');
    expect(requested.single.$2, contains('--multiple'));
  });
}
