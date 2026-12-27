/// What Spotify is doing on this computer and what the call's deck asks it to do.
library;

import 'dart:convert';
import 'package:uplink_core/uplink_core.dart' as core;
import 'spotify_queue.dart';
import 'voice.dart';

class SpotifyNow {
  const SpotifyNow({
    this.state = 'stopped',
    this.uri = '',
    this.title = '',
    this.artist = '',
    this.cover = '',
    this.length = Duration.zero,
    this.position = Duration.zero,
  });

  /// `playing`, `paused` or `stopped`.
  final String state;

  /// What is loaded, as Spotify names it: `spotify:track:…`, or an advertisement, a local file or an episode. Empty
  /// where Spotify does not say (a PC).
  final String uri;
  final String title, artist, cover;

  /// Zero where it is not said.
  final Duration length, position;

  bool get playing => state == 'playing';
  String? get track => core.songLoaded(wire);
  bool get ad => core.songAd(wire);
  core.SongHeard get wire => (
    playing: playing,
    stopped: state == 'stopped',
    uri: uri,
    title: title,
    artist: artist,
    cover: cover,
    length: length.inMilliseconds,
    position: position.inMilliseconds,
  );
  factory SpotifyNow.from(Map<Object?, Object?> m) {
    final it = core.songLoad(jsonEncode(m.cast<String, dynamic>()));
    return SpotifyNow(
      state: it.playing
          ? 'playing'
          : it.stopped
          ? 'stopped'
          : 'paused',
      uri: it.uri,
      title: it.title,
      artist: it.artist,
      cover: it.cover,
      length: Duration(milliseconds: it.length),
      position: Duration(milliseconds: it.position),
    );
  }
}

/// Sends the buttons and Spotify's replies to the deck of this one call.
class SpotifyDeck {
  SpotifyDeck(VoiceSession session, bool opens) : _host = session.deckHost {
    _host.core.deckBegin(call: _host.number, me: session.route.me, opens: opens).ignore();
  }
  final ({core.Core core, int number}) _host;
  core.DeckChange? last;
  bool get playing => last?.state.playing ?? false;
  bool get oursPlaying => last?.ours ?? false;
  MusicState state(DateTime at, {required String trouble}) =>
      last == null ? MusicState(at: at, trouble: trouble) : MusicState.of(last!.state, at, trouble: trouble);
  Future<core.DeckChange?> _receive(Future<core.DeckChange?> answer) async {
    final it = await answer;
    if (it != null) last = it;
    return it;
  }

  Future<core.DeckChange?> heard(SpotifyNow? what, DateTime at) =>
      _receive(_host.core.deckHeard(call: _host.number, heard: what?.wire, now: at.millisecondsSinceEpoch));
  Future<core.DeckChange?> ask(String from, Map<String, dynamic> data, DateTime at) =>
      _receive(_host.core.deckAsk(call: _host.number, from: from, data: jsonEncode(data), now: at.millisecondsSinceEpoch));
  Future<core.DeckChange?> add(Song song, String by, DateTime at) =>
      _receive(_host.core.deckAdd(call: _host.number, by: by, song: song.wire, now: at.millisecondsSinceEpoch));
  Future<core.DeckChange?> known(int id, Song song, DateTime at) =>
      _receive(_host.core.deckKnown(call: _host.number, id: id, song: song.wire, now: at.millisecondsSinceEpoch));
  void end() => _host.core.deckEnd(_host.number).ignore();
}
