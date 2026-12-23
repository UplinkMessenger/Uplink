part of 'native_compute_io.dart';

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
