/// The old device's words for compatibility tests with an in-memory room.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/signer.dart';

extension TestRoster on BlendRoster {
  /// Whether [other] is newer than this: a higher epoch; or the same, made from a newer manifest where both say which;
  /// or the same again, with a later time.
  bool olderThan(BlendRoster other) {
    if (other.epoch != epoch) return other.epoch > epoch;
    if (version > 0 && other.version > 0 && other.version != version) return other.version > version;
    return other.at > at;
  }

  /// What it says, written out: the same list is the same words on every device.
  static String body({required String seed, required int epoch, required int at, required List<BlendMember> members, required Map<String, String> boxes, int version = 0}) => jsonEncode({
        's': seed,
        'e': epoch,
        'at': at,
        if (version > 0) 'v': version,
        'c': [for (final m in members) m.toJson()],
        'x': Map.fromEntries(boxes.entries.toList()..sort((a, b) => a.key.compareTo(b.key))),
      });

  /// The bytes its signature covers.
  List<int> get signed => utf8.encode('ghost-blend roster v1|$raw|${by ?? ''}|${byKey ?? ''}|${grant ?? ''}');

  /// The list for the host's record [host] of the space [seed], the host circle being [hostTag] moderated by [hostMods],
  /// signed by [signerId] ([publicKey], [sign]) with the owner's [grant] where they are an admin.
  static Future<BlendRoster> make({
    required String seed,
    required BlendHost host,
    required BlendTag hostTag,
    required List<String> hostMods,
    required String signerId,
    required Uint8List publicKey,
    required Future<Uint8List> Function(List<int>) sign,
    String? grant,
    int? at,
    int version = 0,
  }) async {
    final when = at ?? DateTime.now().millisecondsSinceEpoch;
    final members = [
      BlendMember(id: blendHostId, name: hostTag.name, hue: hostTag.hue, mods: hostMods),
      for (final c in host.joined) BlendMember(id: c.id, name: c.name.isEmpty ? 'Circle' : c.name, hue: c.hue, mods: c.mods, joined: c.joined),
    ];
    final key = NetCrypto.unhex(host.key);
    final boxes = {for (final c in host.circles) c.id: box(seed, host.epoch, c.secret, key)};
    final raw = body(seed: seed, epoch: host.epoch, at: when, members: members, boxes: boxes, version: version);
    final unsigned = BlendRoster(seed: seed, epoch: host.epoch, at: when, members: members, boxes: boxes, raw: raw, by: signerId, byKey: NetCrypto.hex(publicKey), grant: grant, version: version);
    final s = await sign(unsigned.signed);
    return BlendRoster(seed: seed, epoch: host.epoch, at: when, members: members, boxes: boxes, raw: raw, by: signerId, byKey: NetCrypto.hex(publicKey), grant: grant, sig: NetCrypto.hex(s), version: version);
  }

  /// Whether it is the host's, for a host circle whose owner key is [hostOwner]: signed by the key it names, which is
  /// the owner's or an admin's the owner granted.
  bool trustedFor(String hostOwner) {
    final by = this.by, key = byKey, sig = this.sig;
    if (hostOwner.isEmpty || by == null || key == null || sig == null) return false;
    try {
      final k = NetCrypto.unhex(key);
      if (NetCrypto.idOf(k) != by || !NetCrypto.verify(k, signed, NetCrypto.unhex(sig))) return false;
      final ownerId = NetCrypto.idOf(NetCrypto.unhex(hostOwner));
      if (by == ownerId) return true;
      final g = grant;
      return g != null && NetCrypto.verifyOnce(NetCrypto.unhex(hostOwner), utf8.encode('ghost-circle admin|$hostOwner|$by'), NetCrypto.unhex(g));
    } catch (_) {
      return false;
    }
  }

  /// The key for the guest circle whose secret is [secret], opened from its box; null where it has none here.
  Uint8List? keyFor(String secret) {
    final b = boxes[blendIdOf(secret)];
    return b == null ? null : unbox(seed, epoch, secret, b);
  }

