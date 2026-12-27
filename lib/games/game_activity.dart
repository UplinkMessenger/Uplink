/// What someone is playing, beside their name.
///
/// **Yours.** While the Game activity plugin is on (lib/plugins/game_activity.dart; off until added), a Mac or a
/// Windows computer looks every half minute for a game among its running programs (lib/games/game_sense.dart). What
/// it finds is told to friends by username, sealed as everything said to them is, and to the spaces and circles this
/// device is in, each where its switch allows; and told again every five minutes, so someone who opens the app later
/// learns it. Stopping the game, switching the plugin off or closing the app says so.
///
/// **Theirs.** What a friend or someone in a space says they are playing is kept in memory only, with when they began,
/// and forgotten twelve minutes after it was last said (a computer that lost its connection never says it stopped).
///
/// On the wire it is `ga`: `{n: the game's name, s: when it began, in milliseconds}`; nothing, or no name, for not
/// playing. A build from before passes over it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../app_state.dart';
import '../friends/buddies.dart';
import '../plugins/game_activity.dart';
import '../plugins/music_activity.dart';
import '../plugins/plugin.dart' show GhostPlugin;
import '../plugins/registry.dart';
import '../voice/channels.dart' show Voice;
import 'game_sense.dart';
import 'music_sense.dart';

/// One game someone is playing and since when: on the wire, `{n: name, s: ms since the epoch}`. Or a song they are
/// listening to (GMFB-124; the Music activity plugin, lib/plugins/music_activity.dart): `k: "m"`, its title as the
/// name, `a` its artist, `l` its length in milliseconds, and `s` when it began, so its place in the song is the time
/// since. A song rides on the game's own wire, so everywhere a game is told a song is too; a game found outranks a song.
/// A build from before music reads a song as a game by its title.
@immutable
class GameActivity {
  const GameActivity(this.name, this.since, {this.music = false, this.artist = '', this.length = Duration.zero});

  /// A song, [title] by [artist], [length] long, at [at] into it now.
  factory GameActivity.song(String title, {String artist = '', Duration length = Duration.zero, Duration at = Duration.zero, DateTime? now}) =>
      GameActivity(title, (now ?? DateTime.now()).subtract(at), music: true, artist: artist, length: length);

  /// The game, as its library or its app calls it; a song's title.
  final String name;
  final DateTime since;

  /// A song rather than a game, its artist ('' where none is said) and its length (zero where none is said).
  final bool music;
  final String artist;
  final Duration length;

  /// The most characters of a name that are kept of what someone else says.
  static const most = 60;

  /// The longest a song is believed to be: anything longer is no song's length.
  static const longestSong = Duration(hours: 3);

  Map<String, Object> toJson() => (jsonDecode(core.gameWrite(_value)) as Map).cast<String, Object>();

  core.GamePlaying get _value => (
    name: name, since: since.millisecondsSinceEpoch, music: music, artist: artist, length: length.inMilliseconds,
  );

  static GameActivity? _from(core.GamePlaying? game) => game == null ? null : GameActivity(
    game.name, DateTime.fromMillisecondsSinceEpoch(game.since),
    music: game.music, artist: game.artist, length: Duration(milliseconds: game.length),
  );

  static GameActivity? fromJson(Object? j) => _from(core.gameRead(_encoded(j), DateTime.now().millisecondsSinceEpoch));

  static String _encoded(Object? value) {
    try {
      return jsonEncode(value);
    } on JsonUnsupportedObjectError {
      return 'null';
    }
  }

  Duration at([DateTime? now]) => Duration(milliseconds: core.gamePosition(_value, (now ?? DateTime.now()).millisecondsSinceEpoch));

  /// "Playing Hades" and for how long, once it has been a minute: "Playing Hades · 25 min", "· 2 h 5 min". A song:
  /// "Listening to Bohemian Rhapsody · Queen".
  String words([DateTime? at]) {
    if (music) return artist.isEmpty ? 'Listening to $name' : 'Listening to $name · $artist';
    final d = (at ?? DateTime.now()).difference(since);
    if (d.inMinutes < 1) return 'Playing $name';
    final h = d.inHours, m = d.inMinutes % 60;
    return 'Playing $name · ${h > 0 ? '$h h${m > 0 ? ' $m min' : ''}' : '$m min'}';
  }

  /// The same song as [other], begun within a few seconds of it: what a look a moment later finds of one song playing
  /// on, which is not told again.
  bool sameSong(GameActivity? other) => other != null && core.gameSameSong(_value, other._value);

  @override
  bool operator ==(Object other) => other is GameActivity && other.name == name && other.since == since && other.music == music && other.artist == artist && other.length == length;

  @override
  int get hashCode => Object.hash(name, since, music, artist, length);
}

