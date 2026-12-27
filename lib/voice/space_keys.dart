import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../circles/blend.dart' show BlendKeys;
import '../circles/circle_keys.dart';
import 'voice.dart' show VoiceChannel;

/// The keys a space's words are sealed with and opened by, as far as this device has them.
///
/// In a space open to websites ([VoiceChannel.webOpen]) a page has the space's link, and so its own key, but never the
/// circle's seed or key. What people write for pages goes under the space's own key ([core.RoomKey.page]); all else is the
/// circle's alone, under a key made with the circle's seed too ([core.RoomKey.inside]).
class SpaceKeys {
  SpaceKeys(this.space);
  VoiceChannel space;

  /// The app's own, unless a room is given others.
  CircleKeys? get circles => _circles ?? CircleKeys.app;
  set circles(CircleKeys? keys) => _circles = keys;
  CircleKeys? _circles;
  BlendKeys get blends => _blends ?? BlendKeys.app;
  set blends(BlendKeys keys) => _blends = keys;
  BlendKeys? _blends;

  /// Whether the newest key is known of and not here: nothing is sealed with an older one, which someone who was put out
  /// may have.
  bool get isMissing => switch (core.spaceKeyNeeded(_scope)) {
    core.SpaceKeyRoute.blend => !blends.has(space.seed),
    core.SpaceKeyRoute.circle => circles?.lacking(space.circle!) ?? false,
    _ => false,
  };

  core.SpaceKeyScope get _scope => (blend: space.blend, circle: space.circle, web: space.web);

  /// Asks the circle for its newest key.
  void ask() {
    if (space.circle case final circle? when !space.blend) circles?.missing(circle);
  }

  /// [words] under the key named; null where that is missing.
  Uint8List? seal(core.RoomKey key, List<int> words) => switch (core.spaceKeySeal(_scope, key)) {
    core.SpaceKeyRoute.plain || core.SpaceKeyRoute.page => NetCrypto.seal(space.key, words),
    core.SpaceKeyRoute.blend => blends.seal(space.seed, space.key, 'space', words),
    core.SpaceKeyRoute.circle => _seal(space.circle!, space.key, 'space', words),
    core.SpaceKeyRoute.inside => _seal(space.circle!, _insideKey(space.circle!), 'space', words),
  };

  Uint8List? _seal(String circle, Uint8List base, String what, List<int> words) => switch (circles) {
    final keys? => keys.seal(circle, base, what, words),
    null => NetCrypto.seal(base, words),
  };

  /// What was sealed for this space, and the key it was under. No [words] where it can't be opened; [isMissing] where that is
  /// for want of a key.
  ({Uint8List? words, core.RoomKey key, bool isMissing}) open(Uint8List sealed) {
    final scope = _scope;
    for (final route in core.spaceKeyAttempts(scope)) {
      final Uint8List? clear;
      var plain = false, unknown = false, stale = false;
      switch (route) {
        case core.SpaceKeyRoute.blend:
          final result = blends.open(space.seed, space.key, 'space', sealed);
          clear = result.clear;
          plain = result.plain;
          unknown = result.unknown;
          stale = result.stale;
        case core.SpaceKeyRoute.page || core.SpaceKeyRoute.plain:
          clear = NetCrypto.open(space.key, sealed);
        case core.SpaceKeyRoute.inside || core.SpaceKeyRoute.circle:
          final circle = scope.circle!;
          final result = _open(circle, route == core.SpaceKeyRoute.inside ? _insideKey(circle) : space.key, 'space', sealed);
          clear = result.clear;
          unknown = result.unknown;
          stale = result.stale;
      }
      final decision = core.spaceKeyResult(scope, (route: route, clear: clear != null, stale: stale, unknown: unknown, plain: plain));
      if (decision != null) return (words: decision.accept ? clear : null, key: decision.key, isMissing: decision.missing);
    }
    throw StateError('No room key route');
  }

  ({Uint8List? clear, bool unknown, bool stale}) _open(String circle, Uint8List base, String what, Uint8List sealed) => switch (circles) {
    final keys? => keys.open(circle, base, what, sealed),
    null => (clear: NetCrypto.open(base, sealed), unknown: false, stale: false),
  };

  Uint8List _insideKey(String circle) => _insideKeys['$circle|${space.seed}'] ??= core.spaceInsideKey(circle, space.key)!;
  final _insideKeys = <String, Uint8List>{};

  /// What shows pages' readers that [from], who wrote the message [id], is in the circle: both, under the circle's key. Null
  /// where nobody asks for it, or the key is missing.
  String? proof(String id, String from) {
    final words = core.spaceMemberWords(scope: _scope, id: id, from: from, proof: null);
    if (words == null) return null;
    final sealed = _seal(space.circle!, _insideKey(space.circle!), _member, words);
    return sealed == null ? null : base64Encode(sealed);
  }

  /// Whether [proof] shows that; null for want of a key.
  bool? proves(Object? proof, String id, String from) {
    if (proof is! String) return false;
    final expected = core.spaceMemberWords(scope: _scope, id: id, from: from, proof: proof);
    if (expected == null) return false;
    try {
      final it = _open(space.circle!, _insideKey(space.circle!), _member, base64Decode(proof));
      return core.spaceMemberCheck(expected: expected, clear: it.clear, unknown: it.unknown, stale: it.stale);
    } on FormatException {
      return false;
    }
  }

  static const _member = 'web member';
}
