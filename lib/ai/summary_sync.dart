/// Completed summaries travel in batches through the account's own room.
/// No chat identifiers, transcript or model prompts are part of the payload.
library;

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../net/net.dart';
import '../net/own_room.dart';
import 'package:uplink_crypto/packet.dart';
import '../net/switchboard.dart' show Received;
import '../platform_info.dart';
import '../sms.dart';
import 'qwen.dart';
import 'summary_language.dart';
import 'summary_prompt.dart';

class SummarySync extends ChangeNotifier {
  SummarySync({required this.desktop, required String? Function() account, required Future<bool> Function(Envelope) send})
    : _account = account,
      _send = send;

  @visibleForTesting
  static SummarySync? debugInstance;
  static SummarySync get instance => debugInstance ?? _instance;
  static final _instance = SummarySync(
    desktop: PlatformInfo.isMacOS || PlatformInfo.isLinux || PlatformInfo.isWindows,
    account: () => Sms.ownNetwork && Net.instance.own != null ? Net.instance.id : null,
    // Room delivery allows an offline phone to catch up without filling
    // the normal message mailbox or waking the phone for each summary.
    send: (packet) async => (await Net.instance.sendMine(packet, room: 'kept', relay: false)).sent,
  );
  static const sendKey = 'send_phone_summaries', receiveKey = 'use_desktop_summaries';
  static const _kind = 'summary-batch', _limit = 160, _batch = 8;
  static const _ttl = Duration(days: 7);
  static final _digest = RegExp(r'^[0-9a-f]{64}$');

  final bool desktop;
  final String? Function() _account;
  final Future<bool> Function(Envelope) _send;
  AppState? _app;
  String? _owner;
  bool _enabled = false, _map = false, _sending = false;
  Timer? _timer;
  int _failures = 0;
  final _items = <String, _Summary>{};
  // Remember delivery across restarts without keeping another copy of
  // the text. An updated answer or a new producer gets a new signature.
  final _sent = <String, int>{};

  bool get sending => desktop && _enabled && _owner != null && _owner == _account();
  bool get receiving => !desktop && _enabled && _owner != null && _owner == _account();
  bool get hasReceived => receiving && _items.isNotEmpty;
  bool get hasMap => hasReceived && _map && _items.values.any((s) => s.kind == SummaryKind.chatMap);

  // The desktop batches results for three seconds after generation. Give
  // automatic work a head start together, never ten seconds per card.
  static const desktopGrace = Duration(seconds: 10);
  DateTime? _firstMiss, _lastMiss;

  Future<String?> waitForDesktop(SummaryKind kind, String lines) async {
    if (!receiving || (kind == SummaryKind.chatMap && !_map)) return null;
    final target = SummaryLanguage.code;
    final id = key(kind, lines);
    final known = byKey(kind, id);
    if (known != null) return known;
    final now = clock.now();
    if (_lastMiss == null || now.isBefore(_lastMiss!) || now.difference(_lastMiss!) >= const Duration(seconds: 30)) {
      _firstMiss = now;
    }
    _lastMiss = now;
    final timeLeft = desktopGrace - now.difference(_firstMiss!);
    if (timeLeft <= Duration.zero) return null;
    final owner = _owner;
    final result = Completer<String?>();
    void check() {
      if (result.isCompleted) return;
      if (!receiving || target != SummaryLanguage.code || owner != _owner || (kind == SummaryKind.chatMap && !_map)) {
        result.complete(null);
      } else if (byKey(kind, id) case final text?) {
        result.complete(text);
      }
    }
    addListener(check);
    SummaryLanguage.changes.addListener(check);
    final timer = Timer(timeLeft, () => result.complete(null));
    try {
      return await result.future;
    } finally {
      timer.cancel();
      removeListener(check);
      SummaryLanguage.changes.removeListener(check);
    }
  }

  // Some devices use different local thread ids, even for the same texts.
  // The kind and exact speaker-labelled input must both agree.
  static String key(SummaryKind kind, String lines) {
    final language = SummaryLanguage.code;
    if (language != _keysIn) _keys.clear();
    _keysIn = language;
    final input = (kind, lines), kept = _keys.remove(input) ?? _hash(kind, lines);
    _keys[input] = kept;
    if (_keys.length > _mostKeys) _keys.remove(_keys.keys.first);
    return kept;
  }

