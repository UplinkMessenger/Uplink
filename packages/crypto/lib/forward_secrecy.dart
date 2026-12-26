import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;

import 'crypto.dart';
import 'save_timer.dart';

/// Forward secrecy for what goes between friends, and between an account's own devices (GMFB-26, from the Uplink gap
/// review: "Forward secrecy and key rotation for friends and circles"). docs/security/forward-secrecy.md is the whole
/// design; this keeps the keys, and the core seals and opens with them (native/core/src/crypto/packets.rs).
///
/// **Why it is needed.** Until now a packet to a friend was sealed with the pair's key (NetCrypto.netKey), which comes
/// from the two accounts' long-term keys alone, and a copy to the account's own devices with a key from the account's
/// words (Me.mineKey). Whoever later learns the words, or takes a device, and has kept the packets (the relay, or
/// anyone on the way) could open every one of them, back to the first.
///
/// **What is done instead.** Each device makes a key pair of its own (a "prekey") that is never written into the
/// account's backup and can't be worked out from the account's words. It makes a new one every [rotateEvery], and
/// deletes each one's private half [keepFor] after making it. It offers its newest to everyone it talks to, inside the
/// sealed envelopes it sends (Envelope.fs), so no server is needed and a relay that knows nothing of this carries it.
///
/// A packet to someone whose devices have offered a prekey is sealed under a fresh key pair made for that packet alone
/// and forgotten once it is sealed: for each of their devices, ECDH of the one-off key with that device's prekey,
/// through HKDF salted with the pair's key, wraps a random key the envelope is sealed with. So opening it needs a
/// prekey's private half (deleted after [keepFor]) or the one-off key's (never kept): the account's words and the
/// long-term key are not enough. The pair's key in the salt is what says who sent it, as before.
///
/// One account is the same identity on several devices, and the relay hands a packet for an id to every device of
/// it that is connected, or keeps it for whichever comes first. So a packet carries one wrapped key per device of the
/// account that has offered a prekey, and any of them can open it; a device's own copies to its siblings (GMFB-21)
/// are sealed the same way, to the siblings' prekeys.
///
/// How such a packet is laid out, and what each key in it is made of, is in native/core/src/crypto/packets.rs.
///
/// **Post-quantum** (docs/security/post-quantum.md). Each prekey has an ML-KEM-768 key pair beside it, made with it and
/// deleted with it. Where post-quantum is used with an account ([pqWith]: this device's choice, [wantsPq], or theirs, or
/// a sibling's) and every device sealed for has offered its ML-KEM key, each entry also carries an ML-KEM ciphertext to
/// that device, and its wrapping key comes from the ECDH secret and the ML-KEM secret together, so a packet recorded now
/// stays shut to someone who can break P-256 later. A build from before reads such a packet as one for no devices, and
/// drops it.
class ForwardSecrecy {
  ForwardSecrecy({required this.device, required FsStore secrets, required FsStore plain, DateTime Function()? now})
      : _secrets = secrets,
        _plain = plain,
        _now = now ?? DateTime.now {
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(device)) throw ArgumentError('a device is named by 32 hex digits');
  }

  /// This device's name among its identity's devices (HubCarrier.device): 32 hex digits.
  final String device;
  final FsStore _secrets;
  final FsStore _plain;
  final DateTime Function() _now;

  /// How often a device makes a new prekey: every 6 hours (a day until Matt, 2026-12-05, of "Keys heal after a device is
  /// broken into": "Yes, D8 next"), so someone who copied a device's secrets and then only keeps its packets can open
  /// what is sealed to it for 6 hours and a friend's next envelope at most, not a day. Over [keepFor] that is at most
  /// about 153 kept prekeys, some 240 bytes each with their ML-KEM seed (37 KB in the secret store). A new one is made
  /// only as a packet goes out ([due], Switchboard.send), so a device asleep or not talking makes none.
  static const rotateEvery = Duration(hours: 6);

  /// How long after a prekey is made others still seal to it, where they have heard nothing newer. Past this a
  /// packet to that device goes sealed the old way (and its answer brings the newer prekey).
  static const useFor = Duration(days: 7);

  /// How long after it is made a prekey's private half is kept: [useFor], then the relay's longest hold (30 days since
  /// Matt, 2026-12-04, "allow the relay to keep a backlog of messages for up to 30 days"; services/relay/lib/hub.dart holdFor) and
  /// a day more. Deleted after; what was sealed to it can't be opened by anyone.
  static const keepFor = Duration(days: 38);

  /// The most devices of one identity kept for it; the ones heard from longest ago go first.
  static const mostDevices = 8;

  /// How long a device restored from another's backup says which device it took the place of ([replaced]).
  static const replacedFor = Duration(days: 30);

  /// The device of this account this one took the place of, and when (ms): set by Net.start where this install was
  /// restored from another's backup. Said with each prekey ([FsBundle.replaces]) for [replacedFor].
  String? replaced;
  int replacedAt = 0;

  String? get _replacesNow => replaced != null && _now().millisecondsSinceEpoch - replacedAt < replacedFor.inMilliseconds ? replaced : null;

  /// Told of each prekey taken from a device of another account ([heard]) that is newer than what was held: the
  /// account, the prekey, and whether that account had, freshly, a device of a build from before forward secrecy that
  /// can't say its name ([sawOld] with no device), which this one may be. lib/friends/friend_devices.dart listens.
  void Function(String peer, FsBundle b, {required bool unnamedOld})? onDevice;

  /// Told when a device of another account is seen sending the old way with no name ([sawOld] with no device).
  void Function(String peer)? onUnnamedOld;

  /// The most one-off keys remembered, to tell a packet seen before ([open]'s replay).
  static const mostSeen = 5000;

  static const secretsName = 'fs_prekeys';
  static const peersName = 'fs_peers';
  static const seenName = 'fs_seen';

  /// The newest of the one-off keys seen, [mostTail] at most, those [seenName] hasn't got yet: as packets come only this
  /// short list is written, where the whole of [seenName] was (160 KB). They go into it when the short list is full: it
  /// is written first and the short list emptied after, so that an app that stops between the two has them twice, never
  /// not at all. Named as the envelopes' short list is, and for its reasons (SeenEnvelopes.tailName): a build from
  /// before reads [seenName] alone.
  static const tailName = 'seen_env_tail_fs';
  static const mostTail = 256;
  static const oldName = 'fs_old';
  static const passedName = 'fs_passed';

  /// Packets this device passed on to its own name (a tag of each), kept across restarts: the relay may hand one back
  /// to the device that passed it on, which must not pass it on again (second review, A6). The newest [mostPassed].
  final LinkedHashMap<String, int> _passed = LinkedHashMap();
  static const mostPassed = 1000;

  /// How many times one packet is put back on this account's name when the relay hands it back to the device that
  /// passed it on (third review, item 2).
  static const mostPassTries = 3;

  /// How long a packet sealed the old way without a prekey (a build from before, or a device whose forward secrecy
  /// couldn't load) from an id is taken to mean that id has such a device: everything to it is sealed the old way
  /// too, so that device can read it (GMFB-26 review, finding 2).
  static const oldDeviceFor = Duration(days: 7);

  /// Until when (by this device's clock) an old-sealed copy still goes besides to an account one of whose devices can't
  /// say it can do forward secrecy at all (a build from before 2026-11-22, heard sending the old way with no prekey):
  /// the start of 2026-12-20, UTC (D9; Matt, 2026-12-06, picked "2026-12-20"). Such a copy opens with the two accounts'
  /// long-term keys, so while one goes out a copy of either device reads everything, healing never. From then such a
  /// device gets nothing from an account whose other devices take forward-secret packets, until it updates. Still sent
  /// old-sealed after it, as before: everything to a device that said which it is and that its forward secrecy hasn't
  /// loaded yet (`nofs`, an iPhone before its first unlock), everything to an account none of whose devices has offered
  /// a prekey yet (a build from before alone, or someone not yet heard from), acks and asks for keys (`fsk`), and what
  /// goes by small routes (data texts by SMS). A test sets its own.
  static DateTime oldBuildsCopiedUntil = DateTime.utc(2026, 12, 20);

  /// What this build says it reads beyond the first layouts ([FsBundle.reads], `v`): 2 for an old-sealed packet under
  /// the key of its own direction ([NetCrypto.sealFrom], [Packet.directed]) and the post-quantum scheme whose keys are bound to the device's own two
  /// (audit 2026-12-11, L5), which a build from before drops.
  static const reads = 2;

  /// Whether every device of [peer] this one may seal to has said it reads [ForwardSecrecy.reads], and none of theirs
  /// is one that can't do forward secrecy now ([needsOld]): what goes to them sealed the old way (an ack, an ask for
  /// keys, a small route's) then goes under the key of its own direction, and a post-quantum packet under scheme 2.
  bool readsNew(String peer) {
    final t = targets(peer);
    return t.isNotEmpty && t.every((b) => b.reads >= reads) && !needsOld(peer);
  }
  /// How many bytes a post-quantum packet's last field takes for [devices] devices and an envelope of [clearLength]
  /// bytes: what the switchboard holds against the largest route before choosing it.
  static int pqSize(int devices, int clearLength) => 3 + 33 + devices * (16 + 4 + 1088 + 60) + 12 + clearLength + 16;

  /// This device's own choice of post-quantum (Settings › Security › Encryption method, kept by Net as `fs_pq`): said to everyone
  /// in what it offers (`w`), and used with every account. Set by the app as it starts and as the choice changes.
  bool wantsPq = false;

  final List<_Prekey> _mine = [];
  final Map<String, Map<String, FsBundle>> _peers = {};

  /// One-off keys of packets opened (a tag of each), by the prekey they came under: dropped with it.
  final LinkedHashMap<String, String> _seen = LinkedHashMap();

  /// When a packet sealed the old way, with no prekey in it, last came from each id (ms).
  final Map<String, Map<String, int>> _old = {};
  bool _loaded = false;
  Future<void>? _refreshing;

  /// How many one-off keys were noted as seen so far, and how many of those [seenName] has: the rest, the last of
  /// [_seen], are the short list's.
  int _noted = 0, _filed = 0;

  /// The short list as it stands in the store ([tailName]).
  String _tail = '';

  /// What is to be written besides: [seenName] whole, since some left it; [passedName]; [peersName].
  bool _refile = false, _passedWaits = false, _peersWait = false;
  late final _saves = SaveTimer(() => _write(whole: false));

  bool get loaded => _loaded;

  /// [load], answering whether it worked instead of throwing: the app tries again until it does (an iPhone's Keychain
  /// can't be read before its first unlock).
  Future<bool> tryLoad() async {
    if (_loaded) return true;
    try {
      await load();
      return true;
    } catch (_) {
      _loaded = false;
      return false;
    }
  }

  /// Reads what is kept. Throws where the secret store can't be read: nothing is sealed for forward secrecy until it
  /// can be, rather than make keys it can't keep.
  Future<void> load() async {
    final kept = await _secrets.read(secretsName);
    _mine.clear();
    if (kept != null && kept.isNotEmpty) {
      for (final j in jsonDecode(kept) as List) {
        final p = _Prekey.fromJson(j);
        if (p != null) _mine.add(p);
      }
    }
    _peers.clear();
    try {
      final j = jsonDecode(await _plain.read(peersName) ?? '{}') as Map;
      for (final e in j.entries) {
        final devices = <String, FsBundle>{};
        if (e.value is Map) {
          for (final b in (e.value as Map).values) {
            final bundle = FsBundle.fromJson(b);
            if (bundle != null) devices[bundle.device] = bundle;
          }
        }
        if (devices.isNotEmpty) _peers['${e.key}'] = devices;
      }
    } catch (_) {}
    _seen.clear();
    _filed = _noted;
    try {
      final j = jsonDecode(await _plain.read(seenName) ?? '[]') as List;
      for (final x in j) {
        if (x is List && x.length == 2 && x[0] is String && x[1] is String) _seen[x[0] as String] = x[1] as String;
      }
    } catch (_) {}
    // The short list's after them, as they came, so that it is still the oldest that go where there are too many. Not
    // those a prekey deleted since opened, which open no more: an app that stopped as [seenName] was written without
    // them has them on the short list still, and each would push out one that counts.
    try {
      _tail = await _plain.read(tailName) ?? '';
      for (final x in _tail.isEmpty ? const [] : jsonDecode(_tail) as List) {
        if (x is List && x.length == 2 && x[0] is String && _mine.any((p) => p.id == x[1])) _note(x[0] as String, x[1] as String);
      }
    } catch (_) {}
    _passed.clear();
    try {
      final j = jsonDecode(await _plain.read(passedName) ?? '{}');
      if (j is List) {
        for (final t in j.whereType<String>()) {
          _passed[t] = 1;
        }
      } else if (j is Map) {
        for (final e in j.entries) {
          if (e.value is int) _passed['${e.key}'] = e.value as int;
        }
      }
    } catch (_) {}
    _old.clear();
    try {
      for (final e in (jsonDecode(await _plain.read(oldName) ?? '{}') as Map).entries) {
        // By id, then device ('' for one that can't say which: a build from before); an older file kept by id alone.
        if (e.value is int) _old['${e.key}'] = {'': e.value as int};
        if (e.value is Map) _old['${e.key}'] = {for (final d in (e.value as Map).entries) if (d.value is int) '${d.key}': d.value as int};
      }
    } catch (_) {}
    _loaded = true;
    await refresh();
  }

  /// Deletes prekeys past [keepFor] and makes a new one where the newest is [rotateEvery] old. The new one is kept
  /// before it is offered to anyone.
  Future<void> refresh() {
    final running = _refreshing;
    if (running != null) return running;
    final f = _refresh();
    _refreshing = f;
    return f.whenComplete(() => _refreshing = null);
  }

  Future<void> _refresh() async {
    if (!_loaded) return;
    final now = _now().millisecondsSinceEpoch;
    final gone = _mine.where((p) => now - p.made >= keepFor.inMilliseconds).toList();
    final next = [for (final p in _mine) if (!gone.contains(p)) p];
    var changed = gone.isNotEmpty;
    final newest = next.isEmpty ? null : next.reduce((a, b) => b.made > a.made ? b : a);
    if (newest == null || now - newest.made >= rotateEvery.inMilliseconds || newest.made > now + const Duration(days: 1).inMilliseconds) {
      String id;
      do {
        id = NetCrypto.hex(NetCrypto.randomBytes(4));
      } while (next.any((p) => p.id == id));
      // Its ML-KEM key pair made with it, whatever the choice: 64 bytes kept, and offered only where post-quantum is used.
      next.add(_Prekey(id, NetKeys.generate(), now, NetCrypto.randomBytes(_Prekey.kemSeedBytes)));
      changed = true;
    } else if (newest.kemSeed == null) {
      // A prekey from a build before post-quantum: given its ML-KEM key pair now, kept before it is ever offered.
      next[next.indexOf(newest)] = _Prekey(newest.id, newest.keys, newest.made, NetCrypto.randomBytes(_Prekey.kemSeedBytes));
      changed = true;
    }
    if (!changed) return;
    // Kept first: a prekey is never offered, nor an old one forgotten here, until the secret store has the new list. If
    // the write fails, nothing changes (and an expired prekey is still not used: [open] checks its age).
    await _secrets.write(secretsName, jsonEncode([for (final p in next) p.toJson()]));
    _mine
      ..clear()
      ..addAll(next);
    if (gone.isNotEmpty) {
      final ids = {for (final p in gone) p.id};
      final had = _seen.length;
      _seen.removeWhere((_, prekey) => ids.contains(prekey));
      if (_seen.length < had) {
        _refile = true;
        _saves.arm();
      }
    }
  }

  /// The prekey made last; null where there is none.
  _Prekey? get _newest => _mine.isEmpty ? null : _mine.reduce((a, b) => b.made > a.made ? b : a);

  /// Whether a prekey needs making or deleting now: [refresh] has work.
  bool get due {
    final now = _now().millisecondsSinceEpoch, newest = _newest;
    return newest == null || newest.kemSeed == null || now - newest.made >= rotateEvery.inMilliseconds || _mine.any((p) => now - p.made >= keepFor.inMilliseconds);
  }

  /// This device's newest prekey with all it can say of it: its public half, its ML-KEM key and this device's choice.
  /// What a test seals to; what goes to an account is [bundleFor]. Null before [load].
  FsBundle? get bundle {
    final p = _newest;
    return p == null ? null : FsBundle(device: device, prekey: p.id, key: p.keys.public, made: p.made, kem: p.kem, wants: wantsPq, replaces: _replacesNow, reads: reads);
  }

  /// What this device offers [peer] (an id; this account's own, [me], for its siblings) in [Envelope.fs]: its newest
  /// prekey's public half, and, where post-quantum is used with them ([pqWith]), its ML-KEM key until every device of
  /// theirs it knows of has said it holds it, the prekeys of theirs whose ML-KEM keys this device holds (`h`), and its
  /// own choice (`w`). Where post-quantum isn't used with them, nothing is added to what went before. Null before [load].
  FsBundle? bundleFor(String peer, {required String me}) {
    final p = _newest;
    if (p == null) return null;
    if (!pqWith(peer, me: me)) return FsBundle(device: device, prekey: p.id, key: p.keys.public, made: p.made, replaces: _replacesNow, reads: reads);
    final theirs = targets(peer);
    final offer = p.kem != null && (theirs.isEmpty || theirs.any((b) => !b.holds.contains(p.id)));
    return FsBundle(
      device: device,
      prekey: p.id,
      key: p.keys.public,
      made: p.made,
      kem: offer ? p.kem : null,
      holds: {for (final b in theirs) if (b.kem != null) b.prekey},
      wants: wantsPq,
      replaces: _replacesNow,
      reads: reads,
    );
  }

  /// Whether post-quantum is used with [peer] (this account's own, [me], for copies to its siblings): this device is
  /// set to it, or a device of theirs says it is, or one of this account's other devices does. Either end turning it
  /// on is enough, both ways, and one device of an account for all of it (docs/security/post-quantum.md, "When it is used").
  bool pqWith(String peer, {required String me}) => wantsPq || _wantsPq(peer) || (peer != me && _wantsPq(me));

  /// Whether another device of this account ([me]) is set to post-quantum: then it is used here too, whatever this
  /// device's own choice. What Settings says beside the choice.
  bool siblingWantsPq({required String me}) => _wantsPq(me);

  bool _wantsPq(String id) => targets(id).any((b) => b.wants);

  /// Whether a packet to [peer] for [targets] goes post-quantum: it is used with them, and every one of those devices
  /// has offered an ML-KEM key with the prekey it is sealed to. One device of theirs on a build from before, or one whose
  /// key hasn't come yet, and it goes forward secret on P-256 alone, so that device can open it.
  bool pqReady(String peer, List<FsBundle> targets, {required String me}) =>
      targets.isNotEmpty && targets.every((t) => t.kem != null) && pqWith(peer, me: me);

  /// The names of the prekeys this device still holds the private half of, for a test.
  List<String> get heldPrekeys => [for (final p in _mine) p.id];

  /// Takes a prekey [said] by a device of [peer] (an id): the sealed envelope it came in is what says it is theirs.
  /// One of this device's own is passed over. True where it is newer than what was held for that device.
  bool heard(String peer, Object? said) {
    final b = FsBundle.fromJson(said);
    if (b == null || b.device == device) return false;
    final unnamedOld = (_old[peer]?[''] ?? 0) > _now().millisecondsSinceEpoch - oldDeviceFor.inMilliseconds;
    // It can do forward secrecy now: no longer sent an old copy.
    if (_old[peer]?.remove(b.device) != null) {
      if (_old[peer]!.isEmpty) _old.remove(peer);
      _saveOld();
    }
    final now = _now().millisecondsSinceEpoch;
    // A prekey made, by its maker's clock, more than a day ahead of this one's is not believed: it would be sealed to
    // for longer than its maker keeps it.
    if (b.made > now + const Duration(days: 1).inMilliseconds) return false;
    final devices = _peers[peer] ??= {};
    final had = devices[b.device];
    if (had != null && had.made == b.made && had.prekey == b.prekey) {
      // The same prekey said again: what is said beside it may have changed (which ML-KEM keys it holds, its choice). Its
      // ML-KEM key is kept when a later word leaves it out, as it is offered only until it is held.
      // What it reads never goes down for the same prekey: a build doesn't unlearn a layout while it keeps a prekey, so
      // a lower number is an earlier offer of it sent again by whoever carried it, which would turn the directed seal
      // and the bound scheme off until that device spoke next (second audit, 2026-12-12, N3).
      final merged = had.withPq(kem: b.kem ?? had.kem, holds: b.holds, wants: b.wants, reads: b.reads > had.reads ? b.reads : had.reads);
      if (!merged.samePq(had)) {
        devices[b.device] = merged;
        _savePeersSoon();
      }
      return false;
    }
    if (had != null && had.made >= b.made) return false;
    // A prekey that is no point on the curve is not taken: sealing to it would throw, and with it every packet to
    // that account (audit 2026-12-11, L2). Checked here, once for each new prekey, not each time one is said again.
    if (!NetCrypto.isPoint(b.key)) return false;
    devices[b.device] = b;
    while (devices.length > mostDevices) {
      devices.remove(devices.values.reduce((x, y) => y.made < x.made ? y : x).device);
    }
    _savePeersSoon();
    onDevice?.call(peer, b, unnamedOld: unnamedOld);
    return true;
  }

  /// Whether any device of [peer] has offered a prekey this build may seal to now.
  bool canSealTo(String peer) => targets(peer).isNotEmpty;

  /// Notes that a device of [peer] can't do forward secrecy now: [device] where it said which (an `fsk` with
  /// `nofs`, from a device whose forward secrecy hasn't loaded), '' for one that can't say (an old-sealed packet with no
  /// prekey: a build from before). Cleared for a device as soon as it offers a prekey ([heard]).
  void sawOld(String peer, {String device = ''}) {
    final now = _now().millisecondsSinceEpoch;
    final devices = _old[peer] ??= {};
    final had = devices[device];
    devices[device] = now;
    if (device.isEmpty) onUnnamedOld?.call(peer);
    // Written at most once an hour per device: it is a matter of days.
    if (had == null || now - had > const Duration(hours: 1).inMilliseconds) _saveOld();
  }

  // Nothing is written before the load: what is kept would be written over with what this run has heard so far.
  void _saveOld() {
    if (_loaded) unawaited(_plain.write(oldName, jsonEncode(_old)));
  }

  /// Whether what goes to [peer] needs a copy sealed the old way besides (third review, item 3): one of their devices
  /// said, freshly, within [oldDeviceFor], that it can't do forward secrecy, and hasn't offered a prekey since. Their
  /// devices that can still get it forward secret; that one gets the old copy (the envelope's id drops the second).
  /// From [oldBuildsCopiedUntil], only a device that said which it is ([sawOld] with a device).
  bool needsOld(String peer) {
    final now = _now().millisecondsSinceEpoch;
    final unnamed = now < oldBuildsCopiedUntil.millisecondsSinceEpoch;
    return (_old[peer] ?? const <String, int>{}).entries.any((e) => (e.key.isNotEmpty || unnamed) && now - e.value < oldDeviceFor.inMilliseconds);
  }

  /// The device names in a forward-secret packet's header, those it was sealed for; empty for one that isn't one.
  static List<String> devicesIn(List<int> payload) => [for (final e in core.packetOutside(Uint8List.fromList(payload))?.entries ?? const <core.Entry>[]) NetCrypto.hex(e.device)];

  /// The devices of [peer] heard from within [useFor], by name: for this account's own name, its siblings.
  Set<String> devicesOf(String peer) => {for (final b in targets(peer)) b.device};

  /// Whether the packet tagged [tag] was passed on already ([markPassed]).
  bool wasPassed(String tag) => _passed.containsKey(tag);

  /// Marks the packet tagged [tag] as passed on; false where it was already. Kept across restarts.
  bool markPassed(String tag) {
    if (_passed.containsKey(tag)) return false;
    _passed[tag] = 1;
    while (_passed.length > mostPassed) {
      _passed.remove(_passed.keys.first);
    }
    _passedWaits = true;
    _saves.arm();
    return true;
  }

  /// Whether the packet tagged [tag] is one this device passed on, come back to it, and may be put back on the
  /// account's name once more ([mostPassTries] in all); counts the try.
  bool passAgain(String tag) {
    final tries = _passed[tag];
    if (tries == null || tries >= mostPassTries) return false;
    _passed[tag] = tries + 1;
    _passedWaits = true;
    _saves.arm();
    return true;
  }

  /// The devices of [peer] a packet to them is sealed for: each one's newest prekey that is younger than [useFor].
  List<FsBundle> targets(String peer) {
    final now = _now().millisecondsSinceEpoch;
    // Silent past [useFor]: forgotten (A8).
    final devices = _peers[peer];
    if (devices != null && devices.values.any((b) => now - b.made >= useFor.inMilliseconds)) {
      devices.removeWhere((_, b) => now - b.made >= useFor.inMilliseconds);
      if (devices.isEmpty) _peers.remove(peer);
      _savePeersSoon();
    }
    return [
      for (final b in (_peers[peer] ?? const <String, FsBundle>{}).values)
        if (b.device != device && now - b.made < useFor.inMilliseconds) b,
    ]..sort((a, b) => a.device.compareTo(b.device));
  }

  /// Forgets every device of [peer].
  void forget(String peer) {
    if (_peers.remove(peer) != null) unawaited(_savePeers());
  }

  /// [clear] sealed from [from] to [to] (ids) for [targets], under the pair's key [pairKey]. The one-off key is made
  /// here and dropped as this returns. [pq]: post-quantum, an ML-KEM ciphertext to each target besides (every one must
  /// have offered its ML-KEM key: [pqReady]), each one's secret dropped with the one-off key.
  ///
  /// [bound]: with each entry's key bound besides to the device's own two, for devices that all read it ([readsNew]).
  static Uint8List seal({required String from, required String to, required List<int> pairKey, required List<int> clear, required List<FsBundle> targets, bool pq = false, bool bound = false}) {
    if (targets.isEmpty || targets.length > 255) throw ArgumentError('sealed for 1 to 255 devices');
    if (pq && targets.any((t) => t.kem == null)) throw ArgumentError('sealed post-quantum for a device with no ML-KEM key');
    final packet = core.packetSeal(
      from: NetCrypto.unhex(from),
      to: NetCrypto.unhex(to),
      pair: Uint8List.fromList(pairKey),
      clear: Uint8List.fromList(clear),
      readers: [for (final t in targets) (device: NetCrypto.unhex(t.device), prekey: NetCrypto.unhex(t.prekey), key: t.key, kem: pq ? t.kem : null)],
      bound: bound,
    );
    return packet ?? (throw ArgumentError('a prekey that is no key'));
  }

  /// Opens [payload], sealed from [from] to [to] under the pair's key [pairKey], with this device's prekeys.
  FsOpened open({required String from, required String to, required List<int> pairKey, required List<int> payload}) {
    final (:result, :clear, :prekey, :once) = _opened(from, to, pairKey, payload);
    if (result != FsResult.opened) return FsOpened(result);
    // Seen before: the same one-off key, so the same packet, come again (a replay, or a second route's copy).
    final tag = NetCrypto.hex(NetCrypto.sha256(once!).sublist(0, 8));
    if (_seen.containsKey(tag)) return FsOpened(FsResult.replay, clear: clear);
    // Written within minutes, or in two seconds where whoever opened it finds that it says something that lasts
    // ([saveSoon]).
    _note(tag, prekey!.id);
    _saves.arm(slow: true);
    return FsOpened(FsResult.opened, clear: clear);
  }

  /// Whether [open] would open [payload], without noting it as seen: for choosing among the ways a packet's parts
  /// could be joined ([PartJoiner.join]) before the one that opens is opened in earnest.
  bool wouldOpen({required String from, required String to, required List<int> pairKey, required List<int> payload}) => _opened(from, to, pairKey, payload).result == FsResult.opened;

  /// What is in [payload], under which of this device's prekeys, and the one-off key it was sealed with; or why it can't
  /// be opened here.
  ({FsResult result, Uint8List? clear, _Prekey? prekey, Uint8List? once}) _opened(String from, String to, List<int> pairKey, List<int> payload) {
    ({FsResult result, Uint8List? clear, _Prekey? prekey, Uint8List? once}) not(FsResult why) => (result: why, clear: null, prekey: null, once: null);
    final packet = Uint8List.fromList(payload), outside = core.packetOutside(packet);
    if (outside == null) return not(FsResult.bad);
    final entry = outside.entries.where((e) => NetCrypto.hex(e.device) == device).firstOrNull;
    if (entry == null) return not(FsResult.notForThisDevice);
    final name = NetCrypto.hex(entry.prekey), now = _now().millisecondsSinceEpoch;
    final prekey = _mine.where((p) => p.id == name && now - p.made < keepFor.inMilliseconds).firstOrNull;
    if (prekey == null) return not(FsResult.noPrekey);
    // Sealed post-quantum to a prekey this device made no ML-KEM key for: not one it offered, so not to be opened.
    if (outside.postQuantum && prekey.kemSeed == null) return not(FsResult.bad);
    final clear = core.packetOpen(from: NetCrypto.unhex(from), to: NetCrypto.unhex(to), pair: Uint8List.fromList(pairKey), packet: packet, device: entry.device, own: prekey.keys.scalar, seed: prekey.kemSeed);
    return clear == null ? not(FsResult.bad) : (result: FsResult.opened, clear: clear, prekey: prekey, once: outside.once);
  }

  /// That a packet came is written in two seconds rather than within minutes. For whoever opened it to ask, who alone
  /// sees what it says: for everything but what only passes (Envelope.passing).
  void saveSoon() => _saves.arm();

  /// Notes the one-off key tagged [tag], sealed to [prekey], as the last one seen; the oldest go where they are too many.
  void _note(String tag, String prekey) {
    _seen.remove(tag);
    _seen[tag] = prekey;
    _noted++;
    while (_seen.length > mostSeen) {
      _seen.remove(_seen.keys.first);
    }
  }

  /// Keeps what others' devices offered ([peersName]).
  Future<void> _savePeers() async {
    _peersWait = false;
    if (!_loaded) return;
    await _plain.write(peersName, jsonEncode({for (final e in _peers.entries) e.key: {for (final b in e.value.values) b.device: b.toJson()}}));
  }

  /// The same in two seconds, once for all that is offered meanwhile: a reconnect brings everyone's prekeys at once.
  void _savePeersSoon() {
    if (!_loaded) return;
    _peersWait = true;
    _saves.arm();
  }

  /// Writes what is waiting to be written now: the app is put away, and may not come back.
  Future<void> save() => _saves.now();

  /// The same, and nothing after it: the routes stop, and the next ones read what is kept again.
  Future<void> close() => _saves.close();

  /// Writes what is waiting to be written now, the one-off keys seen all in [seenName] and the short list empty: for a
  /// test.
  Future<void> flush() => _write(whole: true);

  /// Writes what isn't in the store yet: of the one-off keys seen the short list alone, while that has room and unless
  /// [whole].
  Future<void> _write({required bool whole}) async {
    _saves.cancel();
    if (!_loaded) return;
    if (whole || _refile || _noted - _filed > mostTail) {
      final noted = _noted;
      _refile = false;
      await _plain.write(seenName, jsonEncode([for (final e in _seen.entries) [e.key, e.value]]));
      // What came while it was written stays on the short list.
      _filed = max(_filed, noted);
    }
    final left = _noted - _filed;
    final tail = left == 0 ? '' : jsonEncode([for (final e in _seen.entries.skip(max(0, _seen.length - left))) [e.key, e.value]]);
    if (tail != _tail) {
      await _plain.write(tailName, tail);
      _tail = tail;
    }
    if (whole || _passedWaits) {
      _passedWaits = false;
      await _plain.write(passedName, jsonEncode(_passed));
    }
    if (_peersWait) await _savePeers();
  }

  /// Deletes everything: this device's prekeys and what it knows of others'. For signing out.
  Future<void> wipe() async {
    _mine.clear();
    _peers.clear();
    _seen.clear();
    _old.clear();
    _passed.clear();
    _saves.cancel();
    _filed = _noted;
    _refile = _passedWaits = false;
    await _secrets.write(secretsName, '');
    // Only now: what is offered while the prekeys are deleted goes with the rest, not back into the store after it.
    _peersWait = false;
    await _plain.write(peersName, '');
    await _plain.write(seenName, '');
    await _plain.write(tailName, '');
    await _plain.write(oldName, '');
    await _plain.write(passedName, '');
    _tail = '';
  }
}

