import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' show RoomKey;
import 'package:uplink_crypto/crypto.dart';

import '../circles/blend.dart' show BlendKeys;
import '../circles/circle_keys.dart';
import 'voice.dart' show VoiceChannel;

/// The keys a space's words are sealed with and opened by, as far as this device has them.
///
/// In a space open to websites ([VoiceChannel.webOpen]) a page has the space's link, and so its own key, but never the
/// circle's seed or key. What people write for pages goes under the space's own key ([RoomKey.page]); all else is the
/// circle's alone, under a key made with the circle's seed too ([RoomKey.inside]).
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
  bool get isMissing => space.blend
      ? !blends.has(space.seed)
      : space.circle != null && !space.webOpen && (circles?.lacking(space.circle!) ?? false);

  /// Asks the circle for its newest key.
  void ask() {
    if (space.circle case final circle? when !space.blend) circles?.missing(circle);
  }

  /// [words] under the key named; null where that is missing.
  Uint8List? seal(RoomKey key, List<int> words) {
    if (key == RoomKey.seed || key == RoomKey.page) return NetCrypto.seal(space.key, words);
    if (space.blend) return blends.seal(space.seed, space.key, 'space', words);
    final circle = space.circle;
    return circle == null ? NetCrypto.seal(space.key, words) : _seal(circle, key == RoomKey.inside ? _insideKey(circle) : space.key, 'space', words);
  }

  Uint8List? _seal(String circle, Uint8List base, String what, List<int> words) => switch (circles) {
    final keys? => keys.seal(circle, base, what, words),
    null => NetCrypto.seal(base, words),
  };

  /// What was sealed for this space, and the key it was under. No [words] where it can't be opened; [isMissing] where that is
  /// for want of a key.
  ({Uint8List? words, RoomKey key, bool isMissing}) open(Uint8List sealed) {
    if (space.blend) {
      final it = blends.open(space.seed, space.key, 'space', sealed);
      return (words: it.stale ? null : it.clear, key: it.plain ? RoomKey.seed : RoomKey.space, isMissing: !it.stale && it.clear == null && it.unknown);
    }
    final circle = space.circle, isShared = circle != null && space.web != null;
    if (isShared) {
      // Once it is closed to them, nothing is taken from a page.
      final said = NetCrypto.open(space.key, sealed);
      if (said != null) return (words: space.webOpen ? said : null, key: RoomKey.page, isMissing: false);
    }
    if (circle == null) return (words: NetCrypto.open(space.key, sealed), key: RoomKey.space, isMissing: false);
    var it = isShared ? _open(circle, _insideKey(circle), 'space', sealed) : _open(circle, space.key, 'space', sealed);
    // An older app seals all it says there as in any other space.
    if (isShared && it.clear == null) it = _open(circle, space.key, 'space', sealed);
    // Under a key from before the newest it may be from someone who was put out since.
    return (words: it.stale ? null : it.clear, key: isShared ? RoomKey.inside : RoomKey.space, isMissing: !it.stale && it.clear == null && it.unknown);
  }

  ({Uint8List? clear, bool unknown, bool stale}) _open(String circle, Uint8List base, String what, Uint8List sealed) => switch (circles) {
    final keys? => keys.open(circle, base, what, sealed),
    null => (clear: NetCrypto.open(base, sealed), unknown: false, stale: false),
  };

  Uint8List _insideKey(String circle) => _insideKeys['$circle|${space.seed}'] ??= NetCrypto.hkdf(salt: NetCrypto.unhex(circle), ikm: space.key, info: utf8.encode('ghost-circle web space v1|inside'));
  final _insideKeys = <String, Uint8List>{};

  /// What shows pages' readers that [from], who wrote the message [id], is in the circle: both, under the circle's key. Null
  /// where nobody asks for it, or the key is missing.
  String? proof(String id, String from) {
    final circle = space.circle;
    if (circle == null || !space.webOpen) return null;
    final sealed = _seal(circle, _insideKey(circle), _member, utf8.encode('$id|$from'));
    return sealed == null ? null : base64Encode(sealed);
  }

  /// Whether [proof] shows that; null for want of a key.
  bool? proves(Object? proof, String id, String from) {
    final circle = space.circle;
    if (circle == null || proof is! String || proof.length > 600) return false;
    try {
      final it = _open(circle, _insideKey(circle), _member, base64Decode(proof));
      if (it.clear == null && it.unknown) return null;
      return it.clear != null && !it.stale && utf8.decode(it.clear!) == '$id|$from';
    } on FormatException {
      return false;
    }
  }

  static const _member = 'web member';
}
