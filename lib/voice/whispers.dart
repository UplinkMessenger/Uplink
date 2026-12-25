// Whispering in a call: hold a person's tile and only they hear you, while the room's microphone stays closed.
// Part of lib/voice/voice.dart. The tile is lib/ui/calls/whispers.dart and the sound lib/voice/whisper_audio.dart.
part of 'voice.dart';

class _Turn {
  _Turn(this.peer, this.number);
  final String peer;
  final int number;
  int sequence = 0, acknowledged = 0;
  bool ready = false, busy = false;
  Timer? deadline, pump;

  void stop() {
    deadline?.cancel();
    pump?.cancel();
  }
}

/// Only a held, acknowledged turn can read capture. A failed turn keeps
/// ownership of the closed mic until release. Incoming playout holds the
/// same gate against acoustic feedback, but never enables transmission.
class Whispers extends ChangeNotifier with WidgetsBindingObserver {
  Whispers._(this._call);
  final VoiceSession _call;
  WhisperAudio? get _audio => _call.whisperAudio;
  OneRoute? get _one {
    final Object route = _call.route;
    return route is OneRoute && route.takesOne ? route : null;
  }

  WhisperKeys? _keys;
  String? _card;
  final _lastRequest = <String, int>{};
  _Turn? _out, _in;
  int _next = 0, _generation = 0;
  Future<void>? _closing;
  // Keep any residual speaker echo confined to the pair until the guard
  // finishes. Switching straight to a different participant must fail.
  String? _playingPeer;
  bool _away = false, _observing = false, _blocked = false;
  bool _confirmed = false, _failed = false, _interrupted = false;
  Timer? _tail, _notice;
  bool _returned = false, _handsFree = false;
  bool get handsFree => _handsFree;

  void toggle(String id) {
    if (_out != null) {
      if (_handsFree && target == id) resumeRoom();
      return;
    }
    final token = press(id);
    if (token == null) return;
    _handsFree = true;
    hold(token);
    notifyListeners();
  }

  bool get blocked => _blocked;
  bool get failed => _failed;
  bool get interrupted => _interrupted;
  bool get returned => _returned;
  String? get target => _out?.peer;
  String? get listening => _in?.ready == true ? _in?.peer : null;
  bool get talking => _confirmed && !_failed;
  bool get _enabled => _call.joined && !_call._moving && !_call.reconnecting && !_away && _one != null && _card != null;
  bool _connected(String id) => _enabled && _call.members.containsKey(id) && _call._up(id) == true && !(_call.refuse?.call(id) ?? false);
  bool _maySend(String id) => _connected(id) && (_playingPeer == null || _playingPeer == id) && !_call.muted && !_call.deafened && !_call.locked;
  double _volume(String id) => _call.whisperVolume?.call(id) ?? 1;
  bool _mayPlay(String id) =>
      _connected(id) && (_playingPeer == null || _playingPeer == id) && !_call.deafened && !_call.screenSound && !_call._startingSound && _volume(id) > 0;

  Future<void> _join() async {
    final signer = _call.whisperSigner;
    if (_audio == null || signer == null || signer.id != _call.route.me || _one == null) return;
    _observe();
    try {
      final keys = _keys = WhisperKeys(_call.channel.room, signer);
      final card = await keys.card();
      if (keys != _keys || !_call.joined) return;
      _card = card;
      _call._sayState();
    } catch (_) {
      // No signed identity, no capability advertised.
    }
  }