/// Where [ForwardSecrecy] keeps things: a secret store for this device's prekeys (the Keychain, Android's vault), and
/// an ordinary one for what others offered and what was seen.
abstract class FsStore {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
}

/// An [FsStore] in memory, for a test.
class MemoryFsStore implements FsStore {
  final Map<String, String> kept = {};
  int writes = 0;
  @override
  Future<String?> read(String name) async => kept[name];
  @override
  Future<void> write(String name, String value) async {
    writes++;
    kept[name] = value;
  }
}

/// A device's prekey, as it offers it: whose device, which prekey, its public half (33 bytes), when it was made; and,
/// for post-quantum (docs/security/post-quantum.md), its ML-KEM-768 encapsulation key where it was offered ([kem], `q`), the
/// prekeys of the other side's devices whose ML-KEM keys that device holds ([holds], `h`), and whether that device is
/// set to post-quantum ([wants], `w`). A build from before reads none of the three, and loses nothing.
class FsBundle {
  const FsBundle({required this.device, required this.prekey, required this.key, required this.made, this.kem, this.holds = const {}, this.wants = false, this.replaces, this.reads = 0});

  /// What that device's build reads beyond the first layouts (`v`; [ForwardSecrecy.reads]): 0 for a build from before
  /// it said, which reads only those.
  final int reads;
  final String device;
  final String prekey;
  final Uint8List key;
  final int made;
  final Uint8List? kem;
  final Set<String> holds;
  final bool wants;

