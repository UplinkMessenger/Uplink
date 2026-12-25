import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/scribe.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/calls/recording_ui.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/files/chat_uploads.dart' show OutgoingFile;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/scribe.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/list_harness.dart';
import '../support/space_call_harness.dart';

/// Holds each local upload so the test can inspect precisely what the room
/// queued. No file ever leaves the test directory.
class _Uploads extends Fake implements FilesStore {
  final requested = <OutgoingFile>[];
  @override
  Future<SpaceFile> uploadForChat(
    VoiceChannel c,
    OutgoingFile f, {
    required String byName,
    required int thumbMost,
    required void Function() moved,
    Object? source,
  }) {
    requested.add(f);
    return Completer<SpaceFile>().future;
  }

  @override
  void drop(OutgoingFile f) {}
}

const _words = Transcript(
  summary: 'Friday',
  lines: [SaidLine(who: 'Maya', start: Duration(seconds: 2), end: Duration(seconds: 3), text: 'Meet in the park')],
);

void main() {
  final recorder = CallRecorder.instance;
  final voice = Voice.instance;
  final scribe = CallScribe.instance;
  late Directory folder;
  late _Uploads files;
  late AppState app;
  late HangoutRoom room;
  late Recording clip;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('uplink-recordings-');
    CallRecorder.folderForTest = folder;
    app = AppState();
    final previous = FilesStore.instance, registry = PluginRegistry.instance, channels = voice.own;
    files = _Uploads();
    FilesStore.instance = files;
    voice.testApp = app;
    const plugin = ScribePlugin();
    PluginRegistry.instance = PluginRegistry(const [plugin])..setOn(plugin, AppStore(app), true);
    addTearDown(() {
      FilesStore.instance = previous;
      voice.own = channels;
      voice.clearHangouts();
      voice.testApp = null;
      PluginRegistry.instance = registry;
      for (final r in recorder.kept.where((r) => r.path.startsWith(folder.path)).toList()) {
        recorder.delete(r);
      }
      CallRecorder.folderForTest = null;
      folder.deleteSync(recursive: true);
    });
  });

  Future<void> prepare(WidgetTester t, {bool transcript = true, String suffix = '.mp4'}) async {
    final h = await SpaceHarness.load(t);
    room = h.room();
    voice.putHangout(room);
    voice.own = [room.channel];
    addTearDown(() async {
      for (final o in room.outgoing.toList()) {
        room.discard(o, files);
      }
      await room.close();
    });
    final video = File('${folder.path}/meeting$suffix')..writeAsBytesSync([1, 2, 3]);
    clip = Recording(
      id: 'meeting',
      path: video.path,
      space: 'Planning',
      seed: room.channel.seed,
      at: DateTime(2026, 9, 2),
      seconds: 8,
      people: const ['Maya'],
    );
    if (transcript) {
      File('${folder.path}/meeting.transcript.json').writeAsStringSync(jsonEncode(_words.toJson()));
      File('${folder.path}/meeting.txt').writeAsStringSync(_words.text);
    }
    recorder.keep(clip);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Future<void> finish(WidgetTester t) async {
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    await t.pumpWidget(const SizedBox());
  }

  testWidgets('Send the words queues only the transcript and never the call recording', (t) async {
    await prepare(t);
    await pumpScreen(t, await loadSheet(t), TranscriptScreen(recording: clip), app);
    await tap(t, find.bySemanticsLabel('Send the words to Planning'));
    final sent = files.requested.single;
    expect(sent.path, '${folder.path}/meeting.txt');
    expect(sent.owned, isFalse);
    expect(File(sent.path).readAsStringSync(), _words.text);
    expect(room.outgoing.single.text, 'Friday');
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Follow this topic'));
    expect(find.textContaining('unavailable for topics'), findsWidgets);
    await finish(t);
  });

  testWidgets('the recording itself is queued only by Send on the recording row', (t) async {
    await prepare(t);
    await pumpScreen(t, await loadSheet(t), const RecordingsScreen(), app);
    await tap(t, find.byKey(const ValueKey('recording-meeting')));
    await tap(t, find.text('Send to Planning'));
    expect(files.requested.single.path, clip.path);
    expect(room.outgoing.single.text, contains('Recording of the call'));
    expect(room.outgoing.single.text, contains('Maya'));
    await finish(t);
  });

  testWidgets('forgetting the transcript cannot delete the original under a different extension', (t) async {
    await prepare(t, transcript: false, suffix: '.m4a');
    expect(scribe.subtitlesOf(clip), isNull);
    scribe.forget(clip);
    expect(File(clip.path).readAsBytesSync(), [1, 2, 3]);
  });

  testWidgets('uppercase MP4 recordings also resolve their own transcript', (t) async {
    await prepare(t, suffix: '.MP4');
    expect(scribe.of(clip)?.text, _words.text);
    scribe.forget(clip);
    expect(File(clip.path).readAsBytesSync(), [1, 2, 3]);
    expect(File('${folder.path}/meeting.txt').existsSync(), isFalse);
  });

  testWidgets('the library shows transcription progress and blocks repeated requests', (t) async {
    await prepare(t, transcript: false);
    scribe.working[clip.id] = 0.48;
    addTearDown(() => scribe.working.remove(clip.id));
    await pumpScreen(t, await loadSheet(t), const RecordingsScreen(), app);
    expect(find.textContaining('48%'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('recording-meeting')));
    expect(find.text('Write out the words'), findsNothing);
    await finish(t);
  });

  for (final fail in [false, true]) {
    testWidgets('transcribing a recording handles ${fail ? "a speech-service failure" : "an empty result"}', (t) async {
      await prepare(t, transcript: false);
      const channel = MethodChannel('ghost/scribe');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final requested = <int>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'available') return true;
        if (call.method == 'transcribe') {
          requested.add((call.arguments as Map)['track'] as int);
          if (fail) throw PlatformException(code: 'failed', message: 'Speech recognition unavailable');
          return [];
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await pumpScreen(t, await loadSheet(t), const RecordingsScreen(), app);
      await tap(t, find.byKey(const ValueKey('recording-meeting')));
      await tap(t, find.text('Write out the words'));
      if (!await scribe.available()) {
        expect(find.textContaining("can't write out speech"), findsWidgets);
      } else if (fail) {
        expect(requested, [1]);
        expect(find.textContaining('Speech recognition unavailable'), findsWidgets);
        expect(scribe.of(clip), isNull);
      } else {
        expect(requested, [1]);
        expect(find.byType(TranscriptScreen), findsOneWidget);
        expect(scribe.of(clip)?.lines, isEmpty);
        expect(File('${folder.path}/meeting.txt').existsSync(), isTrue);
      }
      expect(scribe.working, isEmpty);
      await finish(t);
    });
  }
  testWidgets('a missing text sidecar refuses the send without falling back to the recording', (t) async {
    await prepare(t);
    File('${folder.path}/meeting.txt').deleteSync();
    await pumpScreen(t, await loadSheet(t), TranscriptScreen(recording: clip), app);
    await tap(t, find.bySemanticsLabel('Send the words to Planning'));
    expect(files.requested, isEmpty);
    expect(find.textContaining("couldn't be sent there"), findsWidgets);
    expect(File(clip.path).existsSync(), isTrue);
    await finish(t);
  });
}
