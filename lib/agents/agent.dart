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

import 'package:uplink_core/uplink_core.dart' as core;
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

  /// Signature (64 bytes r||s in hex) by [principalKey] over the paper.
  final String sig;

  /// How many handles were worked out, counted in a test (test/ui/chat/perf_audit6_cards_test.dart).
  @visibleForTesting
  static int debugHandles = 0;

  /// Derives a public, non-reversible 32-hex handle for a Circle seed.
  /// Safe to expose to delegated agents and embed in signed delegations.
  static String circleHandle(String circleSeed) => _handle(circleSeed, true);

  /// Derives a public, non-reversible 32-hex handle for a Space seed.
  /// Safe to expose to delegated agents and embed in signed delegations.
  static String spaceHandle(String spaceSeed) => _handle(spaceSeed, false);

  /// The handles worked out so far, by what each is made from: a seed's never changes, and an agent's poll asks for
  /// every space's (as VoiceChannel keeps its rooms, lib/voice/voice.dart).
  static final _handles = <(String, bool), String>{};

  static String _handle(String seed, bool circle) {
    final of = (seed, circle);
    final kept = _handles[of];
    if (kept != null) return kept;
    assert(() {
      debugHandles++;
      return true;
    }());
    return _handles[of] = core.agentHandle(seed, circle);
  }

  static bool isHandle(String v) => core.agentIsHandle(v);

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
    final paper = core.agentIssue(
      agentKey: agentPublicKey,
      personKey: signer.publicKey,
      name: agentName,
      person: principalName,
      kind: kind,
      hue: hue,
      everywhere: allCircles,
      circles: circles,
      spaces: spaces,
      at: issuedAt ?? DateTime.now().millisecondsSinceEpoch,
      ends: expiresAt,
    );
    if (paper == null) throw ArgumentError('Invalid agent delegation.');
    final data = jsonDecode(paper.paper) as Map<String, dynamic>;
    data['s'] = NetCrypto.hex(await signer.sign(paper.words));
    return _read(data);
  }

  /// Whether this delegation is expired at [at] (defaults to now).
  bool isExpired({int? at}) {
    final exp = expiresAt;
    if (exp == null) return false;
    return (at ?? DateTime.now().millisecondsSinceEpoch) >= exp;
  }

  bool covers({required String circleSeed, required String spaceSeed}) => core.agentCovers(text: jsonEncode(toJson()), circle: circleSeed, space: spaceSeed);

  bool verify({int? at, bool checkTime = true}) => core.agentVerify(jsonEncode(toJson()), checkTime ? at ?? DateTime.now().millisecondsSinceEpoch : null);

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
    try {
      final paper = core.agentPaper(jsonEncode(j));
      return paper == null ? null : _read(jsonDecode(paper));
    } catch (_) {
      return null;
    }
  }

  static AgentDelegation _read(Map<String, dynamic> j) => AgentDelegation(
    agentId: j['aid'],
    agentKey: j['ak'],
    agentName: j['an'],
    kind: j['k'] ?? 'custom',
    hue: j['h'] ?? 'purple',
    principalId: j['pid'],
    principalKey: j['pk'],
    principalName: j['pn'],
    allCircles: j['all'] == true,
    circles: List<String>.from(j['c'] ?? const []),
    spaces: List<String>.from(j['sp'] ?? const []),
    issuedAt: j['at'],
    expiresAt: j['ex'],
    sig: j['s'],
  );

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
  static Uint8List bindingBytes({required String chatRoom, required String messageId, required int at, required AgentDelegation delegation}) =>
      core.agentWords(text: jsonEncode(delegation.toJson()), room: chatRoom, id: messageId, at: at)!;

  /// Returns a copy of this attribution cryptographically bound to `(chatRoom, messageId, at)`
  /// using [signer] (which must be the agent's own signer).
  Future<AgentAttribution> bind({required NetSigner signer, required String chatRoom, required String messageId, required int at}) async {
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
  bool verifiedFor(String from, {required String circleSeed, required String spaceSeed, int? at, String? chatRoom, String? messageId, bool checkTime = true}) {
    return core.agentSaid(
      text: jsonEncode(toJson()),
      by: from,
      circle: circleSeed,
      space: spaceSeed,
      at: at,
      room: chatRoom,
      id: messageId,
      now: checkTime ? at ?? DateTime.now().millisecondsSinceEpoch : null,
    );
  }

  Map<String, Object> toJson() => {'d': delegation.toJson(), 'ms': ?msgSig};

  static AgentAttribution? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      final text = core.agentProof(jsonEncode(j));
      if (text == null) return null;
      final proof = jsonDecode(text);
      return AgentAttribution(delegation: AgentDelegation._read(proof['d']), msgSig: proof['ms']);
    } catch (_) {
      return null;
    }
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

  static Future<AgentRevocation> sign({required NetSigner signer, required String agentId, int? at}) async {
    final ts = at ?? DateTime.now().millisecondsSinceEpoch;
    final words = core.agentRevocationWords(agent: agentId, key: signer.publicKey, at: ts);
    if (words == null) throw ArgumentError('Invalid agent.');
    final sig = await signer.sign(words);
    return AgentRevocation(agentId: agentId, principalId: signer.id, principalKey: NetCrypto.hex(signer.publicKey), at: ts, sig: NetCrypto.hex(sig));
  }

  bool verify() => core.agentNoticeHolds(jsonEncode(toJson()));

  Map<String, Object> toJson() => {'a': agentId, 'p': principalId, 'k': principalKey, 'at': at, 's': sig};

  static AgentRevocation? fromJson(Object? j) {
    if (j is! Map) return null;
    final a = j['a'], p = j['p'], k = j['k'], at = j['at'], s = j['s'];
    if (a is! String || p is! String || k is! String || at is! int || s is! String) return null;
    return AgentRevocation(agentId: a, principalId: p, principalKey: k, at: at, sig: s);
  }
}