  /// The device of the same account this one took the place of (`r`): said for [ForwardSecrecy.replacedFor] by a device
  /// restored from another's backup (Net.start), so a friend's app needn't take it for a device added
  /// (lib/friends/friend_devices.dart). Only a claim: the friend's app believes it only while the device named stays
  /// quiet. A build from before neither says nor reads it.
  final String? replaces;

  /// The most prekey names taken in `h`: one for each device an account may have, and as many again.
  static const mostHolds = ForwardSecrecy.mostDevices * 2;

  Map<String, dynamic> toJson() => {
    'd': device,
    'p': prekey,
    'k': base64Encode(key),
    'm': made,
    if (kem != null) 'q': base64Encode(kem!),
    if (holds.isNotEmpty) 'h': (holds.toList()..sort()),
    if (wants) 'w': 1,
    if (replaces != null) 'r': replaces,
    if (reads > 0) 'v': reads,
  };

  /// The same prekey with what is said beside it for post-quantum changed.
  FsBundle withPq({Uint8List? kem, Set<String> holds = const {}, bool wants = false, int reads = 0}) =>
      FsBundle(device: device, prekey: prekey, key: key, made: made, kem: kem, holds: holds, wants: wants, replaces: replaces, reads: reads);

  /// Whether [other] says the same of post-quantum as this: the same ML-KEM key, held keys and choice.
  bool samePq(FsBundle other) =>
      wants == other.wants &&
      reads == other.reads &&
      holds.length == other.holds.length &&
      holds.containsAll(other.holds) &&
      (kem == null ? other.kem == null : other.kem != null && _sameBytes(kem!, other.kem!));

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static FsBundle? fromJson(Object? j) {
    if (j is! Map) return null;
    final d = j['d'], p = j['p'], k = j['k'], m = j['m'];
    if (d is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(d) || p is! String || !RegExp(r'^[0-9a-f]{8}$').hasMatch(p) || k is! String || m is! int) return null;
    try {
      final key = base64Decode(k);
      if (key.length != 33 || (key[0] != 2 && key[0] != 3)) return null;
      // What is said for post-quantum, each part on its own: one that doesn't fit is left out, never the prekey with it.
      Uint8List? kem;
      final q = j['q'];
      if (q is String) {
        try {
          final ek = base64Decode(q);
          if (core.kemFits(ek)) kem = ek;
        } catch (_) {}
      }
      final h = j['h'];
      final holds = <String>{
        if (h is List)
          for (final x in h.take(mostHolds))
            if (x is String && RegExp(r'^[0-9a-f]{8}$').hasMatch(x)) x,
      };
      final r = j['r'];
      final v = j['v'];
      return FsBundle(device: d, prekey: p, key: key, made: m, kem: kem, holds: holds, wants: j['w'] == 1, replaces: r is String && r != d && RegExp(r'^[0-9a-f]{32}$').hasMatch(r) ? r : null, reads: v is int && v > 0 && v < 1000 ? v : 0);
    } catch (_) {
      return null;
    }
  }
}

