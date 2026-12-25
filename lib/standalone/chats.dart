import '../chat/dm_reply.dart';
import '../l10n/words.dart';
import '../chat/notes_to_self.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

import 'package:uplink_crypto/aside.dart';
import '../compute/native_compute.dart' show HistoryRead, nativeChronology, nativeHistoryUnread, nativePeerKeys, useNativeCompute;

import '../friends/buddies.dart';
import '../friends/friends.dart';
import 'package:uplink_crypto/crypto.dart';
import '../sms.dart';
import 'chat_marks.dart';
import 'chat_row.dart';
import 'history_codec.dart';

export 'chat_row.dart' show ChatRow;

/// Conversations with friends by username. Kept here in Dart, since no store of the
/// phone's has room for someone with no number: on an iPhone of its own as all its conversations
/// (StandaloneCalls), and on an Android phone beside its texts (OverlayCalls).
///
/// Each friend is a conversation addressed `@username` ([addressOf]); [Friends] carries what is written by the routes
/// as it does for a phone-number friend, and keeps it here (`netTextOut`, `netTextIn`). Ids are made from [base] up,
/// so a phone's own conversations and rows, numbered from 1, never meet them.
class UsernameChats {
  UsernameChats({this.base = 0, required this.save, required this.buddies, this.onRead, this.photos = false, this.notes});

  /// The app's own store, once its conversations are read: what the account's devices are told of is in this one.
  static UsernameChats? app;

  /// What the person said of each conversation: pinned, muted, archived ([ChatMarks]).
  final ChatMarks marks = ChatMarks();

  /// Whether Notes to self (GMFB-88) are kept here now: on a device with an Uplink account, which is what keeps them
  /// and copies them to its other devices. None given (a test's store), never.
  final bool Function()? notes;

  /// Where this store's conversation and row ids start: 0 on an iPhone, which has no others; high on a phone.
  final int base;

  /// Called after every change: the owner writes [toJson] where it keeps things.
  final void Function() save;

  /// The friends by username, as they are kept now.
  final List<Buddy> Function() buddies;

  /// Whether a friend's own picture, from their profile, is their face in a conversation ([person]): on an iPhone or
  /// iPad of its own, which has no contacts' photos to give. Drawn from the friend kept here (lib/ui/common/common.dart), never
  /// asked of a phone.
  final bool photos;

  /// How a person's photo names a friend's own picture: this, then the friend's id.
  static const photoPrefix = 'friend:';

  /// Every conversation kept here, by its id.
  final Map<int, ChatThread> threads = {};

  /// The id the next row gets: one counter for every thread, so a row's id alone finds it.
  late int _nextRow = base + 1;

  /// The last kept time given ([_keptNow]); the newest any row holds, where the conversations were read ([load]).
  int _lastKept = 0;