/// What everyone is playing, as far as this device has been told, and what this device is.
class GameActivities extends ChangeNotifier {
  GameActivities({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static GameActivities instance = GameActivities();

  final DateTime Function() _clock;

  /// How long after it was last said someone's game is still believed.
  static const kept = Duration(minutes: 12);

  Map<String, core.GamePeer> _theirs = const {};

  GameActivity? mine;

  GameActivity? of(String? id) {
    final it = _theirs[id];
    if (it == null || !core.gameFresh(it.heard, _clock().millisecondsSinceEpoch)) return null;
    return GameActivity._from(it.game);
  }

  void heard(String id, Object? said) => _hear(id, said);
  void heardAll(Object? said) => _hear(null, said);
  void _hear(String? id, Object? said) {
    final result = core.gameRoster(
      previous: _theirs.values.toList(), id: id, text: GameActivity._encoded(said),
      heard: _clock().millisecondsSinceEpoch, now: DateTime.now().millisecondsSinceEpoch,
    );
    _theirs = {for (final it in result.members) it.id: it};
    if (result.changed) notifyListeners();
  }

  Map<String, Object> all() =>
      (jsonDecode(core.gameSharing(_theirs.values.toList(), _clock().millisecondsSinceEpoch)) as Map).cast<String, Object>();

  /// What this device is playing changed ([GamePresence.look]); listeners are told only where it did.
  void setMine(GameActivity? game) {
    if (mine == game) return;
    mine = game;
    notifyListeners();
  }
}

/// Looks for this computer's game and tells it: see the top of the file.
class GamePresence {
  GamePresence({GameSense? sense, MusicSense? music, GameActivities? activities, this.every = const Duration(seconds: 30), this.first = const Duration(seconds: 20), this.again = const Duration(minutes: 5), this.tell})
      : sense = sense ?? GameSense(),
        music = music ?? MusicSense(),
        activities = activities ?? GameActivities.instance;

  static GamePresence instance = GamePresence();

  final GameSense sense;

  /// What this computer is listening to, where no game is found and the Music activity plugin is on (GMFB-124).
  final MusicSense music;
  final GameActivities activities;
  final Duration every;

  /// How long after the app opens it first looks: once its friends and spaces are reached.
  final Duration first;
  Timer? _opening;

  /// How often a game still being played is said again.
  final Duration again;

  /// How it is told (to friends, to spaces): the app's own where null; a test gives one.
  final void Function(GameActivity? game, {required bool friends, required bool spaces})? tell;

  AppState? _app;

  /// The app's choices, where the plugin's switches are; a test gives them without starting the timers.
  @visibleForTesting
  set app(AppState app) => _app = app;
  Timer? _timer;
  bool _busy = false;
  core.GameNotice? _last;

  /// Starts looking, on a computer; it looks only while the plugin is on, and follows its switches as they change.
  void start(AppState app) {
    if (_app != null) return;
    _app = app;
    if (!GameSense.supported) return;
    _timer = Timer.periodic(every, (_) => unawaited(look()));
    app.addListener(_changed);
    _switches = _plan().key;
    _opening = Timer(first, () => unawaited(look()));
  }

  /// Stops looking. Nothing is told: whoever was told last stops believing it after [GameActivities.kept].
  void stop() {
    _timer?.cancel();
    _opening?.cancel();
    _timer = null;
    _app?.removeListener(_changed);
    _app = null;
  }

  String _switches = '';

  /// A switch of the plugin's moved: looked again at once, so turning it off is said at once.
  void _changed() {
    final now = _plan().key;
    if (now == _switches) return;
    _switches = now;
    unawaited(look());
  }

  core.GamePrefs _prefs(GhostPlugin? plugin) {
    final app = _app;
    final reg = PluginRegistry.instance;
    final store = app == null ? null : AppStore(app);
    final prefs = store == null || plugin == null ? null : reg.prefsOf(plugin, store);
    return (
      on: store != null && plugin != null && reg.isOn(plugin, store),
      friends: prefs?.flag('friends') ?? false,
      spaces: prefs?.flag('spaces') ?? false,
      also: prefs?.get('also') ?? '',
      never: prefs?.get('never') ?? '',
    );
  }

  core.GamePlan _plan() {
    final plugins = PluginRegistry.instance.plugins;
    return core.gamePlan(_prefs(plugins.whereType<GameActivityPlugin>().firstOrNull), _prefs(plugins.whereType<MusicActivityPlugin>().firstOrNull));
  }

  /// Looks once, and tells what changed.
  Future<void> look() async {
    if (_busy) return;
    _busy = true;
    try {
      final plan = _plan();
      _switches = plan.key;
      final name = plan.look ? await sense.now(also: plan.also.toSet(), never: plan.never.toSet()) : null;
      final song = name == null && plan.music ? await music.now() : null;
      if (_plan().key != plan.key) {
        scheduleMicrotask(look);
        return;
      }
      final now = DateTime.now();
      final found = core.gameActivityNow(
        game: name, title: song?.title, artist: song?.artist ?? '',
        length: song?.length.inMilliseconds ?? 0, position: song?.position.inMilliseconds ?? 0, now: now.millisecondsSinceEpoch,
      );
      final next = core.gameNotice((
        found: found, previous: activities.mine?._value,
        gameFriends: plan.gameFriends, gameSpaces: plan.gameSpaces, musicFriends: plan.musicFriends, musicSpaces: plan.musicSpaces,
        wasFriends: _last?.friends ?? false, wasSpaces: _last?.spaces ?? false, told: _last?.told,
        again: again.inMilliseconds, now: now.millisecondsSinceEpoch,
      ));
      final game = GameActivity._from(next.mine);
      _last = next;
      activities.setMine(game);
      if (next.tellFriends || next.tellSpaces) (tell ?? _tell)(game, friends: next.tellFriends, spaces: next.tellSpaces);
    } finally {
      _busy = false;
    }
  }

  /// What friends are told now: the game, where the plugin shares it with them; null otherwise.
  GameActivity? get forFriends => _last?.friends == true ? activities.mine : null;

  /// What spaces are told now.
  GameActivity? get forSpaces => _last?.spaces == true ? activities.mine : null;

  /// The app's own telling: friends are sent what [forFriends] says now, and every space this device is in is told
  /// about this device again.
  static void _tell(GameActivity? game, {required bool friends, required bool spaces}) {
    if (friends) unawaited(Buddies.instance.sayActivity(GamePresence.instance.forFriends).catchError((_) {}));
    if (spaces) Voice.instance.sayMeEverywhere();
  }
}
