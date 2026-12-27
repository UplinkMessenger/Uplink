import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;
import 'package:uplink_core/uplink_core.dart' as core;

/// A browser's (lib/web/page_sound.dart): the page's Web Audio, which plays on while the page is in a tab behind
/// another or its window is behind others.
///
/// A browser lets a page make a sound only once its person has pressed something in it. Safari wants the player itself
/// started within a press, so the first one starts it ([ready]), and what is played after needs none. A sound the
/// browser won't let out now is dropped, not kept: held sounds would all be heard together at the next press.
class PageSound {
  web.AudioContext? _made;
  String _sink = '';

  /// What is playing now, and the ring among it.
  int _playing = 0;
  web.AudioBufferSourceNode? _looping;

  /// Counts the rings asked for and stopped: one stopped while it was still being read is never started.
  int _ring = 0;

  /// How long the browser has to start the player: a sound later than this would be about nothing any more.
  static final _wait = Duration(milliseconds: core.pageSound(repeat: false, preview: false, output: '').waitMs);

  static const _presses = ['pointerup', 'keydown', 'click', 'touchend'];
  JSFunction? _onPress;

  web.AudioContext get _context => _made ??= web.AudioContext();

  /// Whether the browser is letting the sound out now.
  @visibleForTesting
  bool get running => _made?.state == 'running';

  /// Waits for the first press in the page, to start the player within it.
  void ready() {
    if (_onPress != null) return;
    final on = ((web.Event _) => unawaited(_pressed())).toJS;
    _onPress = on;
    for (final p in _presses) {
      web.document.addEventListener(p, on, true.toJS);
    }
  }

  Future<void> _pressed() async {
    if (!await _start()) return;
    for (final p in _presses) {
      web.document.removeEventListener(p, _onPress, true.toJS);
    }
    _rest();
  }

  /// Starts the player, or wakes it: false where the browser won't have it now.
  Future<bool> _start() async {
    try {
      await _context.resume().toDart.timeout(_wait);
    } catch (_) {
      return false;
    }
    return running;
  }

  /// Puts the player to sleep while nothing plays, so the page holds no speaker open.
  void _rest() {
    if (_playing == 0) _made?.suspend().toDart.ignore();
  }

  /// Plays [wav], once or over and over ([loop], in place of the ring before it), through the speaker [output] where
  /// the browser lets a page choose one (empty: the computer's own).
  Future<void> play(Uint8List wav, {required bool loop, bool preview = false, String output = ''}) async {
    final plan = core.pageSound(repeat: loop, preview: preview, output: output);
    if (plan.exclusive) stop();
    final ring = _ring;
    // Held from here, so a sound ending meanwhile doesn't put the player to sleep under this one.
    _playing++;
    var started = false;
    try {
      if (!await _start()) return;
      await _sinkTo(plan.sink);
      // A copy: the browser takes the bytes it is given for its own, and the caller keeps these for the next time.
      final sound = await _context.decodeAudioData(Uint8List.fromList(wav).buffer.toJS).toDart;
      if (plan.exclusive && ring != _ring) return;
      final source = _context.createBufferSource()
        ..buffer = sound
        ..loop = loop;
      source.connect(_context.destination);
      source.onended = ((web.Event _) {
        if (identical(_looping, source)) _looping = null;
        _ended();
      }).toJS;
      source.start();
      started = true;
      if (plan.exclusive) _looping = source;
    } finally {
      if (!started) _ended();
    }
  }

  void _ended() {
    _playing--;
    _rest();
  }

  /// Ends the ring; sounds played once run to their end.
  void stop() {
    _ring++;
    final ringing = _looping;
    _looping = null;
    ringing?.stop();
  }

  /// Chromium lets a page choose its player's speaker; Firefox and Safari play through the computer's own.
  Future<void> _sinkTo(String sink) async {
    final player = _context as JSObject;
    if (sink == _sink || !player.has('setSinkId')) return;
    try {
      await player.callMethod<JSPromise<JSAny?>>('setSinkId'.toJS, sink.toJS).toDart;
      _sink = sink;
    } catch (_) {
      // Not connected, or not allowed: the one before it.
    }
  }
}