  /// When a row is kept here, by this device's clock (ms): what a device of the account catching up is answered by
  /// ([history]). When a message was written says nothing of when it reached this device, and one that came late (a
  /// friend with no signal for two hours) was handed to no device that had caught up meanwhile.
  ///
  /// Never the same twice in one store, and never back: a moment past the last one given where the clock has not moved
  /// on (many rows kept at once) or has gone back. So "everything kept since" and "everything kept before" each cut
  /// between two rows, never through a pair, and an answer cut short is asked on from exactly where it stopped. After
  /// many at once it runs ahead of the clock by as many milliseconds.
  int _keptNow() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _lastKept = now > _lastKept ? now : _lastKept + 1;
  }

  /// Told when a conversation is read on this device, with what it is now read up to ([ChatThread.readAt]): the
  /// account's other devices are told in turn (Friends.noteRead). Never for a mark that came from one of them.
  final void Function(String address, int at)? onRead;

  /// The thread open on the screen in front of the person (the conversation's page sets it only while the app is in
  /// front: lib/ui/chat/thread.dart): what comes into it is read as it comes.
  int open = -1;

  /// A friend's address here is their username with an @ before it, which no phone number has.
  static String addressOf(String username) => '@$username';
  static bool isUsername(String address) => address.startsWith('@');

  /// Takes what [toJson] wrote, in place of whatever is held.
  void load(Map j) {
    threads.clear();
    _nextRow = (j['next'] as num?)?.toInt() ?? base + 1;
    _lastKept = 0;
    for (final t in (j['threads'] as List?) ?? const []) {
      final thread = t is ChatThread ? t : ChatThread.fromJson(t as Map);
      // Kept by a build from before read marks: a conversation that is read is read up to its newest message.
      if (!thread.unread && thread.readAt == 0) thread.readAt = thread.newest;
      threads[thread.id] = thread;
      // Kept times go on from the last one given ([_keptNow]). Only from those: a row from before them has none, and
      // when it was written is its friend's clock's word, which may be tomorrow.
      if (thread._maxExplicitKept > _lastKept) _lastKept = thread._maxExplicitKept;
    }
  }

  Map<String, Object?> toJson() => {'next': _nextRow, 'threads': [for (final t in threads.values) t.toJson()]};

  /// Cheap estimate of the serialized history JSON byte length without materializing cold pages.
  int estimatedJsonLength() => 32 + threads.values.fold<int>(0, (n, t) => n + t._estimatedJsonLength);

  /// Captures an isolate-sendable snapshot of every thread without materializing cold pages.
  HistoryWriteSnapshot snapshotForWrite() => HistoryWriteSnapshot(
        nextRow: _nextRow,
        threads: [for (final t in threads.values) t._writeSnapshot()],
      );

  /// For large histories, serialize a worker's copy of the rows. Keep
  /// the callback and its platform store out of the isolate message.
  Future<String> encodeHistory() {
    final rows = threads.values.fold<int>(0, (n, t) => n + t._rowCount);
    final snapshot = snapshotForWrite();
    if (kIsWeb || rows < 1000) return Future.value(encodeHistorySnapshotToString(snapshot));
    return _encodeAside(snapshot);
  }

  static Future<String> _encodeAside(HistoryWriteSnapshot snapshot) =>
      runAside(() => encodeHistorySnapshotToString(snapshot));

  /// Joins each conversation kept under `@name@relay` into `@name`'s where the friend is kept as plain `name` now and
  /// nobody as `name@relay`. A
  /// friend labelled by their relay for a while wrote into a conversation of that name, and their history before it is
  /// under the plain one: both are one conversation again, every message kept, in the order written. True where any
  /// was joined.
  bool joinRelabelled() {
    final plain = {for (final b in buddies()) if (!b.username.contains('@')) b.username.toLowerCase()};
    final labelled = {for (final b in buddies()) if (b.username.contains('@')) b.username.toLowerCase()};
    var joined = false;
    for (final t in threads.values.toList()) {
      if (!isUsername(t.address)) continue;
      final name = t.address.substring(1).toLowerCase();
      final at = name.indexOf('@');
      if (at <= 0 || labelled.contains(name) || !plain.contains(name.substring(0, at))) continue;
      final into = threadWith(addressOf(name.substring(0, at)));
      if (identical(into, t)) continue;
      into.rows
        ..addAll(t.rows)
        ..sort((a, b) => a.at.compareTo(b.at));
      into.unread = into.unread || t.unread;
      if (t.readAt > into.readAt) into.readAt = t.readAt;
      into.pinned = into.pinned || t.pinned;
      into.draft ??= t.draft;
      threads.remove(t.id);
      joined = true;
    }
    if (joined) _changed(-1);
    return joined;
  }

  /// Whether a conversation or a row is one of these, not the phone's own: how OverlayCalls decides who answers.
  bool ownsThread(int id) => threads.containsKey(id);
  bool ownsRow(int id) => _threadOfRow(id) != null;

  // --- friends by username ---------------------------------------------------------------------------------------

  List<Buddy>? _indexed;
  int _indexedCount = 0;
  final _byName = <String, Buddy>{};
  final _devices = <String, List<String>>{};

  // Both stores replace the entire directory on each revision. Build
  // the two views together so a pending request can never shadow a friend.
  void _index() {
    final list = buddies();
    if (identical(_indexed, list) && list.length == _indexedCount) return;
    _byName.clear();
    _devices.clear();
    final yes = list.where((b) => b.state == 'yes').toList();
    for (final b in yes) {
      (_devices[b.username.toLowerCase()] ??= []).add(b.id);
    }
    for (final b in Buddies.onePerUsername(yes)) {
      _byName[b.username.toLowerCase()] = b;
    }
    _indexed = list;
    _indexedCount = list.length;
  }

  /// The friend by username [address] stands for, as [states] has them: of those who said yes under that username, the
  /// newest (Buddies.onePerUsername). Never a request not yet answered, or someone blocked, whatever username it gave:
  /// one could name itself after a friend and give the conversation with them its own name (found in review,
  /// 2026-11-23). Null for anyone else.
  Buddy? buddyAt(String address) {
    if (!isUsername(address)) return null;
    _index();
    return _byName[address.substring(1).toLowerCase()];
  }

  /// The friend at [address] in the shape the phone gives a person of a conversation.
  Map<String, Object?> person(String address) => _person(address, buddyAt(address));

  Map<String, Object?> _person(String address, Buddy? b) {
    // Notes to self (GMFB-88): the app's own name for it.
    if (isNotes(address)) return {'address': address, 'name': 'Notes'.t};
    return {'address': address, 'name': b?.shown, if (photos && b != null && b.picture.isNotEmpty) 'photo': '$photoPrefix${b.id}'};
  }

  /// Where things stand with each friend, as the phone's encryption record has it: on, and friends. One for each
  /// username, by the install it stands for (the newest: Buddies.onePerUsername), which is where what is written to them
  /// goes (`id`), with the username's other installs that are friends too (`others`), whose words are theirs as well.
  /// Who sent something, and where it goes, is decided by these ids (lib/friends/friends.dart), never by the address
  /// the routes were given for someone: on Android a member of a group can be there as "@anyone" (found in review,
  /// 2026-11-23).
  List<Map<String, Object?>> states() {
    _index();
    return [for (final b in _byName.values) _state(b)];
  }

  Map<String, Object?> stateOf(String address) {
    final b = buddyAt(address);
    return b == null ? {'address': address, 'state': 'none'} : _state(b);
  }

  Map<String, Object?> _state(Buddy b) => {
        'address': addressOf(b.username),
        'state': 'on',
        'friend': 'yes',
        'hasGhost': true,
        'person': _person(addressOf(b.username), b),
        'id': b.id,
        'others': [for (final id in _devices[b.username.toLowerCase()]!) if (id != b.id) id],
      };

  /// The phone's own records (android E2e.list) with any whose address is a username's left out: a number's record
  /// can't be one, and a text from a sender named "@maya" (some networks let a sender name itself) would otherwise
  /// stand for the friend by username with that name.
  static List<Object?> phoneRecords(List<Object?>? list) => [
        for (final s in list ?? const <Object?>[])
          if (s is Map && !isUsername('${s['address'] ?? ''}')) s,
      ];

  NetKeys? _identity;
  final _derived = <(String, String), Uint8List>{};
  Future<List<Map<String, Object>>>? _building;
  List<Buddy>? _buildingFor;

  void directoryChanged() {
    _buildingFor = null;
    _building = null;
    _indexed = null;
    _byName.clear();
    _devices.clear();
    final active = {for (final b in buddies()) if (_eligible(b)) (b.id, b.key)};
    _derived.removeWhere((id, _) => !active.contains(id));
  }

  void forgetPeers() {
    _identity = null;
    _building = null;
    _buildingFor = null;
    _derived.clear();
    _indexed = null;
    _byName.clear();
    _devices.clear();
  }

  // Keep only keys for current eligible devices. The worker receives
  // neither profile pictures nor references to the store or platform.
  Future<List<Map<String, Object>>> peers(NetKeys keys) {
    if (!identical(_identity, keys)) {
      forgetPeers();
      _identity = keys;
    }
    final list = buddies();
    if (identical(list, _buildingFor) && _building != null) return _building!;
    _buildingFor = list;
    final eligible = [for (final b in list) if (_eligible(b)) b];
    final ids = {for (final b in eligible) (b.id, b.key)};
    _derived.removeWhere((id, _) => !ids.contains(id));
    final missing = ids.difference(_derived.keys.toSet()).toList();
    if (missing.isEmpty) return _resolve(keys, list, eligible, missing);
    return _building = _resolve(keys, list, eligible, missing);
  }

  Future<List<Map<String, Object>>> _resolve(NetKeys keys, List<Buddy> list, List<Buddy> eligible, List<(String, String)> missing) async {
    try {
      if (missing.isNotEmpty) {
        final results = await _derive(keys.scalar, missing, useNativeCompute && !debugDartPeerKeys);
        if (!identical(_identity, keys)) return [];
        if (!identical(_buildingFor, list)) return await peers(keys);
        _derived.addAll(results);
      }
      return [
        for (final b in eligible)
          if (_derived[(b.id, b.key)] case final key?)
            {'id': b.id, 'address': b.state == 'yes' ? addressOf(b.username) : '', 'key': Uint8List.fromList(key)},
      ];
    } finally {
      if (identical(_buildingFor, list) && identical(_identity, keys)) _building = null;
    }
  }

  @visibleForTesting
  bool debugDartPeerKeys = false;

  static Future<Map<(String, String), Uint8List>> _derive(Uint8List scalar, List<(String, String)> missing, bool native) => runAside(() async {
    try {
      if (native) {
        if (_nativeKeys(scalar, missing) case final found?) return found;
      }
      final keys = NetKeys.fromScalar(scalar);
      final result = <(String, String), Uint8List>{};
      for (final id in missing) {
        if (kIsWeb) await Future<void>.delayed(Duration.zero);
        final key = _peerKey(keys, id.$1, id.$2);
        if (key != null) result[id] = key;
      }
      return result;
    } finally {
      scalar.fillRange(0, scalar.length, 0);
    }
  });

  /// Null where this copy of the app has no native library to ask, so the keys are worked out in Dart.
  static Map<(String, String), Uint8List>? _nativeKeys(Uint8List scalar, List<(String, String)> missing) {
    final result = <(String, String), Uint8List>{};
    for (var start = 0; start < missing.length; start += 512) {
      final ids = <(String, String)>[];
      final publicKeys = <Uint8List>[];
      for (final id in missing.getRange(start, min(start + 512, missing.length))) {
        final pub = _publicKey(id.$1, id.$2);
        if (pub == null) continue;
        ids.add(id);
        publicKeys.add(pub);
      }
      if (ids.isEmpty) continue;
      final batch = nativePeerKeys(scalar, publicKeys);
      if (batch == null) return null;
      for (var i = 0; i < ids.length; i++) {
        if (batch[i] case final key?) result[ids[i]] = key;
      }
    }
    return result;
  }

  static bool _eligible(Buddy b) => b.state == 'yes' || b.state == 'asked' || b.state == 'invited';

  static Uint8List? _publicKey(String id, String encoded) {
    Uint8List pub;
    try {
      pub = base64Decode(encoded);
    } catch (_) {
      return null;
    }
    if (pub.length != 33 || NetCrypto.idOf(pub) != id) return null;
    return pub;
  }

  static Uint8List? _peerKey(NetKeys keys, String id, String encoded) {
    final pub = _publicKey(id, encoded);
    if (pub == null) return null;
    final pair = NetCrypto.conversationKey(keys, pub);
    return pair == null ? null : NetCrypto.netKey(pair);
  }

  /// Those the routes reach, sealed with [keys] (an iPhone's own; android Buddies.peers works it out on a phone):
  /// friends who said yes, and those asked or asking, so a sealed yes can be opened.
  static List<Map<String, Object>> peersOf(List<Buddy> list, NetKeys keys) {
    final out = <Map<String, Object>>[];
    for (final b in list) {
      if (!_eligible(b)) continue;
      final key = _peerKey(keys, b.id, b.key);
      if (key != null) out.add({'id': b.id, 'address': b.state == 'yes' ? addressOf(b.username) : '', 'key': key});
    }
    return out;
  }

  // --- the conversations -----------------------------------------------------------------------------------------

  /// The thread with [address], made where there is none.
  ChatThread threadWith(String address) {
    for (final t in threads.values) {
      if (t.address.toLowerCase() == address.toLowerCase()) return t;
    }
    // An odd id made from the address, stepped by two past any thread already there.
    var id = base + ((address.toLowerCase().hashCode & 0x3fffffff) | 1);
    while (threads.containsKey(id)) {
      id += 2;
    }
    final made = ChatThread(id: id, address: address);
    // Notes to self are pinned when first made ([sorted]), whoever makes them: a device that is handed its notes
    // before it has drawn its list ([keepHistory], a note's copy) has them at the top as every other device does.
    if (isNotes(address)) made.pinned = true;
    // Said of it on another device, before there was anything of it here.
    _marked(made);
    threads[id] = made;
    return made;
  }

  ChatThread? _threadOfRow(int id) {
    for (final t in threads.values) {
      if (t._hasRow(id)) return t;
    }
    return null;
  }

  /// Saves, and tells the screens which conversation changed, as the phone does for its own (-1: the list).
  void _changed(int thread) {
    save();
    Sms.instance.changes.add(thread);
  }

  /// A thread as a row of the conversation list, in the shape the phone's own conversations have.
  Map<String, Object?> conversation(ChatThread t) {
    final last = t._lastRow;
    // Never later than now: a friend whose clock runs ahead wrote "tomorrow", and their conversation would stand over
    // everything that is said until then.
    final now = DateTime.now().millisecondsSinceEpoch;
    final at = last?.at ?? t.made;
    return {
      'id': t.id,
      'date': at > now ? now : at,
      'people': [person(t.address)],
      // A reply (GMFB-93) by its answer; notes by their words alone, all of them yours.
      'snippet': last == null ? '' : (last.out && !isNotes(t.address) ? 'You: ${dmReplyShown(last.body)}' : dmReplyShown(last.body)),
      'unread': t.unread,
      'error': last?.state == 'failed',
      'archived': t.archived,
      'pinned': t.pinned,
      'muted': t.muted,
      'blocked': false,
      'draft': t.draft,
      'encrypted': true,
    };
  }

  /// When a thread last had something written in it, or was made: what the list is sorted by.
  int _at(ChatThread t) => t._lastRow?.at ?? t.made;

  /// The conversations shown (those with something in them), newest first.
  /// Notes to self (GMFB-88) are always there, empty or not, pinned to the top when first made (unpinned after if the
  /// person likes).
  List<ChatThread> sorted({bool archived = false}) {
    final keepsNotes = notes?.call() ?? false;
    if (keepsNotes && !threads.values.any((t) => isNotes(t.address))) {
      threadWith(notesAddress).pinned = true;
      save();
    }
    final list = [
      for (final t in threads.values)
        if (t.archived == archived && (t._hasRows || t.draft != null || (keepsNotes && isNotes(t.address)))) t,
    ];
    list.sort((a, b) => _at(b).compareTo(_at(a)));
    return list;
  }

  /// The newest [limit] rows of a thread (all of them at 0), newest first, in the shape of the phone's messages.
  List<Map<String, Object?>> messages(int thread, int limit) {
    final t = threads[thread];
    if (t == null) return const [];
    final rows = t._recentRows(limit);
    return [
      for (final r in rows.reversed)
        {'id': r.id, 'kind': 'sms', 'address': t.address, 'body': r.body, 'date': r.at, 'outgoing': r.out, 'state': r.state, 'encrypted': true, 'via': 'net', 'notice': ?r.notice},
    ];
  }

  /// The row of [t] that is the message named [mid], where it is here already; null where it is new.
  ///
  /// It is the row kept under that name, whatever it says and whenever: another device may hold the message at another
  /// moment, or cut short. Else it is a row kept with no name (by a build from before names, or handed over by one)
  /// that says the same, the same way, near enough in time ([_sameMoment]; the nearest of those): that row takes the
  /// name, and is kept with it. A row under another name is never it, and neither is a line about a call.
  ///
  /// [state], where the message is not this device's to send (a copy of what another device of the account sent,
  /// Friends._mine): what one of ours that never went becomes, in place of being on its way again.
  ChatRow? _held(ChatThread t, String mid, String body, int at, {required bool out, String? state}) {
    if (t.isMaterialized) {
      ChatRow? near;
      Set<int>? times;
      for (final r in t._tail) {
        if (r.mid == mid) return r;
        if (r.mid != null || r.notice != null || r.out != out || r.body != body) continue;
        if (!_sameMoment(r.at, at, out: out, times: () => times ??= {for (final x in t._tail) x.at})) continue;
        if (near == null || (r.at - at).abs() < (near.at - at).abs()) near = r;
      }
      if (near == null) return null;
      near.mid = mid;
      // One of ours that never went is on its way again as this message: what becomes of it is said next ([textState]),
      // or it is taken back ([dropRow]). Or it went from another device of the account, and is kept from now.
      if (out && near.state == 'failed') {
        near.state = state ?? 'sending';
        if (near.handed) near.kept = _keptNow();
      }
      save();
      return near;
    }

    // Paged fast path: check tail first, then only cold pages whose Bloom filter may contain [mid],
    // and finally only cold pages whose time range overlaps the deduplication window.
    for (final r in t._tail) {
      if (r.mid == mid) return r;
    }
    final pages = t._pages!;
    for (var p = pages.length - 1; p >= 0; p--) {
      if (!pages[p].mightContainMid(mid)) continue;
      for (final r in pages[p].decodeRows()) {
        if (r.mid == mid) return r;
      }
    }

    final window = out ? sameMessageWithin : sameIncomingWithin;
    final minWindow = at - window;
    final maxWindow = at + window;
    Set<int>? times;
    Set<int> windowTimes() => times ??= t._timestampsInRange(minWindow - 1, maxWindow);

    ChatRow? near;
    var nearPage = -1;
    List<ChatRow>? nearPageRows;

    for (var p = 0; p < pages.length; p++) {
      final page = pages[p];
      if (page.maxAt < minWindow || page.minAt > maxWindow) continue;
      final decoded = page.decodeRows();
      for (final r in decoded) {
        if (r.mid != null || r.notice != null || r.out != out || r.body != body) continue;
        if (!_sameMoment(r.at, at, out: out, times: windowTimes)) continue;
        if (near == null || (r.at - at).abs() < (near.at - at).abs()) {
          near = r;
          nearPage = p;
          nearPageRows = decoded;
        }
      }
    }
    for (final r in t._tail) {
      if (r.mid != null || r.notice != null || r.out != out || r.body != body) continue;
      if (!_sameMoment(r.at, at, out: out, times: windowTimes)) continue;
      if (near == null || (r.at - at).abs() < (near.at - at).abs()) {
        near = r;
        nearPage = -1;
        nearPageRows = null;
      }
    }
    if (near == null) return null;
    near.mid = mid;
    if (out && near.state == 'failed') {
      near.state = state ?? 'sending';
      if (near.handed) near.kept = _keptNow();
    }
    if (nearPage >= 0 && nearPageRows != null) {
      t._replacePage(nearPage, nearPageRows);
    }
    save();
    return near;
  }

  /// Whether two rows that say the same, the same way, at [a] and at [b] can be one message, where no name tells:
  /// within [sameMessageWithin] of each other. For what a friend wrote, within [sameIncomingWithin] too, where the
  /// later of the two is a time this app made: just after what had been read ([_newsAt]), which is a millisecond after
  /// another row of the conversation ([times]: when each row here, and each handed over with it, was written).
  ///
  /// Two devices hold one message from a friend at two moments only that way: the friend's app stamps it, and the
  /// device it comes to keeps it later where it has read past that stamp already. Without that sign, two that say the
  /// same minutes apart are two messages ("ok", and "ok" again): taken for one, the second was handed to a device that
  /// had the first and was kept by nobody.
  static bool _sameMoment(int a, int b, {required bool out, required Set<int> Function() times}) {
    final apart = (a - b).abs();
    if (apart <= sameMessageWithin) return true;
    return !out && apart <= sameIncomingWithin && times().contains(max(a, b) - 1);
  }

  /// What friends write, kept here as [Friends] sends and receives it.
  /// [at] where it was written elsewhere (a copy from another device of the account, GMFB-21): put in its place.
  ///
  /// [mid]: the message's own name (its envelope's id), the same on every device of the account. One that is here
  /// already ([_held]) is kept once: the row it has is the answer and nothing is added, so its copy coming again, or
  /// after a catching up has handed it over, keeps nothing twice. With no name (said by a build from before), kept as
  /// it always was.
  ///
  /// [state]: where a row newly kept starts, in place of on its way: 'sent' for a copy of what another device of the
  /// account sent, which is not this device's to send (Friends._mine). One kept already stays as it stands: a copy
  /// that comes again takes no "delivered" back, and says nothing of one this device is still sending itself.
  int textOut(String address, String body, {int? at, String? mid, String? state}) {
    final t = threadWith(address);
    final name = mid == null || mid.isEmpty ? null : mid;
    final had = name == null ? null : _held(t, name, body, at ?? DateTime.now().millisecondsSinceEpoch, out: true, state: state);
    if (had != null) {
      // Answered all the same: what came before the answer has been read, however the answer came to be here (handed
      // over as a past message, it read nothing).
      if (had.out && t.readTo(had.at)) _changed(t.id);
      return had.id;
    }
    final row = ChatRow(id: _nextRow++, body: body, at: at ?? DateTime.now().millisecondsSinceEpoch, out: true, state: state ?? 'sending', mid: name, kept: _keptNow());
    if (at == null) {
      t._appendRow(row);
    } else {
      t._insertRowByTime(row);
    }
    t.draft = null;
    // Answered, here or on another device of the account (a copy, [at]): what came before the answer has been read.
    // A conversation answered on the phone used to stay unread on the computer for good.
    t.readTo(row.at);
    _changed(t.id);
    return row.id;
  }

  /// What became of a row from [textOut]: 'sent', 'delivered' or 'failed'.
  ///
  /// 'sent' is news only of a row still on its way. A message's copy passed back by another device of the account is
  /// the row it has already ([textOut]), and that device knows only that it went: one the friend's app has said it
  /// has stays delivered, and one given up on stays to be tried again.
  ///
  /// A row is kept from when it first went ([_keptNow], given again): until then it is handed to no other device
  /// ([history]), and an answer made while it was on its way would have passed it over for good, as kept before it.
  void textState(int id, String state) {
    final interned = internChatRowState(state);
    for (final t in threads.values) {
      final result = t._updateRowState(id, interned, _keptNow);
      if (result.found) {
        if (result.changed) _changed(t.id);
        return;
      }
    }
  }

  /// Takes back a row [textOut] made for words no route then took (Friends.sendText). Only one still on its way:
  /// where [textOut] answered with a row that was here already, that message went before, and it stays.
  void dropRow(int id) {
    for (final t in threads.values) {
      if (t._dropSendingRow(id)) {
        _changed(t.id);
        return;
      }
    }
  }

  /// A line about a call with [address] (GMFB-28: a missed call, a declined one, no answer). A missed call is unread.
  void callNote(String address, String body, int at, {required bool out}) {
    final t = threadWith(address);
    if (!out) at = _newsAt(t, at);
    t._appendRow(ChatRow(id: _nextRow++, body: body, at: at, out: out, state: out ? 'sent' : 'received', notice: 'call'));
    if (!out) _came(t, at);
    _changed(t.id);
  }

  /// Words from [address], written at [at]. [fresh]: they have just come from the friend, so they are news whatever
  /// their time says ([_newsAt]). Not fresh: a copy passed on by another device of the account (GMFB-21), which is
  /// unread only where it is newer than what the account has read ([ChatThread.readAt]); a copy of something read days
  /// ago on the phone used to arrive on a computer as unread.
  ///
  /// [mid]: the message's own name, as for [textOut]. One that is here already ([_held]) is not kept again, and
  /// nothing is made unread by it.
  ///
  /// Says when the message is kept at here (`at`: news may be kept later than it was stamped, and one here already
  /// stays where it has been), which its copy says to the account's other devices so every one of them holds it at
  /// the same moment; and whether a row was `added`, so the person is told of a message once
  /// (lib/standalone/overlay.dart).
  ({int at, bool added}) textIn(String address, String body, int at, {bool fresh = true, String? mid}) {
    final t = threadWith(address);
    final name = mid == null || mid.isEmpty ? null : mid;
    final had = name == null ? null : _held(t, name, body, at, out: false);
    if (had != null) return (at: had.at, added: false);
    if (fresh) at = _newsAt(t, at);
    // In its place by when it was written: a copy from another device of the account may come late (GMFB-21).
    final row = ChatRow(id: _nextRow++, body: body, at: at, out: false, state: 'received', mid: name, kept: _keptNow());
    t._insertRowByTime(row);
    _came(t, at);
    _changed(t.id);
    return (at: at, added: true);
  }

  /// When something that has just come from the friend is kept as written: at [at], as they stamped it, or just after
  /// what the account has read where their clock runs behind it. News is never at or before the read mark: said a
  /// minute "before" one's own last message, a friend's answer would arrive read (and unnotified), and stand above the
  /// message it answers. So a conversation is unread exactly where something from the friend is newer than its mark,
  /// on every device, and a mark that comes again or late ([readUpTo]) reads nothing it did not read the first time.
  int _newsAt(ChatThread t, int at) => at <= t.readAt ? t.readAt + 1 : at;

  /// Something from the friend came into [t], written at [at]: read as it comes where the conversation is open in
  /// front of the person (and the account's other devices are told), unread where it is newer than the mark.
  ///
  /// News, which is whatever is newer than the mark, brings an archived conversation back to the list, as a text
  /// brings one back on a phone (Store.setArchived in Messaging.kt, Store.backFromArchive): here nothing did, and a
  /// friend's answer in an archived conversation stayed in the archive unread. What the account has read already (a
  /// copy another device passes on) leaves it where it was put.
  void _came(ChatThread t, int at, {bool past = false}) {
    // Written after the person archived it is news too, though another device of theirs read it first: there it came
    // back as it was written, and the conversation is in the list or the archive on all of them alike.
    final archived = marks.of(ChatMark.archived, t.address) ?? 0;
    if (past && archived > 0 && at <= archived) {
      // Handed over by another device, and written before it was archived. Archived over there, it was there to be seen.
      // Archived here, where it had not come yet, it is news, and the other devices are told it is back.
      if (at > t.readAt && t.archived && marks.saidHere(ChatMark.archived, t.address)) {
        t.archived = false;
        marks.say(ChatMark.archived, t.address, false, from: t.newestIn);
      }
    } else if (at > t.readAt || (archived > 0 && at > archived)) {
      t.archived = false;
    }
    if (t.id == open) {
      if (t.readTo(at)) onRead?.call(t.address, t.readAt);
      return;
    }
    if (at > t.readAt) t.unread = true;
  }

  // --- read marks ---------------------------------------------------------------------------------------------------

  /// What each conversation is read up to: for this account's other devices (Friends.readKind, and with what a
  /// device catching up is handed). One never read is not among them.
  Map<String, int> readMarks() => {
        for (final t in threads.values)
          if (isUsername(t.address) && t.readAt > 0) t.address: t.readAt,
      };

  /// Another device of the account has read the conversation with [address] up to [at]: the mark here moves forward
  /// to it, never back, and the conversation is read where nothing from the friend is newer. True where anything
  /// changed. Only for a conversation held here or a friend of this account: no conversation is made for anyone else.
  bool readUpTo(String address, int at) {
    if (!isUsername(address) || at <= 0) return false;
    ChatThread? t;
    for (final x in threads.values) {
      if (x.address.toLowerCase() == address.toLowerCase()) t = x;
    }
    if (t == null && buddyAt(address) == null) return false;
    t ??= threadWith(address);
    if (!t.readTo(at)) return false;
    _changed(t.id);
    return true;
  }

  // --- a new device's history (GMFB-53), and what a device catching up is handed ------------------------------------

  /// Whether [address] is Notes to self and this device keeps them now ([notes]): they are handed over and taken as a
  /// friend's conversation is ([history], [keepHistory]).
  bool _notesHere(String address) => isNotes(address) && (notes?.call() ?? false);

  /// What this device holds of its conversations with friends by username, for another device of the account
  /// (Friends.historyKind): each conversation's address and its newest [most] messages, oldest written first. Beside
  /// each message, in step with `rows`: its own name where it has one (`ids`, [ChatRow.mid]), and when this device
  /// kept it (`kept`, [ChatRow.kept]; for a row from before kept times, when it was written).
  ///
  /// Only conversations with a friend of the account signed in now ([buddyAt]): a plain sign-out keeps the
  /// conversations on a device of its own, and they are never handed to whoever signs in next (review of GMFB-53).
  /// And Notes to self, where this device keeps them ([notes]): a conversation of the account's like the rest
  /// (lib/chat/notes_to_self.dart), which was in no handover. Lines about calls and messages that never went are left out,
  /// and take no place among the [most]; a conversation with nothing left in it is left out too.
  ///
  /// [keptSince] and [keptBefore], for a device catching up (Friends.sinceAsk): only what this device kept at or after
  /// the one and before the other, whenever it was written. Answered by when a message was written, a device was
  /// never handed one that had reached this device late. The [most] are counted after that: the newest written
  /// of what was kept in that time, so what came late is not crowded out by a conversation's newest messages kept
  /// long before.
  ///
  /// [most] null: all of it. A device catching up is answered so ([historyAnswer]): its answer is cut into rounds by
  /// when each message was kept (Friends._roundOf), each round saying how far back it reaches. Cut here by when they
  /// were written, a round would say it reached past messages it never held, and those were handed to nobody.
  List<({String address, List<PastRow> rows, List<String?> ids, List<int> kept})> history({int? most = historyMost, int? keptSince, int? keptBefore}) {
    final out = <({String address, List<PastRow> rows, List<String?> ids, List<int> kept})>[];
    if (most != null && most <= 0) return out;
    for (final t in threads.values) {
      if (!isUsername(t.address) || (buddyAt(t.address) == null && !_notesHere(t.address))) continue;
      final held = t._historyRows(most: most, keptSince: keptSince, keptBefore: keptBefore);
      if (held.isEmpty) continue;
      out.add((
        address: t.address,
        rows: [for (final r in held) (t: r.body, at: r.at, o: r.out)],
        ids: [for (final r in held) r.mid],
        kept: [for (final r in held) r.keptAt],
      ));
    }
    return out;
  }

  /// [history] as the `netHistory` call answers it (lib/sms.dart): `{a: address, r: rows}` for each conversation, a
  /// row `[words, when, 1 where ours, the message's own name or '', when this device kept it]`. What [pastRows] and
  /// [pastIds] read back. With neither time (a new device's history), each conversation's newest [historyMost]; with
  /// either (a device catching up), everything kept in that time.
  List<Map<String, Object?>> historyAnswer({int? keptSince, int? keptBefore}) => [
        for (final c in history(most: keptSince == null && keptBefore == null ? historyMost : null, keptSince: keptSince, keptBefore: keptBefore))
          {
            'a': c.address,
            'r': [
              for (var i = 0; i < c.rows.length; i++) <Object>[c.rows[i].t, c.rows[i].at, c.rows[i].o ? 1 : 0, c.ids[i] ?? '', c.kept[i]],
            ],
          },
      ];

  /// The lists in [j] that are a message handed over: `[words, when, 1 where ours, …]`. Anything else is passed over,
  /// by [pastRows] and [pastIds] alike, so the two stay in step.
  static List<List> _pastLists(Object? j) => [
        if (j is List)
          for (final r in j)
            if (r is List && r.length >= 3 && r[0] is String && r[1] is num) r,
      ];

  /// [PastRow]s from `[words, when, 1 where ours]` lists (as [history] is sent); anything else in [j] is passed over.
  static List<PastRow> pastRows(Object? j) => [
        for (final r in _pastLists(j)) (t: r[0] as String, at: (r[1] as num).toInt(), o: r[2] == 1 || r[2] == true),
      ];

  /// Each of those messages' own name, in step with [pastRows]: the fourth in its list, where a device that names
  /// messages put one there; null where it said none (a build from before names, or a row it holds without one).
  static List<String?> pastIds(Object? j) => [
        for (final r in _pastLists(j)) r.length > 3 && r[3] is String && (r[3] as String).isNotEmpty ? r[3] as String : null,
      ];

  /// How close in time two copies of one message can be and still be one: a row is stamped as it is kept, which on a
  /// device from before GMFB-53's fix was a moment before its copy's envelope.
  static const sameMessageWithin = 5000;

  /// How far apart two devices can hold one message a friend wrote: ten minutes, and only where the later of the two
  /// times is one this app made ([_sameMoment]). What has just come is kept just after what the account has read,
  /// where the friend's stamp says it is older ([_newsAt]: their clock runs behind, or it was a while on its way and
  /// something was said here meanwhile), and that is the time on the device it came to alone: another device holds the
  /// same message at the friend's stamp, or just after its own mark. With five seconds, as it was, such a message was
  /// kept twice by whichever device was handed the other's.
  static const sameIncomingWithin = 10 * 60 * 1000;

  /// The most messages of one conversation handed to a new device, and taken from one handover at a time.
  static const historyMost = Friends.historyMost;

  /// Whether [words] are a message cut short to fit a part of a handover (Friends.cutNote). It is kept, as the most
  /// this device has of the message, but under no name: named, it would be the message, and the whole of it would be
  /// passed over as here already when its copy came, where it has always been kept.
  static bool _cutShort(String words) => words.endsWith(Friends.cutNote);

  /// Whether [cut], a message cut short ([_cutShort]), is as much of [words] as fitted: [words] is the whole of it,
  /// or the same message cut somewhere else. A device hands on what it was handed, so the device that holds a long
  /// message whole is handed it back cut short by the one it gave it to, and kept that beside the message itself.
  static bool _cutOf(String cut, String words) {
    String start(String w) => _cutShort(w) ? w.substring(0, w.length - Friends.cutNote.length) : w;
    final a = start(cut), b = start(words);
    return a.isNotEmpty && b.isNotEmpty && (b.startsWith(a) || (_cutShort(words) && a.startsWith(b)));
  }

  /// Messages of the conversation with [address] that another device of the account holds (its [history]), kept here
  /// in their places by when they were written, each once, so two devices answering, or a copy that came live
  /// meanwhile, keep nothing twice. Only with a friend of this account, or Notes to self where this device keeps them
  /// (no conversation is made for anyone else), and [most] at most. Past messages, so nothing is made unread. How many
  /// were new.
  ///
  /// [ids]: each message's own name, in step with [rows]; null where the device that hands them over said none
  /// ([pastIds]). A message is here already where a row is kept under its name, whenever and however the two devices
  /// hold it. Or where the nearest row in time that says the same, the same way, is near enough ([_sameMoment]), is
  /// not what an earlier one of [rows] was, and the two are not each under a name of their own: that is the message,
  /// and where it had no name it takes the one it is handed over with. Anything else is new, kept under its name, and
  /// stands for itself alone, so two that say the same in one handover are two messages, and the same handover kept
  /// again keeps nothing. One cut short to fit its part is kept under no name ([_cutShort]), and not at all where the
  /// message it is cut from is here ([_cutOf]).
  ///
  /// By words and times alone, as it was, a message two devices held more than five seconds apart was kept twice,
  /// and "ok" said twice in five seconds was kept once.
  ///
  /// [readAt], where the device that hands them over says it (a build with read marks): what it has read the
  /// conversation up to, 0 where it never has. The mark here moves forward to it, and what is new here from the
  /// friend is unread where it is newer than the mark: a message that came while this device was closed and has been
  /// read nowhere is unread here too, where it used to arrive read. From a build that says none, nothing is made
  /// unread, as before.
  int keepHistory(String address, List<PastRow> rows, {int most = historyMost, int? readAt, List<String?>? ids}) {
    if (!isUsername(address) || (buddyAt(address) == null && !_notesHere(address))) return 0;
    if (rows.isEmpty) {
      if (readAt != null) readUpTo(address, readAt);
      return 0;
    }
    final t = threadWith(address);
    final limit = rows.length < most ? rows.length : most;

    // For paged threads, skip untouched leading pages strictly older than the handover's dedup window
    // and without any matching message id.
    var fromPage = -1;
    late final List<ChatRow> targetRows;
    if (t.isMaterialized) {
      targetRows = t._tail;
    } else {
      int? minInAt;
      final incomingIds = <String>[];
      for (var i = 0; i < limit; i++) {
        final p = rows[i];
        if (p.t.isEmpty) continue;
        if (minInAt == null || p.at < minInAt) minInAt = p.at;
        final said = ids != null && i < ids.length ? ids[i] : null;
        if (said != null && said.isNotEmpty) incomingIds.add(said);
      }
      if (minInAt == null) {
        if (readAt != null && t.readTo(readAt)) _changed(t.id);
        return 0;
      }
      final pages = t._pages!;
      final windowFloor = minInAt - sameIncomingWithin - 1;
      fromPage = pages.length;
      for (var p = 0; p < pages.length; p++) {
        final page = pages[p];
        var overlaps = page.maxAt >= windowFloor;
        if (!overlaps && incomingIds.isNotEmpty && page.midBloom != null) {
          for (final id in incomingIds) {
            if (page.mightContainMid(id)) {
              overlaps = true;
              break;
            }
          }
        }
        if (overlaps) {
          fromPage = p;
          break;
        }
      }
      targetRows = [
        for (var p = fromPage; p < pages.length; p++) ...pages[p].decodeRows(),
        ...t._tail,
      ];
    }

    // What is here, by its name and by its words and way: looked up, not searched for every row. A line about a call
    // is no message.
    final named = <String, ChatRow>{};
    final alike = <String, List<ChatRow>>{};
    for (final r in targetRows) {
      if (r.notice != null) continue;
      final name = r.mid;
      if (name != null) named[name] = r;
      alike.putIfAbsent('${r.out ? 1 : 0}${r.body}', () => []).add(r);
    }
    // The rows here that one of [rows] already is, found here or kept just now: each is one message of the handover.
    final taken = Set<ChatRow>.identity();
    final fresh = <ChatRow>[];
    var renamed = false;
    // When each row here, and each handed over, was written: a time a millisecond after one of them is a time this
    // app made ([_sameMoment]).
    Set<int>? written;
    Set<int> times() => written ??= {for (final r in targetRows) r.at, for (var i = 0; i < limit; i++) rows[i].at};
    for (var i = 0; i < limit; i++) {
      final p = rows[i];
      if (p.t.isEmpty) continue;
      final said = ids != null && i < ids.length ? ids[i] : null;
      final id = said == null || said.isEmpty ? null : said;
      final same = id == null ? null : named[id];
      if (same != null) {
        taken.add(same);
        continue;
      }
      final like = alike.putIfAbsent('${p.o ? 1 : 0}${p.t}', () => []);
      ChatRow? near;
      for (final r in like) {
        if ((id != null && r.mid != null) || taken.contains(r) || !_sameMoment(r.at, p.at, out: p.o, times: times)) continue;
        if (near == null || (r.at - p.at).abs() < (near.at - p.at).abs()) near = r;
      }
      // Cut short, and the message it is cut from is here (whole, or cut elsewhere): this device's own, handed back
      // by the device it was handed to. Looked for among every row: a message that long is rare.
      if (near == null && _cutShort(p.t)) {
        for (final r in targetRows) {
          if (r.notice != null || r.out != p.o || taken.contains(r) || !_cutOf(p.t, r.body) || !_sameMoment(r.at, p.at, out: p.o, times: times)) continue;
          if (near == null || (r.at - p.at).abs() < (near.at - p.at).abs()) near = r;
        }
        if (near != null) {
          taken.add(near);
          continue;
        }
      }
      if (near != null) {
        taken.add(near);
        if (id != null) {
          // The one row for that name in this handover, whether or not it keeps the name ([_cutShort]).
          named[id] = near;
          if (!_cutShort(near.body)) {
            near.mid = id;
            renamed = true;
          }
        }
        continue;
      }
      final row = ChatRow(id: _nextRow++, body: p.t, at: p.at, out: p.o, state: p.o ? 'sent' : 'received', mid: _cutShort(p.t) ? null : id, kept: _keptNow());
      fresh.add(row);
      like.add(row);
      taken.add(row);
      if (id != null) named[id] = row;
    }
    final marked = readAt != null && t.readTo(readAt);
    if (fresh.isEmpty) {
      if (renamed && fromPage >= 0) t._replaceFromPage(fromPage, targetRows);
      // Nothing new: the mark that moved is told to the screens, a name taken is only kept.
      if (marked) {
        _changed(t.id);
      } else if (renamed) {
        save();
      }
      return 0;
    }
    // In their places, once: put together and sorted by time (a stable sort keeps what was here before what came).
    final combined = [...targetRows, ...fresh];
    final all = nativeChronology(combined, (row) => row.at) ?? combined;
    if (identical(all, combined)) {
      final order = {for (var i = 0; i < all.length; i++) all[i]: i};
      all.sort((x, y) => x.at != y.at ? x.at.compareTo(y.at) : order[x]!.compareTo(order[y]!));
    }
    if (fromPage >= 0) {
      t._replaceFromPage(fromPage, all);
    } else {
      t._tail
        ..clear()
        ..addAll(all);
    }
    // Said by a build with read marks: what is new from the friend is unread where the account has not read that far.
    // Open in front of the person, it is read as it comes.
    if (readAt != null && fresh.any((r) => !r.out)) {
      _came(t, fresh.where((r) => !r.out).map((r) => r.at).reduce((a, b) => a > b ? a : b), past: true);
    }
    _changed(t.id);
    return fresh.length;
  }

  /// What offers [body] to the routes for the friend at [address], true where one took it: [Friends.sendText]. A
  /// test's own, where it has no routes.
  @visibleForTesting
  Future<bool> Function(String address, String body) sendBy = (address, body) => Friends.instance.sendText(address, body);

  /// To a friend by username: by the routes ([Friends.sendText] keeps it here as it goes). Pictures and groups are not
  /// carried this way yet.
  ///
  /// [tries] is more than one where the app may not be reaching its relay as this is asked, though it is about to:
  /// a reply written on a friend's notification with the app out of sight (lib/standalone/overlay.dart). Android cuts
  /// an app off the network seconds after it leaves the screen and lets it back only while it is given a moment's
  /// work (android HubPeek.soon), and an app started with no screen for the reply has not dialled yet. Offered once,
  /// such a reply was taken by no route and kept as not sent, a second before the relay was reached again (seen on
  /// the emulator, 2026-12-07). So it is offered again [every] so often until a route takes it, and kept as not sent
  /// only where none did in [tries]. Counted in tries, not time: Android may stop the app's clock between them.
  Future<int> send(String address, String body, {int tries = 1, Duration every = const Duration(seconds: 1)}) async {
    if (body.isEmpty) throw StateError('Only words can be sent to a friend by username yet');
    final t = threadWith(address);
    var taken = await sendBy(address, body);
    for (var n = 1; !taken && n < tries; n++) {
      await Future<void>.delayed(every);
      taken = await sendBy(address, body);
    }
    // Not taken by any route: nothing was kept on the way, so a failed row is kept here for it to show.
    if (!taken) {
      t._appendRow(ChatRow(id: _nextRow++, body: body, at: DateTime.now().millisecondsSinceEpoch, out: true, state: 'failed'));
      _changed(t.id);
    }
    return t.id;
  }

  /// The conversation is read on this device, up to its newest message: its mark moves there, and the account's other
  /// devices are told ([onRead]). Nothing where it is read that far already.
  void markRead(int thread) {
    final t = threads[thread];
    if (t == null) return;
    final was = t.unread;
    final moved = t.readTo(t.newest);
    if (was) t.unread = false;
    if (!was && !moved) return;
    _changed(t.id);
    onRead?.call(t.address, t.readAt);
  }

  void delete(Iterable<int> ids) {
    var any = false;
    for (final id in ids) {
      any = threads.remove(id) != null || any;
    }
    if (any) _changed(-1);
  }

  /// The person takes a message away, whatever became of it.
  void deleteRow(int id) {
    for (final t in threads.values) {
      if (t._deleteRow(id)) {
        _changed(t.id);
        return;
      }
    }
  }

  void archive(int thread, bool on) {
    final t = threads[thread];
    if (t == null) return;
    t.archived = on;
    marks.say(ChatMark.archived, t.address, on, from: t.newestIn);
    _changed(t.id);
  }

  /// Notes how the conversations stood before the person's word on them was kept. Notes to self are pinned by the app
  /// itself, so of those only their being unpinned is anybody's word.
  void findMarks() {
    for (final t in threads.values) {
      if (!isUsername(t.address)) continue;
      if (isNotes(t.address) ? !t.pinned : t.pinned) marks.found(ChatMark.pinned, t.address, t.pinned);
      if (t.muted) marks.found(ChatMark.muted, t.address, true);
      if (t.archived) marks.found(ChatMark.archived, t.address, true, at: t.newestIn);
    }
  }

  /// Takes the account's words on the conversations, each by its name in [ChatMarks]: the newer of it and this device's
  /// is what stands.
  void takeMarks(Map<String, int> said) {
    final fresh = {for (final e in said.entries) if (marks.take(e.key, e.value)) e.key};
    if (fresh.isEmpty) return;
    var changed = false;
    for (final t in threads.values) {
      if (ChatMark.values.any((m) => fresh.contains(ChatMarks.nameOf(m, t.address)))) changed = _marked(t) || changed;
    }
    if (changed) _changed(-1);
  }

  /// Puts [t] as the person said. An archive said before the friend last wrote is over, and is not put back.
  bool _marked(ChatThread t) {
    final pinned = marks.of(ChatMark.pinned, t.address), muted = marks.of(ChatMark.muted, t.address), archived = marks.of(ChatMark.archived, t.address);
    final was = (t.pinned, t.muted, t.archived);
    if (pinned != null) t.pinned = pinned > 0;
    if (muted != null) t.muted = muted > 0;
    if (archived != null && (archived < 0 || t.newestIn <= archived)) t.archived = archived > 0;
    return was != (t.pinned, t.muted, t.archived);
  }

  /// Sets a thread's 'pinned' or 'muted'; any other name changes nothing.
  void flag(String name, int thread, bool on) {
    final t = threads[thread];
    if (t == null) return;
    switch (name) {
      case 'pinned':
        t.pinned = on;
        marks.say(ChatMark.pinned, t.address, on);
      case 'muted':
        t.muted = on;
        marks.say(ChatMark.muted, t.address, on);
    }
    _changed(t.id);
  }

  String? draft(int thread) => threads[thread]?.draft;

  /// Keeps what is half written in a thread (nothing, where it is empty). Saved, but the screens are not told. The same
  /// words again change nothing: a conversation's page says its draft as it is left and as the cursor moves in it, and
  /// each time every conversation was written again.
  void setDraft(int thread, String text) {
    final t = threads[thread], next = text.isEmpty ? null : text;
    if (t == null || t.draft == next) return;
    t.draft = next;
    save();
  }

  /// Friends by username whose name or username has [query] in it, as the phone's contacts are searched.
  List<Map<String, String>> search(String query) {
    final q = query.toLowerCase().replaceAll('@', '');
    return [
      for (final b in buddies())
        if (b.state == 'yes' && (q.isEmpty || b.username.toLowerCase().contains(q) || b.name.toLowerCase().contains(q)))
          {'name': b.shown, 'address': addressOf(b.username)},
    ];
  }
}

