/// Core agent identity, signed human delegation, and space participation modes.
///
/// - [SpaceAgentMode] classifies every Circle space into `human` (humans only),
///   `mixed` (humans and delegated agents), or `agents` (agents only; humans
///   observe in read-only mode). Stored in `CircleSpace.extra['agm']`.
/// - [AgentDelegation] is a cryptographic certificate signed by a human
///   principal's key (`principalKey`) binding a distinct agent key pair
///   (`agentKey` / `agentId`) to that human, with optional circle/space scoping
///   and expiry.
/// - [AgentAttribution] travels on `HangoutMessage` (`ag`) so every recipient
///   can cryptographically verify *which* agent wrote a message and *on whose
///   behalf*, including during offline history replay.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../net/crypto.dart';
import '../net/hub_carrier.dart' show NetSigner;

/// Who is allowed to write in a Circle space.
enum SpaceAgentMode {
  /// Only humans may write. Delegated agents and circle assistants are blocked
  /// from posting and excluded from reading via the agent API gateway.
  human('h', 'Human only', 'Only humans can write here. Agents cannot post or access this space.'),

  /// Both humans and authorized agents may write (default for existing spaces).
  mixed('m', 'Mixed', 'Both humans and delegated agents can write here.'),

  /// Only agents may write. Humans can read and moderate, not post.
  agents('a', 'Agents only', 'Only agents can write here. Humans observe in read-only mode.');

  const SpaceAgentMode(this.wire, this.label, this.hint);

  /// Compact wire value kept in `CircleSpace.extra['agm']`.
  final String wire;
  final String label;
  final String hint;

  bool get allowsHumans => this != agents;
  bool get allowsAgents => this != human;

  /// Parses `CircleSpace.extra['agm']`; defaults to [mixed] for backward
  /// compatibility with existing spaces and older manifests.
  static SpaceAgentMode of(Object? wire) {
    for (final m in values) {
      if (m.wire == wire || m.name == wire) return m;
    }
    return mixed;
  }
}

/// Allowed hues for delegated agent badges (matching circle hues).
const agentHues = ['purple', 'amber', 'blue', 'cyan', 'green', 'coral', 'indigo', 'orange', 'rose', 'mint', 'magenta', 'slate'];

/// Known agent kinds for icon/styling hints; arbitrary lowercase slugs are also accepted.
const agentKinds = ['claude', 'codex', 'custom'];

/// A human principal's signed authorization granting an agent key pair the
/// right to act on their behalf in Circle spaces.
@immutable
class AgentDelegation {
  const AgentDelegation({
    required this.agentId,
    required this.agentKey,
    required this.agentName,
    required this.principalId,
    required this.principalKey,
    required this.principalName,
    required this.issuedAt,
    required this.sig,
    this.kind = 'custom',
    this.hue = 'purple',
    this.circles = const [],
    this.spaces = const [],
    this.expiresAt,
  });

  /// Hub ID of the agent (`NetCrypto.idOf(unhex(agentKey))`).
  final String agentId;

  /// Agent's 33-byte compressed public key in hex.
  final String agentKey;

  /// Human-readable name of the agent (e.g. "Claude Code", "Backend Agent").
  final String agentName;

  /// Short lowercase kind tag (`claude`, `codex`, `custom`, ...).
  final String kind;

  /// Accent hue name from [agentHues].
  final String hue;

  /// Hub ID of the human who delegated authority (`NetCrypto.idOf(unhex(principalKey))`).
  final String principalId;

  /// Delegating human's 33-byte compressed public key in hex.
  final String principalKey;

  /// Display name of the delegating human at issuance (fallback when offline).
  final String principalName;

  /// Circle seeds this delegation is restricted to; empty means any circle
  /// where the principal has permission to delegate.
  final List<String> circles;

  /// Space seeds this delegation is restricted to; empty means any non-human
  /// space in the allowed circles.
  final List<String> spaces;

  /// Issuance timestamp (ms since Unix epoch).
  final int issuedAt;

  /// Optional expiration timestamp (ms since Unix epoch); null means no TTL.
  final int? expiresAt;

  /// Signature (64 bytes r||s in hex) by [principalKey] over [signedBytes].
  final String sig;