  // The inputs lately hashed, the last asked for at the end. The dashboard and the map ask for the same ones again at
  // every change, and most say what they said. Room for more than a dashboard's cards and a chat's sections together:
  // with less, going through them in turn would let go of each just before it is asked for.
  static final _keys = <(SummaryKind, String), String>{};
  static const _mostKeys = 512;
  static String? _keysIn;

  static String _hash(SummaryKind kind, String lines) {
    debugKeys++;
    return sha256.convert(utf8.encode(jsonEncode([
      'recap-v1', kind.name, lines,
      if (kind != SummaryKind.actions && SummaryLanguage.code.isNotEmpty) SummaryLanguage.code,
    ]))).toString();
  }

  /// How many inputs have been hashed ([key]), for a test to count.
  @visibleForTesting
  static int debugKeys = 0;

  void start(AppState app) {
    if (identical(_app, app) || PlatformInfo.isWeb) return;
    stop();
    _app = app;
    app.addListener(_refresh);
    Net.instance.addListener(_refresh);
    Net.instance.listen(heard);
    _refresh();
  }

  void stop() {
    _app?.removeListener(_refresh);
    Net.instance.removeListener(_refresh);
    Net.instance.unlisten(heard);
    _app = null;
    _owner = null;
    _enabled = false;
    _reset();
  }

  void _reset() {
    _firstMiss = _lastMiss = null;
    _timer?.cancel();
    _timer = null;
    _failures = 0;
    _items.clear();
    _sent.clear();
  }

  String get _storage => 'summary_${desktop ? 'outbox' : 'inbox'}_$_owner';

  void _restore(String saved) {
    if (saved.isEmpty) return;
    try {
      final data = jsonDecode(saved);
      if (data is! Map) return;
      _accept(data['rows'], _limit);
      final sent = data['sent'];
      if (desktop && sent is Map && sent.length <= _limit * 2) {
        for (final e in sent.entries) {
          if (e.key is String && e.value is int && _Summary.recent(e.value) && _digest.hasMatch(e.key)) {
            _sent[e.key] = e.value;
          }
        }
      }
    } on FormatException {
      // A damaged cache can be rebuilt.
    }
  }

  void _refresh() {
    final app = _app;
    if (app == null) return;
    final owner = _account();
    final enabled = app.flag('summaries') && (desktop ? app.flag(sendKey, fallback: false) : app.flag(receiveKey));
    final map = app.flag('chat_map_summaries');
    if (_owner == owner && _enabled == enabled && _map == map) return;
    final reload = _owner != owner || _enabled != enabled;
    _owner = owner;
    _enabled = enabled;
    _map = map;
    if (reload) _reset();
    if (owner != null) {
      if (!enabled) {
        if (app.choice(_storage, '').isNotEmpty) app.keep(_storage, '');
      } else if (reload) {
        _restore(app.choice(_storage, ''));
      }
      if (!map) {
        _items.removeWhere((_, s) => s.kind == SummaryKind.chatMap);
        _save();
      }
      _schedule();
    }
    notifyListeners();
  }

  String? lookup(SummaryKind kind, String lines) {
    if (!hasReceived) return null;
    return byKey(kind, key(kind, lines));
  }

  String? byKey(SummaryKind kind, String id) {
    if (!receiving || (kind == SummaryKind.chatMap && !_map)) return null;
    final row = _items[id];
    if (row == null || row.kind != kind || !row.fresh) return null;
    // Keep the phone's work when its selected model is larger.
    final local = Qwen.instance.summaryModel;
    if (local != null && row.model != null && local.index > row.model!.index) return null;
    return row.text;
  }

  void publish(SummaryKind kind, String lines, String? text) {
    if (!sending || text == null || lines.isEmpty || kind == SummaryKind.message || (kind == SummaryKind.chatMap && !_map)) return;
    final id = key(kind, lines);
    final row = _Summary(kind, id, text, Qwen.instance.summaryModel, DateTime.now().millisecondsSinceEpoch);
    if (!row.valid) return;
    final sent = _sent[row.signature];
    if ((sent != null && _Summary.recent(sent)) || _items[id]?.signature == row.signature) return;
    _insert(row);
    // Restoring many chat-map sections at once should only write once.
    if (!_saveQueued) {
      _saveQueued = true;
      scheduleMicrotask(() {
        _saveQueued = false;
        _save();
      });
    }
    _schedule();
  }

