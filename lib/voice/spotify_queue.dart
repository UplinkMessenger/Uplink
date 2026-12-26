/// The songs a call is played from Spotify, and what is said of them in the call (lib/voice/spotify.dart). No Spotify
/// and no call here: the queue and its rules, a pasted link read, and what came from the room
/// checked before it is believed.
///
/// Nothing from the room is a link or goes into one as it came: a song is its track's id, 22 letters and digits, and a
/// picture is 40 hexadecimal digits put on the end of Spotify's own picture address.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

/// The most songs waiting, and the most of them one person's.
const songsMost = 100;
const songsEachMost = 20;

bool isTrackId(Object? id) => id is String && core.songTrack(id);

typedef PastedSong = ({String? id, String? why});
PastedSong songIn(String pasted) {
  final id = core.songId(pasted);
  return (id: id, why: id == null ? pasteASong : null);
}

String? noAdd(core.SongRefusal? why) => switch (why) {
  null => null,
  core.SongRefusal.notASong => pasteASong,
  core.SongRefusal.full => 'The queue is full: $songsMost songs.',
  core.SongRefusal.theirShare => 'That is $songsEachMost songs from you in the queue. One more when one of them has played.',
};

/// What is said where what was pasted is not a song's link.
const pasteASong = 'Paste a song\'s link. In Spotify: Share, Copy Song Link.';

/// A song asked for: its id, and what Spotify says of it where that could be read. One the DJ chose in Spotify by hand
/// on a PC has no id (Spotify says none there): [track] is '' and it is only ever what is playing now.
@immutable
class Song {
  const Song({required this.track, this.title = '', this.artist = '', this.cover = '', this.length = Duration.zero});

  final String track;
  final String title, artist;

  /// Its cover's id; '' for none.
  final String cover;

  /// How long it is; zero until Spotify itself says, as it plays.
  final Duration length;

  static const titleMost = 70, artistMost = 50;

  /// Its name, or "Song" where nothing could be read of it.
  String get shown => title.isEmpty ? 'Song' : title;

  /// Where its cover is: built here from the id, never an address from anywhere else.
  String? get coverUrl => core.songCover(cover) ? 'https://i.scdn.co/image/$cover' : null;

  /// The address of the song itself, for whoever wants to open it.
  String? get link => track.isEmpty ? null : 'https://open.spotify.com/track/$track';

  Song copyWith({String? title, String? artist, String? cover, Duration? length}) =>
      Song(track: track, title: title ?? this.title, artist: artist ?? this.artist, cover: cover ?? this.cover, length: length ?? this.length);

  core.SongInfo get wire => (track: track, title: title, artist: artist, cover: cover, length: length.inMilliseconds);
  factory Song.of(core.SongInfo s) => Song(
    track: s.track,
    title: s.title,
    artist: s.artist,
    cover: s.cover,
    length: Duration(milliseconds: s.length),
  );
  Map<String, Object> toWire() => (jsonDecode(core.songWrite(wire)) as Map).cast<String, Object>();
  static Song? fromWire(Object? j, {bool named = false}) {
    final song = core.songRead(jsonEncode(j), named);
    return song == null ? null : Song.of(song);
  }

  @override
  bool operator ==(Object other) =>
      other is Song && other.track == track && other.title == title && other.artist == artist && other.cover == cover && other.length == length;

  @override
  int get hashCode => Object.hash(track, title, artist, cover, length);
}

/// A song in the queue: whose it is, and its own mark in it.
@immutable
class QueuedSong {
  const QueuedSong({required this.id, required this.song, required this.by});

  /// Which one it is: a number the DJ's device gives each as it is added, never used twice.
  final int id;
  final Song song;

  /// Who added it: their id on the hub.
  final String by;

  core.SongEntry get wire => (id: id, song: song.wire, by: by);
  factory QueuedSong.of(core.SongEntry s) => QueuedSong(id: s.id, song: Song.of(s.song), by: s.by);

  @override
  bool operator ==(Object other) => other is QueuedSong && other.id == id && other.song == song && other.by == by;

  @override
  int get hashCode => Object.hash(id, song, by);
}

/// What the DJ says is playing and what waits: all of it, every time.
@immutable
class MusicState {
  const MusicState({this.now, this.position = Duration.zero, this.playing = false, this.next = const [], required this.at, this.trouble = ''});