  static final _hexKey = RegExp(r'^0[23][0-9a-f]{64}$');
  static final _hexSeed = RegExp(r'^[0-9a-f]{64}$');
  static final _hexSig = RegExp(r'^[0-9a-f]{128}$');
  static final _kindPattern = RegExp(r'^[a-z0-9_-]{1,24}$');
  static const maxScopes = 32;

  /// Canonical bytes signed by [principalKey].
  Uint8List get signedBytes => payloadBytes(
        agentId: agentId,
        agentKey: agentKey,
        agentName: agentName,
        kind: kind,
        hue: hue,
        principalId: principalId,
        principalKey: principalKey,
        circles: circles,
        spaces: spaces,
        issuedAt: issuedAt,
        expiresAt: expiresAt,
      );

  static Uint8List payloadBytes({
    required String agentId,
    required String agentKey,
    required String agentName,
    required String kind,
    required String hue,
    required String principalId,
    required String principalKey,
    required List<String> circles,
    required List<String> spaces,
    required int issuedAt,
    int? expiresAt,
  }) {
    final c = [...circles]..sort();
    final s = [...spaces]..sort();
    final canonical = [
      'uplink-agent-delegation v1',
      agentId,
      agentKey,
      agentName,
      kind,
      hue,
      principalId,
      principalKey,
      c.join(','),
      s.join(','),
      '$issuedAt',
      '${expiresAt ?? 0}',
    ].join('|');
    return Uint8List.fromList(utf8.encode(canonical));
  }

  /// Issues a newly signed delegation from [signer] (the human principal) for [agentPublicKey].
  static Future<AgentDelegation> issue({
    required NetSigner signer,
    required Uint8List agentPublicKey,
    required String agentName,
    required String principalName,
    String kind = 'custom',
    String hue = 'purple',
    List<String> circles = const [],
    List<String> spaces = const [],
    int? issuedAt,
    int? expiresAt,
  }) async {
    final cleanName = _cleanName(agentName, fallback: 'Agent');
    final cleanPrincipal = _cleanName(principalName, fallback: 'Member');
    final cleanKind = _kindPattern.hasMatch(kind) ? kind : 'custom';
    final cleanHue = agentHues.contains(hue) ? hue : 'purple';
    final cleanCircles = [for (final c in circles.take(maxScopes)) if (_hexSeed.hasMatch(c)) c]..sort();
    final cleanSpaces = [for (final s in spaces.take(maxScopes)) if (_hexSeed.hasMatch(s)) s]..sort();
    final agentKeyHex = NetCrypto.hex(agentPublicKey);
    final agentId = NetCrypto.idOf(agentPublicKey);
    final principalKeyHex = NetCrypto.hex(signer.publicKey);
    final principalId = signer.id;
    final at = issuedAt ?? DateTime.now().millisecondsSinceEpoch;
    final bytes = payloadBytes(
      agentId: agentId,
      agentKey: agentKeyHex,
      agentName: cleanName,
      kind: cleanKind,
      hue: cleanHue,
      principalId: principalId,
      principalKey: principalKeyHex,
      circles: cleanCircles,
      spaces: cleanSpaces,
      issuedAt: at,
      expiresAt: expiresAt,
    );
    final signature = await signer.sign(bytes);
    return AgentDelegation(
      agentId: agentId,
      agentKey: agentKeyHex,
      agentName: cleanName,
      kind: cleanKind,
      hue: cleanHue,
      principalId: principalId,
      principalKey: principalKeyHex,
      principalName: cleanPrincipal,
      circles: cleanCircles,
      spaces: cleanSpaces,
      issuedAt: at,
      expiresAt: expiresAt,
      sig: NetCrypto.hex(signature),
    );
  }

  /// Whether this delegation is expired at [at] (defaults to now).
  bool isExpired({int? at}) {
    final exp = expiresAt;
    if (exp == null) return false;
    return (at ?? DateTime.now().millisecondsSinceEpoch) >= exp;
  }

  /// Whether this delegation covers the given [circleSeed] and [spaceSeed].
  bool covers({required String circleSeed, required String spaceSeed}) {
    if (circles.isNotEmpty && !circles.contains(circleSeed)) return false;
    if (spaces.isNotEmpty && !spaces.contains(spaceSeed)) return false;
    return true;
  }

