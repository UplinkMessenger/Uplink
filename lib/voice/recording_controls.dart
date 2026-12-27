import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_voice/recording.dart';

/// A recording or playback owns the immutable state. Rust applies each
/// edit to the voices in that recording, including simultaneous edits.
class RecordingControls extends RecordingMix {
  core.RecordingControls _state = (voices: const [], revision: 0);
  Map<String, core.RecordingVoice> _voices = const {};

  @override
  double gainAt(String key, int sample) => core.recordingGain(points(key), sample);

  @override
  double fader(String key) => _voices[key]?.fader ?? 1;
  @override
  bool muted(String key) => _voices[key]?.muted ?? false;
  @override
  bool soloed(String key) => _voices[key]?.solo ?? false;
  @override
  bool get anySolo => _voices.values.any((v) => v.solo);
  @override
  double gain(String key) => _voices[key]?.gain ?? (anySolo ? 0 : 1);
  @override
  List<GainPoint> points(String key) => List.unmodifiable(_voices[key]?.points ?? const <GainPoint>[]);

  @override
  void clear() => _edit('', 'clear', 0, 0, const []);
  @override
  void setFader(String key, double value, int sample, {Iterable<String> among = const []}) =>
      _edit(key, 'fader', value, sample, among);
  @override
  void setMuted(String key, bool on, int sample, {Iterable<String> among = const []}) =>
      _edit(key, 'mute', on ? 1 : 0, sample, among);
  @override
  void setSolo(String key, bool on, int sample, {Iterable<String> among = const []}) =>
      _edit(key, 'solo', on ? 1 : 0, sample, among);

  void _edit(String key, String control, double value, int sample, Iterable<String> among) {
    final next = core.recordingChange(state: _state, key: key, control: control, value: value, sample: sample, among: among.toList());
    if (_state.revision == next.revision) return;
    _state = next;
    revision = next.revision;
    _voices = {for (final voice in next.voices) voice.key: voice};
    notifyListeners();
  }
}