  void _schedule([Duration delay = const Duration(seconds: 3)]) {
    if (!sending || _items.isEmpty || _sending) return;
    _timer ??= Timer(delay, () => unawaited(flush()));
  }

  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_sending || !sending) return;
    _items.removeWhere((_, s) => !s.fresh);
    final batch = _items.values.take(_batch).toList();
    if (batch.isEmpty) return;
    final owner = _owner;
    _sending = true;
    var delivered = false;
    try {
      delivered = await _send(
        Envelope(
          kind: _kind,
          ack: false,
          body: {
            'v': 1,
            'rows': [for (final s in batch) s.wire],
          },
        ),
      );
    } catch (_) {
      // Keep this bounded batch for the next connection.
    } finally {
      _sending = false;
    }
    if (owner != _owner || !sending) return _schedule();
    if (delivered) {
      _failures = 0;
      for (final s in batch) {
        if (!identical(_items[s.id], s)) continue;
        _items.remove(s.id);
        _sent[s.signature] = s.at;
        if (_sent.length > _limit * 2) _sent.remove(_sent.keys.first);
      }
      _save();
      _schedule();
    } else {
      if (_failures < 6) _failures++;
      _schedule(Duration(seconds: 5 << _failures));
    }
  }

  void heard(Received packet) {
    final name = packet.envelope.kind;
    if (!packet.sealed || (name != _kind && name != OwnRoom.helloKind) || packet.peer.id != _account()) return;
    _refresh();
    if (sending && name == OwnRoom.helloKind) {
      _timer?.cancel();
      _timer = null;
      _schedule();
    }
    if (!receiving || name != _kind || packet.envelope.body['v'] != 1) return;
    if (_accept(packet.envelope.body['rows'], _batch)) {
      _save();
      notifyListeners();
    }
  }

  bool _accept(Object? rows, int limit) {
    if (rows is! List || rows.length > limit) return false;
    var changed = false;
    for (final fields in rows) {
      if (fields case [String name, String id, String text, String source, int at]) {
        final kind = SummaryKind.values.where((k) => k.name == name).firstOrNull;
        if (kind == null || kind == SummaryKind.message || (!_map && kind == SummaryKind.chatMap)) continue;
        final model = QwenModel.values.where((m) => m.name == source).firstOrNull;
        if (model == null && source != 'system') continue;
        final row = _Summary(kind, id, text, model, at);
        if (!row.valid || (_items[id]?.at ?? 0) >= at) continue;
        _insert(row);
        changed = true;
      }
    }
    return changed;
  }

  void _insert(_Summary row) {
    _items.remove(row.id);
    _items[row.id] = row;
    if (_items.length > _limit) _items.remove(_items.keys.first);
  }

  bool _saveQueued = false;
  void _save() {
    if (!_enabled || _owner == null) return;
    _app?.keep(
      _storage,
      _items.isEmpty && _sent.isEmpty
          ? ''
          : jsonEncode({
              'rows': [for (final s in _items.values) s.wire],
              if (_sent.isNotEmpty) 'sent': _sent,
            }),
    );
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

class _Summary {
  const _Summary(this.kind, this.id, this.text, this.model, this.at);
  final SummaryKind kind;
  final String id, text;
  final QwenModel? model;
  final int at;

  String get signature => sha256.convert(utf8.encode('$id:${model?.name}:$text')).toString();
  List<Object> get wire => [kind.name, id, text, model?.name ?? 'system', at];
  bool get fresh => recent(at);
  static bool recent(int at) {
    final age = DateTime.now().millisecondsSinceEpoch - at;
    return age >= -const Duration(minutes: 5).inMilliseconds && age < SummarySync._ttl.inMilliseconds;
  }

  bool get valid => SummarySync._digest.hasMatch(id) && text.length <= 600 && text.trim().isNotEmpty && fresh;
}