/// One of this device's prekeys: its name (8 hex digits), its key pair, when it was made (ms), and the 64-byte seed of
/// its ML-KEM-768 key pair (null for one made by a build before post-quantum), kept with it in the secret store and
/// deleted with it.
class _Prekey {
  _Prekey(this.id, this.keys, this.made, [this.kemSeed]);
  final String id;
  final NetKeys keys;
  final int made;
  final Uint8List? kemSeed;

  static const kemSeedBytes = 64;

  /// Its ML-KEM public key, worked out the first time it is asked for.
  late final Uint8List? kem = kemSeed == null ? null : core.kemPublic(kemSeed!);

  Map<String, Object> toJson() => {'i': id, 's': NetCrypto.hex(keys.scalar), 'm': made, if (kemSeed != null) 'q': NetCrypto.hex(kemSeed!)};

  static _Prekey? fromJson(Object? j) {
    if (j is! Map) return null;
    final i = j['i'], s = j['s'], m = j['m'], q = j['q'];
    if (i is! String || s is! String || s.length != 64 || m is! int) return null;
    try {
      final seed = q is String && q.length == kemSeedBytes * 2 ? NetCrypto.unhex(q) : null;
      return _Prekey(i, NetKeys.fromScalar(NetCrypto.unhex(s)), m, seed);
    } catch (_) {
      return null;
    }
  }
}

/// What became of opening a forward-secret packet.
enum FsResult {
  /// Opened, for the first time.
  opened,

  /// Opened, and seen before: passed over, answered at most.
  replay,

  /// It carries no key for this device: sealed before the sender heard of it.
  notForThisDevice,

  /// For this device, under a prekey it no longer holds (deleted, or from before a reinstall).
  noPrekey,

  /// Changed, cut short, or not from whom it says.
  bad,
}

/// What opening a forward-secret packet gave: how it went, and the packet's contents where it was opened (a replay's
/// too).
class FsOpened {
  const FsOpened(this.result, {this.clear});
  final FsResult result;
  final Uint8List? clear;
}
