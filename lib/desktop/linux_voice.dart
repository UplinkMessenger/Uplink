/// A voice message recorded on Linux (GMFB-32: "Hold-to-record voice messages on Mac, Windows and Linux"). The Mac and
/// Windows have a recorder of their own in the app (DeskSound.swift, desk_sound.cpp); Linux's is a program the desktop
/// already has, run for as long as the recording lasts, as the file chooser there is zenity or kdialog
/// (linux_dialogs.dart): PipeWire's `pw-record`, PulseAudio's `parecord`, ALSA's `arecord` or `ffmpeg`, the first
/// that is installed and starts. None installed: [LinuxVoice.available] is false and no microphone is offered
/// ([Sms.canRecordVoice]).
///
/// Each records plain sound to a WAV file (16 kHz, one channel, 16 bits). How loud it is comes from the end of that
/// file as it grows. Stopped, the sound is made what the other platforms send, AAC in an `.m4a`, where `ffmpeg` is
/// there to make it; where it isn't, the WAV itself goes, which every phone and computer plays, and since that is
/// eight times the size a recording is shorter ([LinuxVoice.plainSeconds]).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../platform_info.dart';

final _config = core.deskVoiceConfig();

/// What is recorded: samples a second, and the bytes those are (one channel, two bytes a sample).
final linuxVoiceRate = _config.rate;
final linuxVoiceBytesPerSecond = _config.raw;

/// The programs that can record, in the order they are tried: the desktop's own sound server's first (what nearly
/// every desktop since 2022 runs, then the one before it), then the sound card itself, then ffmpeg.
final linuxRecorders = List<String>.unmodifiable(_config.tools);

/// What [tool] (one of [linuxRecorders], at [program]) is run with to record the microphone into the WAV at [out]
/// until it is told to stop.
List<String> linuxRecordCommand(String tool, String program, String out) =>
    core.deskRecordCommand(tool: tool, program: program, output: out) ?? (throw ArgumentError.value(tool, 'tool', 'not a recorder'));

/// What ffmpeg (at [program]) is run with to make the WAV at [wav] the `.m4a` at [out]: AAC at 24 kbit/s, as the
/// Mac records (DeskSound.swift), so a text's size limit means the same length here.
List<String> linuxEncodeCommand(String program, String wav, String out) =>
    core.deskEncodeCommand(program: program, wav: wav, output: out);

/// Where the program called [name] is, looked for along [env]'s PATH; null where it isn't installed.
String? findProgram(String name, {required Map<String, String> env, bool Function(String path)? exists}) {
  final there = exists ?? (p) => File(p).existsSync();
  for (final at in core.deskProgramPaths(name, env['PATH'])) {
    if (there(at)) return at;
  }
  return null;
}

/// Whether [bytes] are a WAV file, by the letters every one starts with.
bool isWav(Uint8List bytes) => core.deskIsWav(Uint8List.sublistView(bytes, 0, bytes.length < 12 ? bytes.length : 12));

/// The sound in a WAV file, without its header; empty where there is none.
Uint8List wavSamples(Uint8List bytes) {
  final sound = core.deskWavSound(bytes);
  if (sound == null) return Uint8List(0);
  // Whole samples only.
  return Uint8List.sublistView(bytes, sound.start, sound.start + sound.length);
}

/// How long the sound in a WAV runs, in milliseconds; 0 where it can't be told.
int wavMillis(Uint8List bytes) => core.deskWavSound(bytes)?.millis ?? 0;

/// [samples] (16 bits, one channel, [linuxVoiceRate] a second) as a WAV file with a header that says how long it is.
Uint8List wavFile(Uint8List samples) => (BytesBuilder(copy: false)
      ..add(core.deskWavHeader(samples.length))
      ..add(samples))
    .takeBytes();

/// How loud [samples] are, 0 to 1: the loudest of them.
double pcmLevel(Uint8List samples) => core.deskPcmLevel(samples);

/// The recorder: answers what the Mac's and Windows' answer over their channel ([MacPlatform.voiceStart] and the
/// three beside it), so everything above it is the same on all three.
class LinuxVoice {
  LinuxVoice({Map<String, String>? env, bool Function(String path)? exists, Future<Process> Function(String program, List<String> args)? spawn, Future<ProcessResult> Function(String program, List<String> args)? run, Directory? dir, Duration? settle})
      : _env = env ?? PlatformInfo.environment,
        _exists = exists,
        _spawn = spawn ?? Process.start,
        _run = run ?? Process.run,
        _dir = dir,
        settle = settle ?? Duration(milliseconds: _config.settle);

  /// This computer's; a test puts its own here.
  static LinuxVoice instance = LinuxVoice();

  /// How long a recording may run where there is no ffmpeg to make it small: the WAV that goes is 32 KB a second,
  /// so two minutes is under 4 MB.
  static final plainSeconds = _config.plainSeconds;

  final Map<String, String> _env;
  final bool Function(String path)? _exists;
  final Future<Process> Function(String program, List<String> args) _spawn;
  final Future<ProcessResult> Function(String program, List<String> args) _run;
  final Directory? _dir;

  /// How long a recorder is given to show it has started: one whose sound server isn't running ends at once, and the
  /// next is tried.
  final Duration settle;

