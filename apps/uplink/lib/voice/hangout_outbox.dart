import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/crypto.dart';
import '../net/hub_carrier.dart';
import 'seal_check.dart' show sealsAtOnce, signSeal;
import 'space_seals.dart';

/// A packet waiting for a circle/blend key (`:u`) or for async author signing (`:s`).
typedef QueuedPacket = ({Map<String, Object?> what, bool keep, bool reaction});

/// A kept packet waiting for the relay room connection (`:o`).
typedef UnsentPacket = ({Map<String, Object?> what, bool reaction});

/// An incoming sealed packet waiting for a circle/blend key this device has not received yet.
typedef UnreadPacket = ({String from, Uint8List bytes, bool reaction});

/// Owns a space's outbound delivery, author-signing, and key-wait queues:
/// - **Unsaid (`:u`)**: outbound packets waiting for a circle or blend encryption key.
/// - **Unsent (`:o`)**: kept outbound packets that could not be transmitted while disconnected/unjoined.
/// - **Signing (`:s`)**: outbound packets queued for serialized asynchronous author signing (keystore/worker).
/// - **Unread (memory only)**: inbound sealed packets waiting for a missing encryption key.
///
/// Preserves FIFO order, bounded capacities, crash-safe persistence across restarts, and a fast synchronous
/// signing path when the signing key lives in Dart memory.
class HangoutOutbox {
  HangoutOutbox({
    required this.room,
    required String? Function(String suffix) readKey,
    required void Function(String suffix, String value) writeKey,
    required NetSigner? Function() sealer,
    required Uint8List? Function(Map<String, Object?> what) bytesOf,
    required bool Function(Map<String, Object?> what) needsSdkSeal,
    required void Function(Map<String, Object?> what, String seal) onSealed,
    required void Function(Map<String, Object?> what, {required bool keep, required bool reaction}) onDeliver,
  })  : _readKey = readKey,
        _writeKey = writeKey,
        _sealer = sealer,
        _bytesOf = bytesOf,
        _needsSdkSeal = needsSdkSeal,
        _onSealed = onSealed,
        _onDeliver = onDeliver;

  final String room;
  final String? Function(String suffix) _readKey;
  final void Function(String suffix, String value) _writeKey;
  final NetSigner? Function() _sealer;
  final Uint8List? Function(Map<String, Object?> what) _bytesOf;
  final bool Function(Map<String, Object?> what) _needsSdkSeal;
  final void Function(Map<String, Object?> what, String seal) _onSealed;
  final void Function(Map<String, Object?> what, {required bool keep, required bool reaction}) _onDeliver;

  /// Maximum queued entries per buffer before oldest items are evicted or sent unsigned.
  static const mostUnsaid = 100;
  static const mostUnsent = 200;
  static const mostSigning = 200;
  static const mostUnread = 200;

  /// Maximum duration waited for a single asynchronous signature (e.g. OS keystore).
  static const signingMost = Duration(seconds: 10);

  /// Frame kinds signed with author seals as they go.
  static const signedKinds = {'msg', 'edit', 'del', 'vote', 'react'};

  final List<UnreadPacket> _unread = [];
  final List<QueuedPacket> _unsaid = [];
  final List<UnsentPacket> _unsent = [];
  final _awaiting = <Map<String, Object?>>[];

  /// Persist signed packets before dispatch. Their existing message ids and
  /// signatures survive retries, including a restart between commit and reply.
  List<Map<String, Object?>> get awaiting => List.unmodifiable(_awaiting);

  void awaitReceipt(Map<String, Object?> what) {
    if (_awaiting.contains(what)) return;
    _awaiting.add(what);
    if (_awaiting.length > mostUnsent) _awaiting.removeAt(0);
    _keepUnsent();
  }

  void confirmed(Map<String, Object?> what) {
    if (_awaiting.remove(what)) _keepUnsent();
  }
  final List<QueuedPacket> _signing = [];

  Future<void> _sealing = Future.value();
  bool _signingNow = false;
  bool _disposed = false;

  /// Completes when all currently queued signing work finishes (for tests).
  Future<void> get sealed => _sealing;

  /// Whether any outbound packets are waiting for an encryption key.
  bool get hasUnsaid => _unsaid.isNotEmpty;

  /// Kept outbound packets waiting to be sent, including those currently queued for signing.
  int get unsentCount => _awaiting.length + _unsent.length + _signing.where((w) => w.keep || w.reaction).length;

  /// Whether [what] requires an author seal before transmission.
  bool needsSigning(Map<String, Object?> what) => signedKinds.contains(what['t']) && what['sl'] == null && _sealer() != null;

  /// Loads persisted unsaid (`:u`) and unsent (`:o`) queues.
  void loadQueues() {
    _loadUnsaid();
    _loadUnsent();
  }

  /// Loads persisted signing queue (`:s`) and resumes signing.
  void loadSigning() {
    try {
      for (final j in jsonDecode(_readKey('s') ?? '[]') as List) {
        if (j is Map && j['w'] is Map) {
          _signing.add((what: (j['w'] as Map).cast<String, Object?>(), keep: j['k'] == true, reaction: j['r'] == true));
        }
      }
    } catch (_) {}
    _signNext();
  }

  /// Buffers an inbound packet that could not yet be opened due to a missing key.
  /// Returns true when the unread buffer transitions from empty to non-empty.
  bool holdUnread({required String from, required Uint8List bytes, required bool reaction}) {
    _unread.add((from: from, bytes: bytes, reaction: reaction));
    if (_unread.length > mostUnread) _unread.removeAt(0);
    return _unread.length == 1;
  }