/// One conversation with a friend by username, and everything written in it. Kept as JSON under short keys.
class ChatThread {
  ChatThread({required this.id, required this.address, int? made}) : made = made ?? DateTime.now().millisecondsSinceEpoch;

  final int id;

  /// The friend's `@username`.
  final String address;

  /// When the thread was made, in milliseconds: its place in the list until something is written.
  final int made;

  /// Cold older rows packed into compact pages (null once materialized or for small threads).
  /// Invariant: whenever [_pages] is non-null, both `_pages!` and `_tail` are non-empty.
  List<ChatRowPage>? _pages;

  /// All rows when [_pages] is null; newest tail rows when [_pages] is non-null.
  List<ChatRow> _tail = [];

  int _coldRowCount = 0;
  int _coldMinId = 0;
  int _coldMaxId = 0;
  int _coldMaxAt = 0;
  int _coldNewestInAt = 0;
  int _coldRawBytes = 0;
  int _maxExplicitKept = 0;

  /// What was written, oldest first. Accessing this materializes any cold pages into a single mutable list.
  List<ChatRow> get rows {
    final pages = _pages;
    if (pages == null) return _tail;
    final all = <ChatRow>[];
    for (final page in pages) {
      all.addAll(page.decodeRows());
    }
    all.addAll(_tail);
    _tail = all;
    _pages = null;
    _coldRowCount = _coldMinId = _coldMaxId = _coldMaxAt = _coldNewestInAt = _coldRawBytes = 0;
    return _tail;
  }

