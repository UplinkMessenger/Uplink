/// Scribe: a recorded call's words, written out with who said each line and when.
///
/// A recording's MP4 has a track for each voice (lib/voice/recorder.dart), so who said what needs no guessing: each
/// track is heard on its own by the device's own speech recognition (android Scribe.kt, macos/ios Scribe.swift), cut
/// where its person pauses, and the lines of every track are put in order of time. Where the phone has its own summary
/// model (lib/ai/summaries.dart's), a line sums the call up. Nothing leaves the device; the transcript is kept beside the
/// recording, as words (.txt) and as subtitles (.srt) the app's player shows over it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../platform_info.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../ai/local_ai.dart';
import 'recorder.dart';

/// One line someone said.
@immutable
class SaidLine {
  const SaidLine({required this.who, required this.start, required this.end, required this.text});
  final String who;
  final Duration start, end;
  final String text;

  core.SpokenLine get wire => (who: who, start: start.inMilliseconds, end: end.inMilliseconds, text: text);
  factory SaidLine.fromCore(core.SpokenLine line) => SaidLine(who: line.who, start: Duration(milliseconds: line.start),
      end: Duration(milliseconds: line.end), text: line.text);

  Map<String, Object> toJson() => {'who': who, 'start': start.inMilliseconds, 'end': end.inMilliseconds, 'text': text};

  static SaidLine? fromJson(Object? j) {
    if (j is! Map || j['who'] is! String || j['text'] is! String || j['start'] is! int || j['end'] is! int) return null;
    return SaidLine(who: j['who'] as String, start: Duration(milliseconds: j['start'] as int), end: Duration(milliseconds: j['end'] as int), text: j['text'] as String);
  }
}

/// A recording's words.
@immutable
class Transcript {
  const Transcript({required this.lines, this.summary});
  final List<SaidLine> lines;

  /// One line on what the call was about, by the phone's own model; null where there is none.
  final String? summary;

  Map<String, Object?> toJson() => {'lines': [for (final l in lines) l.toJson()], 'summary': summary};

  static Transcript? fromJson(Object? j) {
    if (j is! Map || j['lines'] is! List) return null;
    return Transcript(lines: [for (final l in j['lines'] as List) ?SaidLine.fromJson(l)], summary: j['summary'] as String?);
  }

  String get text => core.spokenText(lines: lines.map((l) => l.wire).toList(), summary: summary, subtitles: false);
  String get srt => core.spokenText(lines: lines.map((l) => l.wire).toList(), subtitles: true);
  static String clock(Duration d) => core.spokenTime(d.inMilliseconds);
}

/// Tracks are supplied in file order. Rust preserves that order for ties.
List<SaidLine> mergeLines(List<List<SaidLine>> perTrack) => core.spokenOrder([
  for (final track in perTrack) [for (final line in track) line.wire],
]).map(SaidLine.fromCore).toList();

/// Writes recordings out through the platform's speech recognition (channel 'ghost/scribe') and keeps the result in
/// files beside each recording.
class CallScribe extends ChangeNotifier {
  CallScribe._();
  static final CallScribe instance = CallScribe._();
  static const _channel = MethodChannel('ghost/scribe');

  bool? _available;

  /// Whether this device can write out words: a phone with on-device speech recognition (Android 13 and up), a Mac or
  /// an iPhone whose speech recognition runs on the device, or Windows with a speech language installed
  /// (windows/runner/speech.cpp).
  Future<bool> available() async {
    if (kIsWeb || !(PlatformInfo.isAndroid || PlatformInfo.isMacOS || PlatformInfo.isIOS || PlatformInfo.isWindows)) return false;
    try {
      return _available ??= await _channel.invokeMethod<bool>('available') ?? false;
    } catch (_) {
      return _available = false;
    }
  }

  /// The recordings being written out now, by id, and how far each is (0 to 1).
  final Map<String, double> working = {};

  /// Keep the transcript beside the recording. A recording with another
  /// extension still needs a distinct path so writing or forgetting its
  /// transcript can never overwrite or delete the recording itself.
  static File _file(Recording r, String ext) {
    final stem = r.path.toLowerCase().endsWith('.mp4') ? r.path.substring(0, r.path.length - 4) : r.path;
    return File('$stem.$ext');
  }

  /// The plain text attachment for sharing a transcript.
  String textPathOf(Recording r) => _file(r, 'txt').path;

  /// Dashboard reads should never start transcription or block on file I/O.
  Future<Transcript?> readSaved(Recording r) async {
    try {
      return Transcript.fromJson(jsonDecode(await _file(r, 'transcript.json').readAsString()));
    } catch (_) {
      return null;
    }
  }

  /// [r]'s words, where they were written out already.
  Transcript? of(Recording r) {
    try {
      return Transcript.fromJson(jsonDecode(_file(r, 'transcript.json').readAsStringSync()));
    } catch (_) {
      return null;
    }
  }

  /// Where [r]'s subtitles are, once written out: what the player shows over it.
  String? subtitlesOf(Recording r) {
    final f = _file(r, 'srt');
    return f.existsSync() ? f.path : null;
  }

  /// Writes out [r]'s words; the transcript, or the reason it couldn't.
  Future<(Transcript?, String?)> transcribe(Recording r) async {
    if (!await available()) return (null, 'This device can\'t write out speech yet.');
    if (working.containsKey(r.id)) return (null, 'Already writing it out.');
    working[r.id] = 0;
    notifyListeners();
    try {
      final language = PlatformDispatcher.instance.locale.toLanguageTag();
      final per = <List<SaidLine>>[];
      // Track 0 is everyone together; each after it is one person's (Recording.people).
      for (final (i, who) in r.people.indexed) {
        final got = await _channel.invokeMethod<List>('transcribe', {'path': r.path, 'track': i + 1, 'language': language}) ?? const [];
        per.add([
          for (final g in got)
            if (g is Map) SaidLine(who: who, start: Duration(milliseconds: (g['start'] as num).toInt()), end: Duration(milliseconds: (g['end'] as num).toInt()), text: '${g['text']}'),
        ]);
        working[r.id] = (i + 1) / r.people.length;
        notifyListeners();
      }
      final lines = mergeLines(per);
      // Newly transcribed calls use the same on-device language as message recaps.
      String? summary;
      if (lines.isNotEmpty && (PlatformInfo.isAndroid || LocalAi.appleDevice)) {
        summary = await LocalAi.instance.summarize([for (final l in lines) '${l.who}: ${l.text}'].join('\n'));
      }
      final t = Transcript(lines: lines, summary: summary);
      _file(r, 'transcript.json').writeAsStringSync(jsonEncode(t.toJson()));
      _file(r, 'txt').writeAsStringSync(t.text);
      _file(r, 'srt').writeAsStringSync(t.srt);
      return (t, null);
    } on PlatformException catch (e) {
      return (null, e.message ?? 'The words couldn\'t be written out.');
    } catch (e) {
      return (null, 'The words couldn\'t be written out: $e');
    } finally {
      working.remove(r.id);
      notifyListeners();
    }
  }

  /// Forgets [r]'s words (with the recording, or on their own).
  void forget(Recording r) {
    for (final ext in ['transcript.json', 'txt', 'srt']) {
      try {
        _file(r, ext).deleteSync();
      } catch (_) {}
    }
    notifyListeners();
  }
}
