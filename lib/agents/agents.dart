/// Local management of delegated agents, revocations, and the scoped Circle
/// space gateway used by external coding agents (via the Uplink API / MCP).
///
/// Security properties:
/// - Both agent private keys (`agent_key_<id>`) and scoped bearer tokens
///   (`agent_tok_<id>`) are persisted in [FsStore] (secure keychain/vault),
///   never in plaintext [AppState] preferences.
/// - Public API responses and delegation scopes use opaque 32-hex handles
///   ([AgentDelegation.circleHandle] / [AgentDelegation.spaceHandle]), never
///   raw Circle or Space seeds (C1).
/// - Revocations are keyed by `(principalId, agentId)` pair and stored as
///   signed [AgentRevocation] records (H8).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../circles/circles.dart';
import '../me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/forward_secrecy.dart' show FsStore, MemoryFsStore;
import '../net/hub_carrier.dart' show KeysSigner, NetSigner;
import '../sms.dart';
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart';
import '../voice/message_card.dart';
import '../voice/voice.dart';
import 'agent.dart';
import 'agent_voice.dart';

export 'agent.dart';
export 'agent_voice.dart';

/// A locally created delegated agent managed on this device.
@immutable
class LocalAgentRecord {
  const LocalAgentRecord({
    required this.delegation,
    required this.token,
    required this.createdAt,
    this.revoked = false,
    this.revokedAt,
    this.lastUsedAt,
  });

  final AgentDelegation delegation;

  /// Scoped bearer token (`agt_<48 hex>`) kept in secure storage and loaded
  /// into memory on startup; empty string when revoked/unavailable.
  final String token;
  final int createdAt;
  final bool revoked;
  final int? revokedAt;
  final int? lastUsedAt;

  String get id => delegation.agentId;
  String get name => delegation.agentName;
  String get kind => delegation.kind;
  String get hue => delegation.hue;

  bool activeAt({int? now}) => !revoked && token.isNotEmpty && !delegation.isExpired(at: now);

  LocalAgentRecord copyWith({String? token, bool? revoked, int? revokedAt, int? lastUsedAt}) => LocalAgentRecord(
        delegation: delegation,
        token: token ?? this.token,
        createdAt: createdAt,
        revoked: revoked ?? this.revoked,
        revokedAt: revokedAt ?? this.revokedAt,
        lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      );

  /// Serializes non-secret metadata only (bearer tokens stay in [FsStore]).
  Map<String, Object?> toMetadataJson() => {
        'del': delegation.toJson(),
        'at': createdAt,
        if (revoked) 'rev': true,
        if (revokedAt != null) 'rat': revokedAt,
        if (lastUsedAt != null) 'lu': lastUsedAt,
      };

  static LocalAgentRecord? fromMetadataJson(Object? j, {required String token}) {
    if (j is! Map) return null;
    final del = AgentDelegation.fromJson(j['del']);
    final at = j['at'];
    if (del == null || at is! int) return null;
    return LocalAgentRecord(
      delegation: del,
      token: token,
      createdAt: at,
      revoked: j['rev'] == true,
      revokedAt: j['rat'] is int ? j['rat'] as int : null,
      lastUsedAt: j['lu'] is int ? j['lu'] as int : null,
    );
  }
}

/// Manages this device's delegated agents, remote revocations heard in rooms,
/// and the capability-restricted gateway for `agent.*` API calls.
class AgentsManager extends ChangeNotifier {
  AgentsManager._({FsStore? secrets, AgentSpeaker? speaker, Circles? circles, HangoutRoom? Function(VoiceChannel channel)? roomLookup, DateTime Function()? now})
      : _secrets = secrets ?? _AgentSecrets(),
        speaker = speaker ?? AgentVoice(circles: circles),
        _circles = circles,
        _roomLookup = roomLookup,
        now = now ?? DateTime.now;

  static AgentsManager instance = AgentsManager._();

