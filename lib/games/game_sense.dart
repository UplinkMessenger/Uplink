/// Which game is running on this computer.
///
/// A Mac and Windows only: the list of running programs is read (`ps` on a Mac, PowerShell's process list on
/// Windows), and a program is a game where:
///
/// - it runs from a game library's folder, whose folder name is the game's: Steam (`steamapps/common/<Game>`), Epic,
///   GOG, Xbox, Riot, Ubisoft, EA;
/// - on a Mac, its app says it is one (`LSApplicationCategoryType` a games category in its Info.plist);
/// - it is one of a short list known by its program's name (in the core), for games outside those folders;
/// - the person added it (Game activity's "Also games", a program's name a line).
///
/// Never a helper, a crash reporter or a launcher. Where several run, the one that started last. Nothing is sent
/// anywhere from here: what is found is the Game activity plugin's to share or not (lib/games/game_activity.dart).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../platform_info.dart';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../desktop/windows_programs.dart';

/// A program that is running: its whole path.
typedef Running = String;

/// What a Mac app says of itself: whether its category is a game's, and its name.
typedef AppFacts = ({bool game, String name});

/// Finds the game running on this Mac or Windows computer from the list of running programs: by a library's folder,
/// a known program's name, the person's own list, or a Mac app's category. Nothing is read of what a program does.
class GameSense {
  GameSense({this.runner = _run, this.windows, this.home});

  /// Runs a program and gives what it wrote; a test gives its own.
  final Future<String> Function(String program, List<String> args) runner;

  /// Windows rather than a Mac; this computer's where null.
  final bool? windows;
  final String? home;

  bool get _windows => windows ?? PlatformInfo.isWindows;

  /// Whether this device can look at all.
  static bool get supported => !kIsWeb && (PlatformInfo.isMacOS || PlatformInfo.isWindows);

  /// The app's own runner: what the program wrote, '' where it failed; 12 seconds at most.
  static Future<String> _run(String program, List<String> args) async {
    final r = await Process.run(program, args, stdoutEncoding: utf8, stderrEncoding: utf8).timeout(const Duration(seconds: 12));
    return r.exitCode == 0 ? '${r.stdout}' : '';
  }

  /// What each Mac app said of itself, kept while the app runs: an app is asked once.
  final Map<String, AppFacts> _apps = {};

  /// When each game was first seen running, to know the newest.
  List<core.GameSeen> _seen = const [];

  /// The paths of the programs running now.
  Future<List<Running>> running() async {
    final out = _windows
        ? await runner(windowsPowerShell, const ['-NoProfile', '-NonInteractive', '-Command', r'Get-CimInstance Win32_Process | ForEach-Object { $_.ExecutablePath }'])
        : await runner('/bin/ps', const ['-axo', 'comm=']);
    return [for (final l in const LineSplitter().convert(out)) if (l.trim().isNotEmpty) l.trim()];
  }

  /// The game running now, or null: [also] are program names the person calls games, [never] game names never said.
  Future<String?> now({Set<String> also = const {}, Set<String> never = const {}}) async {
    final List<Running> paths;
    try {
      paths = await running();
    } catch (_) {
      return null;
    }
    final scan = core.gameScan(paths: paths, extra: also.toList(), mac: !_windows);
    final found = [...scan.games];
    for (final bundle in scan.bundles) {
      final facts = _apps[bundle] ??= await _factsOf(bundle);
      if (facts.game && facts.name.isNotEmpty) found.add(facts.name);
    }
    final games = core.gameList(seen: _seen, found: found, hidden: never.toList(), now: DateTime.now().millisecondsSinceEpoch);
    _seen = games.seen;
    return games.current;
  }

  static String? gameOf(String path, {Set<String> also = const {}}) => core.gameProgram(path, also.toList());

  static String? bundleOf(String path) => core.gameBundle(path);

  /// What the app at [bundle] says of itself in its Info.plist.
  Future<AppFacts> _factsOf(String bundle) async {
    final fallback = bundle.split('/').last.replaceFirst(RegExp(r'\.app$', caseSensitive: false), '');
    try {
      final plist = '$bundle/Contents/Info.plist';
      // The whole of it as JSON where it can be; else the two things wanted, one at a time.
      final json = await runner('/usr/bin/plutil', ['-convert', 'json', '-o', '-', plist]);
      if (json.trim().startsWith('{')) return factsOf(jsonDecode(json) as Map, fallback);
      final category = (await runner('/usr/bin/plutil', ['-extract', 'LSApplicationCategoryType', 'raw', '-o', '-', plist])).trim();
      if (!category.contains('games')) return (game: false, name: fallback);
      final name = (await runner('/usr/bin/plutil', ['-extract', 'CFBundleName', 'raw', '-o', '-', plist])).trim();
      return (game: true, name: name.isEmpty ? fallback : name);
    } catch (_) {
      return (game: false, name: fallback);
    }
  }

  /// An Info.plist's say: a game where its category is one of the games' (`public.app-category.games`, `…action-games`…).
  @visibleForTesting
  static AppFacts factsOf(Map plist, String fallback) {
    final category = '${plist['LSApplicationCategoryType'] ?? ''}';
    final shown = plist['CFBundleDisplayName'], named = plist['CFBundleName'];
    final name = shown is String && shown.trim().isNotEmpty ? shown.trim() : (named is String && named.trim().isNotEmpty ? named.trim() : fallback);
    return (game: category.contains('games'), name: name);
  }
}
