/// One call's media grants. Plugins describe controls and supply bounded
/// inputs, while this host owns the session, identity, audio and provider.
library;

import 'package:flutter/foundation.dart';

import '../../app_state.dart';
import '../../circles/circles.dart';
import '../../voice/channels.dart';
import '../../voice/soundboard.dart';
import '../../voice/spotify.dart';
import '../../voice/spotify_queue.dart';
import '../../voice/voice.dart';
import '../plugin.dart';
import '../registry.dart';
import 'format.dart';
import 'package:uplink_plugin_kit/manifest.dart';
import 'pack_plugin.dart';

class CallMediaRuntime extends ChangeNotifier {
  CallMediaRuntime({
    required this.session,
    required this.registry,
    required this.store,
    required this.board,
    required this.music,
    required this.circleAllows,
    required this.changes,
    required this.stillHere,
  }) : nativeMusic = music.isOn {
    board.resolvePad = _resolve;
    music.canStartNative = nativeMusic;
    music.isOn = _musicOn;
    changes.addListener(_refresh);
    registry.addListener(_refresh);
    _refresh();
  }

  final VoiceSession session;
  final PluginRegistry registry;
  final PluginStore store;
  final Soundboard board;
  final SpotifyMusic music;
  final bool Function() nativeMusic, stillHere;
  final bool Function(PackPlugin plugin) circleAllows;
  final Listenable changes;
  final _grants = <PackPlugin, Object>{};
  bool _ended = false;
  bool _wasOn = false;

  static CallMediaRuntime? current;

  static void follow(VoiceSession? session, AppState? app) {
    current?.dispose();
    current = null;
    if (session == null || app == null) return;
    final circles = Circles.instance;
    current = CallMediaRuntime(
      session: session,
      registry: PluginRegistry.instance,
      store: AppStore(app),
      board: Soundboard.instance,
      music: SpotifyMusic.instance,
      stillHere: () => identical(Voice.instance.session, session),
      changes: Listenable.merge([app, circles]),
      circleAllows: (plugin) => plugin.matchesCircle(circles.circleOf(session.channel)?.manifest.plugins[plugin.id]),
    );
  }

  bool _eligible(PackPlugin plugin) {
    if (_ended || !stillHere() || plugin.paused || plugin.pack.tool?.usesCall != true) {
      return false;
    }
    if (plugin.source == PluginSource.dev && store.read('dev_mode') != 'on') return false;
    final inCircle = session.channel.circle != null;
    return registry.isOnIn(plugin, store, inCircle: inCircle, circleOn: inCircle && circleAllows(plugin));
  }

  bool get hasPads => _grants.keys.any((p) => p.pack.permissions.contains(PackPermission.sounds) && _eligible(p));
  bool get hasMusic => _grants.keys.any((p) => p.pack.permissions.contains(PackPermission.music) && _eligible(p));

  bool _musicOn() => nativeMusic() || hasMusic;

  void _refresh() {
    if (_ended) return;
    final allowed = registry.plugins.whereType<PackPlugin>().where(_eligible).toSet();
    final changed = !setEquals(allowed, _grants.keys.toSet());
    _grants.removeWhere((p, _) => !allowed.contains(p));
    for (final p in allowed) {
      _grants.putIfAbsent(p, Object.new);
    }
    final on = _musicOn();
    if (changed || _wasOn != on) {
      final request = on && !_wasOn;
      _wasOn = on;
      music.refreshAccess(requestState: request);
      notifyListeners();
    }
  }

  /// The opaque token invalidates old pages even after a circle turns the
  /// same build off and back on. A new call always has a different runtime.
  CallMediaGrant? bind(PackPlugin plugin, String space, PluginSession prefs) {
    final token = _grants[plugin];
    if (session.channel.seed != space || token == null || !_eligible(plugin) || !prefs.deviceActive) return null;
    return CallMediaGrant._(
      this,
      plugin,
      () => !_ended && identical(token, _grants[plugin]) && prefs.deviceActive && _eligible(plugin),
    );
  }

