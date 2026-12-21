/// Local management of delegated agents, revocations, and the scoped Circle
/// space gateway used by external coding agents (via the Uplink API / MCP).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../circles/circles.dart';
import '../me/me.dart';
import '../net/crypto.dart';
import '../net/forward_secrecy.dart' show FsStore, MemoryFsStore;
import '../net/hub_carrier.dart' show NetSigner;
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

  /// Scoped bearer token (`agt_<48 hex>`) authorizing API calls *only* for this
  /// agent within `agent.*` methods.
  final String token;
  final int createdAt;
  final bool revoked;
  final int? revokedAt;
  final int? lastUsedAt;

  String get id => delegation.agentId;
  String get name => delegation.agentName;
  String get kind => delegation.kind;
  String get hue => delegation.hue;

  bool activeAt({int? now}) => !revoked && !delegation.isExpired(at: now);

  LocalAgentRecord copyWith({bool? revoked, int? revokedAt, int? lastUsedAt}) => LocalAgentRecord(
        delegation: delegation,
        token: token,
        createdAt: createdAt,
        revoked: revoked ?? this.revoked,
        revokedAt: revokedAt ?? this.revokedAt,
        lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      );

  Map<String, Object?> toJson() => {
        'del': delegation.toJson(),
        'tok': token,
        'at': createdAt,
        if (revoked) 'rev': true,
        if (revokedAt != null) 'rat': revokedAt,
        if (lastUsedAt != null) 'lu': lastUsedAt,
      };

  static LocalAgentRecord? fromJson(Object? j) {
    if (j is! Map) return null;
    final del = AgentDelegation.fromJson(j['del']);
    final tok = j['tok'], at = j['at'];
    if (del == null || tok is! String || tok.length < 24 || at is! int) return null;
    return LocalAgentRecord(
      delegation: del,
      token: tok,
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
        speaker = speaker ?? AgentVoice(),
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

  static const _recordsPref = 'agents_records_v1';
  static const _revokedPref = 'agents_revoked_v1';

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

  /// Verified revocations: `agentId -> (principalId, revokedAt)`.
  final Map<String, ({String principalId, int at})> _revocations = {};

  /// In-memory per-agent send timestamps for anti-loop rate limiting.
  final Map<String, List<int>> _sendWindow = {};

  List<LocalAgentRecord> get all => List.unmodifiable(_records);
  List<LocalAgentRecord> get active {
    final ts = now().millisecondsSinceEpoch;
    return [for (final r in _records) if (r.activeAt(now: ts)) r];
  }

  /// Loads persisted agent records and revocations from [app].
  void start(AppState app) {
    _app = app;
    _records.clear();
    _revocations.clear();
    _load();
    notifyListeners();
  }

  void _load() {
    final app = _app;
    if (app == null) return;
    final raw = app.choice(_recordsPref, '');
    if (raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            final rec = LocalAgentRecord.fromJson(item);
            if (rec != null) _records.add(rec);
          }
        }
      } catch (_) {}
    }
    final rawRev = app.choice(_revokedPref, '');
    if (rawRev.isNotEmpty) {
      try {
        final map = jsonDecode(rawRev);
        if (map is Map) {
          for (final e in map.entries) {
            if (e.value is Map) {
              final m = e.value as Map;
              if (m['p'] is String && m['at'] is int) {
                _revocations['${e.key}'] = (principalId: m['p'] as String, at: m['at'] as int);
              }
            }
          }
        }
      } catch (_) {}
    }
  }

  void _save() {
    final app = _app;
    if (app == null) return;
    app.set(_recordsPref, jsonEncode([for (final r in _records) r.toJson()]));
    app.set(
      _revokedPref,
      jsonEncode({
        for (final e in _revocations.entries) e.key: {'p': e.value.principalId, 'at': e.value.at},
      }),
    );
  }

  String _keyName(String agentId) => 'agent_key_$agentId';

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
      if (_sameToken(r.token, token) && r.activeAt(now: ts)) {
        matched = r;
      }
    }
    return matched;
  }

  LocalAgentRecord? byId(String agentId) => _records.where((r) => r.id == agentId).firstOrNull;

  /// Whether [agentId] has been revoked by [principalId] (or locally revoked).
  bool isRevoked(String agentId, {String? principalId}) {
    final local = byId(agentId);
    if (local != null && local.revoked) return true;
    final rev = _revocations[agentId];
    if (rev == null) return false;
    return principalId == null || rev.principalId == principalId;
  }

  /// Records a verified remote [AgentRevocation] heard in a space room.
  bool hearRevocation(AgentRevocation revocation) {
    if (!revocation.verify()) return false;
    final prev = _revocations[revocation.agentId];
    if (prev != null && prev.principalId == revocation.principalId && prev.at >= revocation.at) return false;
    _revocations[revocation.agentId] = (principalId: revocation.principalId, at: revocation.at);
    // Also reflect revocation if this device holds a copy of that record.
    final idx = _records.indexWhere((r) => r.id == revocation.agentId && r.delegation.principalId == revocation.principalId);
    if (idx >= 0 && !_records[idx].revoked) {
      _records[idx] = _records[idx].copyWith(revoked: true, revokedAt: revocation.at);
      unawaited(speaker.stopAgent(revocation.agentId));
    }
    _save();
    notifyListeners();
    return true;
  }

  /// Creates a new delegated agent with a fresh key pair, signed delegation
  /// certificate, and scoped bearer token.
  Future<LocalAgentRecord> create({
    required String name,
    String kind = 'custom',
    String hue = 'purple',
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
      circles: circlesScope,
      spaces: spacesScope,
      issuedAt: ts,
      expiresAt: expiresAt,
    );
    await _secrets.write(_keyName(delegation.agentId), NetCrypto.hex(keys.scalar));
    final token = 'agt_${NetCrypto.hex(NetCrypto.randomBytes(24))}';
    final record = LocalAgentRecord(delegation: delegation, token: token, createdAt: ts);
    _records.insert(0, record);
    _save();
    notifyListeners();
    return record;
  }

  /// Revokes a locally managed agent, stops its relay connection, deletes its
  /// private key from secure storage, and broadcasts a signed revocation to
  /// currently open rooms where it may have participated.
  Future<bool> revoke(String agentId, {NetSigner? signer}) async {
    final idx = _records.indexWhere((r) => r.id == agentId);
    if (idx < 0) return false;
    final rec = _records[idx];
    final ts = now().millisecondsSinceEpoch;
    if (!rec.revoked) {
      _records[idx] = rec.copyWith(revoked: true, revokedAt: ts);
    }
    _revocations[agentId] = (principalId: rec.delegation.principalId, at: ts);
    _save();
    notifyListeners();
    await speaker.stopAgent(agentId);
    try {
      await _secrets.write(_keyName(agentId), '');
    } catch (_) {}
    final activeSigner = signer ?? circles.signer;
    if (activeSigner != null && activeSigner.id == rec.delegation.principalId) {
      final notice = await AgentRevocation.sign(signer: activeSigner, agentId: agentId, at: ts);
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

  /// Removes a revoked agent entry from the local list.
  bool removeRecord(String agentId) {
    final idx = _records.indexWhere((r) => r.id == agentId);
    if (idx < 0 || !_records[idx].revoked) return false;
    _records.removeAt(idx);
    _save();
    notifyListeners();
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

  /// Every Circle space this [agent] is permitted to see and write to.
  ///
  /// Strictly excludes:
  /// - `SpaceAgentMode.human` spaces (agents never read or write human-only spaces)
  /// - read-only announcement spaces
  /// - spaces outside the delegation's circle/space scope
  /// - spaces where the principal lacks `CirclePerm.write` or `CirclePerm.delegate`
  List<({Circle circle, CircleSpace space})> accessibleSpaces(LocalAgentRecord agent) {
    final ts = now().millisecondsSinceEpoch;
    if (!agent.activeAt(now: ts) || isRevoked(agent.id, principalId: agent.delegation.principalId)) return const [];
    if (!agent.delegation.verify(at: ts)) return const [];
    final principal = agent.delegation.principalId;
    final out = <({Circle circle, CircleSpace space})>[];
    for (final c in circles.all) {
      if (circles.isOut(c, principal) || circles.isOut(c, agent.id)) continue;
      for (final s in c.spaces) {
        if (!s.agentMode.allowsAgents) continue;
        if (readOnlyOf(s) || s.isBlend) continue;
        if (!agent.delegation.covers(circleSeed: c.seed, spaceSeed: s.seed)) continue;
        final perms = c.manifest.permsIn(principal, s.seed);
        if (!perms.contains(CirclePerm.write) || !perms.contains(CirclePerm.delegate)) continue;
        out.add((circle: c, space: s));
      }
    }
    return out;
  }

  ({Circle circle, CircleSpace space})? resolveSpace(LocalAgentRecord agent, {required String spaceSeed, String? circleSeed}) {
    for (final entry in accessibleSpaces(agent)) {
      if (entry.space.seed == spaceSeed && (circleSeed == null || circleSeed.isEmpty || entry.circle.seed == circleSeed)) {
        return entry;
      }
    }
    return null;
  }

  /// Reads recent messages from an authorized space (never human-only spaces).
  List<HangoutMessage>? readMessages(LocalAgentRecord agent, {required String spaceSeed, String? circleSeed, int limit = 50, int? after, String? thread}) {
    final target = resolveSpace(agent, spaceSeed: spaceSeed, circleSeed: circleSeed);
    if (target == null) return null;
    final room = _roomFor(target.circle.channelOf(target.space));
    if (room == null) return const [];
    final filtered = [
      for (final m in room.messages)
        if ((after == null || m.at > after) && (thread == null || m.thread == thread || m.id == thread)) m,
    ];
    final cap = limit.clamp(1, 200);
    return filtered.length > cap ? filtered.sublist(filtered.length - cap) : filtered;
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
  /// and signed [AgentAttribution].
  Future<({HangoutMessage? message, String? error})> sendAsAgent(
    LocalAgentRecord agent, {
    required String spaceSeed,
    String? circleSeed,
    required String text,
    String? replyTo,
    String? thread,
    List<MessageCard> cards = const [],
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && cards.isEmpty) {
      return (message: null, error: 'Message text or cards are required.');
    }
    final target = resolveSpace(agent, spaceSeed: spaceSeed, circleSeed: circleSeed);
    if (target == null) {
      return (message: null, error: 'This agent is not authorized to access that space (it may be human-only, read-only, or outside delegation scope).');
    }
    if (!_checkRateLimit(agent.id)) {
      return (message: null, error: 'Rate limit exceeded ($maxMessagesPerMinute messages per minute per agent).');
    }
    final keys = await keysFor(agent.id);
    if (keys == null) {
      return (message: null, error: 'Agent private key is missing on this device.');
    }
    final channel = target.circle.channelOf(target.space);
    final principalDisplay = Me.instance.shownName.trim().isNotEmpty ? Me.instance.shownName.trim() : agent.delegation.principalName;
    final attribution = AgentAttribution(delegation: agent.delegation, principalDisplay: principalDisplay);
    final fallbackName = AgentAttribution.fallbackDisplayName(attribution.agentName, attribution.principalName);

    final room = await speaker.roomFor(channel, keys: keys, displayName: fallbackName);
    if (room == null) {
      return (message: null, error: 'Could not connect agent "${agent.name}" to the space on the relay.');
    }

    SpaceReply? reply;
    if (replyTo != null && replyTo.isNotEmpty) {
      final localRoom = _roomFor(channel);
      final orig = localRoom?.messages.where((m) => m.id == replyTo).firstOrNull ?? room.messages.where((m) => m.id == replyTo).firstOrNull;
      if (orig != null) {
        reply = SpaceReply(id: orig.id, from: orig.from, name: orig.name, text: orig.text.length > 140 ? orig.text.substring(0, 140) : orig.text);
      }
    }

    final ok = room.sendWith(
      text: trimmed,
      byName: fallbackName,
      reply: reply,
      thread: thread,
      agent: attribution,
      cards: cards,
    );
    if (!ok) {
      return (message: null, error: 'Space refused the agent message.');
    }
    final sent = room.messages.lastOrNull;
    final idx = _records.indexWhere((r) => r.id == agent.id);
    if (idx >= 0) {
      _records[idx] = _records[idx].copyWith(lastUsedAt: now().millisecondsSinceEpoch);
      _save();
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
