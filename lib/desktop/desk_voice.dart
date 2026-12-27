import 'dart:io';
import '../platform_info.dart';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import '../sms.dart';
import 'linux_voice.dart';
import 'platform.dart';

/// A voice message recorded with this computer's own microphone (GMFB-32, from the Uplink gap review: "voice messages
/// from the desktop"): the Mac's and the iPhone's DeskSound.swift, Windows' windows/runner/desk_sound.cpp, all asked
/// alike through [MacPlatform]. What they record is what the phone records (android/.../Voice.kt): AAC in an `.m4a`,
/// so a phone plays a computer's clip and a computer a phone's.
///
/// Both kinds of conversation use it, through whatever answers the screens' calls (lib/desktop/remote.dart for a
/// computer paired with a phone, lib/standalone/standalone.dart for one of its own):
/// - **A text** (`voiceStart` with no `file`): the phone's carrier says how long one may be (`voiceLimit`), and the
///   recording goes to the phone as bytes to send ([stopBytes], remote.dart `voiceSend`).
/// - **A file** (`voiceStart` with `file: true`: a network's chat, a space, a friend): no carrier holds it, so
///   [fileSeconds]; the recording is a file in the temporary folder ([finish], `voiceFinish`), sent as any file there
///   is, marked a voice message.
class DeskVoice {
  DeskVoice._();
  static final _config = core.deskVoiceConfig();

  /// How long a voice message that goes as a file may run.
  static final fileSeconds = _config.fileSeconds;

  /// What the Mac's recorder writes in a second (AAC at 24 kbit/s, DeskSound.swift): turns [fileSeconds] into the size
  /// it stops itself at. Windows records at 96 kbit/s and says its own seconds back.
  static final macBytesPerSecond = _config.encoded;

  /// The size a file's recording stops at: [fileSeconds] at the Mac's rate, with room for the file's header.
  static int get fileBytes => _config.fileBytes;

  /// Starts recording: `{ok: true, seconds}` with how long it may run, `{ok: false, denied: true}` where the computer
  /// said no to the microphone. [carrier] is the phone's `voiceLimit` (`{seconds, bytes}`) for a text; null for a file.
  /// Throws, in words, where the microphone couldn't be started.
  static Future<Map<String, Object?>> start({Map? carrier}) async {
    // A text's voice message is an .m4a small enough for the carrier, which Linux makes with ffmpeg alone
    // (lib/desktop/linux_voice.dart): without it only a file's can be recorded there.
    final limit = core.deskVoiceLimit(
      carrier: carrier != null, linux: PlatformInfo.isLinux, encoder: PlatformInfo.isLinux && LinuxVoice.instance.encodes,
      seconds: (carrier?['seconds'] as num?)?.toInt(), bytes: (carrier?['bytes'] as num?)?.toInt(),
    );
    if (limit == null) {
      if (PlatformInfo.isLinux && !LinuxVoice.instance.encodes) throw const VoiceProblem('A voice message in a text needs ffmpeg on this computer. Install it and try again.');
      throw const FormatException('Invalid voice limit');
    }
    final began = await MacPlatform.voiceStart(limit.bytes);
    if (began['ok'] == true) {
      // Windows says how long fits in [bytes] at its own rate (desk_sound.cpp); the Mac stops itself at the size.
      final own = (began['seconds'] as num?)?.toInt();
      return {'ok': true, 'seconds': core.deskVoiceSeconds(limit.seconds, own)};
    }
    if (began['denied'] == true) return {'ok': false, 'denied': true};
    throw VoiceProblem('${began['error'] ?? 'The microphone could not be started'}');
  }

  /// How loud it is now, 0 to 1; told to the recorder ([Sms.voiceFull]) once it is as long as it may be.
  static Future<double> level() async {
    final heard = await MacPlatform.voiceLevel();
    if (heard['full'] == true) Sms.instance.voiceFull.add(null);
    return core.deskVoiceLevel((heard['level'] as num?)?.toDouble());
  }

  /// Stops recording and lets what was recorded go.
  static Future<void> cancel() => MacPlatform.voiceCancel();

  /// Ends it: the `.m4a`'s bytes. Throws where it was too short to keep (under a second).
  static Future<Uint8List> stopBytes() async {
    final sound = await MacPlatform.voiceStop();
    if (sound == null || sound.isEmpty) throw const VoiceProblem('That was too short to send');
    return sound;
  }

  /// Ends it and keeps it as a file to send: `{path, millis}`, as the phone's `voiceFinish` answers.
  static Future<Map<String, Object?>> finish({Directory? into}) async {
    final sound = await stopBytes();
    final dir = into ?? Directory('${Directory.systemTemp.path}${PlatformInfo.pathSeparator}ghost-voice');
    dir.createSync(recursive: true);
    // An .m4a everywhere but a Linux computer with no ffmpeg, whose recording is a WAV (lib/desktop/linux_voice.dart).
    final clip = core.deskVoiceClip(sound, DateTime.now().millisecondsSinceEpoch);
    final file = File('${dir.path}${PlatformInfo.pathSeparator}${clip.file}');
    await file.writeAsBytes(sound, flush: true);
    return {'path': file.path, 'millis': clip.millis};
  }
}

/// Why a voice message couldn't be recorded, in words for the person.
class VoiceProblem implements Exception {
  const VoiceProblem(this.message);
  final String message;

  @override
  String toString() => message;
}

/// How long the sound in an MP4 or `.m4a` runs, in milliseconds, from its `mvhd` box (the movie's timescale and
/// duration); 0 where it has none (an AMR from another phone, a file cut short). For a computer with no native player
/// to ask (Windows, Linux: [MacPlatform.voiceLength]).
int m4aMillis(Uint8List bytes) => core.deskM4aMillis(bytes);

bool isOgg(Uint8List bytes) => core.deskIsOgg(Uint8List.sublistView(bytes, 0, bytes.length < 4 ? bytes.length : 4));

/// Opus and Vorbis report duration at their last complete page.
int oggMillis(Uint8List bytes) => core.deskOggMillis(bytes);
