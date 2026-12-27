/// One call's media grants. Plugins describe controls and supply bounded
/// inputs, while this host owns the session, identity, audio and provider.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;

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
    if (!core.pluginCallEligible(
      ended: _ended, current: stillHere(), paused: plugin.paused, calls: plugin.pack.tool?.usesCall ?? false,
      development: plugin.source == PluginSource.dev, mode: store.read('dev_mode'),
    )) {
      return false;
    }
    final inCircle = session.channel.circle != null;
    return registry.isOnIn(plugin, store, inCircle: inCircle, circleOn: inCircle && circleAllows(plugin));
  }

  core.PackHostGrants _access(Iterable<PackPlugin> plugins) => core.packHostGrants([
    for (final p in plugins) (
      held: _grants.containsKey(p), eligible: _eligible(p),
      sounds: p.pack.permissions.contains(PackPermission.sounds),
      music: p.pack.permissions.contains(PackPermission.music),
    ),
  ], _grants.length);

  bool get hasPads => _access(_grants.keys).sounds;
  bool get hasMusic => _access(_grants.keys).music;

  bool _musicOn() => nativeMusic() || hasMusic;

  void _refresh() {
    if (_ended) return;
    final plugins = registry.plugins.whereType<PackPlugin>().toList();
    final plan = _access(plugins);
    final allowed = {for (final i in plan.allowed) plugins[i]};
    _grants.removeWhere((p, _) => !allowed.contains(p));
    for (final p in allowed) {
      _grants.putIfAbsent(p, Object.new);
    }
    final on = nativeMusic() || plan.music;
    if (core.pluginMediaRefresh(changed: plan.changed, previous: _wasOn, on: on) case final request?) {
      _wasOn = on;
      music.refreshAccess(requestState: request);
      notifyListeners();
    }
  }

  /// The opaque token invalidates old pages even after a circle turns the
  /// same build off and back on. A new call always has a different runtime.
  CallMediaGrant? bind(PackPlugin plugin, String space, PluginSession prefs) {
    final token = _grants[plugin];
    // Don't read a preference handle after the grant has gone away.
    final eligible = token != null && _eligible(plugin);
    if (!core.packHostBind(
      space: space, current: session.channel.seed, token: token != null,
      eligible: eligible, active: eligible && prefs.deviceActive,
    )) {
      return null;
    }
    return CallMediaGrant._(
      this,
      plugin,
      () {
        // A disposed call must not touch the old preference or circle handles.
        if (_ended) return false;
        final same = identical(token, _grants[plugin]);
        final active = same && prefs.deviceActive;
        return core.packHostBound(ended: _ended, same: same, device: active, eligible: active && _eligible(plugin));
      },
    );
  }

  BoardSound? _resolve(String sender, String key) {
    if (_ended) return null;
    final current = stillHere();
    if (!current) return null;
    final input = core.pluginPadRead(key: key, own: sender == session.route.me, member: session.members.containsKey(sender));
    if (input == null) return null;
    final plugins = _grants.keys.toList();
    final index = core.packHostPad(
      current: current, maySpeak: music.maySpeak(sender), digest: input.digest, index: input.index,
      plugins: [
        for (final p in plugins) (
          digest: p.digest, eligible: _eligible(p), sounds: p.pack.permissions.contains(PackPermission.sounds), count: p.pack.tool!.pads.length,
        ),
      ],
    );
    if (index == null) return null;
    final pad = plugins[index].pack.tool!.pads[input.index];
    return BoardSound(id: key, name: pad.label, emoji: '🔊', pad: pad);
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
  bool _may(PackPermission permission) => core.packHostPermission(active(), plugin.pack.permissions.contains(permission));

  String? pad(int index) {
    final key = core.pluginPadKey(
      digest: plugin.digest, index: index, count: plugin.pack.tool!.pads.length,
      active: active(), sounds: plugin.pack.permissions.contains(PackPermission.sounds),
    );
    return key == null ? 'Sound unavailable.' : _board.pressPad(key);
  }

  int get soundVolume => _board.volume;
  void changeSoundVolume(int by) {
    if (_may(PackPermission.sounds)) _board.setVolume(soundVolume + by);
  }

  bool get quiet => _board.quiet;
  void mutePads() {
    if (_may(PackPermission.sounds)) _board.setQuiet(!quiet);
  }

  // Looking up the desktop player can open a platform adapter. Only ask
  // for it when checking Start, while the grant still belongs to this call.
  core.PluginMusicAccess _musicAccess({bool player = false}) {
    final valid = active();
    return core.pluginMusicAccess((
      active: valid, music: plugin.pack.permissions.contains(PackPermission.music),
      dj: plugin.pack.permissions.contains(PackPermission.dj), choose: valid && _music.mayChoose,
      supported: valid && player && _music.canDj, starting: _music.starting, live: _music.dj != null, mine: _music.mine,
    ));
  }

  core.PluginMusicAccess get _access => _musicAccess();

  bool get musicAllowed => _access.allowed;
  bool get canChoose => _access.choose;
  bool get canStart => _musicAccess(player: true).start;
  bool get mine => _access.mine;
  bool get live => _access.live;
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
  bool mayRemove(QueuedSong item) => core.pluginMusicRemove(access: _access, present: queue.contains(item), allowed: _music.mayRemove(item));
  void remove(QueuedSong item) {
    if (mayRemove(item)) _music.remove(item.id);
  }

  void moveUp(QueuedSong item) {
    final place = core.pluginMusicMove(_access, queue.indexOf(item));
    if (place != null) _music.move(item.id, place);
  }

  Future<String?> add(String value) async {
    if (!_access.controls) return 'Join a live music queue with permission to speak.';
    final track = core.packHostSong(value);
    if (track == null) return pasteASong;
    final target = _music.dj;
    return _music.add(track, allowed: () => core.packHostPermission(canChoose, target == _music.dj));
  }

  void toggle() {
    if (_access.controls) _music.toggle();
  }

  void skip() {
    if (_access.controls) _music.skip();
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