  /// The recorders installed here, in the order they are tried, each with where it is. Looked for once.
  late final List<(String tool, String program)> recorders = [
    for (final tool in linuxRecorders)
      if (findProgram(tool, env: _env, exists: _exists) case final program?) (tool, program),
  ];

  /// ffmpeg, which makes the recording an `.m4a`; null where it isn't installed.
  late final String? encoder = findProgram('ffmpeg', env: _env, exists: _exists);

  /// Whether a voice message can be recorded on this computer at all.
  bool get available => recorders.isNotEmpty;

  /// Whether what is recorded goes as the `.m4a` the other platforms send. A text's voice message must: a carrier
  /// takes no WAV, and none that would fit.
  bool get encodes => encoder != null;

  Directory get _folder => _dir ?? Directory('${Directory.systemTemp.path}/ghost-voice-rec');

  Process? _process;
  File? _file;
  int _limit = 0;

  /// The recorder running now, by name; null while nothing is recorded.
  String? get recording => _process == null ? null : _tool;
  String? _tool;

  /// Starts recording, to stop at about [bytes] of `.m4a`: `{ok: true, seconds}` with how long that is, or
  /// `{ok: false, error}` in words.
  Future<Map> start(int bytes) async {
    await cancel();
    core.DeskRecorder advance(core.DeskRecorderResult result, [int previous = 0]) => core.deskRecorder(
      count: recorders.length, previous: previous, result: result, at: DateTime.now().microsecondsSinceEpoch,
    );
    var plan = advance(core.DeskRecorderResult.begin);
    if (plan.action == core.DeskRecorderAction.missing) return const {'ok': false, 'error': 'This computer has nothing to record with. Install pipewire, pulseaudio-utils, alsa-utils or ffmpeg.'};
    final limit = core.deskLinuxLimit(bytes, encodes);
    _folder.createSync(recursive: true);
    while (plan.action == core.DeskRecorderAction.start) {
      final (tool, program) = recorders[plan.index];
      final file = File('${_folder.path}/${plan.name}');
      final command = linuxRecordCommand(tool, program, file.path);
      final Process process;
      try {
        process = await _spawn(command.first, command.sublist(1));
      } on ProcessException {
        plan = advance(core.DeskRecorderResult.spawnFailed, plan.index);
        continue;
      }
      // What it says is not read; left unread it would stop a talkative one.
      unawaited(process.stdout.drain<void>().catchError((_) {}));
      unawaited(process.stderr.drain<void>().catchError((_) {}));
      var ended = false;
      unawaited(process.exitCode.then((_) => ended = true));
      await Future<void>.delayed(settle);
      plan = advance(ended ? core.DeskRecorderResult.exited : core.DeskRecorderResult.running, plan.index);
      if (plan.discard) _remove(file);
      if (plan.action != core.DeskRecorderAction.keep) continue;
      _process = process;
      _file = file;
      _tool = tool;
      _limit = limit.bytes;
      return {'ok': true, 'seconds': limit.seconds};
    }
    return const {'ok': false, 'error': 'The microphone could not be started'};
  }

  /// How loud it is now (`level`, 0 to 1: the last tenth of a second in the file) and whether the recording is as
  /// long as it may be (`full`).
  Future<Map> level() async {
    final file = _file;
    if (_process == null || file == null) return const {};
    try {
      final read = core.deskLevelRead(file.lengthSync(), _limit);
      if (read == null) return const {'level': 0.0, 'full': false};
      final raf = file.openSync();
      try {
        raf.setPositionSync(read.start);
        return {'level': pcmLevel(raf.readSync(read.length)), 'full': read.full};
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return const {};
    }
  }

  /// Throws the recording under way away.
  Future<void> cancel() async {
    final file = await _end();
    if (file != null) _remove(file);
  }

  /// Ends the recording: an `.m4a`'s bytes where ffmpeg made one, else the WAV's; null where there is under a second.
  Future<Uint8List?> stop() async {
    final limit = _limit;
    final file = await _end();
    if (file == null) return null;
    final Uint8List? wav;
    try {
      wav = core.deskRecordedWav(await file.readAsBytes(), limit);
    } catch (_) {
      return null;
    } finally {
      _remove(file);
    }
    if (wav == null) return null;
    final encoding = core.deskEncoding(file.path, encoder);
    if (encoding == null) return wav;
    final from = File(encoding.input), to = File(encoding.output);
    try {
      await from.writeAsBytes(wav, flush: true);
      final command = encoding.command;
      final done = await _run(command.first, command.sublist(1));
      final source = core.deskClipSource(done.exitCode, to.existsSync() ? to.lengthSync() : null);
      if (source == core.DeskClipSource.aac) return await to.readAsBytes();
      return wav;
    } catch (_) {
      return wav;
    } finally {
      _remove(from);
      _remove(to);
    }
  }

  /// Stops the recorder as Ctrl-C would, which is when each writes its file's end; one that will not go is ended.
  Future<File?> _end() async {
    final process = _process, file = _file;
    _process = null;
    _file = null;
    _tool = null;
    if (process == null) return null;
    process.kill(ProcessSignal.sigint);
    await process.exitCode.timeout(Duration(milliseconds: _config.interrupt), onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    });
    return file;
  }

  void _remove(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}
