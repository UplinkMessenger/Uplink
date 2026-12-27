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

import 'package:uplink_core/uplink_core.dart' as core;
import '../app_core.dart';
import '../app_state.dart';
import '../circles/circles.dart';
import '../me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/stores.dart' show FsStore, MemoryFsStore;
import '../net/hub_carrier.dart' show KeysSigner, NetSigner;
import '../sms.dart';
import '../voice/channels.dart' show Voice;
import '../voice/hangout.dart';
import '../voice/voice.dart';
import 'agent.dart';
import 'agent_voice.dart';

export 'agent.dart';
export 'agent_voice.dart';

/// A locally created delegated agent managed on this device.
@immutable
class LocalAgentRecord {
  const LocalAgentRecord({required this.delegation, required this.token, required this.createdAt, this.revoked = false, this.revokedAt, this.lastUsedAt});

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

mixin AgentsHost implements core.Host {
  AgentsManager? agentsManager;
  @override
  void agentForget(String agent) => agentsManager?._forget(agent);
  @override
  void agentTell(String notice) => agentsManager?._tell(AgentRevocation.fromJson(jsonDecode(notice))!);
}

/// Manages this device's delegated agents, remote revocations heard in rooms,
/// and the capability-restricted gateway for `agent.*` API calls.
class AgentsManager extends ChangeNotifier {
  AgentsManager._({
    bool test = false,
    FsStore? secrets,
    AgentSpeaker? speaker,
    Circles? circles,
    HangoutRoom? Function(VoiceChannel channel)? roomLookup,
    DateTime Function()? now,
  }) : _test = test,
       _secrets = secrets ?? _AgentSecrets(),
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
  }) => AgentsManager._(
    test: true,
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

  final bool _test;
  AppCore? _device;
  core.Core get _core => (_device ?? _open(null)).running;
  final _tokens = <String, String>{};
  final _forgetting = <String, Future<void>>{};
  late Future<void> _ready;
  core.AgentBook? _last;
  StreamSubscription<core.AgentBook>? _watch;
  core.CorePart? _part;
  final List<LocalAgentRecord> _records = [];

  /// Verified signed revocations keyed by `(principalId, agentId)` pair.
  final Map<String, AgentRevocation> _revocations = {};

  List<LocalAgentRecord> get all => List.unmodifiable(_records);
  List<LocalAgentRecord> get active {
    final ts = now().millisecondsSinceEpoch;
    return [
      for (final r in _records)
        if (r.activeAt(now: ts)) r,
    ];
  }

  /// All verified signed revocations known to this device (for sync replay).
  List<AgentRevocation> get revocations => List.unmodifiable(_revocations.values);

  AppCore _open(AppState? app) {
    final device = _device = _test || app == null ? AppCore(now: () => now()) : AppCore.beforeStart(app);
    device.agentsManager = this;
    device.running.add(
      _part = core.CorePart(
        kept: {
          for (final key in [_recordsPref, _revokedPref]) key: app?.choice(key, '') ?? '',
        },
        keep: (name, value) {
          if (app == null) return;
          // A message changes only last use. The Agents page listens to that itself.
          if (name == _recordsPref) {
            final list = jsonDecode(value) as List;
            if (list.length == _records.length &&
                list.indexed.every((row) {
                  final (index, agent) = row;
                  return agent['del']['aid'] == _records[index].id && (agent['rev'] == true) == _records[index].revoked;
                })) {
              app.keep(name, value);
              return;
            }
          }
          app.set(name, value);
        },
        begin: (_) => _ready = _restore(device),
      ),
    );
    _watch = device.running.agentBook().listen(_show);
    return device;
  }

  Future<void> start(AppState app) async {
    final old = _device;
    if (old != null) {
      old.running.remove(_part!);
      await _watch?.cancel();
      if (old.agentsManager == this) old.agentsManager = null;
      _records.clear();
      _revocations.clear();
      _last = null;
    }
    _open(app);
    await _ready;
    await _core.settled;
  }

  Future<void> _restore(AppCore device) async {
    _tokens.clear();
    final missing = await device.running.agentsBegin();
    for (final agent in missing) {
      String? token;
      try {
        token = (await _secrets.read(_tokenName(agent)))?.trim();
      } catch (_) {}
      if (!identical(device, _device)) return;
      if (token == null || token.isEmpty) continue;
      _tokens[agent] = token;
      await device.running.agentToken(agent, token);
    }
    if (_last case final book?) _show(book);
  }

  void _show(core.AgentBook book) {
    _last = book;
    _records.clear();
    _revocations.clear();
    for (final text in book.agents) {
      final j = jsonDecode(text);
      final token = j['rev'] == true ? '' : _tokens[j['del']['aid']] ?? '';
      final agent = LocalAgentRecord.fromMetadataJson(j, token: token);
      if (agent != null) _records.add(agent);
    }
    for (final text in book.revoked) {
      final notice = AgentRevocation.fromJson(jsonDecode(text))!;
      _revocations[notice.pairKey] = notice;
    }
    notifyListeners();
  }

  String _keyName(String agentId) => 'agent_key_$agentId';
  String _tokenName(String agentId) => 'agent_tok_$agentId';

  Future<LocalAgentRecord?> byToken(String token) async {
    final id = await _core.agentByToken(token);
    return id == null ? null : byId(id);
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

  Future<bool> hearRevocation(AgentRevocation notice) => _core.agentHear(jsonEncode(notice.toJson()), false);

  Future<List<AgentRevocation>> told() async {
    if (_device == null) return const [];
    return [for (final text in await _core.agentTold()) AgentRevocation.fromJson(jsonDecode(text))!];
  }

  void _forget(String id) {
    _tokens.remove(id);
    _forgetting[id] = _cleanupSecrets(id).whenComplete(() {
      _forgetting.remove(id);
    });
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
    final running = _core;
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
    await _ready;
    if (running != _core) throw StateError('The account changed.');
    final token = core.agentNewToken();
    try {
      await _secrets.write(_keyName(delegation.agentId), NetCrypto.hex(keys.scalar));
      await _secrets.write(_tokenName(delegation.agentId), token);
      _tokens[delegation.agentId] = token;
      if (running != _core || !await running.agentAdd(jsonEncode(delegation.toJson()), token)) {
        throw StateError('Could not keep the agent.');
      }
      return byId(delegation.agentId)!;
    } catch (_) {
      _tokens.remove(delegation.agentId);
      await _cleanupSecrets(delegation.agentId);
      rethrow;
    }
  }

  Future<bool> revoke(String agentId, {NetSigner? signer}) async {
    final rec = byId(agentId);
    if (rec == null) return false;
    final running = _core;
    final at = await running.agentRevoke(agentId);
    if (at == null) return false;
    await _forgetting[agentId];
    final activeSigner = signer ?? circles.signer;
    if (activeSigner != null && activeSigner.id == rec.delegation.principalId) {
      final notice = await AgentRevocation.sign(signer: activeSigner, agentId: agentId, at: at);
      if (running == _core) await running.agentHear(jsonEncode(notice.toJson()), true);
    }
    return true;
  }

  void _tell(AgentRevocation notice) {
    for (final c in circles.all) {
      for (final s in c.spaces) {
        if (!s.agentMode.allowsAgents) continue;
        final room = _roomFor(c.channelOf(s));
        if (room != null && room.opened) room.sendAgentRevocation(notice);
      }
    }
  }

  Future<bool> removeRecord(String agentId) async {
    final removed = await _core.agentRemove(agentId);
    await _forgetting[agentId];
    return removed;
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
    final principal = agent.delegation.principalId, all = circles.all;
    final allowed = core.agentSpaces(
      text: jsonEncode(agent.delegation.toJson()),
      now: ts,
      circles: [for (final c in all) (seed: c.seed, record: c.manifest.said, out: circles.isOut(c, principal) || circles.isOut(c, agent.id))],
    );
    return [
      for (final (index, ids) in allowed.indexed)
        for (final space in all[index].spaces)
          if (ids.contains(space.seed)) (circle: all[index], space: space),
    ];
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
    final messages = room.messages;
    final ids = core
        .agentRead(
          messages: [for (final m in messages) (id: m.id, by: m.from, at: m.at, thread: m.thread)],
          most: limit,
          after: after,
          afterId: afterId ?? '',
          ahead: lookAhead,
          thread: thread,
          but: excludeSelf ? agent.id : null,
        )
        .toSet();
    return messages.where((it) => ids.contains(it.id)).toList();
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
    List<Object?> cards = const [],
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && cards.isEmpty) {
      return (message: null, error: 'Message text or cards are required.');
    }
    final initial = resolveSpace(agent, spaceId: spaceId, circleId: circleId);
    if (initial == null) {
      return (message: null, error: 'This agent is not authorized to access that space (it may be human-only, read-only, paid, or outside delegation scope).');
    }
    if (!await _core.agentMaySend(agent.id)) {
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
          await room.keepForCircle(orig.id);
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
        await room.keepForCircle(root.id);
      }
    }

    final msgId = NetCrypto.hex(NetCrypto.randomBytes(8));
    final msgAt = room.nextMessageTime();
    final boundAttribution = await AgentAttribution(
      delegation: currentRec.delegation,
    ).bind(signer: KeysSigner(keys), chatRoom: liveChannel.chatRoom, messageId: msgId, at: msgAt);

    final latest = byId(agent.id);
    if (latest == null || resolveSpace(latest, spaceId: spaceId, circleId: circleId) == null) {
      return (message: null, error: 'This agent is no longer authorized to access that space.');
    }
    final ok = await room.sendWith(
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
    await _core.agentSent(agent.id);
    return (message: sent, error: null);
  }
}

class _AgentSecrets implements FsStore {
  @override
  Future<String?> read(String name) => Sms.instance.secretRead(name);

  @override
  Future<void> write(String name, String value) => Sms.instance.secretKeep(name, value);
}
