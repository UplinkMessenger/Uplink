// Measures a recording's waveform in Rust, a block at a time, and can write it out as mono 48 kHz on the way.
// Part of lib/compute/native_compute_io.dart. Used by lib/voice/ for playback and waveforms.
part of 'native_compute_io.dart';

@Native<Int32 Function(Pointer<Int16>, Size, Size, Pointer<Uint16>, Size)>(symbol: 'uplink_recording_v1_peaks')
external int _pcmPeaks(Pointer<Int16> input, int count, int step, Pointer<Uint16> output, int capacity);

@Native<Int32 Function(Pointer<Int16>, Size, Size, Size, Pointer<Int16>, Size)>(symbol: 'uplink_recording_v1_mono')
external int _pcmMono(Pointer<Int16> input, int count, int rate, int channels, Pointer<Int16> output, int capacity);

/// Peak per [step] signed 16-bit samples and the exact sample count. When
/// preparing [wav], convert to mono 48 kHz if necessary and measure the
/// same samples that go to disk. Only the final peak can be a partial bin.
/// On a missing binding or unsupported format the caller recreates any
/// partial output with the existing converter. File errors propagate.
(List<double>, int)? nativePcmReadings(
  String path,
  int step, {
  int header = 0,
  ({String path, int rate, int channels, Uint8List Function(int length) prefix})? wav,
}) {
  const target = 48000, limit = 480000;
  if (!useNativeCompute || step < 1 || step > limit || header < 0) return null;
  if (wav != null && (header != 0 || wav.path == path)) return null;
  final rate = wav?.rate ?? target, channels = wav?.channels ?? 1;
  if (rate < 1 || channels < 1 || rate > limit ~/ channels) return null;
  final convert = rate != target || channels != 1;
  if (convert && target % step != 0) return null;
  return using((arena) {
    final file = arena.using(File(path).openSync(), (f) => f.closeSync());
    if (header > 0) file.setPositionSync(header);
    final size = file.lengthSync() - header;
    final sink = wav == null ? null : arena.using(File(wav.path).openSync(mode: FileMode.write), (f) => f.closeSync());
    if (wav != null) {
      final length = convert ? size ~/ (channels * 2) * target ~/ rate * 2 : size;
      sink!.writeFromSync(wav.prefix(length));
    }

    // Whole seconds keep the converter's phase exact. For direct reads
    // batch complete bins together, including interleaved voice notes.
    if (size <= 0) return (<double>[], 0);
    final maxBins = step > 96000 ? 1 : 96000 ~/ step;
    final binsPerBlock = ((size + 2 * step - 1) ~/ (2 * step)).clamp(1, maxBins);
    final block = convert ? rate * channels : binsPerBlock * step;
    final pcm = arena<Int16>(block);
    final bytes = pcm.cast<Uint8>().asTypedList(block * 2);
    final mono = convert ? arena<Int16>(target) : pcm;
    final data = convert ? mono.cast<Uint8>().asTypedList(target * 2) : bytes;
    final count = (convert ? target : block) ~/ step;
    final peaks = arena<Uint16>(count);
    final bins = peaks.asTypedList(count);
    final levels = <double>[];
    var samples = 0;
    while (true) {
      var n = 0;
      while (n < bytes.length) {
        final read = file.readIntoSync(bytes, n);
        if (read == 0) break;
        n += read;
      }
      if (n == 0) break;
      var made = n ~/ 2;
      int found;
      try {
        if (convert) {
          made = _pcmMono(pcm, made, rate, channels, mono, target);
          if (made < 0 || made > target) return null;
        }
        found = _pcmPeaks(mono, made, step, peaks, count);
      } catch (_) {
        return null;
      }
      if (found != (made + step - 1) ~/ step) return null;
      for (var i = 0; i < found; i++) {
        levels.add(bins[i] / 32768);
      }
      samples += made;
      // Keep an odd trailing byte when copying raw mono, just like wrapWav.
      sink?.writeFromSync(data, 0, convert ? made * 2 : n);
      if (n < bytes.length) break;
    }
    return (levels, samples);
  });
}