  @visibleForTesting
  factory AgentsManager.forTest({
    FsStore? secrets,
    AgentSpeaker? speaker,
    Circles? circles,
    HangoutRoom? Function(VoiceChannel channel)? roomLookup,
    DateTime Function()? now,
  }) =>
      AgentsManager._(
        secrets: secrets ?? MemoryFsStore(),
        speaker: speaker ?? const AgentQuietSpeaker(),
        circles: circles,
        roomLookup: roomLookup,
        now: now,
      );

  static const _recordsPref = 'agents_records_v2';
  static const _revokedPref = 'agents_revoked_v2';

  /// Anti-loop safeguard: maximum messages a single delegated agent may send
  /// within one minute through the gateway.
  static const maxMessagesPerMinute = 30;

  final FsStore _secrets;
  AgentSpeaker speaker;
  final Circles? _circles;
  final HangoutRoom? Function(VoiceChannel channel)? _roomLookup;
  DateTime Function() now;

  Circles get circles => _circles ?? Circles.instance;

  AppState? _app;
  final List<LocalAgentRecord> _records = [];

  /// Verified signed revocations keyed by `(principalId, agentId)` pair.
  final Map<String, AgentRevocation> _revocations = {};

  /// In-memory per-agent send timestamps for anti-loop rate limiting.
  final Map<String, List<int>> _sendWindow = {};

  List<LocalAgentRecord> get all => List.unmodifiable(_records);
  List<LocalAgentRecord> get active {
    final ts = now().millisecondsSinceEpoch;
    return [for (final r in _records) if (r.activeAt(now: ts)) r];
  }

  /// All verified signed revocations known to this device (for sync replay).
  List<AgentRevocation> get revocations => List.unmodifiable(_revocations.values);