  /// Whether all rows of this thread are materialized as [ChatRow] instances in RAM.
  @visibleForTesting
  bool get isMaterialized => _pages == null;

  /// Number of cold pages currently held off the materialized row list.
  @visibleForTesting
  int get coldPageCount => _pages?.length ?? 0;

  /// Number of rows currently held in cold pages.
  @visibleForTesting
  int get coldRowCount => _coldRowCount;

  /// Total number of rows without materializing cold pages.
  int get _rowCount => _coldRowCount + _tail.length;
  bool get _hasRows => _coldRowCount > 0 || _tail.isNotEmpty;
  ChatRow? get _lastRow => _tail.isEmpty ? null : _tail.last;

  int get _estimatedJsonLength {
    var n = 128 + address.length + (draft?.length ?? 0) + _coldRawBytes;
    for (final r in _tail) {
      n += 72 + r.body.length + (r.mid?.length ?? 0);
    }
    return n;
  }

  ThreadWriteSnapshot _writeSnapshot() => ThreadWriteSnapshot(
        id: id,
        address: address,
        made: made,
        unread: unread,
        readAt: readAt,
        archived: archived,
        pinned: pinned,
        muted: muted,
        draft: draft,
        pages: _pages == null ? null : List<ChatRowPage>.of(_pages!),
        tail: List<ChatRow>.of(_tail),
      );