  BoardSound? _resolve(String sender, String key) {
    if (_ended || !stillHere() || key.length > 71) return null;
    final parts = key.split(':');
    if (parts.length != 3 || parts.first != 'pad' || parts[1].length != 64) return null;
    final index = int.tryParse(parts.last);
    if (index == null || index < 0 || '$index' != parts.last) return null;
    if (sender != session.route.me && !session.members.containsKey(sender)) return null;
    if (!music.maySpeak(sender)) return null;
    for (final plugin in _grants.keys) {
      if (plugin.digest != parts[1] || !_eligible(plugin) || !plugin.pack.permissions.contains(PackPermission.sounds)) continue;
      final pads = plugin.pack.tool!.pads;
      if (index >= pads.length) return null;
      final pad = pads[index];
      return BoardSound(id: key, name: pad.label, emoji: '🔊', pad: pad);
    }
    return null;
  }

  @override
  void dispose() {
    _ended = true;
    _grants.clear();
    registry.removeListener(_refresh);
    changes.removeListener(_refresh);
    board.resolvePad = null;
    music.isOn = nativeMusic;
    music.canStartNative = null;
    notifyListeners();
    super.dispose();
  }
}

/// A fresh grant belongs to exactly one plugin, one call and one period
/// of authorization. No program gets a reference to this object.
class CallMediaGrant {
  CallMediaGrant._(this._runtime, this.plugin, this.active);
  final CallMediaRuntime _runtime;
  final PackPlugin plugin;
  final bool Function() active;
  SpotifyMusic get _music => _runtime.music;
  Soundboard get _board => _runtime.board;
  Listenable get changes => Listenable.merge([_runtime, _runtime.session, _music, _board]);
  bool _may(PackPermission permission) => active() && plugin.pack.permissions.contains(permission);

  String? pad(int index) {
    if (!_may(PackPermission.sounds) || index < 0 || index >= plugin.pack.tool!.pads.length) return 'Sound unavailable.';
    return _board.pressPad('pad:${plugin.digest}:$index');
  }

  int get soundVolume => _board.volume;
  void changeSoundVolume(int by) {
    if (_may(PackPermission.sounds)) _board.setVolume(soundVolume + by);
  }

  bool get quiet => _board.quiet;
  void mutePads() {
    if (_may(PackPermission.sounds)) _board.setQuiet(!quiet);
  }

  bool get musicAllowed => _may(PackPermission.music);
  bool get canChoose => musicAllowed && _music.mayChoose;
  bool get canStart => _may(PackPermission.dj) && canChoose && _music.canDj && !_music.starting && _music.dj == null;
  bool get mine => musicAllowed && _music.mine;
  bool get live => musicAllowed && _music.dj != null;
  int get volume => _music.volume;
  void changeVolume(int by) {
    if (musicAllowed) _music.setVolume(volume + by);
  }

  MusicSnapshot get snapshot {
    if (!musicAllowed) return const MusicSnapshot();
    final state = _music.state;
    final song = state?.now?.song;
    return MusicSnapshot(
      title: song?.shown ?? '',
      artist: song?.artist ?? '',
      playing: state?.playing ?? false,
      waiting: state?.next.length ?? 0,
      live: live,
    );
  }

  List<QueuedSong> get queue => musicAllowed ? _music.state?.next ?? const [] : const [];
  bool mayRemove(QueuedSong item) => canChoose && queue.contains(item) && _music.mayRemove(item);
  void remove(QueuedSong item) {
    if (mayRemove(item)) _music.remove(item.id);
  }

  void moveUp(QueuedSong item) {
    if (!mine || !canChoose) return;
    final place = queue.indexOf(item);
    if (place > 0) _music.move(item.id, place - 1);
  }

  Future<String?> add(String value) async {
    if (!canChoose || !live) return 'Join a live music queue with permission to speak.';
    final id = songIn(value).id;
    if (id == null) return pasteASong;
    final target = _music.dj;
    return _music.add('spotify:track:$id', allowed: () => canChoose && target == _music.dj);
  }

  void toggle() {
    if (canChoose && live) _music.toggle();
  }

  void skip() {
    if (canChoose && live) _music.skip();
  }

  Future<String?> start() async {
    if (!canStart) return 'Start requires a supported desktop player and permission to speak.';
    final started = await _music.start(allowed: () => _may(PackPermission.dj));
    return started ? null : _music.startWords ?? 'Could not start sharing music.';
  }

  Future<void> stop() async {
    if (mine) await _music.stop();
  }
}