final class _Gain extends Struct {
  @Int64()
  external int sample;

  @Double()
  external double gain;
}

final class _Envelope extends Struct {
  @Size()
  external int next;

  @Double()
  external double gain;
}

@Native<Int32 Function(Pointer<Int16>, Pointer<Double>, Size, Int64, Pointer<_Gain>, Size, Pointer<_Envelope>)>(
  symbol: 'uplink_recording_v1_add',
)
external int _addTrack(
  Pointer<Int16> input,
  Pointer<Double> sum,
  int count,
  int start,
  Pointer<_Gain> points,
  int length,
  Pointer<_Envelope> state,
);

@Native<Int32 Function(Pointer<Double>, Pointer<Int16>, Size)>(symbol: 'uplink_recording_v1_render')
external int _renderMix(Pointer<Double> sum, Pointer<Int16> output, int count);

/// Mix finalized mono PCM files on the recording worker. When saving an
/// edit, also write each WAV's raw samples for the encoder in the same pass.
/// A false result asks the caller to recreate all outputs with uplink_voice.
/// I/O errors propagate just as for the Dart mixer.
bool nativeMixPcm(
  List<String> inputs,
  String output, {
  List<List<({int sample, double gain})>>? gains,
  List<String>? extracted,
  int header = 0,
}) {
  if (!useNativeCompute || header < 0 || (extracted != null && extracted.length != inputs.length)) return false;
  return using((arena) {
    const block = 48000;
    // Arena's default allocator zeroes the accumulator. Rust clears the
    // portion rendered after each block. The same PCM buffer serves every
    // input, the optional single-track copies, and the resulting output.
    final sum = arena<Double>(block);
    final pcm = arena<Int16>(block);
    final bytes = pcm.cast<Uint8>().asTypedList(block * 2);
    final envelopes = <({Pointer<_Gain> points, int length, Pointer<_Envelope> state})>[];
    for (var i = 0; i < inputs.length; i++) {
      final curve = gains != null && i < gains.length ? gains[i] : const <({int sample, double gain})>[];
      if (curve.length > 1 << 20) return false;
      final points = arena<_Gain>(curve.isEmpty ? 1 : curve.length);
      for (var j = 0; j < curve.length; j++) {
        final point = curve[j];
        if (!point.gain.isFinite) return false;
        points[j]
          ..sample = point.sample
          ..gain = point.gain;
      }
      final state = arena<_Envelope>();
      state.ref.gain = 1;
      envelopes.add((points: points, length: curve.length, state: state));
    }

    RandomAccessFile open(String path, {bool write = false}) =>
        arena.using(File(path).openSync(mode: write ? FileMode.write : FileMode.read), (file) => file.closeSync());
    final sources = [for (final path in inputs) open(path)..setPositionSync(header)];
    final voices = [
      if (extracted != null)
        for (final path in extracted) open(path, write: true),
    ];
    final sink = open(output, write: true);
    var done = 0;
    while (true) {
      var longest = 0;
      for (var i = 0; i < sources.length; i++) {
        final read = sources[i].readIntoSync(bytes);
        if (read == 0) continue;
        if (extracted != null) voices[i].writeFromSync(bytes, 0, read);
        final n = read ~/ 2;
        if (n > longest) longest = n;
        final env = envelopes[i];
        try {
          if (_addTrack(pcm, sum, n, done, env.points, env.length, env.state) != 1) return false;
        } catch (_) {
          return false;
        }
      }
      if (longest == 0) return true;
      try {
        if (_renderMix(sum, pcm, longest) != 1) return false;
      } catch (_) {
        return false;
      }
      sink.writeFromSync(bytes, 0, longest * 2);
      done += longest;
    }
  });
}