  /// Cryptographically verifies the delegation signature, key-to-id bindings,
  /// and optional expiration at [at] (when [checkExpiry] is true).
  bool verify({int? at, bool checkExpiry = true}) {
    if (!_hexKey.hasMatch(agentKey) || !_hexKey.hasMatch(principalKey) || !_hexSig.hasMatch(sig)) return false;
    if (agentId == principalId) return false;
    if (checkExpiry && isExpired(at: at)) return false;
    try {
      final aPub = NetCrypto.unhex(agentKey);
      final pPub = NetCrypto.unhex(principalKey);
      if (NetCrypto.idOf(aPub) != agentId) return false;
      if (NetCrypto.idOf(pPub) != principalId) return false;
      return NetCrypto.verifyOnce(pPub, signedBytes, NetCrypto.unhex(sig));
    } catch (_) {
      return false;
    }
  }

  Map<String, Object> toJson() => {
        'aid': agentId,
        'ak': agentKey,
        'an': agentName,
        if (kind != 'custom') 'k': kind,
        if (hue != 'purple') 'h': hue,
        'pid': principalId,
        'pk': principalKey,
        'pn': principalName,
        if (circles.isNotEmpty) 'c': circles,
        if (spaces.isNotEmpty) 'sp': spaces,
        'at': issuedAt,
        'ex': ?expiresAt,
        's': sig,
      };

  static AgentDelegation? fromJson(Object? j) {
    if (j is! Map) return null;
    final aid = j['aid'], ak = j['ak'], an = j['an'];
    final pid = j['pid'], pk = j['pk'], pn = j['pn'];
    final at = j['at'], s = j['s'];
    if (aid is! String || ak is! String || an is! String) return null;
    if (pid is! String || pk is! String || pn is! String) return null;
    if (at is! int || s is! String) return null;
    if (!_hexKey.hasMatch(ak) || !_hexKey.hasMatch(pk) || !_hexSig.hasMatch(s)) return null;
    final name = an.trim();
    if (name.isEmpty || name.length > 40) return null;
    final pName = pn.trim();
    if (pName.isEmpty || pName.length > 60) return null;
    final k = j['k'] is String && _kindPattern.hasMatch(j['k'] as String) ? j['k'] as String : 'custom';
    final h = j['h'] is String && agentHues.contains(j['h']) ? j['h'] as String : 'purple';
    final circles = <String>[
      if (j['c'] is List)
        for (final x in (j['c'] as List).take(maxScopes))
          if (x is String && _hexSeed.hasMatch(x)) x,
    ];
    final spaces = <String>[
      if (j['sp'] is List)
        for (final x in (j['sp'] as List).take(maxScopes))
          if (x is String && _hexSeed.hasMatch(x)) x,
    ];
    final ex = j['ex'] is int ? j['ex'] as int : null;
    return AgentDelegation(
      agentId: aid,
      agentKey: ak,
      agentName: name,
      kind: k,
      hue: h,
      principalId: pid,
      principalKey: pk,
      principalName: pName,
      circles: circles,
      spaces: spaces,
      issuedAt: at,
      expiresAt: ex,
      sig: s,
    );
  }

  static String _cleanName(String raw, {required String fallback}) {
    final trimmed = raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    if (trimmed.isEmpty) return fallback;
    return trimmed.length > 40 ? trimmed.substring(0, 40) : trimmed;
  }

  @override
  bool operator ==(Object other) =>
      other is AgentDelegation &&
      other.agentId == agentId &&
      other.agentKey == agentKey &&
      other.agentName == agentName &&
      other.kind == kind &&
      other.hue == hue &&
      other.principalId == principalId &&
      other.principalKey == principalKey &&
      other.issuedAt == issuedAt &&
      other.expiresAt == expiresAt &&
      other.sig == sig &&
      listEquals(other.circles, circles) &&
      listEquals(other.spaces, spaces);

  @override
  int get hashCode => Object.hash(agentId, principalId, issuedAt, expiresAt, sig);
}

/// Attribution metadata carried on a [HangoutMessage] (`ag`) when written by a
/// delegated agent on behalf of a human principal.
@immutable
class AgentAttribution {
  const AgentAttribution({required this.delegation, this.principalDisplay});

  final AgentDelegation delegation;

