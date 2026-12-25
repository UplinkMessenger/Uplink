/// Core agent identity, signed human delegation, and space participation modes.
///
/// - [SpaceAgentMode] classifies every Circle space into `human` (humans only),
///   `mixed` (humans and delegated agents), or `agents` (agents only; humans
///   observe in read-only mode). Stored in `CircleSpace.extra['agm']`.
/// - [AgentDelegation] is a cryptographic certificate signed by a human
///   principal's key (`principalKey`) binding a distinct agent key pair
///   (`agentKey` / `agentId`) to that human, scoped using **opaque public
///   handles** ([circleHandle] / [spaceHandle]) so raw Circle/Space seeds are
///   never leaked to delegated agents or carried in messages.
/// - [AgentAttribution] travels on `HangoutMessage` (`ag`) with an agent-signed
///   message binding (`ms`) tying the delegation cryptographically to
///   `(chatRoom, messageId, at)` without breaking `SpaceSeals` v1 on older builds.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:uplink_crypto/crypto.dart';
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

/// Clock skew tolerance (ms) when checking `at >= issuedAt`.
const _clockSkewMs = 60000;

/// A human principal's signed authorization granting an agent key pair the
/// right to act on their behalf in Circle spaces.
///
/// Scopes use 32-hex one-way opaque handles ([circleHandle], [spaceHandle])
/// rather than secret Circle/Space seeds. Global scope must be declared
/// explicitly via [allCircles].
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
    this.allCircles = true,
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

  /// Signed display name of the delegating human at issuance (fallback when offline).
  final String principalName;

  /// Explicit global grant across all of the principal's circles. When false,
  /// at least one opaque handle in [circles] or [spaces] must match.
  final bool allCircles;

  /// Opaque 32-hex circle handles ([circleHandle]) this delegation is scoped to.
  final List<String> circles;

  /// Opaque 32-hex space handles ([spaceHandle]) this delegation is scoped to.
  final List<String> spaces;

  /// Issuance timestamp (ms since Unix epoch).
  final int issuedAt;

  /// Optional expiration timestamp (ms since Unix epoch); null means no TTL.
  final int? expiresAt;

  /// Signature (64 bytes r||s in hex) by [principalKey] over [signedBytes].
  final String sig;

  static final _hexKey = RegExp(r'^0[23][0-9a-f]{64}$');
  static final _hexHandle = RegExp(r'^[0-9a-f]{32}$');
  static final _hexSeed = RegExp(r'^[0-9a-f]{64}$');
  static final _hexSig = RegExp(r'^[0-9a-f]{128}$');
  static final _kindPattern = RegExp(r'^[a-z0-9_-]{1,24}$');
  static const maxScopes = 32;

  /// How many handles were worked out, counted in a test (test/ui/chat/perf_audit6_cards_test.dart).
  @visibleForTesting
  static int debugHandles = 0;

  /// Derives a public, non-reversible 32-hex handle for a Circle seed.
  /// Safe to expose to delegated agents and embed in signed delegations.
  static String circleHandle(String circleSeed) => _handle('uplink-agent-circle-id v1|$circleSeed');

  /// Derives a public, non-reversible 32-hex handle for a Space seed.
  /// Safe to expose to delegated agents and embed in signed delegations.
  static String spaceHandle(String spaceSeed) => _handle('uplink-agent-space-id v1|$spaceSeed');

  /// The handles worked out so far, by what each is made from: a seed's never changes, and an agent's poll asks for
  /// every space's (as VoiceChannel keeps its rooms, lib/voice/voice.dart).
  static final _handles = <String, String>{};

  static String _handle(String of) {
    final kept = _handles[of];
    if (kept != null) return kept;
    assert(() {
      debugHandles++;
      return true;
    }());
    return _handles[of] = NetCrypto.hex(NetCrypto.sha256(utf8.encode(of))).substring(0, 32);
  }

  /// Whether [v] is a valid 32-hex opaque handle.
  static bool isHandle(String v) => _hexHandle.hasMatch(v);

  /// Normalizes a circle seed (64 hex) or existing opaque handle (32 hex) to a
  /// 32-hex opaque handle; throws [ArgumentError] on malformed input.
  static String normalizeCircleScope(String raw) {
    final v = raw.trim().toLowerCase();
    if (_hexHandle.hasMatch(v)) return v;
    if (_hexSeed.hasMatch(v)) return circleHandle(v);
    throw ArgumentError('Invalid circle scope identifier: "$raw"');
  }

  /// Normalizes a space seed (64 hex) or existing opaque handle (32 hex) to a
  /// 32-hex opaque handle; throws [ArgumentError] on malformed input.
  static String normalizeSpaceScope(String raw) {
    final v = raw.trim().toLowerCase();
    if (_hexHandle.hasMatch(v)) return v;
    if (_hexSeed.hasMatch(v)) return spaceHandle(v);
    throw ArgumentError('Invalid space scope identifier: "$raw"');
  }

  /// Canonical bytes signed by [principalKey]. Includes [principalName] and
  /// explicit [allCircles] flag so neither can be tampered with.
  Uint8List get signedBytes => payloadBytes(
        agentId: agentId,
        agentKey: agentKey,
        agentName: agentName,
        kind: kind,
        hue: hue,
        principalId: principalId,
        principalKey: principalKey,
        principalName: principalName,
        allCircles: allCircles,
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
    required String principalName,
    required bool allCircles,
    required List<String> circles,
    required List<String> spaces,
    required int issuedAt,
    int? expiresAt,
  }) {
    final c = [...circles]..sort();
    final s = [...spaces]..sort();
    final canonical = jsonEncode([
      'uplink-agent-delegation v2',
      agentId,
      agentKey,
      agentName,
      kind,
      hue,
      principalId,
      principalKey,
      principalName,
      allCircles ? 1 : 0,
      c,
      s,
      issuedAt,
      expiresAt ?? 0,
    ]);
    return Uint8List.fromList(utf8.encode(canonical));
  }

  /// Issues a newly signed delegation from [signer] (the human principal) for [agentPublicKey].
  ///
  /// Throws [ArgumentError] if any scope identifier is malformed, exceeds
  /// [maxScopes], if [expiresAt] is not after [issuedAt], or if [allCircles]
  /// is false while both [circles] and [spaces] are empty.
  static Future<AgentDelegation> issue({
    required NetSigner signer,
    required Uint8List agentPublicKey,
    required String agentName,
    required String principalName,
    String kind = 'custom',
    String hue = 'purple',
    bool? allCircles,
    List<String> circles = const [],
    List<String> spaces = const [],
    int? issuedAt,
    int? expiresAt,
  }) async {
    if (circles.length > maxScopes || spaces.length > maxScopes) {
      throw ArgumentError('Delegation scope cannot exceed $maxScopes entries.');
    }
    final cleanCircles = {for (final c in circles) normalizeCircleScope(c)}.toList()..sort();
    final cleanSpaces = {for (final s in spaces) normalizeSpaceScope(s)}.toList()..sort();
    final global = allCircles ?? (cleanCircles.isEmpty && cleanSpaces.isEmpty);
    if (!global && cleanCircles.isEmpty && cleanSpaces.isEmpty) {
      throw ArgumentError('Scoped delegation must specify at least one circle or space.');
    }
    if (global && (cleanCircles.isNotEmpty || cleanSpaces.isNotEmpty)) {
      throw ArgumentError('Global delegation cannot also specify restricted circles or spaces.');
    }
    final cleanName = _cleanName(agentName, fallback: 'Agent');
    final cleanPrincipal = _cleanName(principalName, fallback: 'Member');
    final cleanKind = _kindPattern.hasMatch(kind) ? kind : throw ArgumentError('Invalid agent kind: "$kind"');
    final cleanHue = agentHues.contains(hue) ? hue : throw ArgumentError('Invalid agent hue: "$hue"');
    final at = issuedAt ?? DateTime.now().millisecondsSinceEpoch;
    if (expiresAt != null && expiresAt <= at) {
      throw ArgumentError('Delegation expiration must be after issuance time.');
    }
    final agentKeyHex = NetCrypto.hex(agentPublicKey);
    final agentId = NetCrypto.idOf(agentPublicKey);
    final principalKeyHex = NetCrypto.hex(signer.publicKey);
    final principalId = signer.id;
    final bytes = payloadBytes(
      agentId: agentId,
      agentKey: agentKeyHex,
      agentName: cleanName,
      kind: cleanKind,
      hue: cleanHue,
      principalId: principalId,
      principalKey: principalKeyHex,
      principalName: cleanPrincipal,
      allCircles: global,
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
      allCircles: global,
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

  /// Whether this delegation covers the given [circleSeed] and [spaceSeed]
  /// (comparing against derived opaque handles).
  bool covers({required String circleSeed, required String spaceSeed}) {
    if (allCircles) return true;
    if (circles.isEmpty && spaces.isEmpty) return false;
    final cHandle = circleHandle(circleSeed);
    final sHandle = spaceHandle(spaceSeed);
    if (circles.isNotEmpty && !circles.contains(cHandle)) return false;
    if (spaces.isNotEmpty && !spaces.contains(sHandle)) return false;
    return true;
  }

  /// Cryptographically verifies the delegation signature, key-to-id bindings,
  /// scope consistency, and optional validity window `[issuedAt - skew, expiresAt)`.
  bool verify({int? at, bool checkTime = true}) {
    if (!_hexKey.hasMatch(agentKey) || !_hexKey.hasMatch(principalKey) || !_hexSig.hasMatch(sig)) return false;
    if (agentId == principalId) return false;
    if (!allCircles && circles.isEmpty && spaces.isEmpty) return false;
    if (allCircles && (circles.isNotEmpty || spaces.isNotEmpty)) return false;
    if (expiresAt != null && expiresAt! <= issuedAt) return false;
    if (checkTime) {
      final ts = at ?? DateTime.now().millisecondsSinceEpoch;
      if (ts < issuedAt - _clockSkewMs) return false;
      if (isExpired(at: ts)) return false;
    }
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
        if (allCircles) 'all': true,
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
    final k = j['k'] == null ? 'custom' : (j['k'] is String && _kindPattern.hasMatch(j['k'] as String) ? j['k'] as String : null);
    final h = j['h'] == null ? 'purple' : (j['h'] is String && agentHues.contains(j['h']) ? j['h'] as String : null);
    if (k == null || h == null) return null;
    final rawC = j['c'], rawS = j['sp'];
    if (rawC != null && rawC is! List) return null;
    if (rawS != null && rawS is! List) return null;
    final circles = <String>[];
    if (rawC is List) {
      if (rawC.length > maxScopes) return null;
      for (final x in rawC) {
        if (x is! String || !_hexHandle.hasMatch(x)) return null;
        circles.add(x);
      }
    }
    final spaces = <String>[];
    if (rawS is List) {
      if (rawS.length > maxScopes) return null;
      for (final x in rawS) {
        if (x is! String || !_hexHandle.hasMatch(x)) return null;
        spaces.add(x);
      }
    }
    final all = j['all'] == true;
    if (!all && circles.isEmpty && spaces.isEmpty) return null;
    if (all && (circles.isNotEmpty || spaces.isNotEmpty)) return null;
    final ex = j['ex'];
    if (ex != null && ex is! int) return null;
    return AgentDelegation(
      agentId: aid,
      agentKey: ak,
      agentName: name,
      kind: k,
      hue: h,
      principalId: pid,
      principalKey: pk,
      principalName: pName,
      allCircles: all,
      circles: circles,
      spaces: spaces,
      issuedAt: at,
      expiresAt: ex as int?,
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
      other.principalName == principalName &&
      other.allCircles == allCircles &&
      other.issuedAt == issuedAt &&
      other.expiresAt == expiresAt &&
      other.sig == sig &&
      listEquals(other.circles, circles) &&
      listEquals(other.spaces, spaces);

  @override
  int get hashCode => Object.hash(agentId, principalId, principalName, allCircles, issuedAt, expiresAt, sig);
}

/// Attribution metadata carried on a [HangoutMessage] (`ag`) when written by a
/// delegated agent on behalf of a human principal.
///
/// Includes [msgSig] (`ms`), a signature by `delegation.agentKey` binding this
/// delegation to the exact `(chatRoom, messageId, at)` tuple so `ag` cannot be
/// forged, swapped, or attached to an unrelated message during history replay
/// while keeping `SpaceSeals` v1 backward compatible with older builds.
@immutable
class AgentAttribution {
  const AgentAttribution({required this.delegation, this.msgSig});

  final AgentDelegation delegation;

  /// 64-byte hex signature by `delegation.agentKey` over [bindingBytes].
  final String? msgSig;

  String get agentId => delegation.agentId;
  String get agentName => delegation.agentName;
  String get kind => delegation.kind;
  String get hue => delegation.hue;
  String get principalId => delegation.principalId;
  String get principalName => delegation.principalName;

  /// Canonical bytes signed by the agent's private key to bind this attribution
  /// to a specific message in a specific room.
  static Uint8List bindingBytes({
    required String chatRoom,
    required String messageId,
    required int at,
    required AgentDelegation delegation,
  }) =>
      Uint8List.fromList(utf8.encode(jsonEncode([
        'uplink-agent-msg-bind v1',
        chatRoom,
        messageId,
        at,
        delegation.agentId,
        delegation.principalId,
        delegation.sig,
      ])));

  /// Returns a copy of this attribution cryptographically bound to `(chatRoom, messageId, at)`
  /// using [signer] (which must be the agent's own signer).
  Future<AgentAttribution> bind({
    required NetSigner signer,
    required String chatRoom,
    required String messageId,
    required int at,
  }) async {
    final sig = await signer.sign(bindingBytes(chatRoom: chatRoom, messageId: messageId, at: at, delegation: delegation));
    return AgentAttribution(delegation: delegation, msgSig: NetCrypto.hex(sig));
  }

  /// Wire fallback display name placed in `HangoutMessage.name` (`n`) so older
  /// builds that do not understand `ag` still clearly show delegation.
  static String fallbackDisplayName(String agentName, String principalName) {
    final a = agentName.trim().isEmpty ? 'Agent' : agentName.trim();
    final p = principalName.trim();
    return p.isEmpty ? '$a (Agent)' : '$a (via $p)';
  }

  /// Verifies that this attribution legitimately authorizes [from] to speak on
  /// behalf of [principalId] in ([circleSeed], [spaceSeed]) at timestamp [at].
  ///
  /// When [chatRoom] and [messageId] are supplied (live / history verification),
  /// also requires and verifies the agent's cryptographic message binding [msgSig].
  bool verifiedFor(
    String from, {
    required String circleSeed,
    required String spaceSeed,
    int? at,
    String? chatRoom,
    String? messageId,
    bool checkTime = true,
  }) {
    if (from != delegation.agentId) return false;
    if (!delegation.covers(circleSeed: circleSeed, spaceSeed: spaceSeed)) return false;
    if (!delegation.verify(at: at, checkTime: checkTime)) return false;
    if (chatRoom != null && messageId != null && at != null) {
      final ms = msgSig;
      if (ms == null || !AgentDelegation._hexSig.hasMatch(ms)) return false;
      try {
        final aPub = NetCrypto.unhex(delegation.agentKey);
        final ok = NetCrypto.verifyOnce(
          aPub,
          bindingBytes(chatRoom: chatRoom, messageId: messageId, at: at, delegation: delegation),
          NetCrypto.unhex(ms),
        );
        if (!ok) return false;
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  Map<String, Object> toJson() => {
        'd': delegation.toJson(),
        'ms': ?msgSig,
      };

  static AgentAttribution? fromJson(Object? j) {
    if (j is! Map) return null;
    final del = AgentDelegation.fromJson(j['d']);
    if (del == null) return null;
    final ms = j['ms'];
    if (ms != null && (ms is! String || !AgentDelegation._hexSig.hasMatch(ms))) return null;
    return AgentAttribution(delegation: del, msgSig: ms as String?);
  }

  @override
  bool operator ==(Object other) => other is AgentAttribution && other.delegation == delegation && other.msgSig == msgSig;

  @override
  int get hashCode => Object.hash(delegation, msgSig);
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

  /// Composite key isolating revocations per `(principalId, agentId)` pair.
  String get pairKey => keyOf(principalId, agentId);
  static String keyOf(String principalId, String agentId) => '$principalId:$agentId';

  static Uint8List payloadBytes(String agentId, String principalId, int at) =>
      Uint8List.fromList(utf8.encode('uplink-agent-revoke v1|$agentId|$principalId|$at'));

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