  /// Drains and returns all buffered unread packets in arrival order.
  List<UnreadPacket> takeUnread() {
    if (_unread.isEmpty) return const [];
    final out = [..._unread];
    _unread.clear();
    return out;
  }

  /// Queues [what] until the space's encryption key arrives, persisting `:u`.
  void holdUnsaid(Map<String, Object?> what, {bool keep = false, bool reaction = false}) {
    _unsaid.add((what: what, keep: keep, reaction: reaction));
    if (_unsaid.length > mostUnsaid) _unsaid.removeAt(0);
    _keepUnsaid();
  }

  /// Drains and clears all unsaid packets, persisting the cleared `:u` queue first.
  List<QueuedPacket> takeUnsaid() {
    if (_unsaid.isEmpty) return const [];
    final out = [..._unsaid];
    _unsaid.clear();
    _keepUnsaid();
    return out;
  }

  /// Queues a kept packet that could not be transmitted right now, persisting `:o`.
  void holdUnsent(Map<String, Object?> what, {bool reaction = false}) {
    _unsent.add((what: what, reaction: reaction));
    if (_unsent.length > mostUnsent) _unsent.removeAt(0);
    _keepUnsent();
  }

  /// Drains and clears all unsent packets, persisting the cleared `:o` queue before replay.
  List<UnsentPacket> takeUnsent() {
    if (_unsent.isEmpty) return const [];
    final out = [..._unsent];
    _unsent.clear();
    _keepUnsent();
    return out;
  }

  /// Signs [what] (synchronously when [sealsAtOnce] and [KeysSigner] with an empty queue, else queued asynchronously
  /// via `:s`), notifies [_onSealed] with the resulting seal, and hands the frame to [_onDeliver].
  void signAndDeliver(Map<String, Object?> what, {bool keep = false, bool reaction = false}) {
    final s = _sealer();
    if (sealsAtOnce && s is KeysSigner && _signing.isEmpty) {
      String? seal;
      try {
        final bytes = _bytesOf(what);
        if (bytes != null) seal = SpaceSeals.pack(s.publicKey, NetCrypto.sign(s.keys, bytes));
      } catch (_) {}
      if (seal != null) _onSealed(what, seal);
      var out = seal == null ? what : {...what, 'sl': seal};
      if (_needsSdkSeal(out)) {
        try {
          final f = SpaceSeals.sdkFields(out, s.publicKey);
          out = SpaceSeals.sdkPacket(out, f, NetCrypto.sign(s.keys, SpaceSeals.sdkBytes(room, '${out['t']}', f)));
        } catch (_) {}
      }
      _onDeliver(out, keep: keep, reaction: reaction);
      return;
    }
    _signing.add((what: what, keep: keep, reaction: reaction));
    while (_signing.length > mostSigning) {
      final w = _signing.removeAt(0);
      _onDeliver(w.what, keep: w.keep, reaction: w.reaction);
    }
    _keepSigning();
    _signNext();
  }

  void _signNext() {
    if (_signingNow || _signing.isEmpty || _disposed) return;
    _signingNow = true;
    _sealing = () async {
      try {
        while (_signing.isNotEmpty && !_disposed) {
          final w = _signing.first;
          final s = _sealer();
          String? seal;
          var out = w.what;
          try {
            final bytes = s == null ? null : _bytesOf(w.what);
            if (bytes != null) {
              seal = SpaceSeals.pack(s!.publicKey, await signSeal(s, bytes).timeout(signingMost));
              out = {...w.what, 'sl': seal};
              if (_needsSdkSeal(out)) {
                final f = SpaceSeals.sdkFields(out, s.publicKey);
                out = SpaceSeals.sdkPacket(out, f, await signSeal(s, SpaceSeals.sdkBytes(room, '${out['t']}', f)).timeout(signingMost));
              }
            }
          } catch (_) {}
          // Removed only after signing settles: a crash or restart before this point signs it again.
          if (_disposed || _signing.isEmpty || !identical(_signing.first, w)) continue;
          _signing.removeAt(0);
          _keepSigning();
          if (seal != null) _onSealed(w.what, seal);
          _onDeliver(out, keep: w.keep, reaction: w.reaction);
        }
      } finally {
        _signingNow = false;
      }
    }();
  }

  void dispose() {
    _disposed = true;
  }

  void _keepUnsaid() => _writeKey('u', jsonEncode([for (final w in _unsaid) {'w': w.what, 'k': w.keep, 'r': w.reaction}]));

  void _loadUnsaid() {
    try {
      for (final j in jsonDecode(_readKey('u') ?? '[]') as List) {
        if (j is Map && j['w'] is Map) {
          _unsaid.add((what: (j['w'] as Map).cast<String, Object?>(), keep: j['k'] == true, reaction: j['r'] == true));
        }
      }
    } catch (_) {}
  }

  void _keepUnsent() => _writeKey('o', jsonEncode([
    for (final w in _awaiting) {'w': w, 'receipt': true},
    for (final w in _unsent) {'w': w.what, 'r': w.reaction},
  ]));

  void _loadUnsent() {
    try {
      for (final j in jsonDecode(_readKey('o') ?? '[]') as List) {
        if (j is Map && j['w'] is Map) {
          final w = (j['w'] as Map).cast<String, Object?>();
          if (j['receipt'] == true) {
            _awaiting.add(w);
          } else {
            _unsent.add((what: w, reaction: j['r'] == true));
          }
        }
      }
    } catch (_) {}
  }

  void _keepSigning() => _writeKey('s', jsonEncode([for (final w in _signing) {'w': w.what, 'k': w.keep, 'r': w.reaction}]));
}
