import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../automod/automod.dart';
import '../automod/automod_signed.dart';
import '../l10n/words.dart';
import '../net/hub_carrier.dart';
import 'hangout.dart' show HangoutMessage, HeldMessage, SpaceReply, automodTextOf;
import 'roles.dart';

/// Outcome of recording a moderator approval in [SpaceModeration].
typedef ApprovalTakeResult = ({bool releaseHeld, bool ownCleared});

/// Owns a space's automod rules lifecycle, held-message review queue, signed approvals, message fitting,
/// and moderator session mutes.
///
/// Keeps persistence format (`r` rules, `h` held queue, `a` approvals) and bounded capacities encapsulated
/// while letting [HangoutRoom] coordinate network broadcast, chat admission, and selective listener notifications.
class SpaceModeration {
  SpaceModeration({
    required this.room,
    required String? Function(String part) readPart,
    required void Function(String part, String words) writePart,
  })  : _readPart = readPart,
        _writePart = writePart;

  final String room;
  final String? Function(String part) _readPart;
  final void Function(String part, String words) _writePart;

  /// Storage bounds: max messages with kept approvals, max signers per message/waiting rules, batch size, and held cap.
  static const approvalsKept = 2000;
  static const signersMost = 8;
  static const approvalsAtOnce = 100;
  static const heldKept = 500;

  /// The space's own signed automod rules; null when using defaults.
  SpaceAutomod? _automod;
  SpaceAutomod? get ownAutomod => _automod;

  /// Rules demoted when their signer lost management permissions: preserved for version continuity and possible re-trust.
  SpaceAutomod? _automodGone;

  /// Rules heard from signers not yet trusted by the current roster (bounded per signer to [signersMost]).
  final Map<String, SpaceAutomod> _waitingAutomod = {};

  /// Last ruleset evaluated against [_held], to skip redundant re-evaluation when unchanged.
  AutomodRules? _rulesSeen;

  /// Messages held or blocked by automod, by message id.
  final Map<String, HeldMessage> _held = {};

  /// This device's own messages held as they were sent, shown marked locally until approved.
  final Set<String> heldOwn = {};

  /// Signed moderator approvals, by message id then signer id.
  final Map<String, Map<String, AutomodApproval>> _approvals = {};

  /// Moderators' session mutes held locally while in the hangout.
  final Set<String> heldMutes = {};

  /// Active rules in force: circle-level rules if provided, else the space's signed rules, else defaults.
  AutomodRules rules(AutomodRules? circleRules) => circleRules ?? _automod?.rules ?? AutomodRules.defaults;

  bool get hasHeld => _held.isNotEmpty;
  bool get hasApprovals => _approvals.isNotEmpty;
  bool isHeld(String id) => _held.containsKey(id);
  HangoutMessage? heldMessage(String id) => _held[id]?.message;
  Iterable<HeldMessage> get heldValues => _held.values;

  /// Held messages sorted oldest first by `(at, id)`.
  List<HeldMessage> get heldMessages => [..._held.values]
    ..sort((a, b) => a.message.at != b.message.at ? a.message.at.compareTo(b.message.at) : a.message.id.compareTo(b.message.id));

  /// The stand-in for an unfit display name, localized: "Member" + first 4 runes of [id].
  static String standInName(String id) => 'Member {id}'.tf({'id': String.fromCharCodes(id.runes.take(4))});

  /// Loads persisted rules (`r`), approvals (`a`), and held messages (`h`).
  void load({
    required Roster roster,
    required Set<String> existingMessageIds,
    required AutomodRules? circleRules,
    required AutomodVerdict? Function(HangoutMessage m) verdictOf,
  }) {
    try {
      final r = _readPart('r');
      if (r != null && r.isNotEmpty) {
        final a = SpaceAutomod.fromJson(jsonDecode(r));
        if (a != null && a.signedIn(room, roster)) {
          roster.canManage(a.by) ? _automod = a : _automodGone = a;
        }
      }
      final a = _readPart('a');
      if (a != null && a.isNotEmpty) {
        for (final j in jsonDecode(a) as List) {
          final x = AutomodApproval.fromJson(j);
          if (x != null && x.signedIn(room)) (_approvals[x.id] ??= {})[x.by] = x;
        }
      }
      final h = _readPart('h');
      if (h != null && h.isNotEmpty) {
        for (final j in jsonDecode(h) as List) {
          if (j is! Map || j['f'] is! String) continue;
          final m = HangoutMessage.fromJson(j.cast<String, dynamic>(), j['f'] as String);
          if (m == null || existingMessageIds.contains(m.id)) continue;
          final v = verdictOf(m);
          if (v != null) _held[m.id] = HeldMessage(m, v);
        }
      }
    } catch (_) {}
    _rulesSeen = rules(circleRules);
  }

  /// Signs and adopts the next [SpaceAutomod] version for [nextRules]; returns null if signing or trust check fails.
  Future<SpaceAutomod?> publishRules(
    AutomodRules nextRules, {
    required Roster roster,
    required String me,
    required NetSigner signer,
    int? nowMs,
  }) async {
    final next = await SpaceAutomod.next(
      room,
      nextRules,
      _automod ?? _automodGone,
      owner: roster.isOwner(me),
      now: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      by: me,
      publicKey: signer.publicKey,
      sign: signer.sign,
    );
    if (next == null || !next.trustedFor(room, roster)) return null;
    takeRules(next);
    return next;
  }

