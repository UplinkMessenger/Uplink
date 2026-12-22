import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/voice/recorder.dart';
import 'package:ghost_messaging/voice/recording_playback.dart';

// The front-end performance audit of 2026-12-21, batch "media": what a call's recording holds in memory when it is
// opened again, and when someone is first heard long after it began (the Dart half; tool/ci/mac_media.test.mjs has the
// Mac's and the iPhone's, with what a picture pasted on a Mac costs, and android RecordedVoiceTest.kt the phone's). Each
// measurement prints `PERF|<finding>|<what>|<number>|<unit>`; the one that is a timing says so.

void _perf(String id, String what, Object n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

/// The disk as these use it: how much memory was asked for to read files into. One read into again counts once, and one
/// made for each read counts each time: a loop that makes them is as heavy as the whole file, for all that each is small.
base class _Disk extends IOOverrides {
  int asked = 0;
  final _used = Set<Object>.identity();

  T read<T extends List<int>>(T into) {
    if (_used.add(into)) asked += into.length;
    return into;
  }

  @override
  File createFile(String path) => _File(super.createFile(path), this);
}

class _File implements File {
  _File(this._file, this._disk);
  final File _file;
  final _Disk _disk;

  @override
  String get path => _file.path;

  @override
  bool existsSync() => _file.existsSync();

  @override
  int lengthSync() => _file.lengthSync();

  @override
  Uint8List readAsBytesSync() => _disk.read(_file.readAsBytesSync());

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) => _Open(_file.openSync(mode: mode), _disk);

  @override
  Object? noSuchMethod(Invocation i) => throw UnsupportedError('${i.memberName}');
}

class _Open implements RandomAccessFile {
  _Open(this._file, this._disk);
  final RandomAccessFile _file;
  final _Disk _disk;

  @override
  int lengthSync() => _file.lengthSync();

  @override
  void setPositionSync(int position) => _file.setPositionSync(position);

  @override
  Uint8List readSync(int count) => _disk.read(_file.readSync(count));

  @override
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) => _file.readIntoSync(_disk.read(buffer), start, end);

  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) => _file.writeFromSync(buffer, start, end);

  @override
  void closeSync() => _file.closeSync();

  @override
  Object? noSuchMethod(Invocation i) => throw UnsupportedError('${i.memberName}');
}

/// [waveform] as it was while it read a voice whole, to hold it to.
List<double> _waveform(String pcm) {
  final d = ByteData.sublistView(File(pcm).readAsBytesSync());
  final n = d.lengthInBytes ~/ 2;
  const step = RecordingMeter.step;
  final out = <double>[];
  for (var at = 0; at < n; at += step) {
    var peak = 0;
    final end = math.min(n, at + step);
    for (var i = at; i < end; i++) {
      final v = d.getInt16(i * 2, Endian.little).abs();
      if (v > peak) peak = v;
    }
    out.add(peak / 32768);
  }
  return out;
}

/// The WAV of [data] as [wrapWav] made it while it read a voice whole: the 44 bytes every one of them starts with but for
/// the two lengths in them, then the voice.
Uint8List _wav(Uint8List data) {
  final h = ByteData.sublistView(Uint8List.fromList([
    ...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVEfmt '.codeUnits, 16, 0, 0, 0, 1, 0, 1, 0, //
    0x80, 0xBB, 0, 0, 0, 0x77, 1, 0, 2, 0, 16, 0, ...'data'.codeUnits, 0, 0, 0, 0,
  ]));
  h.setUint32(4, 36 + data.length, Endian.little);
  h.setUint32(40, data.length, Endian.little);
  return (BytesBuilder()..add(h.buffer.asUint8List())..add(data)).takeBytes();
}