  void _recomputeColdSummary() {
    final pages = _pages;
    if (pages == null || pages.isEmpty) {
      _pages = null;
      _coldRowCount = _coldMinId = _coldMaxId = _coldMaxAt = _coldNewestInAt = _coldRawBytes = 0;
      return;
    }
    final first = pages.first;
    var count = 0;
    var minId = first.minId, maxId = first.maxId;
    var maxAt = first.maxAt;
    var newestIn = 0;
    var rawBytes = 0;
    for (final p in pages) {
      count += p.count;
      if (p.minId < minId) minId = p.minId;
      if (p.maxId > maxId) maxId = p.maxId;
      if (p.maxAt > maxAt) maxAt = p.maxAt;
      if (p.newestInAt > newestIn) newestIn = p.newestInAt;
      rawBytes += p.rawByteLength;
    }
    _coldRowCount = count;
    _coldMinId = minId;
    _coldMaxId = maxId;
    _coldMaxAt = maxAt;
    _coldNewestInAt = newestIn;
    _coldRawBytes = rawBytes;
  }

  void _ensureTail() {
    final pages = _pages;
    if (pages == null || _tail.isNotEmpty) return;
    if (pages.isEmpty) {
      _pages = null;
      _coldRowCount = _coldMinId = _coldMaxId = _coldMaxAt = _coldNewestInAt = _coldRawBytes = 0;
      return;
    }
    _tail = pages.removeLast().decodeRows();
    _recomputeColdSummary();
  }

