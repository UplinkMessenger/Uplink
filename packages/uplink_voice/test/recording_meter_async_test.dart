// The recording's level meter reads without holding up the screen, gives the same levels as the plain way and skips a
// tick while one is still being read. Its stand-in disk throws at any blocking call. For lib/voice/recorder.dart.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_voice/recording.dart';

base class _GatedAsyncDisk extends IOOverrides {
  _GatedAsyncDisk(this.gate, this.onLength);
  final Completer<void> gate;
  final void Function() onLength;
  int lengthCalls = 0;
  int closeCalls = 0;
  bool _paused = false;

  @override
  File createFile(String path) => _GatedFile(super.createFile(path), this);
}

class _GatedFile implements File {
  _GatedFile(this._inner, this._disk);
  final File _inner;
  final _GatedAsyncDisk _disk;

  @override
  String get path => _inner.path;

  @override
  Future<bool> exists() => _inner.exists();

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async => _GatedRaf(await _inner.open(mode: mode), _disk);

  @override
  bool existsSync() => throw StateError('sync existsSync disallowed');

  @override
  int lengthSync() => throw StateError('sync lengthSync disallowed');

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) => throw StateError('sync openSync disallowed');

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnsupportedError('${invocation.memberName}');
}

class _GatedRaf implements RandomAccessFile {
  _GatedRaf(this._inner, this._disk);
  final RandomAccessFile _inner;
  final _GatedAsyncDisk _disk;

  @override
  String get path => _inner.path;

  @override
  Future<int> length() async {
    _disk.lengthCalls++;
    if (!_disk._paused) {
      _disk._paused = true;
      _disk.onLength();
      await _disk.gate.future;
    }
    return _inner.length();
  }

  @override
  Future<RandomAccessFile> setPosition(int position) async {
    await _inner.setPosition(position);
    return this;
  }

  @override
  Future<Uint8List> read(int count) => _inner.read(count);

  @override
  Future<int> readInto(List<int> buffer, [int start = 0, int? end]) => _inner.readInto(buffer, start, end);

  @override
  Future<void> close() async {
    _disk.closeCalls++;
    await _inner.close();
  }

  @override
  int lengthSync() => throw StateError('sync lengthSync disallowed');

  @override
  void setPositionSync(int position) => throw StateError('sync setPositionSync disallowed');

  @override
  Uint8List readSync(int count) => throw StateError('sync readSync disallowed');

  @override
  int readIntoSync(List<int> buffer, [int start = 0, int? end]) => throw StateError('sync readIntoSync disallowed');

  @override
  void closeSync() => throw StateError('sync closeSync disallowed');

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnsupportedError('${invocation.memberName}');
}

void main() {
  test('RecordingMeter.readAsync matches read identically and drops overlapping ticks', () async {
    final dir = Directory.systemTemp.createTempSync('uplink-voice-meter-async-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/voice.pcm';
    final files = {'me': path};

    void appendStep(int amplitude) {
      final samples = Int16List(RecordingMeter.step)..fillRange(0, RecordingMeter.step, amplitude);
      File(path).writeAsBytesSync(samples.buffer.asUint8List(), mode: FileMode.append);
    }

    appendStep(16384);
    appendStep(32700);

    final syncMeter = RecordingMeter();
    final asyncMeter = RecordingMeter();
    addTearDown(syncMeter.dispose);
    addTearDown(asyncMeter.dispose);

    syncMeter.read(files);
    final gate = Completer<void>();
    final started = Completer<void>();
    final disk = _GatedAsyncDisk(gate, started.complete);

    final first = IOOverrides.runWithIOOverrides(() => asyncMeter.readAsync(files), disk);
    await started.future;
    expect(asyncMeter.reading, isTrue);

    // Overlapping ticks while readAsync is in flight are dropped without touching disk.
    await IOOverrides.runWithIOOverrides(() => asyncMeter.readAsync(files), disk);
    await IOOverrides.runWithIOOverrides(() => asyncMeter.readAsync(files), disk);
    expect(disk.lengthCalls, 1);

    gate.complete();
    await first;
    expect(asyncMeter.reading, isFalse);
    expect(asyncMeter.levels, syncMeter.levels);
    expect(asyncMeter.now, syncMeter.now);
    expect(asyncMeter.clipped, syncMeter.clipped);

    await asyncMeter.clearAsync();
    expect(disk.closeCalls, 1);
    expect(asyncMeter.levels, isEmpty);
  });
}
