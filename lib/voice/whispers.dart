part of 'voice.dart';

/// The microphone gate closes as soon as a finger goes down. Only the core may open it again.
class Whispers extends ChangeNotifier with WidgetsBindingObserver {
  Whispers._(this._call);
  final VoiceSession _call;
  WhisperAudio? get _audio => _call.whisperAudio;
  bool get _able {
    final route = _call.route;
    return route is OneRoute && (route as OneRoute).takesOne && _audio != null && _call.whisperSigner?.id == route.me;
  }

  bool _observing = false, _closingMic = false;
  int _next = 0;
  int? _press;
  rust.WhisperState? _state;
  bool get handsFree => _state?.handsFree ?? false;
  bool get blocked => _closingMic || (_state?.blocked ?? false);
  bool get failed => _state?.failed ?? false;
  bool get interrupted => _state?.interrupted ?? false;
  bool get returned => _state?.returned ?? false;
  String? get target => _state?.to;
  String? get listening => _state?.from;
  bool get talking => _state?.talking ?? false;

  void _show(rust.WhisperState state) {
    _state = state;
    // An interruption ends the core's hold even if the platform never
    // delivers pointer-up (for example when the app goes into the background).
    if (state.interrupted) _press = null;
    if (state.blocked) _closingMic = false;
    notifyListeners();
  }

  void _observe() {
    if (_observing || !_able) return;
    _observing = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    if (binding.lifecycleState case final state? when state != AppLifecycleState.resumed) didChangeAppLifecycleState(state);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && blocked) _close();
    _call._change(rust.CallAction.away, state != AppLifecycleState.resumed).ignore();
  }

  void _close() {
    _call.media.muted = true;
    unawaited(gate(rust.WhisperGate.closed));
  }

  void _gesture(rust.WhisperAction action, {String id = '', int token = 0}) {
    if (!_call.joined || _call._gone || _call._seat == null) return;
    _call._core.callWhisper(call: _call._number, gesture: token, action: action, person: id, able: _able).ignore();
  }

  int? press(String id) {
    if (!_call.joined || interrupted || id == _call.route.me) return null;
    if (_press != null || handsFree) {
      interrupt();
      return null;
    }
    _close();
    _closingMic = true;
    final token = _press = ++_next;
    _gesture(rust.WhisperAction.press, id: id, token: token);
    return token;
  }

  void hold(int token) => _gesture(rust.WhisperAction.hold, token: token);
  void release(int token) {
    if (_press == token) {
      _press = null;
      _close();
    }
    _gesture(rust.WhisperAction.release, token: token);
  }

  void cancel(int token) {
    if (_press == token) {
      _press = null;
      _close();
    }
    _gesture(rust.WhisperAction.cancel, token: token);
  }

  void interrupt() {
    if (blocked) _close();
    _press = null;
    _gesture(rust.WhisperAction.interrupt);
  }

  void resumeRoom() => _gesture(rust.WhisperAction.resume);
  void toggle(String id) {
    if (target == null && _call.joined && !interrupted && id != _call.route.me) {
      _close();
      _closingMic = true;
    }
    _gesture(rust.WhisperAction.toggle, id: id);
  }

  void check() => _call.relink();

  Future<bool>? _gate, _player;
  Future<bool> gate(rust.WhisperGate gate) {
    final before = _gate;
    return _gate = () async {
      if (before != null) await before;
      if (gate == rust.WhisperGate.room) await _player;
      try {
        final mode = switch (gate) {
          rust.WhisperGate.closed => MicRoute.closed,
          rust.WhisperGate.aside => MicRoute.private,
          rust.WhisperGate.room => MicRoute.room,
        };
        return _audio == null ? gate == rust.WhisperGate.room : await _audio!.gate(mode);
      } catch (_) {
        return false;
      }
    }();
  }

  Future<bool> player(bool listen) {
    final before = _player;
    return _player = () async {
      if (before != null) await before;
      try {
        if (listen) return await _audio!.listen();
        await _audio!.close();
        return true;
      } catch (_) {
        return false;
      }
    }();
  }

  Future<Uint8List> read() async => await _audio?.read() ?? (throw const rust.CoreRefusal('The microphone stopped'));
  Future<bool> play(String from, Uint8List pcm) async => await _audio?.play(pcm, _call.whisperVolume?.call(from) ?? 1) ?? false;

  void _detach() {
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _observing = false;
  }

  Future<void> _closed() async {
    await _player;
    await _gate;
    _press = null;
    _state = null;
    _gate = _player = null;
    _closingMic = false;
  }
}