  void _maybeCompactTail() {
    final pages = _pages;
    if (pages == null || _tail.length < chatRowTailCompactAt) return;
    final chunk = _tail.sublist(0, chatRowPageSize);
    if (anyRowHasLoneSurrogate(chunk)) return;
    pages.add(ChatRowPage.fromRows(chunk));
    _tail.removeRange(0, chatRowPageSize);
    _recomputeColdSummary();
  }

  void _appendRow(ChatRow row) {
    final k = row.kept;
    if (k != null && k > _maxExplicitKept) _maxExplicitKept = k;
    _tail.add(row);
    _maybeCompactTail();
  }

  void _insertRowByTime(ChatRow row) {
    final k = row.kept;
    if (k != null && k > _maxExplicitKept) _maxExplicitKept = k;
    final pages = _pages;
    if (pages == null || row.at >= _coldMaxAt) {
      final before = _tail.indexWhere((r) => r.at > row.at);
      if (before < 0) {
        _tail.add(row);
      } else {
        _tail.insert(before, row);
      }
      _maybeCompactTail();
      return;
    }
    // Insert into the earliest cold page containing a row with `r.at > row.at`.
    for (var p = 0; p < pages.length; p++) {
      if (pages[p].maxAt <= row.at) continue;
      final list = pages[p].decodeRows();
      final before = list.indexWhere((r) => r.at > row.at);
      if (before < 0) continue;
      list.insert(before, row);
      _replacePage(p, list);
      return;
    }
    final before = _tail.indexWhere((r) => r.at > row.at);
    if (before < 0) {
      _tail.add(row);
    } else {
      _tail.insert(before, row);
    }
    _maybeCompactTail();
  }