  static Uint8List _boxKey(String seed, int epoch, String secret) => NetCrypto.hkdf(salt: NetCrypto.unhex(secret), ikm: utf8.encode('ghost-blend box'), info: utf8.encode('ghost-blend box v1|$seed|$epoch'));
  static Uint8List _boxBound(String seed, int epoch, String secret) => Uint8List.fromList(utf8.encode('$seed|$epoch|${blendIdOf(secret)}'));

  /// [key] sealed for the circle whose secret is [secret], in hex.
  static String box(String seed, int epoch, String secret, List<int> key) => NetCrypto.hex(NetCrypto.sealBound(_boxKey(seed, epoch, secret), _boxBound(seed, epoch, secret), key));

  /// A key opened from [box]; null where it doesn't open under [secret].
  static Uint8List? unbox(String seed, int epoch, String secret, String box) {
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(box) || box.length < (12 + 16 + 32) * 2) return null;
    final clear = NetCrypto.openBound(_boxKey(seed, epoch, secret), _boxBound(seed, epoch, secret), NetCrypto.unhex(box));
    return clear == null || clear.length != 32 ? null : clear;
  }

}

extension TestBlends on CircleBlends {
  static List<String> _modsOf(CircleManifest m) => [if (m.ownerId.isNotEmpty) m.ownerId, ...m.admins];

  static Uint8List _wordsKey(String secret, String seed, String what) => NetCrypto.hkdf(salt: NetCrypto.unhex(secret), ikm: utf8.encode('ghost-blend words'), info: utf8.encode('ghost-blend $what v1|$seed'));

  /// [clear] sealed under a guest circle's [secret], for [what] ('hi', 'bye') in [seed], in hex.
  static String _sealFor(String secret, String seed, String what, Map<String, Object?> clear) =>
      NetCrypto.hex(NetCrypto.sealBound(_wordsKey(secret, seed, what), utf8.encode(seed), utf8.encode(jsonEncode(clear))));

  /// What a guest's owner or admin signs, saying [what] of its circle [id] in [seed].
  static List<int> _wordsMessage(String what, String seed, String id, Map<String, Object?> body) => utf8.encode('ghost-blend $what v1|$seed|$id|${jsonEncode(body)}');

  /// The owner's word that [id] is an admin, as the record carries it.
  static String? _grantOf(CircleManifest m, String id) => switch (jsonDecode(m.body)) {
    {'g': final Map<Object?, Object?> grants} => grants[id] as String?,
    _ => null,
  };

  /// [body] signed by [s] for the guest circle whose manifest is [m]: with the owner's grant where [s] is an admin.
  static Future<Map<String, Object?>> _signedWords(CircleManifest m, NetSigner s, String what, String seed, String id, Map<String, Object?> body) async {
    final sig = await s.sign(_wordsMessage(what, seed, id, body));
    return {'w': body, 'by': s.id, 'k': NetCrypto.hex(s.publicKey), 'o': m.owner, if (s.id != m.ownerId) 'g': ?_grantOf(m, s.id), 's': NetCrypto.hex(sig)};
  }

  Future<Map<String, Object?>> _hiWords(Circle c, String seed, BlendGuest g, NetSigner signer, Map<String, Object?> body) async {
    final said = await _signedWords(c.manifest, signer, 'hi', seed, g.id, body);
    return {'t': 'blend-hi', 'i': g.id, 'b': _sealFor(g.secret, seed, 'hi', said)};
  }

  /// For a test: the `blend-hi` this device would say for its circle [c] in the blend [seed].
  Future<Map<String, Object?>?> hiFor(Circle c, String seed) async {
    final g = c.space(seed)?.blendGuest, signer = testSigner;
    if (g == null || signer == null) return null;
    return _hiWords(c, seed, g, signer, {'n': c.name, 'h': c.hue, 'm': _modsOf(c.manifest)});
  }

  /// For a test: the list this device would say now for its circle [c]'s blend [seed].
  Future<BlendRoster?> rosterFor(Circle c, String seed) async {
    final h = c.space(seed)?.blendHost, signer = testSigner;
    if (h == null || signer == null) return null;
    return TestRoster.make(seed: seed, host: h, hostTag: BlendTag(id: blendHostId, name: c.name, hue: c.hue), hostMods: _modsOf(c.manifest), signerId: signer.id, publicKey: signer.publicKey, sign: signer.sign, version: c.manifest.version);
  }

}
