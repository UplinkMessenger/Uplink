import 'package:uplink_core/uplink_core.dart' as core;
import 'package:flutter/foundation.dart';

import '../../app_state.dart';

/// Choosing a video's sound and its subtitles, where the file carries more than one. What a video offers
/// is said here the same way whichever engine plays it (lib/ui/calls/video_engine.dart); the player's own panel
/// (lib/ui/calls/video_screen.dart) lists it, and [TrackMemory] keeps the languages last chosen for the next file.
enum TrackKind { audio, subtitle }

/// One of a video's sound or subtitle streams, or a subtitle file beside it.
@immutable
class MediaTrack {
  const MediaTrack({required this.id, required this.kind, this.language, this.title, this.external = false});

  /// The engine's own name for it, given back to choose it.
  final String id;
  final TrackKind kind;

  /// As the file says it: 'en', 'eng', 'en-US', 'und', or nothing.
  final String? language;

  /// The file's own name for it ("Commentary", "SDH"), or the subtitle file's name.
  final String? title;

  /// A subtitle file beside the video rather than inside it.
  final bool external;

  @override
  bool operator ==(Object other) => other is MediaTrack && other.id == id && other.kind == kind && other.language == language && other.title == title && other.external == external;

  @override
  int get hashCode => Object.hash(id, kind, language, title, external);

  @override
  String toString() => 'MediaTrack(${kind.name} $id ${language ?? '-'} ${title ?? ''})';
}

/// The sound and subtitles a video offers, and which are on.
@immutable
class VideoTracks {
  const VideoTracks({this.audio = const [], this.subtitles = const [], this.audioOn, this.subtitleOn, this.innerSubtitles = true});

  final List<MediaTrack> audio;
  final List<MediaTrack> subtitles;

  /// The sound playing, by its id; null where the engine hasn't said.
  final String? audioOn;

  /// The subtitles shown, by id; null when they are off.
  final String? subtitleOn;

  /// Whether the engine can show subtitles carried inside the file. The phone's (video_player) can't: it shows only a
  /// subtitle file beside the video, and the panel says so.
  final bool innerSubtitles;

  core.FilmPlan _plan([String sound = '', String caption = '']) => core.filmPlan(
    audio: _tracks(audio), subtitles: _tracks(subtitles), audioOn: audioOn, subtitleOn: subtitleOn,
    sound: sound, caption: caption,
  );

  bool get choosable => _plan().choosable;
  String? get audioShown => _plan().heard;
  String? get subtitleShown => _plan().shown;

  VideoTracks copyWith({List<MediaTrack>? audio, List<MediaTrack>? subtitles, String? audioOn, String? Function()? subtitleOn, bool? innerSubtitles}) => VideoTracks(
        audio: audio ?? this.audio,
        subtitles: subtitles ?? this.subtitles,
        audioOn: audioOn ?? this.audioOn,
        subtitleOn: subtitleOn != null ? subtitleOn() : this.subtitleOn,
        innerSubtitles: innerSubtitles ?? this.innerSubtitles,
      );

  @override
  bool operator ==(Object other) =>
      other is VideoTracks && listEquals(other.audio, audio) && listEquals(other.subtitles, subtitles) && other.audioOn == audioOn && other.subtitleOn == subtitleOn && other.innerSubtitles == innerSubtitles;

  @override
  int get hashCode => Object.hash(Object.hashAll(audio), Object.hashAll(subtitles), audioOn, subtitleOn, innerSubtitles);
}

List<core.FilmTrack> _tracks(List<MediaTrack> tracks) => [for (final t in tracks) (id: t.id, language: t.language)];