  void _replacePage(int index, List<ChatRow> updated) {
    final pages = _pages;
    if (pages == null) return;
    if (updated.isEmpty) {
      pages.removeAt(index);
      _recomputeColdSummary();
      _ensureTail();
      return;
    }
    if (anyRowHasLoneSurrogate(updated)) {
      // Fall back to full materialization if a lone surrogate enters a cold page.
      final all = <ChatRow>[];
      for (var i = 0; i < pages.length; i++) {
        all.addAll(i == index ? updated : pages[i].decodeRows());
      }
      all.addAll(_tail);
      _tail = all;
      _pages = null;
      _coldRowCount = _coldMinId = _coldMaxId = _coldMaxAt = _coldNewestInAt = _coldRawBytes = 0;
      return;
    }
    if (updated.length > chatRowPageSize * 2) {
      final mid = updated.length ~/ 2;
      pages
        ..removeAt(index)
        ..insertAll(index, [
          ChatRowPage.fromRows(updated.sublist(0, mid)),
          ChatRowPage.fromRows(updated.sublist(mid)),
        ]);
    } else {
      pages[index] = ChatRowPage.fromRows(updated);
    }
    _recomputeColdSummary();
  }

  void _replaceFromPage(int fromPage, List<ChatRow> updated) {
    final pages = _pages;
    if (pages == null) return;
    if (anyRowHasLoneSurrogate(updated)) {
      final all = <ChatRow>[];
      for (var i = 0; i < fromPage; i++) {
        all.addAll(pages[i].decodeRows());
      }
      all.addAll(updated);
      _tail = all;
      _pages = null;
      _coldRowCount = _coldMinId = _coldMaxId = _coldMaxAt = _coldNewestInAt = _coldRawBytes = 0;
      return;
    }
    pages.removeRange(fromPage, pages.length);
    if (updated.isEmpty) {
      _tail = [];
      _recomputeColdSummary();
      _ensureTail();
      return;
    }
    final keep = updated.length > chatRowTailKeep ? chatRowTailKeep : 1;
    final splitAt = updated.length > chatRowTailKeep * 2 ? updated.length - keep : 0;
    for (var i = 0; i < splitAt; i += chatRowPageSize) {
      final end = i + chatRowPageSize < splitAt ? i + chatRowPageSize : splitAt;
      pages.add(ChatRowPage.fromRows(updated.sublist(i, end)));
    }
    _tail = splitAt == 0 ? updated : updated.sublist(splitAt);
    _recomputeColdSummary();
  }

  bool _hasRow(int id) {
    for (final r in _tail) {
      if (r.id == id) return true;
    }
    final pages = _pages;
    if (pages == null || id < _coldMinId || id > _coldMaxId) return false;
    for (final p in pages) {
      if (id < p.minId || id > p.maxId) continue;
      for (final r in p.decodeRows()) {
        if (r.id == id) return true;
      }
    }
    return false;
  }

  ({bool found, bool changed}) _updateRowState(int id, String state, int Function() keptNow) {
    for (final r in _tail) {
      if (r.id != id) continue;
      if (state == 'sent' && r.state != 'sending') return (found: true, changed: false);
      final was = r.handed;
      r.state = state;
      if (!was && r.handed) {
        final k = keptNow();
        r.kept = k;
        if (k > _maxExplicitKept) _maxExplicitKept = k;
      }
      return (found: true, changed: true);
    }
    final pages = _pages;
    if (pages == null || id < _coldMinId || id > _coldMaxId) return (found: false, changed: false);
    for (var p = pages.length - 1; p >= 0; p--) {
      final page = pages[p];
      if (id < page.minId || id > page.maxId) continue;
      final list = page.decodeRows();
      for (final r in list) {
        if (r.id != id) continue;
        if (state == 'sent' && r.state != 'sending') return (found: true, changed: false);
        final was = r.handed;
        r.state = state;
        if (!was && r.handed) {
          final k = keptNow();
          r.kept = k;
          if (k > _maxExplicitKept) _maxExplicitKept = k;
        }
        _replacePage(p, list);
        return (found: true, changed: true);
      }
    }
    return (found: false, changed: false);
  }

  bool _dropSendingRow(int id) {
    for (var i = 0; i < _tail.length; i++) {
      if (_tail[i].id != id) continue;
      if (_tail[i].state != 'sending') return false;
      _tail.removeAt(i);
      _ensureTail();
      return true;
    }
    final pages = _pages;
    if (pages == null || id < _coldMinId || id > _coldMaxId) return false;
    for (var p = pages.length - 1; p >= 0; p--) {
      final page = pages[p];
      if (id < page.minId || id > page.maxId) continue;
      final list = page.decodeRows();
      for (var i = 0; i < list.length; i++) {
        if (list[i].id != id) continue;
        if (list[i].state != 'sending') return false;
        list.removeAt(i);
        _replacePage(p, list);
        return true;
      }
    }
    return false;
  }