  /// Loads persisted agent metadata from [app] and bearer tokens from [_secrets].
  Future<void> start(AppState app) async {
    _app = app;
    _records.clear();
    _revocations.clear();
    final raw = app.choice(_recordsPref, '');
    if (raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            final del = AgentDelegation.fromJson(item['del']);
            if (del == null) continue;
            String tok = '';
            if (item['rev'] != true) {
              try {
                tok = (await _secrets.read(_tokenName(del.agentId)))?.trim() ?? '';
              } catch (_) {}
            }
            final rec = LocalAgentRecord.fromMetadataJson(item, token: tok);
            if (rec != null) _records.add(rec);
          }
        }
      } catch (_) {}
    }
    final rawRev = app.choice(_revokedPref, '');
    if (rawRev.isNotEmpty) {
      try {
        final list = jsonDecode(rawRev);
        if (list is List) {
          for (final item in list) {
            final rev = AgentRevocation.fromJson(item);
            if (rev != null && rev.verify()) {
              _revocations[rev.pairKey] = rev;
            }
          }
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  void _save() {
    final app = _app;
    if (app == null) return;
    app.set(_recordsPref, _recordsJson);
    app.set(_revokedPref, jsonEncode([for (final rev in _revocations.values) rev.toJson()]));
  }

  String get _recordsJson => jsonEncode([for (final r in _records) r.toMetadataJson()]);

  String _keyName(String agentId) => 'agent_key_$agentId';
  String _tokenName(String agentId) => 'agent_tok_$agentId';

  /// Constant-time token comparison.
  static bool _sameToken(String a, String b) {
    final x = utf8.encode(a), y = utf8.encode(b);
    var diff = x.length ^ y.length;
    for (var i = 0; i < y.length; i++) {
      diff |= (i < x.length ? x[i] : 0) ^ y[i];
    }
    return diff == 0;
  }

  /// Looks up an active (non-revoked, non-expired) local agent by its bearer token.
  LocalAgentRecord? byToken(String token) {
    if (token.isEmpty) return null;
    final ts = now().millisecondsSinceEpoch;
    LocalAgentRecord? matched;
    for (final r in _records) {
      if (r.token.isNotEmpty && _sameToken(r.token, token) && r.activeAt(now: ts)) {
        matched = r;
      }
    }
    return matched;
  }

  LocalAgentRecord? byId(String agentId) => _records.where((r) => r.id == agentId).firstOrNull;

  /// Whether `(principalId, agentId)` has been revoked (at or before [at] when given).
  ///
  /// When [at] is null, checks whether the pair is currently revoked.
  /// When [at] is provided (historical check), returns true only if revoked at or
  /// before [at] (or locally revoked for live checks).
  bool isRevoked(String agentId, {required String principalId, int? at}) {
    final local = byId(agentId);
    if (local != null && local.delegation.principalId == principalId && local.revoked) {
      if (at == null || local.revokedAt == null || at >= local.revokedAt!) return true;
    }
    final rev = _revocations[AgentRevocation.keyOf(principalId, agentId)];
    if (rev == null) return false;
    return at == null || at >= rev.at;
  }

  /// Records a verified remote [AgentRevocation] heard in a space room.
  bool hearRevocation(AgentRevocation revocation) {
    if (!revocation.verify()) return false;
    final key = revocation.pairKey;
    final prev = _revocations[key];
    if (prev != null && prev.at >= revocation.at) return false;
    _revocations[key] = revocation;
    final idx = _records.indexWhere((r) => r.id == revocation.agentId && r.delegation.principalId == revocation.principalId);
    if (idx >= 0 && !_records[idx].revoked) {
      _records[idx] = _records[idx].copyWith(token: '', revoked: true, revokedAt: revocation.at);
      unawaited(_cleanupSecrets(revocation.agentId));
    }
    _save();
    notifyListeners();
    return true;
  }

  Future<void> _cleanupSecrets(String agentId) async {
    await speaker.stopAgent(agentId);
    try {
      await _secrets.write(_keyName(agentId), '');
      await _secrets.write(_tokenName(agentId), '');
    } catch (_) {}
  }

  /// Creates a new delegated agent with a fresh key pair, signed delegation
  /// certificate, and scoped bearer token stored in [_secrets].
  Future<LocalAgentRecord> create({
    required String name,
    String kind = 'custom',
    String hue = 'purple',
    bool? allCircles,
    List<String> circlesScope = const [],
    List<String> spacesScope = const [],
    Duration? ttl,
    NetSigner? signer,
    String? principalName,
  }) async {
    final activeSigner = signer ?? circles.signer;
    if (activeSigner == null) {
      throw StateError('No Uplink identity is available to sign an agent delegation.');
    }
    if (ttl != null && ttl <= Duration.zero) {
      throw ArgumentError('Delegation TTL must be positive.');
    }
    final keys = NetKeys.generate();
    final ts = now().millisecondsSinceEpoch;
    final expiresAt = ttl == null ? null : ts + ttl.inMilliseconds;
    final pName = (principalName ?? Me.instance.shownName).trim();
    final delegation = await AgentDelegation.issue(
      signer: activeSigner,
      agentPublicKey: keys.public,
      agentName: name,
      principalName: pName.isEmpty ? (Me.instance.username ?? 'Member') : pName,
      kind: kind,
      hue: hue,
      allCircles: allCircles,
      circles: circlesScope,
      spaces: spacesScope,
      issuedAt: ts,
      expiresAt: expiresAt,
    );
    final token = 'agt_${NetCrypto.hex(NetCrypto.randomBytes(24))}';
    await _secrets.write(_keyName(delegation.agentId), NetCrypto.hex(keys.scalar));
    await _secrets.write(_tokenName(delegation.agentId), token);
    final record = LocalAgentRecord(delegation: delegation, token: token, createdAt: ts);
    _records.insert(0, record);
    _save();
    notifyListeners();
    return record;
  }

  /// Revokes a locally managed agent, stops its relay connection, deletes its
  /// private key & bearer token from secure storage, and broadcasts a signed
  /// revocation to currently open rooms where it may have participated.
  Future<bool> revoke(String agentId, {NetSigner? signer}) async {
    final idx = _records.indexWhere((r) => r.id == agentId);
    if (idx < 0) return false;
    final rec = _records[idx];
    final ts = now().millisecondsSinceEpoch;
    if (!rec.revoked) {
      _records[idx] = rec.copyWith(token: '', revoked: true, revokedAt: ts);
    }
    final activeSigner = signer ?? circles.signer;
    AgentRevocation? notice;
    if (activeSigner != null && activeSigner.id == rec.delegation.principalId) {
      notice = await AgentRevocation.sign(signer: activeSigner, agentId: agentId, at: ts);
      _revocations[notice.pairKey] = notice;
    }
    _save();
    notifyListeners();
    await _cleanupSecrets(agentId);
    if (notice != null) {
      for (final c in circles.all) {
        for (final s in c.spaces) {
          if (!s.agentMode.allowsAgents) continue;
          final room = _roomFor(c.channelOf(s));
          if (room != null && room.opened) {
            room.sendAgentRevocation(notice);
          }
        }
      }
    }
    return true;
  }

  /// Removes a revoked or expired agent entry from the local list and cleans
  /// up its stored secrets and any lingering relay connection.
  Future<bool> removeRecord(String agentId) async {
    final idx = _records.indexWhere((r) => r.id == agentId);
    if (idx < 0) return false;
    final rec = _records[idx];
    final ts = now().millisecondsSinceEpoch;
    if (rec.activeAt(now: ts)) return false;
    _records.removeAt(idx);
    _save();
    notifyListeners();
    await _cleanupSecrets(agentId);
    return true;
  }

  Future<NetKeys?> keysFor(String agentId) async {
    String? kept;
    try {
      kept = await _secrets.read(_keyName(agentId));
    } catch (_) {}
    if (kept == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(kept.trim())) return null;
    return NetKeys.fromScalar(NetCrypto.unhex(kept.trim()));
  }

  HangoutRoom? _roomFor(VoiceChannel channel) => _roomLookup != null ? _roomLookup(channel) : Voice.instance.hangoutFor(channel);

  /// How many times [accessibleSpaces] went through the circles, counted in a test (test/ui/chat/perf_audit6_cards_test.dart).
  @visibleForTesting
  static int debugWalks = 0;

  /// Every Circle space this [agent] is permitted to see and write to.
  ///
  /// Strictly excludes:
  /// - `SpaceAgentMode.human` spaces (agents never read or write human-only spaces)
  /// - read-only announcement spaces, blends, and paid circles
  /// - spaces outside the delegation's circle/space opaque-handle scope
  /// - spaces where the principal lacks `CirclePerm.write` or `CirclePerm.delegate`
  List<({Circle circle, CircleSpace space})> accessibleSpaces(LocalAgentRecord agent) {
    assert(() {
      debugWalks++;
      return true;
    }());
    final ts = now().millisecondsSinceEpoch;
    if (!agent.activeAt(now: ts) || isRevoked(agent.id, principalId: agent.delegation.principalId)) return const [];
    if (!agent.delegation.verify(at: ts)) return const [];
    final principal = agent.delegation.principalId;
    final out = <({Circle circle, CircleSpace space})>[];
    for (final c in circles.all) {
      if (circles.isOut(c, principal) || circles.isOut(c, agent.id)) continue;
      if (c.manifest.extra['pay'] != null) continue;
      for (final s in c.spaces) {
        if (s.kind == SpaceKind.files || !s.agentMode.allowsAgents) continue;
        if (readOnlyOf(s) || s.isBlend) continue;
        if (!agent.delegation.covers(circleSeed: c.seed, spaceSeed: s.seed)) continue;
        final perms = c.manifest.permsIn(principal, s.seed);
        if (!perms.contains(CirclePerm.write) || !perms.contains(CirclePerm.delegate)) continue;
        out.add((circle: c, space: s));
      }
    }
    return out;
  }

  /// Resolves an opaque 32-hex `spaceId` (and optional opaque 32-hex `circleId`)
  /// against [accessibleSpaces]. Never accepts raw seeds from agents.
  ({Circle circle, CircleSpace space})? resolveSpace(LocalAgentRecord agent, {required String spaceId, String? circleId}) {
    if (!AgentDelegation.isHandle(spaceId)) return null;
    if (circleId != null && circleId.isNotEmpty && !AgentDelegation.isHandle(circleId)) return null;
    for (final entry in accessibleSpaces(agent)) {
      final sId = AgentDelegation.spaceHandle(entry.space.seed);
      final cId = AgentDelegation.circleHandle(entry.circle.seed);
      if (sId == spaceId && (circleId == null || circleId.isEmpty || cId == circleId)) {
        return entry;
      }
    }
    return null;
  }

  /// Reads messages from an authorized space (never human-only spaces):
  /// [target], as [accessibleSpaces] or [resolveSpace] just gave it for
  /// [agent]. Whether the agent may read it was settled there and isn't looked
  /// at again here, so nothing may be awaited in between: after an await, ask
  /// again.
  ///
  /// When [after] is provided, returns the **oldest** up to [limit] messages
  /// strictly after `(after, afterId)` so cursor-based polling never skips
  /// intermediate messages during bursts. When [after] is null, returns the
  /// most recent [limit] messages. Polling can request one extra matching
  /// message to determine whether another page exists.
  List<HangoutMessage> readMessages(
    LocalAgentRecord agent,
    ({Circle circle, CircleSpace space}) target, {
    int limit = 50,
    int? after,
    String? afterId,
    String? thread,
    bool excludeSelf = false,
    bool lookAhead = false,
  }) {
    final room = _roomFor(target.circle.channelOf(target.space));
    if (room == null) return const [];
    bool passesCursor(HangoutMessage m) {
      if (after == null) return true;
      if (m.at > after) return true;
      if (m.at == after && afterId != null && afterId.isNotEmpty) return m.id.compareTo(afterId) > 0;
      return false;
    }

    final cap = limit.clamp(1, 200);
    // Apply all filters before paging. Otherwise a burst of the agent's own
    // posts can fill the page and leave the cursor stuck before incoming mail.
    final matching = room.messages.where((m) =>
        (!excludeSelf || m.from != agent.id) &&
        passesCursor(m) &&
        (thread == null || m.thread == thread || m.id == thread));
    if (after != null) return matching.take(lookAhead ? cap + 1 : cap).toList();
    final recent = matching.toList();
    return recent.length > cap ? recent.sublist(recent.length - cap) : recent;
  }

  bool _checkRateLimit(String agentId) {
    final ts = now().millisecondsSinceEpoch;
    final window = _sendWindow.putIfAbsent(agentId, () => [])..removeWhere((t) => ts - t > 60000);
    if (window.length >= maxMessagesPerMinute) return false;
    window.add(ts);
    return true;
  }

  /// Sends a message to an authorized `mixed` or `agents` space on behalf of
  /// [agent]'s human principal, using the agent's own cryptographic identity
  /// and message-bound [AgentAttribution].
  Future<({HangoutMessage? message, String? error})> sendAsAgent(
    LocalAgentRecord agent, {
    required String spaceId,
    String? circleId,
    required String text,
    String? replyTo,
    String? thread,
    List<MessageCard> cards = const [],
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && cards.isEmpty) {
      return (message: null, error: 'Message text or cards are required.');
    }
    final initial = resolveSpace(agent, spaceId: spaceId, circleId: circleId);
    if (initial == null) {
      return (message: null, error: 'This agent is not authorized to access that space (it may be human-only, read-only, paid, or outside delegation scope).');
    }
    if (!_checkRateLimit(agent.id)) {
      return (message: null, error: 'Rate limit exceeded ($maxMessagesPerMinute messages per minute per agent).');
    }
    final keys = await keysFor(agent.id);
    if (keys == null) {
      return (message: null, error: 'Agent private key is missing on this device.');
    }
    final fallbackName = AgentAttribution.fallbackDisplayName(agent.delegation.agentName, agent.delegation.principalName);
    final channel = initial.circle.channelOf(initial.space);

    final room = await speaker.roomFor(channel, keys: keys, displayName: fallbackName);
    if (room == null) {
      return (message: null, error: 'Could not connect agent "${agent.name}" to the space on the relay.');
    }

    // Re-check authorization after awaiting relay connection (closes H5 TOCTOU window).
    final currentRec = byId(agent.id);
    final target = currentRec == null ? null : resolveSpace(currentRec, spaceId: spaceId, circleId: circleId);
    if (currentRec == null || target == null) {
      return (message: null, error: 'This agent is no longer authorized to access that space.');
    }
    final liveChannel = target.circle.channelOf(target.space);
    final localRoom = _roomFor(liveChannel);

    // Resolve reply / thread targets and preserve web-open confidentiality (H6).
    SpaceReply? reply;
    if (replyTo != null && replyTo.isNotEmpty) {
      final orig = localRoom?.messages.where((m) => m.id == replyTo).firstOrNull ?? room.messages.where((m) => m.id == replyTo).firstOrNull;
      if (liveChannel.webOpen && (localRoom == null || orig == null)) {
        return (message: null, error: 'Cannot reply in a web-open space when the original message visibility is unknown.');
      }
      if (orig != null) {
        if (liveChannel.webOpen && localRoom != null && localRoom.circleOnly(orig)) {
          room.keepForCircle(orig.id);
        }
        reply = SpaceReply(id: orig.id, from: orig.from, name: orig.name, text: orig.text.length > 140 ? orig.text.substring(0, 140) : orig.text);
      }
    }
    if (thread != null && thread.isNotEmpty && liveChannel.webOpen) {
      final root = localRoom?.messages.where((m) => m.id == thread).firstOrNull;
      if (localRoom == null || root == null) {
        return (message: null, error: 'Cannot post to a thread in a web-open space when thread visibility is unknown.');
      }
      if (localRoom.circleOnly(root)) {
        room.keepForCircle(root.id);
      }
    }

    final msgId = NetCrypto.hex(NetCrypto.randomBytes(8));
    final msgAt = room.nextMessageTime();
    final boundAttribution = await AgentAttribution(delegation: currentRec.delegation).bind(
      signer: KeysSigner(keys),
      chatRoom: liveChannel.chatRoom,
      messageId: msgId,
      at: msgAt,
    );

    final ok = room.sendWith(
      id: msgId,
      at: msgAt,
      text: trimmed,
      byName: fallbackName,
      reply: reply,
      thread: thread,
      agent: boundAttribution,
      cards: cards,
    );
    if (!ok) {
      return (message: null, error: 'Space refused the agent message.');
    }
    final sent = room.messages.where((m) => m.id == msgId).firstOrNull;
    final idx = _records.indexWhere((r) => r.id == agent.id);
    if (idx >= 0) {
      _records[idx] = _records[idx].copyWith(lastUsedAt: now().millisecondsSinceEpoch);
      // Kept, not set: no screen draws it from the app's choices, and setting it drew the whole app again for each message.
      _app?.keep(_recordsPref, _recordsJson);
      notifyListeners();
    }
    return (message: sent, error: null);
  }
}

class _AgentSecrets implements FsStore {
  @override
  Future<String?> read(String name) => Sms.instance.secretRead(name);

  @override
  Future<void> write(String name, String value) => Sms.instance.secretKeep(name, value);
}