  /// What is playing, or paused; null for nothing.
  final QueuedSong? now;

  /// Where it was, and whether it played, at [at] by this device's own clock.
  final Duration position;
  final bool playing;
  final DateTime at;
  final List<QueuedSong> next;

  /// Why the music is not going, in a word the DJ's device chose ([MusicTrouble]); '' for nothing wrong.
  final String trouble;

  /// Where it is now, no further than its end.
  Duration where(DateTime when) => Duration(milliseconds: core.songPlace(_wire(queue: false), when.millisecondsSinceEpoch));

  core.SongState _wire({bool queue = true}) => (
    now: now?.wire,
    at: at.millisecondsSinceEpoch,
    position: position.inMilliseconds,
    playing: playing,
    next: queue ? [for (final song in next) song.wire] : const <core.SongEntry>[],
    trouble: core.SongTrouble.values.asNameMap()[trouble],
  );
  Map<String, Object> toWire() => (jsonDecode(core.songSay(_wire())) as Map).cast<String, Object>();
  factory MusicState.of(core.SongState it, DateTime at, {String trouble = ''}) => MusicState(
    now: it.now == null ? null : QueuedSong.of(it.now!),
    at: at,
    position: Duration(milliseconds: it.position),
    playing: it.playing,
    next: [for (final song in it.next) QueuedSong.of(song)],
    trouble: trouble.isEmpty ? it.trouble?.name ?? '' : trouble,
  );
  static MusicState? fromWire(Map<String, dynamic> m, {required DateTime at}) {
    final it = core.songState(jsonEncode(m), at.millisecondsSinceEpoch);
    return it == null ? null : MusicState.of(it, at);
  }
}

/// What can be wrong at the DJ's device, as one short word on the wire and a sentence on the screen.
abstract final class MusicTrouble {
  static const closed = 'closed',
      denied = 'denied',
      silent = 'silent',
      failed = 'failed',
      song = 'song',
      sound = 'sound',
      unstarted = 'unstarted',
      system = 'system',
      absent = 'absent';

  /// What the others in the call are told.
  static const words = {
    closed: 'Spotify was closed on their computer.',
    denied: 'Their computer isn\'t letting Uplink press Spotify\'s buttons.',
    silent: 'No sound is coming from Spotify on their computer.',
    failed: 'Spotify isn\'t answering on their computer.',
    song: 'That song couldn\'t be played.',
    sound: 'Spotify\'s sound couldn\'t be taken on their computer.',
    unstarted: 'Spotify didn\'t start the song on their computer.',
    system: 'Their computer\'s system is too old to play Spotify here.',
    absent: 'Spotify isn\'t on their computer.',
  };

  /// What the DJ is told, with what to do about it.
  static String mine(String word, {required bool mac}) => switch (word) {
    closed => 'Spotify isn\'t open. Open Spotify and sign in, then press Start.',
    denied =>
      mac
          ? 'macOS isn\'t letting Uplink press Spotify\'s buttons. Turn it on in System Settings › Privacy & Security › Automation, then press Start again.'
          : 'Windows isn\'t letting Uplink press Spotify\'s buttons.',
    silent =>
      mac
          ? 'No sound is coming from Spotify. Check that it plays on this Mac and not on another device, and that Uplink is on in System Settings › Privacy & Security › Screen & System Audio Recording.'
          : 'No sound is coming from Spotify. Check that it plays on this PC and not on another device, and that it isn\'t muted in the Windows volume mixer.',
    failed => 'Spotify isn\'t answering. Look at the Spotify app, then press Start again.',
    song => 'Spotify couldn\'t play that song here, so the next one plays.',
    sound => 'Spotify\'s sound couldn\'t be taken on this ${mac ? 'Mac' : 'PC'}.',
    unstarted => 'Spotify opened but didn\'t start the song. Press play on it there.',
    system => mac ? 'Playing Spotify to a call needs macOS 14.4 or later.' : 'Playing Spotify to a call needs Windows 10 version 2004 or later.',
    absent => 'The Spotify app isn\'t on this ${mac ? 'Mac' : 'PC'}. Install it and sign in, then press Start.',
    _ => 'The music isn\'t playing.',
  };
}
