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
  LocalAgentRecord._(core.AgentRecord row, Map<String, String> tokens)
      : delegation = AgentDelegation.fromPaper(row.paper),
        token = tokens[row.credential] ?? '',
        createdAt = row.created,
        revoked = row.revoked,
        revokedAt = row.revokedAt,
        lastUsedAt = row.used,
        _metadata = row.metadata;

  final String _metadata;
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

  bool activeAt({int? now}) => core.agentActive(
    revoked: revoked, token: token.isNotEmpty, ends: delegation.expiresAt, now: now ?? DateTime.now().millisecondsSinceEpoch,
  );

  /// Serializes non-secret metadata only (bearer tokens stay in [FsStore]).
  Map<String, Object?> toMetadataJson() => jsonDecode(_metadata) as Map<String, Object?>;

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

  /// Anti-loop safeguard: maximum messages a single delegated agent may send
  /// within one minute through the gateway.
  static int get maxMessagesPerMinute => core.agentLimit();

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
  final _recordsById = <String, LocalAgentRecord>{};

  /// Verified signed revocations keyed by `(principalId, agentId)` pair.
  final Map<String, AgentRevocation> _revocations = {};

  List<LocalAgentRecord> get all => List.unmodifiable(_records);
  List<LocalAgentRecord> get active {
    final indices = core.agentAvailable([
      for (final r in _records) (revoked: r.revoked, token: r.token.isNotEmpty, ends: r.delegation.expiresAt),
    ], now().millisecondsSinceEpoch);
    return [for (final i in indices) _records[i]];
  }

  /// All verified signed revocations known to this device (for sync replay).
  List<AgentRevocation> get revocations => List.unmodifiable(_revocations.values);

  AppCore _open(AppState? app) {
    final device = _device = _test || app == null ? AppCore(now: () => now()) : AppCore.beforeStart(app);
    device.agentsManager = this;
    device.running.add(
      _part = core.CorePart(
        kept: {
          for (final key in core.agentPreferences()) key: app?.choice(key, '') ?? '',
        },
        keep: (name, value) {
          if (app == null) return;
          // A message changes only last use. The Agents page listens to that itself.
          if (core.agentUsageOnly(name: name, text: value, shown: [for (final r in _records) (id: r.id, revoked: r.revoked)])) {
            app.keep(name, value);
            return;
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
      _recordsById.clear();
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
        token = core.agentLoadedToken(await _secrets.read(_tokenName(agent)));
      } catch (_) {}
      if (!identical(device, _device)) return;
      if (token == null) continue;
      _tokens[agent] = token;
      await device.running.agentToken(agent, token);
    }
    if (_last case final book?) _show(book);
  }

  void _show(core.AgentBook book) {
    _last = book;
    _records.clear();
    _revocations.clear();
    _recordsById.clear();
    for (final row in book.agents) {
      final record = LocalAgentRecord._(row, _tokens);
      _records.add(record);
      _recordsById.putIfAbsent(row.id, () => record);
    }
    for (final text in book.revoked) {
      final notice = AgentRevocation.fromJson(jsonDecode(text))!;
      _revocations[notice.pairKey] = notice;
    }
    notifyListeners();
  }

  String _keyName(String agentId) => core.agentSecrets(agentId).key;
  String _tokenName(String agentId) => core.agentSecrets(agentId).token;

  Future<LocalAgentRecord?> byToken(String token) async {
    final id = await _core.agentByToken(token);
    return id == null ? null : byId(id);
  }

  LocalAgentRecord? byId(String agentId) => _recordsById[agentId];

  /// Whether `(principalId, agentId)` has been revoked (at or before [at] when given).
  ///
  /// When [at] is null, checks whether the pair is currently revoked.
  /// When [at] is provided (historical check), returns true only if revoked at or
  /// before [at] (or locally revoked for live checks).
  bool isRevoked(String agentId, {required String principalId, int? at}) {
    final r = byId(agentId);
    return core.agentIsRevoked(
      person: principalId, owner: r?.delegation.principalId, revoked: r?.revoked ?? false, when: r?.revokedAt,
      heard: _revocations[AgentRevocation.keyOf(principalId, agentId)]?.at, at: at,
    );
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
    // Every device action is independent. A failed disconnect or write must not skip the remaining cleanup.
    try {
      await speaker.stopAgent(agentId);
    } finally {
      for (final slot in core.agentStorage(agentId)) {
        try {
          await _secrets.write(slot.name, '');
        } catch (_) {}
      }
    }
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
    final ts = now().millisecondsSinceEpoch;
    final options = core.agentOptions(name: principalName, shown: Me.instance.shownName, username: Me.instance.username, now: ts, micros: ttl?.inMicroseconds);
    if (options == null) throw ArgumentError('Delegation TTL must be positive.');
    final running = _core;
    final keys = NetKeys.generate();
    final delegation = await AgentDelegation.issue(
      signer: activeSigner,
      agentPublicKey: keys.public,
      agentName: name,
      principalName: options.person,
      kind: kind,
      hue: hue,
      allCircles: allCircles,
      circles: circlesScope,
      spaces: spacesScope,
      issuedAt: ts,
      expiresAt: options.ends,
    );
    await _ready;
    if (running != _core) throw StateError('The account changed.');
    final token = core.agentNewToken();
    try {
      for (final slot in core.agentStorage(delegation.agentId)) {
        await _secrets.write(slot.name, slot.token ? token : NetCrypto.hex(keys.scalar));
      }
      _tokens[delegation.agentId] = token;
      if (running != _core || !await running.agentAdd(delegation.paper, token)) {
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
    if (core.agentMayRevoke(activeSigner?.id, rec.delegation.principalId)) {
      final notice = await AgentRevocation.sign(signer: activeSigner!, agentId: agentId, at: at);
      if (running == _core) await running.agentHear(jsonEncode(notice.toJson()), true);
    }
    return true;
  }

  void _tell(AgentRevocation notice) {
    for (final c in circles.all) {
      for (final s in c.spaces) {
        if (!s.agentMode.allowsAgents) continue;
        final room = _roomFor(c.channelOf(s));
        if (core.agentNotifyRoom(s.agentMode.wire, room?.opened ?? false)) room!.sendAgentRevocation(notice);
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
    final key = core.agentPrivateKey(kept);
    return key == null ? null : NetKeys.fromScalar(key);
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
    final principal = agent.delegation.principalId, all = circles.all;
    final allowed = core.agentSpaces(
      text: agent.delegation.paper,
      now: ts,
      active: agent.activeAt(now: ts),
      revoked: isRevoked(agent.id, principalId: principal),
      circles: [
        for (final c in all)
          (seed: c.seed, record: c.manifest.said, personOut: circles.isOut(c, principal), agentOut: circles.isOut(c, agent.id), spaces: [for (final s in c.spaces) s.seed]),
      ],
    );
    return [for (final p in allowed) (circle: all[p.circle], space: all[p.circle].spaces[p.space])];
  }

  /// Resolves an opaque 32-hex `spaceId` (and optional opaque 32-hex `circleId`)
  /// against [accessibleSpaces]. Never accepts raw seeds from agents.
  ({Circle circle, CircleSpace space})? resolveSpace(LocalAgentRecord agent, {required String spaceId, String? circleId}) {
    final all = accessibleSpaces(agent);
    final found = core.agentTarget(space: spaceId, circle: circleId, allowed: [
      for (final e in all) (space: AgentDelegation.spaceHandle(e.space.seed), circle: AgentDelegation.circleHandle(e.circle.seed)),
    ]);
    return found == null ? null : all[found];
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
    final shown = core.agentRead(
      [for (final m in messages) (id: m.id, by: m.from, at: m.at, thread: m.thread)],
      (most: limit, after: after, afterId: afterId, ahead: lookAhead, thread: thread, excludeSelf: excludeSelf, agent: agent.id),
    );
    return [for (final i in shown) messages[i]];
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
    bool Function()? stillAllowed,
  }) async {
    String? trimmed;
    NetKeys? keys;
    HangoutRoom? room;
    LocalAgentRecord? current;
    VoiceChannel? channel;
    late String fallbackName, msgId;
    late int msgAt;
    late core.AgentDraft plan;
    late AgentAttribution bound;
    SpaceReply? reply;
    core.AgentPostFault? fault;
    VoiceChannel? lookup(LocalAgentRecord? record) {
      if (record == null || stillAllowed?.call() == false) return null;
      final target = resolveSpace(record, spaceId: spaceId, circleId: circleId);
      return target?.circle.channelOf(target.space);
    }

    HangoutMessage? message(HangoutRoom? source, String? id) => source?.messages.where((m) => m.id == id).firstOrNull;
    var ok = true;
    core.AgentSend? step;
    while (true) {
      step = core.agentSendStep(after: step, ok: ok, fault: fault);
      switch (step) {
        case core.AgentSend.prepare:
          trimmed = core.agentMessage(text, cards.isNotEmpty);
          ok = trimmed != null;
        case core.AgentSend.resolve:
          channel = lookup(agent);
          ok = channel != null;
        case core.AgentSend.checkRate:
          ok = await _core.agentMaySend(agent.id);
        case core.AgentSend.readKey:
          keys = await keysFor(agent.id);
          ok = keys != null;
        case core.AgentSend.connect:
          fallbackName = AgentAttribution.fallbackDisplayName(agent.delegation.agentName, agent.delegation.principalName);
          room = await speaker.roomFor(channel!, keys: keys!, displayName: fallbackName);
          ok = room != null;
        case core.AgentSend.recheck:
          current = byId(agent.id);
          channel = lookup(current);
          ok = channel != null;
        case core.AgentSend.visibility:
          final local = _roomFor(channel!);
          core.AgentQuote? source(HangoutMessage? m) =>
              m == null ? null : (id: m.id, text: m.text, by: m.from, name: m.name, inside: local?.circleOnly(m) ?? false);
          final root = message(local, thread);
          plan = core.agentDraft(
            open: channel.webOpen, local: local != null, reply: replyTo, thread: thread,
            here: source(message(local, replyTo)), there: source(message(room, replyTo)),
            root: root == null ? null : (id: root.id, text: root.text, inside: local?.circleOnly(root) ?? false),
          );
          fault = plan.fault;
        case core.AgentSend.bind:
          for (final id in plan.keep) {
            await room!.keepForCircle(id);
          }
          if (plan.reply case final quote?) {
            reply = SpaceReply(id: quote.id, from: quote.by, name: quote.name, text: quote.text);
          }
          msgId = core.agentMessageId();
          msgAt = room!.nextMessageTime();
          bound = await AgentAttribution(delegation: current!.delegation)
              .bind(signer: KeysSigner(keys!), chatRoom: channel!.chatRoom, messageId: msgId, at: msgAt);
        case core.AgentSend.checkAgain:
          ok = lookup(byId(agent.id)) != null;
        case core.AgentSend.deliver:
          ok = await room!.sendWith(id: msgId, at: msgAt, text: trimmed!, byName: fallbackName, reply: reply, thread: thread, agent: bound, cards: cards);
        case core.AgentSend.record:
          final sent = message(room, msgId);
          await _core.agentSent(agent.id);
          return (message: sent, error: null);
        case core.AgentSend.empty:
          return (message: null, error: 'Message text or cards are required.');
        case core.AgentSend.denied:
          return (message: null, error: 'This agent is not authorized to access that space (it may be human-only, read-only, paid, or outside delegation scope).');
        case core.AgentSend.limited:
          return (message: null, error: 'Rate limit exceeded ($maxMessagesPerMinute messages per minute per agent).');
        case core.AgentSend.noKey:
          return (message: null, error: 'Agent private key is missing on this device.');
        case core.AgentSend.noRoom:
          return (message: null, error: 'Could not connect agent "${agent.name}" to the space on the relay.');
        case core.AgentSend.lostAccess:
          return (message: null, error: 'This agent is no longer authorized to access that space.');
        case core.AgentSend.noReply:
          return (message: null, error: 'Cannot reply in a web-open space when the original message visibility is unknown.');
        case core.AgentSend.noThread:
          return (message: null, error: 'Cannot post to a thread in a web-open space when thread visibility is unknown.');
        case core.AgentSend.refused:
          return (message: null, error: 'Space refused the agent message.');
      }
    }
  }
}

class _AgentSecrets implements FsStore {
  @override
  Future<String?> read(String name) => Sms.instance.secretRead(name);

  @override
  Future<void> write(String name, String value) => Sms.instance.secretKeep(name, value);
}