/// [bytes] of a voice, 48 kHz mono 16-bit: louder and quieter, no two steps of its waveform alike.
Uint8List _voice(int bytes, {int seed = 1}) {
  final chance = math.Random(seed), out = Uint8List(bytes), d = ByteData.sublistView(out);
  var loud = 0;
  for (var i = 0; i + 1 < bytes; i += 2) {
    if (i % (RecordingMeter.step * 2) == 0) loud = 1 + chance.nextInt(32767);
    d.setInt16(i, ((i * 40503) % (loud * 2 + 1)) - loud, Endian.little);
  }
  if (bytes.isOdd) out[bytes - 1] = 77;
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('uplink-perf-media'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('media1: a kept recording\'s voice opened in the mixer', () {
    test('a voice of three minutes', () {
      const bytes = 3 * 60 * 96000;
      final pcm = '${dir.path}/v1.pcm', wav = '${dir.path}/v1.wav', voice = _voice(bytes);
      File(pcm).writeAsBytesSync(voice);

      final drawn = _Disk();
      final wave = IOOverrides.runWithIOOverrides(() => waveform(pcm), drawn);
      _perf('media1', 'a voice of three minutes opened: memory asked for to read it for its waveform', drawn.asked, 'bytes');
      expect(drawn.asked, lessThanOrEqualTo(1000000));
      expect(wave, hasLength(1800));
      expect(wave, _waveform(pcm));

      final wrapped = _Disk();
      IOOverrides.runWithIOOverrides(() => wrapWav(pcm, wav), wrapped);
      _perf('media1', 'a voice of three minutes opened: memory asked for to read it for the WAV its player plays', wrapped.asked, 'bytes');
      expect(wrapped.asked, lessThanOrEqualTo(1000000));
      expect(File(wav).lengthSync(), bytes + 44, reason: 'what the next opening knows a whole one by');
      expect(_same(File(wav).readAsBytesSync(), _wav(voice)), isTrue);
    });

    test('voices of any length, cut anywhere: the waveform and the WAV they had', () {
      const step = RecordingMeter.step * 2, piece = step * 100;
      final pcm = '${dir.path}/v.pcm', wav = '${dir.path}/v.wav';
      for (final near in [0, step, piece - step, piece, piece + step, piece * 2, 1000000]) {
        for (final off in [-3, -2, -1, 0, 1, 2, 3]) {
          final bytes = near + off;
          if (bytes < 0) continue;
          final voice = _voice(bytes, seed: bytes);
          File(pcm).writeAsBytesSync(voice);
          expect(waveform(pcm), _waveform(pcm), reason: '$bytes bytes');
          wrapWav(pcm, wav);
          expect(_same(File(wav).readAsBytesSync(), _wav(voice)), isTrue, reason: '$bytes bytes');
        }
      }
      expect(() => waveform('${dir.path}/none.pcm'), throwsA(isA<FileSystemException>()));
      expect(() => wrapWav('${dir.path}/none.pcm', '${dir.path}/none.wav'), throwsA(isA<FileSystemException>()));
      expect(File('${dir.path}/none.wav').existsSync(), isFalse, reason: 'no WAV of a voice that is not there');
    });

    test('closed while it was opening, and opened again: the voice is whole, whichever of the two is read out first', () async {
      // A closed one goes on until its voice is read, and the device writes a voice as it reads it. Were it one file for
      // both, the one opened again would begin it anew under the first, which would then keep silence for what the other
      // had yet to read, for good, and take the file away from it.
      const channel = MethodChannel('ghost/scribe');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      CallRecorder.folderForTest = dir;
      addTearDown(() {
        CallRecorder.folderForTest = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      final voice = _voice(960000);
      final r = Recording(id: 'rec1', path: (File('${dir.path}/rec1.mp4')..writeAsBytesSync([1])).path, space: '', at: DateTime(2026, 12, 21), seconds: 10, people: const ['Maya']);
      final folder = RecordingPlayback.folderFor(r)..createSync(recursive: true), pcm = File('${folder.path}/v1.pcm');
      // What an app that was closed in the middle of one leaves.
      File('${folder.path}/v1.raw').writeAsBytesSync(Uint8List(2000000));
      for (final order in [[0, 1], [1, 0]]) {
        final begun = [Completer<void>(), Completer<void>()], rest = [Completer<void>(), Completer<void>()], opens = <Future<void>>[];
        var asked = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          final me = asked++, there = const [600000, 200000][me];
          final out = File((call.arguments as Map)['out'] as String).openSync(mode: FileMode.write)..writeFromSync(voice, 0, there);
          begun[me].complete();
          await rest[me].future;
          out
            ..writeFromSync(voice, there)
            ..closeSync();
          return {'rate': 48000, 'channels': 1, 'samples': voice.length ~/ 2};
        });
        for (final b in begun) {
          final p = RecordingPlayback(r);
          opens.add(p.open());
          await b.future;
          // The one opened again too, so that neither comes to a player: not every machine that tests has one.
          p.dispose();
        }
        for (final i in order) {
          rest[i].complete();
          await opens[i];
          expect(pcm.existsSync() && _same(pcm.readAsBytesSync(), voice), isTrue, reason: '${i == 0 ? 'the closed one\'s' : 'the one opened again\'s'}, read out ${i == order.first ? 'first' : 'last'}');
          pcm.deleteSync();
        }
        expect([for (final f in folder.listSync()) if (f.path.endsWith('.raw')) f.path], isEmpty, reason: 'and nothing of either is left beside it');
      }
    });
  });

  group('media1: the meters of a recording being made', () {
    const missed = 30 * 60 * 96000;

    /// The file of someone first heard half an hour in, as the native half leaves it: silence for all they missed, and
    /// what came of their voice after it.
    RandomAccessFile late(String path, Uint8List voice) {
      final file = File(path).openSync(mode: FileMode.write);
      addTearDown(file.closeSync);
      return file
        ..truncateSync(missed)
        ..setPositionSync(missed)
        ..writeFromSync(voice);
    }

    /// Steps of the waveform there are in the file at [path].
    int steps(String path) => File(path).lengthSync() ~/ (RecordingMeter.step * 2);

    test('someone first heard half an hour in', () {
      final path = '${dir.path}/late.pcm', voice = _voice(48000);
      late(path, voice);
      final disk = _Disk(), meter = RecordingMeter();
      addTearDown(meter.dispose);
      final w = Stopwatch()..start();
      IOOverrides.runWithIOOverrides(() => meter.read({'late': path}), disk);
      w.stop();
      const where = 'someone first heard half an hour into a recording, the meters\' next look, on the thread that draws';
      _perf('media1', '$where: memory asked for to read what their file has grown by', disk.asked, 'bytes');
      expect(disk.asked, lessThanOrEqualTo(1000000));
      _perf('media1', '$where: how long it takes in a debug build (a noisy timing)', w.elapsedMilliseconds, 'milliseconds');
      expect(meter.now['late']!.peak, greaterThan(0));
      expect(meter.levels['late'], _waveform(path));
      expect(meter.levels['late']!.take(18000).every((l) => l == 0), isTrue);
      expect(meter.levels['late']!.last, greaterThan(0));
    });

    test('every look has all there is of everyone', () {
      // The timeline works each step of the mix out once, as soon as anyone has it (recording_float.dart): a voice whose
      // waveform came a look later would be missing from it for good.
      final path = '${dir.path}/late.pcm', me = '${dir.path}/me.pcm', voice = _voice(480000, seed: 5);
      final file = late(path, Uint8List(0)), mine = File(me).openSync(mode: FileMode.write);
      addTearDown(mine.closeSync);
      final meter = RecordingMeter();
      addTearDown(meter.dispose);
      var told = 0;
      meter.addListener(() => told++);
      for (var i = 0; i < 100; i++) {
        final more = Uint8List.sublistView(voice, i * 4800, (i + 1) * 4800);
        file.writeFromSync(more);
        mine.writeFromSync(more);
        meter.read({'me': me, 'late': path});
        expect(meter.levels['me'] ?? const [], hasLength(steps(me)));
        expect(meter.levels['late'], hasLength(steps(path)));
        expect(meter.now['late'], meter.now['me']);
      }
      expect(told, 100);
      expect(meter.levels['late'], _waveform(path));
      expect(meter.levels['me'], _waveform(me));
    });

    test('silence but for a sample here and there', () {
      const step = RecordingMeter.step;
      final path = '${dir.path}/v.pcm', chance = math.Random(7), meter = RecordingMeter();
      addTearDown(meter.dispose);
      final file = File(path).openSync(mode: FileMode.write);
      addTearDown(file.closeSync);
      // Looks at one step, at a few, and at more than is read at once.
      for (final many in [1, 1, 3, 99, 100, 101, 250]) {
        final d = ByteData(many * step * 2);
        for (var k = 0; k < many; k++) {
          final at = const [0, 1, 2, 3, step ~/ 2, step - 2, step - 1][chance.nextInt(7)];
          d.setInt16((k * step + at) * 2, const [0, 1, -1, 255, 256, -256, 32767, -32768][chance.nextInt(8)], Endian.little);
        }
        file.writeFromSync(d.buffer.asUint8List());
        meter.read({'v': path});
        expect(meter.levels['v'], _waveform(path), reason: '$many steps more');
      }
      expect(meter.levels['v']!.toSet(), hasLength(6), reason: 'as loud as any of them is');
    });
  });
}

/// Whether two files' bytes are the same (expect() on lists of millions is a matter of minutes).
bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