  /// Handles an incoming `automod` payload. Returns true if active rules changed (caller should re-evaluate held items).
  bool heardRules(Object? json, {required Roster roster}) {
    final a = SpaceAutomod.fromJson(json);
    if (a == null || !a.newerThan(_automod) || !a.signedIn(room, roster)) return false;
    if (roster.canManage(a.by)) {
      takeRules(a);
      return true;
    }
    _waitRules(a);
    return false;
  }

  /// Activates [a], clears obsolete waiting rules, and persists `'r'`.
  void takeRules(SpaceAutomod a) {
    _automod = a;
    _automodGone = null;
    _waitingAutomod.removeWhere((_, w) => !w.newerThan(a));
    _writePart('r', jsonEncode(a.toJson()));
  }

  void _waitRules(SpaceAutomod a) {
    final had = _waitingAutomod[a.by];
    if (!a.newerThan(had)) return;
    _waitingAutomod.remove(a.by);
    _waitingAutomod[a.by] = a;
    while (_waitingAutomod.length > signersMost) {
      _waitingAutomod.remove(_waitingAutomod.keys.first);
    }
  }

  /// Reconciles active/demoted/waiting automod rules against a new [roster] and invalidates [_rulesSeen] so held
  /// messages are re-checked (a roster change may also promote a held message's author to moderator).
  void reconcileRoster(Roster roster) {
    final am = _automod;
    if (am != null && !am.trustedFor(room, roster)) {
      _automod = null;
      _automodGone = am;
    }
    SpaceAutomod? best;
    for (final w in [..._waitingAutomod.values, ?_automodGone]) {
      if (w.newerThan(best) && w.trustedFor(room, roster)) best = w;
    }
    if (best != null && best.newerThan(_automod)) {
      final taken = best;
      _automod = taken;
      _automodGone = null;
      _waitingAutomod.removeWhere((_, w) => !w.newerThan(taken));
      _writePart('r', jsonEncode(taken.toJson()));
    }
    _rulesSeen = null;
  }

  /// Records [activeRules] if changed since last check; returns true when held messages must be re-evaluated.
  bool markRulesChanged(AutomodRules activeRules) {
    if (activeRules == _rulesSeen) return false;
    _rulesSeen = activeRules;
    return true;
  }

  /// Verdict for words authored by this device; null when exempt (moderator) or allowed.
  AutomodVerdict? ownVerdict(String words, {required bool isModerator, required AutomodRules activeRules}) {
    if (isModerator) return null;
    final v = automodCheck(words, activeRules);
    return v.action == AutomodAction.allow ? null : v;
  }

  /// Verdict for [m] under [activeRules]; null when [exempt], approved by an eligible moderator, or allowed.
  AutomodVerdict? verdictFor(
    HangoutMessage m, {
    required bool exempt,
    required AutomodRules activeRules,
    required bool Function(String by, HangoutMessage m) canApprove,
  }) {
    if (exempt) return null;
    if (isApproved(m, canApprove: canApprove)) return null;
    final v = automodCheck(automodTextOf(m), activeRules);
    return v.action == AutomodAction.allow ? null : v;
  }

  /// Whether a valid, eligible moderator approval covers [m]'s current edit version and text.
  bool isApproved(HangoutMessage m, {required bool Function(String by, HangoutMessage m) canApprove}) {
    final all = _approvals[m.id];
    if (all == null) return false;
    final text = automodTextOf(m);
    return all.values.any((a) => a.covers(m.edited ?? 0, text) && canApprove(a.by, m));
  }

  /// Display name for [id], replaced with [standInName] if unfit under [activeRules].
  String shownName(String id, String name, {required bool exempt, required AutomodRules activeRules}) {
    if (name.isEmpty || exempt) return name;
    return _fitName(name, activeRules) ? name : standInName(id);
  }

  /// Whether [name] may be shown under [rules]: read against the word list once, however much is said under it, until
  /// the rules change.
  bool _fitName(String name, AutomodRules rules) {
    if (!identical(rules, _fitUnder)) {
      if (rules != _fitUnder) _fit.clear();
      _fitUnder = rules;
    }
    if (_fit[name] case final fit?) return fit;
    assert(++nameChecks > 0);
    if (_fit.length >= namesKept) _fit.remove(_fit.keys.first);
    return _fit[name] = automodCheckName(name, rules).ok;
  }

  final Map<String, bool> _fit = {};
  AutomodRules? _fitUnder;

  /// The most names whose reading is kept.
  static const namesKept = 500;

  /// How many names were checked against the word list, for a test to count (test/perf_audit6_circles2_test.dart).
  @visibleForTesting
  static int nameChecks = 0;