  /// Optional display name of the principal at send time (falls back to
  /// `delegation.principalName`).
  final String? principalDisplay;

  String get agentId => delegation.agentId;
  String get agentName => delegation.agentName;
  String get kind => delegation.kind;
  String get hue => delegation.hue;
  String get principalId => delegation.principalId;
  String get principalName => (principalDisplay != null && principalDisplay!.trim().isNotEmpty) ? principalDisplay!.trim() : delegation.principalName;

  /// Wire fallback display name placed in `HangoutMessage.name` (`n`) so older
  /// builds that do not understand `ag` still clearly show delegation.
  static String fallbackDisplayName(String agentName, String principalName) {
    final a = agentName.trim().isEmpty ? 'Agent' : agentName.trim();
    final p = principalName.trim();
    return p.isEmpty ? '$a (Agent)' : '$a (via $p)';
  }

  /// Verifies that this attribution legitimately authorizes [from] to speak on
  /// behalf of [principalId] in ([circleSeed], [spaceSeed]) at timestamp [at].
  bool verifiedFor(String from, {required String circleSeed, required String spaceSeed, int? at}) {
    if (from != delegation.agentId) return false;
    if (!delegation.covers(circleSeed: circleSeed, spaceSeed: spaceSeed)) return false;
    return delegation.verify(at: at);
  }

  Map<String, Object> toJson() => {
        'd': delegation.toJson(),
        if (principalDisplay != null && principalDisplay!.trim().isNotEmpty && principalDisplay!.trim() != delegation.principalName) 'pn': principalDisplay!.trim(),
      };

  static AgentAttribution? fromJson(Object? j) {
    if (j is! Map) return null;
    final del = AgentDelegation.fromJson(j['d']);
    if (del == null) return null;
    final pn = j['pn'] is String && (j['pn'] as String).trim().isNotEmpty ? (j['pn'] as String).trim() : null;
    return AgentAttribution(delegation: del, principalDisplay: pn != null && pn.length > 60 ? pn.substring(0, 60) : pn);
  }

  @override
  bool operator ==(Object other) => other is AgentAttribution && other.delegation == delegation && other.principalDisplay == principalDisplay;

  @override
  int get hashCode => Object.hash(delegation, principalDisplay);
}

/// A signed revocation notice broadcast by a human principal to invalidate one
/// of their delegated agents (`t: 'agrev'` in a room).
@immutable
class AgentRevocation {
  const AgentRevocation({required this.agentId, required this.principalId, required this.principalKey, required this.at, required this.sig});

  final String agentId;
  final String principalId;
  final String principalKey;
  final int at;
  final String sig;

  static Uint8List payloadBytes(String agentId, String principalId, int at) => Uint8List.fromList(utf8.encode('uplink-agent-revoke v1|$agentId|$principalId|$at'));

  static Future<AgentRevocation> sign({required NetSigner signer, required String agentId, int? at}) async {
    final ts = at ?? DateTime.now().millisecondsSinceEpoch;
    final sig = await signer.sign(payloadBytes(agentId, signer.id, ts));
    return AgentRevocation(
      agentId: agentId,
      principalId: signer.id,
      principalKey: NetCrypto.hex(signer.publicKey),
      at: ts,
      sig: NetCrypto.hex(sig),
    );
  }

  bool verify() {
    if (!AgentDelegation._hexKey.hasMatch(principalKey) || !AgentDelegation._hexSig.hasMatch(sig)) return false;
    try {
      final pub = NetCrypto.unhex(principalKey);
      if (NetCrypto.idOf(pub) != principalId) return false;
      return NetCrypto.verifyOnce(pub, payloadBytes(agentId, principalId, at), NetCrypto.unhex(sig));
    } catch (_) {
      return false;
    }
  }

  Map<String, Object> toJson() => {'a': agentId, 'p': principalId, 'k': principalKey, 'at': at, 's': sig};

  static AgentRevocation? fromJson(Object? j) {
    if (j is! Map) return null;
    final a = j['a'], p = j['p'], k = j['k'], at = j['at'], s = j['s'];
    if (a is! String || p is! String || k is! String || at is! int || s is! String) return null;
    return AgentRevocation(agentId: a, principalId: p, principalKey: k, at: at, sig: s);
  }
}