  void _observe() {
    if (_observing) return;
    _observing = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _away = binding.lifecycleState != null && binding.lifecycleState != AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) interrupt();
    _away = state != AppLifecycleState.resumed;
  }

  void _advertised(String id, Object? card) {
    if (_keys?.update(id, card) == true) {
      _lastRequest.remove(id);
      _lost(id);
    }
  }

  bool _send(_Turn turn, WhisperKind kind, [Uint8List? pcm]) {
    final route = _one;
    if (route == null || !_enabled) return false;
    try {
      final body = _keys?.seal(turn.peer, kind, turn.number, turn.sequence, pcm);
      if (body == null) return false;
      final bytes = _call._seal(utf8.encode(jsonEncode({'t': 'wh', 'to': turn.peer, 'b': body})));
      if (bytes == null) return false;
      route.sendTo(_call.channel.room, turn.peer, bytes);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _block() {
    _generation++;
    _tail?.cancel();
    _notice?.cancel();
    _returned = false;
    if (!_blocked) {
      _blocked = true;
      // Also disable the shared track during setup and on unsupported
      // platforms. Only a successful private gate can enable capture again.
      _call.media.muted = true;
      _call._audienceChanged();
    }
    notifyListeners();
  }

  Future<bool> _gate(MicRoute mode) async {
    try {
      return await _audio?.gate(mode).timeout(const Duration(seconds: 1)) == true;
    } catch (_) {
      return false;
    }
  }

  /// Pointer down closes the public path immediately, before the gesture
  /// arena decides between a tap, a scroll and a hold. The token belongs
  /// to this pointer alone, even if the tile is recycled.
  int? press(String id) {
    if (!_call.joined || _interrupted || id == _call.route.me) return null;
    _observe();
    if (_out != null) {
      // Two fingers cannot choose two audiences. Never resume on the
      // first release while the second finger is still down.
      interrupt();
      return null;
    }
    final turn = _out = _Turn(id, ++_next);
    _failed = _confirmed = false;
    unawaited(_gate(MicRoute.closed));
    _block();
    return turn.number;
  }

  /// Called after a long press wins or by the accessible start action.
  void hold(int token) {
    final turn = _out;
    if (turn == null || token != turn.number || _failed || turn.deadline != null) return;
    if (!_maySend(turn.peer) || (_in != null && _in!.peer != turn.peer) || !_send(turn, WhisperKind.request)) {
      _fail(turn);
      return;
    }
    _watch(turn);
  }

  void _watch(_Turn turn) {
    turn.deadline?.cancel();
    turn.deadline = Timer(const Duration(seconds: 2), () {
      if (_out == turn) _fail(turn);
      if (_in == turn) _stopListening();
    });
  }

  Future<void> _ready(_Turn turn) async {
    if (_out != turn || _failed || turn.ready) return;
    turn.ready = true;
    if (_closing != null) {
      await _closing;
      if (_out != turn || _failed) return;
    }
    final gated = await _gate(MicRoute.private);
    if (_out != turn || _failed) return;
    if (!gated || !_maySend(turn.peer)) return _fail(turn);
    turn.pump = Timer.periodic(const Duration(milliseconds: 40), (_) => _read(turn));
  }

  Future<void> _read(_Turn turn) async {
    if (turn.busy || _out != turn || _failed) return;
    if (!_maySend(turn.peer)) return _fail(turn);
    turn.busy = true;
    try {
      final pcm = await _audio?.read();
      // Never redirect an outstanding read to the current target.
      if (_out != turn || _failed) return;
      if (pcm == null || !_maySend(turn.peer)) return _fail(turn);
      if (pcm.isEmpty) return;
      if (!_confirmed) {
        // Discard setup samples. Apple may mute the hardware during a
        // track mute. Only lift that mute behind a working native gate
        // that silences every channel. Android keeps its track disabled.
        if (_audio!.needsLiveMic) _call.media.muted = false;
        _confirmed = true;
        notifyListeners();
        return;
      }
      turn.sequence++;
      if (!_send(turn, WhisperKind.audio, pcm)) _fail(turn);
    } catch (_) {
      _fail(turn);
    } finally {
      turn.busy = false;
    }
  }

  void _fail(_Turn turn) {
    if (_out != turn || _failed) return;
    _failed = true;
    turn.stop();
    _call.media.muted = true;
    unawaited(_gate(MicRoute.closed));
    if (turn.deadline != null) _send(turn, WhisperKind.end);
    notifyListeners();
  }

  void release(int token) {
    final turn = _out;
    if (turn == null || token != turn.number) return;
    _out = null;
    _handsFree = false;
    turn.stop();
    _confirmed = _failed = false;
    _call.media.muted = true;
    unawaited(_gate(MicRoute.closed));
    if (turn.deadline != null) _send(turn, WhisperKind.end);
    _returnWhenQuiet();
  }

  /// Losing focus or the gesture owner must never suddenly make someone
  /// audible to the room. An explicit return is offered in the global cue.
  void cancel(int token) {
    if (_out?.number == token) interrupt();
  }

  void interrupt() {
    final turn = _out;
    if (turn != null) {
      _interrupted = true;
      release(turn.number);
    }
    _stopListening();
  }

  void resumeRoom() {
    if (_away) return;
    _interrupted = false;
    final turn = _out;
    if (turn != null) {
      release(turn.number);
    } else if (_blocked) {
      _returnWhenQuiet();
    }
  }

  void _returnWhenQuiet() {
    notifyListeners();
    if (_out != null || _in != null || _closing != null || _interrupted || !_call.joined) return;
    // Close the player/private queue before resuming the public track.
    // Native capture also discards a tail measured in actual mic blocks.
    _tail?.cancel();
    _tail = Timer(const Duration(milliseconds: 250), () async {
      final generation = _generation;
      final ok = await _gate(MicRoute.room);
      if (generation != _generation || _out != null || _in != null || _interrupted || !_call.joined) return;
      if (!ok && _audio != null) {
        _interrupted = true;
        notifyListeners();
        return;
      }
      _blocked = false;
      _playingPeer = null;
      _call.media.muted = _call.muted || _call.deafened || _call.locked;
      _call._audienceChanged();
      _returned = true;
      notifyListeners();
      _notice = Timer(const Duration(seconds: 2), () {
        _returned = false;
        notifyListeners();
      });
    });
  }

  Future<void> _listen(_Turn turn) async {
    if (!_mayPlay(turn.peer) || _interrupted || _in != null || (_out != null && _out!.peer != turn.peer)) {
      _send(turn, WhisperKind.reject);
      return;
    }
    _in = turn;
    _block();
    _watch(turn);
    try {
      if (_closing != null) {
        await _closing;
        if (_in != turn) return;
      }
      // A simultaneous reply already owns the same closed/private gate.
      final gated = (_out?.ready == true && !_failed) || await _gate(MicRoute.closed);
      if (_in != turn) return;
      final opened = gated && await _audio?.listen() == true;
      if (_in != turn) return;
      if (!opened || !_mayPlay(turn.peer) || !_send(turn, WhisperKind.ready)) return _stopListening();
      turn.ready = true;
      notifyListeners();
    } catch (_) {
      if (_in == turn) _stopListening();
    }
  }

  Future<void> _play(_Turn turn, WhisperPacket p) async {
    if (!turn.ready || p.seq <= turn.sequence) return;
    if (!_mayPlay(turn.peer)) return _stopListening();
    turn.sequence = p.seq;
    _playingPeer = turn.peer;
    try {
      final ok = await _audio?.play(p.pcm, _volume(turn.peer));
      if (_in != turn) return;
      if (ok != true || (p.seq % 5 == 1 && !_send(turn, WhisperKind.ack))) return _stopListening();
      _watch(turn);
    } catch (_) {
      if (_in == turn) _stopListening();
    }
  }

  void _stopListening({bool tell = true}) {
    final turn = _in;
    if (turn == null) return;
    _in = null;
    turn.stop();
    if (tell) _send(turn, WhisperKind.reject);
    _closing ??= _closePlayer();
    notifyListeners();
  }

  Future<void> _closePlayer() async {
    try {
      await _audio!.close().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Never assume a timed-out player is silent.
      _interrupted = true;
      interrupt();
    } finally {
      _closing = null;
      if (_call.joined) _returnWhenQuiet();
    }
  }

  void _receive(String from, Object? body) {
    if (!_enabled || !_call.members.containsKey(from)) return;
    WhisperPacket? p;
    try {
      p = _keys?.open(from, body);
    } catch (_) {
      return;
    }
    if (p == null) return;
    final outgoing = _out, incoming = _in;
    switch (p.kind) {
      case WhisperKind.request:
        if (p.hold <= (_lastRequest[from] ?? 0)) return;
        _lastRequest[from] = p.hold;
        unawaited(_listen(_Turn(from, p.hold)));
      case WhisperKind.audio || WhisperKind.end:
        if (incoming == null || incoming.peer != from || incoming.number != p.hold) return;
        if (p.kind == WhisperKind.end) {
          _stopListening(tell: false);
        } else {
          unawaited(_play(incoming, p));
        }
      case WhisperKind.ready || WhisperKind.ack || WhisperKind.reject:
        if (outgoing == null || outgoing.peer != from || outgoing.number != p.hold || outgoing.deadline == null || _failed) return;
        if (p.kind == WhisperKind.reject) return _fail(outgoing);
        if (p.kind == WhisperKind.ready) {
          unawaited(_ready(outgoing));
        } else if (p.seq > outgoing.acknowledged && p.seq <= outgoing.sequence) {
          outgoing.acknowledged = p.seq;
          _watch(outgoing);
        }
    }
  }

  void _lost([String? id]) {
    final turn = _out;
    if (turn != null && (id == null || id == turn.peer)) _fail(turn);
    if (id == null || id == _in?.peer) _stopListening();
  }

  void check() {
    final turn = _out;
    if (turn != null && !_maySend(turn.peer)) _fail(turn);
    if (_in != null && !_mayPlay(_in!.peer)) _stopListening();
  }

  void _leave() {
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _observing = false;
    _tail?.cancel();
    _notice?.cancel();
    _in?.stop();
    _out?.stop();
    if (_in != null) _closing ??= _closePlayer();
    if (_blocked) {
      _call.media.muted = true;
      unawaited(_gate(MicRoute.closed));
    }
    _in = _out = null;
    _keys = null;
    _playingPeer = null;
    _card = null;
    _lastRequest.clear();
    _returned = _handsFree = _interrupted = _failed = _confirmed = false;
  }
}
