import '../desktop/linux_dialogs.dart';
import 'dart:async';
import 'dart:io';
import '../app/native_client.dart';
import '../platform_info.dart';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/services.dart';

import '../desktop/platform.dart' show MacPlatform;
import '../desktop/windows_programs.dart';
import 'browser_files.dart';
import '../sms.dart';
import '../l10n/words.dart';
import 'received_file.dart';

/// A file picked to go up: where it is on this device, and whether it is a copy the app made (a phone's), which goes
/// once it is up.
typedef PickedFile = ({String path, bool owned});

/// What a Files space asks of the device itself:
/// choosing files, saving one where the person says, sharing one to another app, opening one, files dropped on the
/// window, and files shared in from other apps.
///
/// - Android (android/.../MainActivity.kt): Android's own picker for any file, each copied into the app's folder
///   (`keepFile`) since the picker's permission ends with the app; "Save to" (`saveFile`); the share sheet
///   (`shareFile`); and files shared from other apps (`sharedFiles` and the `sharedFiles` event).
/// - Mac (macos/Runner/DeskChannels.swift, MainFlutterWindow.swift): the Open and Save panels for any file, the share
///   menu, and files dragged onto the window while a Files space is showing.
/// - Windows (windows/runner/clipboard.cpp): its Open dialog for any file or pictures, and a save into Downloads.
class FilePlatform {
  FilePlatform._();

  static const _system = MethodChannel('ghost_desktop/system');
  static const _drop = MethodChannel('ghost_desktop/drop');

  static core.FileSystemHost? _previous;
  static late core.FileServices _available;
  static core.FileServices get _services {
    final core.FileSystemHost host = (
      client: NativeClient.current.name,
      web: kIsWeb,
      mac: PlatformInfo.isMacOS,
      standalone: Sms.standalone,
      browserFiles: Sms.browserFiles,
    );
    if (host != _previous) {
      _available = core.filesServices(host);
      _previous = host;
    }
    return _available;
  }

  /// Whether this device can choose files at all.
  static bool get canPick => _services.pick;

  /// Whether this device can choose pictures to go with a message: wherever it can choose files, and an iPhone or iPad
  /// from Photos.
  static bool get canPickPictures => _services.pictures;

  /// Whether files can be dragged onto the window here.
  static bool get canDrop => _services.drop;

  /// Whether a file can be opened in another app from here: not in a browser, where it would be opened in a tab of
  /// the app's own address (docs/network/open-network.md, part 6).
  static bool get canOpen => _services.open;

  /// Files chosen with the device's own picker, at most [most] where the picker can be told; none where it was put
  /// away. On an iPhone or iPad, pictures from Photos ([canPickPictures]).
  static Future<List<PickedFile>> pick({int? most}) async {
    final plan = _pickPlan(most, paths: false);
    return switch (plan.route) {
      core.FilePickRoute.none => const [],
      core.FilePickRoute.photos => [for (final p in await MacPlatform.pickPictures(most: plan.most)) (path: p, owned: true)],
      core.FilePickRoute.android => await keepPicked((await Sms.instance.pickFiles()).take(plan.most)),
      core.FilePickRoute.linux || core.FilePickRoute.panel => [for (final p in await _paths(plan)) (path: p, owned: false)],
    };
  }

  static core.FilePickPlan _pickPlan(int? most, {required bool paths}) => core.filesPickPlan(
    most: most,
    photos: !paths && _services.photos,
    android: !paths && _services.android,
    web: kIsWeb,
    linux: PlatformInfo.isLinux,
  );

  /// A selection belongs to the caller only after every Android copy succeeds.
  /// If a later item fails, remove only the temporary copies made here.
  static Future<List<PickedFile>> keepPicked(Iterable<String> uris) async {
    final copies = <PickedFile>[];
    try {
      for (final uri in uris) {
        copies.add((path: (await Sms.instance.keepFile(uri)).path, owned: true));
      }
      return copies;
    } catch (_) {
      for (final copy in copies) {
        try {
          await File(copy.path).delete();
        } on FileSystemException {
          // Keep cleaning up the rest and preserve the original picker error.
        }
      }
      rethrow;
    }
  }

  @visibleForTesting
  static Future<ProcessResult> Function(String, List<String>) runPicker = Process.run;

  /// A computer's own panel for any file: the paths chosen. Also what a Telegram chat's + uses on a computer
  /// (lib/desktop/remote.dart).
  static Future<List<String>> pickPaths({int? most}) => _paths(_pickPlan(most, paths: true));