  /// Sanitizes [m]'s display name, reply quote, and plugin note details when unfit under [activeRules].
  HangoutMessage fitMessage(
    HangoutMessage m, {
    required bool exempt,
    required AutomodRules activeRules,
    required HangoutMessage? Function(String id) findQuoted,
  }) {
    if (exempt) return m;
    bool unfit(String words) => words.isNotEmpty && automodCheck(words, activeRules).action != AutomodAction.allow;
    final name = shownName(m.from, m.name, exempt: false, activeRules: activeRules);
    var reply = m.reply, note = m.note;
    if (reply case final r?) {
      final quoted = findQuoted(r.id);
      final badName = r.name.isNotEmpty && r.name != quoted?.name && !_fitName(r.name, activeRules);
      final badWords = unfit(r.text) && (quoted == null || SpaceReply.of(quoted).text != r.text);
      if (badName || badWords) {
        reply = SpaceReply(id: r.id, from: r.from, name: badName ? standInName(r.from) : r.name, text: badWords ? '…' : r.text);
      }
    }
    if (note != null && unfit(note.details.values.join('\n'))) note = null;
    return name == m.name && identical(reply, m.reply) && identical(note, m.note) ? m : m.fit(name: name, reply: reply, note: note);
  }

  /// Adds or updates [m] in the held queue (evicting oldest past [heldKept]) and persists `'h'`.
  void hold(HangoutMessage m, AutomodVerdict v) {
    _held[m.id] = HeldMessage(m, v);
    while (_held.length > heldKept) {
      _held.remove(heldMessages.first.message.id);
    }
    _keepHeld();
  }

  /// Updates an already-held entry in place and persists `'h'`.
  void updateHeld(HangoutMessage m, AutomodVerdict v) {
    _held[m.id] = HeldMessage(m, v);
    _keepHeld();
  }

  /// Removes [id] from the held queue and persists `'h'`. Returns the removed [HeldMessage] or null.
  HeldMessage? removeHeld(String id) {
    final h = _held.remove(id);
    if (h != null) _keepHeld();
    return h;
  }

  /// Tracks [id] in [heldOwn] with [heldKept] bound.
  void markOwnHeld(String id) {
    heldOwn.add(id);
    while (heldOwn.length > heldKept) {
      heldOwn.remove(heldOwn.first);
    }
  }

  /// Records a signed moderator [approval] (validated against [existing] message when present), enforces per-message
  /// and global caps, persists `'a'`, and reports whether a held item should be released or [heldOwn] cleared.
  ApprovalTakeResult takeApproval(
    AutomodApproval approval, {
    required HangoutMessage? existing,
    required bool Function(String by, HangoutMessage m) canApprove,
    required AutomodVerdict? Function(HangoutMessage m) verdictOf,
  }) {
    if (existing != null && !canApprove(approval.by, existing)) return (releaseHeld: false, ownCleared: false);
    if (existing != null && approval.edited == (existing.edited ?? 0) && !approval.covers(approval.edited, automodTextOf(existing))) {
      return (releaseHeld: false, ownCleared: false);
    }
    final bySigner = _approvals.remove(approval.id) ?? {};
    _approvals[approval.id] = bySigner;
    final had = bySigner[approval.by];
    if (had != null && (had.edited > approval.edited || (had.edited == approval.edited && had.words == approval.words))) {
      return (releaseHeld: false, ownCleared: false);
    }
    bySigner.remove(approval.by);
    bySigner[approval.by] = approval;
    while (bySigner.length > signersMost) {
      bySigner.remove(bySigner.keys.first);
    }
    while (_approvals.length > approvalsKept) {
      _approvals.remove(_approvals.keys.first);
    }
    _keepApprovals();
    final h = _held[approval.id];
    final releaseHeld = h != null && verdictOf(h.message) == null;
    var ownCleared = false;
    if (existing != null && heldOwn.contains(approval.id) && isApproved(existing, canApprove: canApprove)) {
      heldOwn.remove(approval.id);
      ownCleared = true;
    }
    return (releaseHeld: releaseHeld, ownCleared: ownCleared);
  }

  /// Produces `amoks` sync batches (at most [approvalsAtOnce] per packet), optionally filtered to [onlyMessageIds].
  List<List<Map<String, Object>>> approvalSyncBatches({Set<String>? onlyMessageIds}) {
    if (_approvals.isEmpty) return const [];
    final all = [
      for (final m in _approvals.values)
        for (final a in m.values)
          if (onlyMessageIds == null || onlyMessageIds.contains(a.id)) a.toJson(),
    ];
    return [
      for (var i = 0; i < all.length; i += approvalsAtOnce) all.sublist(i, math.min(i + approvalsAtOnce, all.length)),
    ];
  }

  /// Updates a moderator session mute for [id].
  void setHeldMute(String id, bool on) => on ? heldMutes.add(id) : heldMutes.remove(id);

  /// Clears a session mute when [id] leaves the room.
  void clearHeldMute(String id) => heldMutes.remove(id);

  void _keepHeld() => _writePart('h', jsonEncode([for (final h in heldMessages) {...h.message.toJson(), 'f': h.message.from}]));
  void _keepApprovals() => _writePart('a', jsonEncode([for (final m in _approvals.values) for (final a in m.values) a.toJson()]));
}
