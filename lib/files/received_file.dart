/// What a file somebody sent may do on this device: whether opening it
/// would run something ([programEnding]), and the mark that says it came from the internet ([markFromInternet]). Used
/// by everything that opens or brings down a received file: a Files space, a circle's chat, a network's, a text's.
library;

import 'dart:io';

import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../platform_info.dart';

String? programEnding(String name) => core.programEnding(name);

/// The ending by which opening the file at [path], shown as [name], would run something; null where neither its shown
/// name, nor its real one, nor the one a link or a shortened name stands for, is such a file's. The system goes by the
/// real one; a person goes by the shown one.
String? programEndingOf(String path, [String? name]) {
  final told = (name == null ? null : programEnding(name)) ?? programEnding(path);
  if (told != null) return told;
  try {
    return programEnding(File(path).resolveSymbolicLinksSync());
  } catch (_) {
    return null;
  }
}

/// Whether the file at [path] is a program by its first bytes, whatever its name says. Linux goes by the contents where
/// it doesn't know the ending, so a Windows program named "notes" would be given to Wine. One whose ending is known, by
/// which the system goes, is asked only for what no file of words or pictures begins with ([startsAsProgram]).
bool programInside(String path) {
  try {
    final real = File(path).resolveSymbolicLinksSync();
    final name = real.split(RegExp(r'[/\\]')).last;
    final known = core.knownEnding(name);
    final file = File(real).openSync();
    try {
      return startsAsProgram(file.readSync(4096), known: known);
    } finally {
      file.closeSync();
    }
  } catch (_) {
    return false;
  }
}

/// Whether a file beginning with [head] is a program, a script, a package to install, or a link that starts one. [known]:
/// its ending says it is something else, so words alone (a list that begins "MZ,", a page about `#!`) don't make it one.
bool startsAsProgram(List<int> head, {bool known = false}) =>
    core.startsAsProgram(head is Uint8List ? head : Uint8List.fromList(head), known);

String keptEnding(String name) => core.keptEnding(name);

/// Told of every file marked; a test's.
void Function(String path)? markedForTest;

/// Marks the file at [path] as downloaded from the internet: the quarantine attribute on a Mac, the Zone.Identifier
/// stream (zone 3, the internet) on Windows. So the system's own checks (Gatekeeper, SmartScreen, Office's Protected
/// View) still look at it, as they do at a browser's download. Nothing elsewhere; a failure is no matter (the file is
/// still there).
Future<void> markFromInternet(String path) async {
  markedForTest?.call(path);
  try {
    if (PlatformInfo.isMacOS) {
      final secs = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toRadixString(16);
      await Process.run('xattr', ['-w', 'com.apple.quarantine', '0081;$secs;Uplink;', path]);
    } else if (PlatformInfo.isWindows) {
      await File(zoneOf(path)).writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n');
    }
  } catch (_) {}
}

/// The stream Windows keeps that mark in, beside the file's own.
String zoneOf(String path) => '$path:Zone.Identifier';

/// Endings that are only ever drawn or played here.
const _drawn = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'heif', 'bmp', 'mp4', 'm4v', 'mov', 'webm', 'mkv', '3gp', 'ogg', 'oga', 'opus', 'mp3', 'm4a', 'aac', 'wav'};

/// Whether a file is a picture, a video or a sound, which the app draws or plays itself.
bool isDrawnHere(String path) => _drawn.contains(path.split('.').last.toLowerCase());

/// A network's file just brought down to [path]: marked before it is told of, so it can't be opened first. A picture, a
/// video or a sound is drawn or played here, and doesn't wait for its mark.
Future<void> markFetchedFile(String path) async {
  final mark = markFromInternet(path);
  if (!isDrawnHere(path)) await mark;
}

/// A network's file at [path], found here from an earlier run of the app: marked too, since one brought down before
/// 0.13.63 never was. Not a picture, a video or a sound, of which a chat finds hundreds, each a program started on a
/// Mac to say it.
Future<void> markFoundFile(String path) async {
  if (!isDrawnHere(path)) await markFromInternet(path);
}