  static Future<List<String>> _paths(core.FilePickPlan plan) async {
    final most = plan.most;
    if (plan.route == core.FilePickRoute.none) return const [];
    if (plan.route == core.FilePickRoute.linux) return linuxPick(most: most, run: runPicker);
    try {
      final paths = await _system.invokeMethod<List>('pickFiles', {'most': most}) ?? const [];
      return [for (final p in paths.take(most)) '$p'];
    } on MissingPluginException {
      // A desktop build without the any-file panel: its picture panel.
      return (await MacPlatform.pickPictures(most: most)).take(most).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Copies a content address another app shared in to a file of the app's own: its path.
  static Future<String?> keep(String uri) async {
    try {
      return (await Sms.instance.keepFile(uri)).path;
    } catch (_) {
      return null;
    }
  }

  /// Whether a file can be saved out of the app here (an iPhone's Files export is not built yet).
  static bool get canSave => _services.saving != core.FileExport.unavailable;

  /// Saves the file at [path] where the person says, under [name]: where it went in words, or null where it was not
  /// saved.
  static Future<String?> save(String path, String name, String mime) async {
    final saving = _services.saving;
    if (saving == core.FileExport.unavailable) return null;
    // A browser: what came down is held in the tab under [path], and saved to the browser's downloads from there.
    if (saving == core.FileExport.browser) {
      BrowserFiles.save(path, name);
      return 'Saved to your downloads';
    }
    if (saving == core.FileExport.android) return await Sms.instance.saveFile(path, name, mime) ? 'Saved' : null;
    if (saving == core.FileExport.mac) {
      final to = await _system.invokeMethod<String>('saveFile', {'name': name});
      if (to == null) return null;
      await File(path).copy(to);
      return 'Saved to ${to.split('/').reversed.skip(1).firstOrNull ?? 'your Mac'}';
    }
    // Elsewhere: into Downloads, under a name not already taken.
    String? downloads([String? temp]) => core.filesDownloadFolder(
      profile: PlatformInfo.environment['USERPROFILE'], home: PlatformInfo.environment['HOME'],
      temp: temp, separator: PlatformInfo.pathSeparator,
    );
    final dir = Directory(downloads() ?? downloads(Directory.systemTemp.path)!)..createSync(recursive: true);
    var target = File('${dir.path}${PlatformInfo.pathSeparator}$name');
    for (var n = 2; target.existsSync(); n++) {
      final copy = core.filesExportName(name, n);
      target = File(dir.path + PlatformInfo.pathSeparator + copy);
    }
    await File(path).copy(target.path);
    // A received file's mark goes with it: a copy made in Downloads is as much from the internet as it was.
    if (PlatformInfo.isWindows && await File(zoneOf(path)).exists()) await markFromInternet(target.path);
    return 'Saved to Downloads';
  }

  /// Whether a picture can be put on the clipboard here, to paste into another app (GMFB-92): Android and a Mac.
  /// Windows and Linux have no way in yet.
  static bool get canCopyPicture => _services.share;

  /// Puts the picture at [path] on the clipboard: whether it went.
  static Future<bool> copyPicture(String path, String name) async {
    try {
      if (_services.android) return await Sms.instance.copyPicture(path, name);
      if (canCopyPicture) return await _system.invokeMethod<bool>('copyImage', {'path': path}) ?? false;
    } catch (_) {}
    return false;
  }

  /// Whether this device can share a file to another app.
  static bool get canShare => _services.share;

  /// Hands the file at [path] to the system to share with another app: on Android and a Mac, nothing elsewhere.
  static Future<void> share(String path, String name, String mime) async {
    if (_services.android) return Sms.instance.shareFile(path, name, mime);
    if (canShare) await _system.invokeMethod('shareFile', {'path': path});
  }

  /// Whether a file named [name] runs something when opened ([programEnding]): offered as Show in its folder, never Open.
  static bool runsCode(String name) => programEnding(name) != null;

  /// Opens the file at [path] in whichever app reads its kind, and says whether it was handed over: never one that runs
  /// something, by the name it is shown under, by its real one ([programEndingOf]) or by
  /// its first bytes ([programInside]), nor anything that is no file of
  /// this device's (a folder, an address).
  static Future<bool> open(String path, String name) async {
    bool? named, program, regular;
    while (true) {
      final step = core.filesOpenStep(enabled: canOpen, android: _services.android, named: named, program: program, regular: regular);
      switch (step) {
        case core.FileOpenStep.refuse:
          return false;
        case core.FileOpenStep.checkName:
          named = programEndingOf(path, name) != null;
        case core.FileOpenStep.checkHeader:
          program = programInside(path);
        case core.FileOpenStep.checkFile:
          regular = FileSystemEntity.typeSync(path) == FileSystemEntityType.file;
        case core.FileOpenStep.android:
          await Sms.instance.openFile(path, name: name);
          return true;
        case core.FileOpenStep.desktop:
          final (opener, args) = opening(path, windows: PlatformInfo.isWindows, linux: PlatformInfo.isLinux);
          await run(opener, args);
          return true;
      }
    }
  }

  /// What a computer opens the file at [path] with.
  @visibleForTesting
  static (String, List<String>) opening(String path, {bool windows = false, bool linux = false}) =>
      _commands(path, windows, linux, false).single;

  static List<(String, List<String>)> _commands(String path, bool windows, bool linux, bool reveal) {
    final steps = core.filesLaunch(
      path: path,
      reveal: reveal,
      host: (
        windows: windows,
        linux: linux,
        explorer: windows ? windowsProgram('explorer.exe') : '',
        powershell: windows ? windowsPowerShell : '',
        uri: linux ? Uri.file(path, windows: false).toString() : '',
      ),
    );
    return [for (final step in steps) (step.program, step.args)];
  }

  /// Starts a program of the system's and waits for it. Replaced in a test.
  @visibleForTesting
  static Future<int> Function(String program, List<String> args) run = started;

  @visibleForTesting
  static Future<int> started(String program, List<String> args) async {
    try {
      return (await Process.run(program, args)).exitCode;
    } on ProcessException {
      return -1;
    }
  }

  /// Whether a file can be shown in its folder: a computer's app.
  static bool get canReveal => _services.reveal;

  /// What showing a file in its folder is called here.
  static String get revealWord => PlatformInfo.isMacOS ? 'Show in Finder'.t : 'Show in folder'.t;

  /// Shows the file at [path] in its folder, selected there; it is not opened.
  static Future<void> reveal(String path) async {
    if (!canReveal) return;
    for (final (program, args) in revealing(path, windows: PlatformInfo.isWindows, linux: PlatformInfo.isLinux)) {
      final said = await run(program, args);
      // Windows' explorer answers 1 though it did as it was asked.
      if (core.filesRevealed(said, PlatformInfo.isWindows)) return;
    }
  }

  /// What shows the file at [path] in its folder, each to be tried where the one before could not. On Linux the file
  /// manager is asked to select it, as browsers ask; one that can't is given the folder alone.
  @visibleForTesting
  static List<(String, List<String>)> revealing(String path, {bool windows = false, bool linux = false}) =>
      _commands(path, windows, linux, true);

  // --- files dropped on the window -----------------------------------------------------------------------------------

  /// True while files are dragged over the window, with a Files space showing.
  static final ValueNotifier<bool> over = ValueNotifier(false);
  static final _dropped = StreamController<List<String>>.broadcast();
  static void Function(List<String>, double, double)? recipientDrop;
  static int _targets = 0;
  static bool _listening = false;

  /// The paths of files dropped on the window while a Files space is showing.
  static Stream<List<String>> get dropped => _dropped.stream;

  /// A Files space on the screen says it takes drops ([on]), and stops when it goes.
  static void dropTarget(bool on) {
    if (!canDrop) return;
    if (!_listening) {
      _listening = true;
      _drop.setMethodCallHandler((call) async {
        final args = (call.arguments as Map?) ?? const {};
        if (call.method == 'over') over.value = args['on'] == true;
        if (call.method == 'dropped') {
          final paths = [for (final p in (args['paths'] as List? ?? const [])) '$p'];
          final recipient = recipientDrop;
          if (recipient != null) {
            recipient(paths, (args['x'] as num?)?.toDouble() ?? -1, (args['y'] as num?)?.toDouble() ?? -1);
          } else {
            _dropped.add(paths);
          }
        }
        return null;
      });
    }
    final target = core.filesDropTarget(_targets, on);
    _targets = target.count;
    unawaited(_drop.invokeMethod('target', {'on': target.active}).catchError((_) => null));
  }

  // --- files shared in from other apps (Android) ---------------------------------------------------------------------

  /// Files another app shared in: their content addresses, as they come and (once, at start) any that came before.
  static Stream<List<String>> sharedIn() async* {
    if (!_services.android) return;
    try {
      final before = await Sms.instance.sharedFiles();
      if (before.isNotEmpty) yield before;
    } catch (_) {}
    yield* Sms.instance.sharedIn.stream;
  }
}