  bool _deleteRow(int id) {
    final before = _tail.length;
    _tail.removeWhere((r) => r.id == id);
    if (_tail.length != before) {
      _ensureTail();
      return true;
    }
    final pages = _pages;
    if (pages == null || id < _coldMinId || id > _coldMaxId) return false;
    for (var p = pages.length - 1; p >= 0; p--) {
      final page = pages[p];
      if (id < page.minId || id > page.maxId) continue;
      final list = page.decodeRows();
      final pageBefore = list.length;
      list.removeWhere((r) => r.id == id);
      if (list.length != pageBefore) {
        _replacePage(p, list);
        return true;
      }
    }
    return false;
  }

  /// Count incoming messages since [readAt], retaining at most [limit] for
  /// the notification. Walk backwards in storage order. An older page may
  /// contain a late arrival, so timestamps never justify stopping early.
  HistoryRead notificationRows(int limit) {
    if (!useNativeCompute) return selectHistoryRows(rows, limit, readAt);
    final tail = nativeHistoryUnread(_tail, readAt, limit) ?? selectHistoryRows(_tail, limit, readAt);
    final pages = _pages;
    if (pages == null || _coldNewestInAt <= readAt) return tail;
    final shown = tail.rows;
    var total = tail.total;
    for (final page in pages.reversed) {
      if (page.newestInAt <= readAt || page.incomingMessages == 0) continue;
      if (shown.length == limit && page.minAt > readAt) {
        total += page.incomingMessages;
        continue;
      }
      final older = page.readRows(take: limit - shown.length, readAt: readAt);
      total += older.total;
      shown.insertAll(0, older.rows);
    }
    return (total: total, rows: shown);
  }

  /// Returns the newest [limit] rows (all rows when [limit] <= 0), oldest first, without materializing cold pages.
  List<ChatRow> _recentRows(int limit) {
    final pages = _pages;
    if (pages == null) {
      return limit > 0 && _tail.length > limit ? _tail.sublist(_tail.length - limit) : _tail;
    }
    if (limit > 0) {
      if (_tail.length >= limit) return _tail.sublist(_tail.length - limit);
      var need = limit - _tail.length;
      final slices = <List<ChatRow>>[_tail];
      for (var p = pages.length - 1; p >= 0 && need > 0; p--) {
        final decoded = pages[p].readRows(take: need).rows;
        slices.add(decoded);
        need -= decoded.length;
      }
      final out = <ChatRow>[];
      for (var i = slices.length - 1; i >= 0; i--) {
        out.addAll(slices[i]);
      }
      return out;
    }
    final all = <ChatRow>[];
    for (final p in pages) {
      all.addAll(p.decodeRows());
    }
    all.addAll(_tail);
    return all;
  }

  Set<int> _timestampsInRange(int minAt, int maxAt) {
    final out = <int>{};
    final pages = _pages;
    if (pages != null) {
      for (final p in pages) {
        if (p.maxAt < minAt || p.minAt > maxAt) continue;
        for (final r in p.decodeRows()) {
          out.add(r.at);
        }
      }
    }
    for (final r in _tail) {
      out.add(r.at);
    }
    return out;
  }

  List<ChatRow> _historyRows({int? most, int? keptSince, int? keptBefore}) {
    final pages = _pages;
    if (pages == null) {
      var held = [
        for (final r in _tail)
          if (r.handed && (keptSince == null || r.keptAt >= keptSince) && (keptBefore == null || r.keptAt < keptBefore)) r,
      ];
      if (most != null && held.length > most) held = held.sublist(held.length - most);
      return held;
    }

    // Initial handover (`most` bounded, no time filter): scan backwards from tail/newest pages until [most] rows found.
    if (keptSince == null && keptBefore == null && most != null) {
      final rev = <ChatRow>[];
      for (var i = _tail.length - 1; i >= 0 && rev.length < most; i--) {
        final r = _tail[i];
        if (r.handed) rev.add(r);
      }
      for (var p = pages.length - 1; p >= 0 && rev.length < most; p--) {
        if (pages[p].handedCount == 0) continue;
        final decoded = pages[p].decodeRows();
        for (var i = decoded.length - 1; i >= 0 && rev.length < most; i--) {
          final r = decoded[i];
          if (r.handed) rev.add(r);
        }
      }
      return rev.reversed.toList();
    }

    // Catch-up sync (`keptSince` / `keptBefore`): skip every page whose kept bounds cannot overlap.
    var held = <ChatRow>[];
    for (final p in pages) {
      if (p.handedCount == 0) continue;
      if (keptSince != null && p.maxKept < keptSince) continue;
      if (keptBefore != null && p.minKept >= keptBefore) continue;
      for (final r in p.decodeRows()) {
        if (r.handed && (keptSince == null || r.keptAt >= keptSince) && (keptBefore == null || r.keptAt < keptBefore)) {
          held.add(r);
        }
      }
    }
    for (final r in _tail) {
      if (r.handed && (keptSince == null || r.keptAt >= keptSince) && (keptBefore == null || r.keptAt < keptBefore)) {
        held.add(r);
      }
    }
    if (most != null && held.length > most) held = held.sublist(held.length - most);
    return held;
  }

  /// Something from the friend is here that has not been read, on this device or (as far as it has been told) any
  /// other of the account.
  bool unread = false;

  /// The read mark: everything written at or before this (ms, as the messages are stamped) has been read, on this
  /// device or another of the account. It only ever moves forward, so marks from several devices arrive in any order,
  /// any number of times, and every device ends at the same one.
  int readAt = 0;

  /// When the newest thing in it was written; when it was made, where nothing is.
  int get newest {
    if (_pages == null) {
      return _tail.isEmpty ? made : _tail.fold(_tail.last.at, (n, r) => r.at > n ? r.at : n);
    }
    var n = _coldMaxAt;
    for (final r in _tail) {
      if (r.at > n) n = r.at;
    }
    return n;
  }

  /// When the newest thing from the friend was written; 0 where nothing is.
  int get newestIn {
    var at = _pages == null ? 0 : _coldNewestInAt;
    for (final r in _tail) {
      if (!r.out && r.at > at) at = r.at;
    }
    return at;
  }

  /// Read up to [at]: the mark moves forward to it (never back), and the conversation is read where nothing from the
  /// friend is newer than the mark. True where the mark moved; one that comes again, or late, changes nothing.
  bool readTo(int at) {
    if (at <= readAt) return false;
    readAt = at;
    if (unread && newestIn <= readAt) unread = false;
    return true;
  }

  bool archived = false;
  bool pinned = false;
  bool muted = false;
  String? draft;

  Map<String, Object?> toJson() => {
        'id': id,
        'a': address,
        'm': made,
        'u': unread,
        'ra': readAt,
        'ar': archived,
        'p': pinned,
        'mu': muted,
        'd': draft,
        'rows': _pages == null
            ? [for (final r in _tail) r.toJson()]
            : [
                for (final p in _pages!) ...p.decodeJsonList(),
                for (final r in _tail) r.toJson(),
              ],
      };

  /// [header] carries only the live tail. The native loader already packed
  /// all older rows and accounted for explicit kept times on those pages.
  factory ChatThread.fromPacked(Map header, List<ChatRowPage> pages, int maxKept) {
    final t = ChatThread.fromJson(header);
    if (pages.isEmpty) return t;
    if (t._tail.length != chatRowTailKeep || anyRowHasLoneSurrogate(t._tail)) {
      throw const FormatException('Invalid packed tail');
    }
    t._pages = pages;
    t._maxExplicitKept = max(maxKept, t._maxExplicitKept);
    t._recomputeColdSummary();
    return t;
  }

  factory ChatThread.fromJson(Map j) {
    final t = ChatThread(id: (j['id'] as num).toInt(), address: '${j['a']}', made: (j['m'] as num?)?.toInt());
    t.unread = j['u'] == true;
    t.readAt = (j['ra'] as num?)?.toInt() ?? 0;
    t.archived = j['ar'] == true;
    t.pinned = j['p'] == true;
    t.muted = j['mu'] == true;
    t.draft = j['d'] as String?;
    final rawRows = (j['rows'] as List?) ?? const [];
    final decoded = <ChatRow>[];
    var maxExplicitKept = 0;
    for (final r in rawRows) {
      final row = ChatRow.fromJson(r as Map);
      final k = row.kept;
      if (k != null && k > maxExplicitKept) maxExplicitKept = k;
      decoded.add(row);
    }
    t._maxExplicitKept = maxExplicitKept;
    final packed = packRowsIfLarge(decoded);
    t._pages = packed.pages;
    t._tail = packed.tail;
    if (t._pages != null) t._recomputeColdSummary();
    return t;
  }
}