const _names = {
  'en': 'English', 'es': 'Spanish', 'fr': 'French', 'de': 'German', 'it': 'Italian', 'pt': 'Portuguese', 'ja': 'Japanese',
  'ko': 'Korean', 'zh': 'Chinese', 'ru': 'Russian', 'ar': 'Arabic', 'hi': 'Hindi', 'nl': 'Dutch', 'sv': 'Swedish',
  'no': 'Norwegian', 'da': 'Danish', 'fi': 'Finnish', 'pl': 'Polish', 'tr': 'Turkish', 'el': 'Greek', 'he': 'Hebrew',
  'th': 'Thai', 'vi': 'Vietnamese', 'id': 'Indonesian', 'uk': 'Ukrainian', 'cs': 'Czech', 'hu': 'Hungarian',
  'ro': 'Romanian', 'fa': 'Persian', 'ms': 'Malay', 'tl': 'Filipino', 'ca': 'Catalan', 'hr': 'Croatian', 'sr': 'Serbian',
  'bg': 'Bulgarian', 'sk': 'Slovak', 'sl': 'Slovenian', 'et': 'Estonian', 'lv': 'Latvian', 'lt': 'Lithuanian',
  'is': 'Icelandic', 'bn': 'Bengali', 'ta': 'Tamil', 'te': 'Telugu', 'ur': 'Urdu', 'eu': 'Basque', 'gl': 'Galician',
  'cy': 'Welsh', 'ga': 'Irish',
};

/// A language as one code, so 'eng', 'en' and 'en-US' are the same; null for none, or for "undetermined" ('und').
String? normalLanguage(String? code) => core.filmLanguage(code);

bool knownLanguage(String? code) => core.filmKnown(code);

/// A language's name in English ("Japanese"); the code itself, capitalised, for one not known here.
String? languageName(String? code) {
  final c = normalLanguage(code);
  if (c == null) return null;
  return _names[c] ?? c.toUpperCase();
}

/// What the panel calls each track: its language and its own title ("English", "Japanese · Commentary"), "Track 2"
/// where it says neither, and a number after any name two of them share.
List<String> trackLabels(List<MediaTrack> tracks) =>
    core.filmLabels([for (final t in tracks) (language: languageName(t.language), title: t.title)], 'Track');

MediaTrack? trackIn(List<MediaTrack> tracks, String? language) {
  final index = core.filmMatch(_tracks(tracks), language);
  return index == null ? null : tracks[index];
}

/// What a newly opened video should switch to, to match what was last chosen: a sound by id, subtitles by id, or
/// subtitles off. Nothing where it already matches, or where nothing matches (the file's own choice stays).
@immutable
class TrackPlan {
  const TrackPlan({this.audio, this.subtitle, this.subtitlesOff = false});
  final String? audio;
  final String? subtitle;
  final bool subtitlesOff;
  bool get isEmpty => audio == null && subtitle == null && !subtitlesOff;

  @override
  bool operator ==(Object other) => other is TrackPlan && other.audio == audio && other.subtitle == subtitle && other.subtitlesOff == subtitlesOff;
  @override
  int get hashCode => Object.hash(audio, subtitle, subtitlesOff);
  @override
  String toString() => 'TrackPlan(audio: $audio, subtitle: $subtitle, off: $subtitlesOff)';
}

/// The languages last chosen in the player, kept with the app's other choices (lib/app_state.dart), so the next video
/// picks a matching sound and subtitles by itself.
class TrackMemory {
  TrackMemory({required this.read, required this.write});

  /// The app's own store; a test gives a map.
  factory TrackMemory.of(AppState state) => TrackMemory(read: (k) => state.choice(k, ''), write: state.set);

  static final _prefs = core.filmPrefs();
  static final audioKey = _prefs.audio;
  static final subtitleKey = _prefs.subtitle;

  /// Kept for subtitles turned off: the next video starts with them off.
  static final off = _prefs.off;

  final String Function(String key) read;
  final void Function(String key, String value) write;

  /// What to change on a video carrying [tracks] so it plays in the languages kept: only what differs from what is
  /// already on, and a sound only where there is more than one to choose from.
  TrackPlan plan(VideoTracks tracks) {
    final next = tracks._plan(read(audioKey), read(subtitleKey));
    return TrackPlan(audio: next.audio, subtitle: next.subtitle, subtitlesOff: next.subtitlesOff);
  }

  void _save(MediaTrack? track, {required bool subtitle}) {
    final choice = core.filmChoice(code: track?.language, subtitle: subtitle, off: track == null);
    if (choice != null) write(choice.key, choice.value);
  }

  void choseAudio(MediaTrack track) => _save(track, subtitle: false);
  void choseSubtitle(MediaTrack? track) => _save(track, subtitle: true);
}
