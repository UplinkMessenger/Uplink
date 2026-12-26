import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/buddies.dart' show Buddy;
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:uplink_core/uplink_core.dart' hide PastRow;
import 'package:uplink_routes/carrier.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show HubCarrier;
import 'package:ghost_messaging/net/own_room.dart' show OwnRoom;
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/sms.dart';

// A stand-in for what Friends stands on (lib/friends/friends.dart, FriendsPort): the routes and the phone of one
// install, with what it sends handed to another's. For test/friends/friends_test.dart and the screens' pictures.
//
// The core and the conversations with friends by username are the real ones, a device's own. What the tests look at of
// them here is what the device shows.

/// What was sent: to the address the peer was held under ([to]) and to whom by name ([id]).
typedef Sent = ({String to, String id, Envelope envelope, bool metered, bool sealed, Set<String>? only});

/// A message a conversation has: its words, when it was written, and whether it is the person's own.
typedef PastRow = ({String t, int at, bool o});

/// What the devices of an account say to one another, by the kinds of envelope: a copy of a message; what has been read; a new
/// device's asking for the past, the past, and that it had all of it; and a device's asking for what it missed, for the rest
/// of a long answer, and the end of one.
abstract final class Own {
  static const copy = 'mine', read = 'mine-read';
  static const historyAsk = 'mine-ask', past = 'mine-past', historyGot = 'mine-got';
  static const since = 'mine-since', more = 'mine-more', end = 'mine-end';
}

class FakePort implements FriendsPort {
  FakePort(this.me, {UsernameChats? chats}) : _kept = chats;

  /// This phone's number.
  final String me;
  late FakePort other;

  /// Where this phone stands with the other, as android E2e keeps it.
  final Map<String, E2eState> book = {};

  /// The phone keeps the records for numbers; every other device of the account doesn't.
  @override
  bool numbers = true;

  /// The installs in this device's list of friends by username, whatever each stands at.
  final buddies = <String>{};
  @override
  List<String> get listed => buddies.toList();
  @override
  List<String> blocked = [];

  /// The relay server's route is up; the other phone is connected to it; it takes what it is given.
  bool up = true;
  bool otherHere = true;
  bool refuses = false;
  bool answers = false;

  /// Where set, the relay refuses what is sent with these words, as the hub route says why (their relay can't be
  /// reached from yours, and the like).
  String? refusedWhy;

  /// The relay server hands what it is given to a connection of the other's that has died: it says it passed it on,
  /// and nothing arrives or answers (what happened in the live test, 2026-11-15).
  bool lost = false;

  /// The routes changed (one came up): what Friends listens for.
  void bump() => _changed.value++;

  final sent = <Sent>[];
  final held = <Envelope>[];
  final dropped = <int>[];
  final keysSent = <String>[];
  final _in = StreamController<Received>.broadcast();
  final _acks = StreamController<String>.broadcast();
  final _changed = ValueNotifier<int>(0);

  /// The name of the install at [address], as its key would give it: what the record for that address names, and
  /// what the routes know it by.
  static String idAt(String address) => 'name-of-$address';

  void stand(String address, {String state = 'on', String friend = '', bool hasGhost = true}) {
    book[address] = E2eState(address: address, state: state, friend: friend, hasGhost: hasGhost, id: idAt(address));
    if (_open) chats.directoryChanged();
    _changed.value++;
  }

  /// The address the routes hold an install under, where that is not its record's.
  final heldUnder = <String, String>{};

  /// The routes reach whoever encryption is on with, by the name of their key, under the address of their record; and on
  /// Android a member of a group ([arriveFrom]).
  @override
  Peer? peer(String id) {
    for (final s in book.values) {
      if (s.on && s.id == id) return Peer(id: id, key: Uint8List(32), address: heldUnder[id] ?? s.address);
    }
    return heldUnder.containsKey(id) ? Peer(id: id, key: Uint8List(32), address: heldUnder[id]) : null;
  }

  @override
  bool get internet => up;

  /// What was sent to this account's other devices (GMFB-21), and the other device of this account where there is one.
  final mineSent = <Envelope>[];
  FakePort? twin;

  /// The most a packet on the hub or the direct route carries (HubCarrier.maxPacket), less sealing's few bytes: what is
  /// longer goes by no route, as the switchboard finds (GMFB-53's review, H2).
  static const routeMost = HubCarrier.maxPacket - 64;

  /// Where set, every packet to the account's own devices is refused (the relay's mailbox for them full).
  bool mineRefused = false;

  /// Where set, what it answers true for is refused the same way, and the rest goes.
  bool Function(Envelope envelope)? mineRefuses;

  /// What went by the hub alone ([sendMine]'s hubOnly), by envelope id.
  final hubOnly = <String>{};

  /// The account's other device is away (its app closed): the relay keeps what is sent to the account's own name
  /// ([mineHeld]) and says so, as services/relay/lib/hub.dart does while no other connection of the name is there, until
  /// [twinBack] hands it over, oldest first.
  bool twinAway = false;
  final mineHeld = <Envelope>[];

  /// The relay hands what is sent to the account's own name to a connection of the other device's that has died without
  /// closing (a lid shut, an app frozen in the background: up to a minute before the relay's ping finds out): it says
  /// it passed it on, and nothing arrives or answers.
  bool mineLost = false;

  /// Where set, what it answers true for goes the same way, and the rest arrives.
  bool Function(Envelope envelope)? mineDrops;

  /// The account's other device says it has the envelope [id], late: after the route had said only that it passed it on.
  void ackMine(String id) => _acks.add(id);

  /// How each thing sent to the account's own devices was to reach those on another relay ([sendMine]'s room: `kept`,
  /// `live` or not at all), by envelope id; and what went by the account's own room alone ([sendMine]'s relay false),
  /// which reaches the other device as the room hands it over ([OwnRoom.liveId]).
  final rooms = <String, String?>{};
  final roomOnly = <String>{};

  /// The relay this device is signed in on.
  @override
  String relay = 'wss://relay.test/hub';

  @override
  Future<Delivery> sendMine(Envelope envelope, {bool hubOnly = false, String? room, bool relay = true}) async {
    if (!relay && room == null) return Delivery(envelope.id, tried: const ['not in the account\'s own room']);
    if (envelope.encode().length > routeMost) return Delivery(envelope.id, tried: const ['too big for any route']);
    if (mineRefused || (mineRefuses?.call(envelope) ?? false)) return Delivery(envelope.id, tried: const ['hub: nak full']);
    mineSent.add(envelope);
    rooms[envelope.id] = room;
    if (hubOnly) this.hubOnly.add(envelope.id);
    final t = twin;
    if (t == null) return Delivery(envelope.id, tried: const ['no account here']);
    if (!relay) {
      // By the room alone: live to the other device where it is there, and nothing kept for it where it is not.
      roomOnly.add(envelope.id);
      if (twinAway || mineLost || (mineDrops?.call(envelope) ?? false)) return Delivery(envelope.id, via: OwnRoom.liveId, handed: Handed.passed);
      _handToTwin(t, envelope, via: OwnRoom.liveId);
      return Delivery(envelope.id, via: OwnRoom.liveId, handed: Handed.passed, acked: envelope.ack);
    }
    if (mineLost || (mineDrops?.call(envelope) ?? false)) return Delivery(envelope.id, via: 'hub', handed: Handed.passed);
    if (twinAway) {
      mineHeld.add(envelope);
      return Delivery(envelope.id, via: 'hub', handed: Handed.held);
    }
    _handToTwin(t, envelope);
    // The other device's routes answer what they open (lib/net/switchboard.dart), as a friend's do.
    return Delivery(envelope.id, via: 'hub', handed: Handed.passed, acked: envelope.ack);
  }

  // As the hub hands it: with the device that sent it (services/relay/lib/hub.dart toPeerFromDevice).
  void _handToTwin(FakePort t, Envelope envelope, {String via = 'hub'}) =>
      t._in.add(Received(Peer(id: 'mine', key: Uint8List(32)), envelope, via, arrived: Arrived(via, Uint8List(0), device: hubDevice)));

  /// The account's other device comes back: it is handed what the relay kept for it, oldest first, and answers each.
  void twinBack() {
    twinAway = false;
    final t = twin;
    if (t == null) return;
    for (final e in List.of(mineHeld)) {
      _handToTwin(t, e);
      if (e.ack) _acks.add(e.id);
    }
    mineHeld.clear();
  }

  @override
  bool isMine(Peer peer) => peer.id == 'mine';

  /// This device's number on the account's list (GMFB-53), and the devices the account lists now (all, where null).
  String device = 'device-${_n++}';
  static int _n = 0;
  Set<String>? onList;
  bool signedIn = true;

  @override
  ({String device, String name})? get thisDevice => signedIn ? (device: device, name: 'Device $device') : null;

  /// This device's name on the hub, which the hub vouches for on what it sends its account's own name.
  String get hubDevice => 'hub-$device';

  /// The account's list as a device holding its key reads it (null: one that can't, a browser).
  List<String>? listing;

  @override
  Future<String?> vouch(String d, String hub) async => (onList?.contains(d) ?? true) && hub == 'hub-$d' ? 'Device $d' : null;

  @override
  Future<List<String>?> listedDevices() async => listing;

  // --- the conversations --------------------------------------------------------------------------------------------

  /// What the conversations with friends by username held before this device's app was opened; when it kept a message of
  /// them, where that is not when it was written (one that reached it late), by its conversation's address and its words;
  /// and up to when each has been read.
  final pastHeld = <String, List<PastRow>>{};
  final pastHeldLate = <String, int>{};
  final pastRead = <String, int>{};

  /// Friends by username beside those of [book] and those there is something of.
  final _names = <String>{};
  void knows(Iterable<String> names) {
    _names.addAll(names);
    if (_open) chats.directoryChanged();
  }

  // The time of the test that made this, wherever the core runs.
  final _zone = Zone.current;
  late final chats = _kept ?? UsernameChats(
    base: 1 << 20,
    buddies: () => [
      for (final name in {...book.keys, ...pastHeld.keys, ...?twin?.pastHeld.keys, ..._names})
        if (name.startsWith('@')) Buddy.fromJson({'u': name.substring(1), 'i': idAt(name), 'k': base64Encode(List.filled(65, 4)), 's': 'yes'})!,
    ],
    seat: AppCore(now: () => _zone.run(clock.now), timer: (after, then) => _zone.run(() => Timer(after, then))),
  );

  /// The conversations of an app that is there already.
  final UsernameChats? _kept;

  StreamSubscription<ChatList>? _shown;
  bool get _open => _shown != null;

  /// The device's core, with its conversations: the same one for as long as the device is there, however often its app is
  /// closed and opened.
  @override
  AppCore get seat {
    if (!_open) unawaited(open());
    return chats.seat;
  }

  /// Opens the conversations, with what [record] has of them in the form from before the core kept them.
  Future<void> open({Map<String, Object?>? record}) {
    unawaited(_shown?.cancel());
    var opened = Future<void>.value();
    if (_kept == null) {
      chats.seat.onNotice = (thread, words, {score}) => told.add((address: chats[thread]!.address, words: words, tune: score as String?));
      opened = chats.open(record: utf8.encode(jsonEncode(record ?? _record())));
    }
    _shown = chats.seat.running.chats().listen(_look);
    return opened;
  }

  /// Each conversation's messages, in the order the device shows them, and whether each is the person's own.
  Future<Map<String, List<(String, bool)>>> said() async => {
    for (final chat in chats.all)
      if (chat.last != null) chat.address: [for (final row in (await chats.messages(chat.id, 0)).reversed) (row['body'] as String, row['outgoing'] as bool)],
  };

  /// The list of conversations as the device shows it: each with its last line, the newest first.
  Future<List<(String, String)>> sidebar() async => [for (final chat in await chats.sorted()) (chat.address, '${chats.conversation(chat)['snippet']}')];

  Map<String, Object?> _record() {
    var id = chats.base;
    return {
      'threads': [
        for (final address in {...pastHeld.keys, ...pastRead.keys})
          {
            'id': ++id,
            'a': address,
            'ra': pastRead[address] ?? 0,
            'u': pastHeld[address]?.any((r) => !r.o && r.at > (pastRead[address] ?? 0)) ?? false,
            'rows': [
              for (final r in pastHeld[address] ?? const <PastRow>[])
                {'i': ++id, 'b': r.t, 't': r.at, 'o': r.o, 's': r.o ? 'sent' : 'received', 'k': pastHeldLate['$address|${r.t}'] ?? r.at},
            ],
          },
      ],
      'next': id + 1,
    };
  }

  /// Each conversation's rows as they are now, the oldest first, and up to when it has been read.
  final _rows = <String, List<ChatRow>>{};
  Map<String, int> readAt = {};
  final _readHere = <String, int>{};

  Future<void> _look(ChatList list) async {
    for (final chat in list.chats) {
      if (chat.readAt > (readAt[chat.address] ?? 0)) {
        readAt[chat.address] = chat.readAt;
        if (!list.whole && chat.readAt != _readHere[chat.address]) marksKept.add((address: chat.address, at: chat.readAt));
      }
      final rows = await chats.seat.running.chatRows(chat.id, 0);
      _rows[chat.address] = rows.reversed.toList();
    }
  }

  /// What is new since the app was first opened.
  Iterable<(String, ChatRow)> get _new sync* {
    for (final MapEntry(key: address, value: rows) in _rows.entries) {
      for (final r in rows) {
        if (!(pastHeld[address]?.contains((t: r.body, at: r.at, o: r.out)) ?? false)) yield (address, r);
      }
    }
  }

  Iterable<(String, ChatRow)> _inOrder(bool out) => _new.where((it) => it.$2.out == out).toList()..sort((a, b) => a.$2.id.compareTo(b.$2.id));

  /// What the person wrote on any device, by its row; what came, in the order it did; and all that is new, by the
  /// conversation and by when it was written.
  Map<int, ({String address, String words, String state})> get rows => {
    ..._texts,
    for (final (address, r) in _inOrder(true)) r.id: (address: address, words: r.body, state: r.state.name),
  };
  List<({String address, String words})> get came => [..._textsIn, for (final (address, r) in _inOrder(false)) (address: address, words: r.body)];
  Map<String, List<PastRow>> get pastKept {
    final all = <String, List<PastRow>>{};
    for (final (address, r) in _new) {
      (all[address] ??= []).add((t: r.body, at: r.at, o: r.out));
    }
    return all;
  }

  /// When each message of the person's own was written.
  List<int> get keptAt => [for (final (_, r) in _inOrder(true)) r.at];

  /// What the person was told of as it came, and the callsign's score it was told with.
  final told = <({String address, String words, String? tune})>[];

  /// Whether each of [came] was told, as news is; and the score each was told with.
  List<bool> get cameFresh => [for (final it in came) told.any((t) => t.words == it.words && t.address == it.address)];
  List<String?> get cameScores => [for (final it in told) it.tune];

  /// Every mark another device of the account sent that moved the one here.
  final List<({String address, int at})> marksKept = [];

  /// Has this device hold [rows] of a conversation from now on, which none of the account's others was given.
  Future<void> hold(String address, List<PastRow> rows) => seat.running.chatKeepHistory(
    address: address,
    rows: [for (final r in rows) (body: r.t, at: r.at, out: r.o, mid: '', kept: 0)],
  );

  /// The person reads the conversation with [address] on this device up to [at].
  Future<void> read(String address, int at) => readAll({address: at});
  Future<void> readAll(Map<String, int> marks) async {
    for (final device in [this, ?twin]) {
      device.knows(marks.keys);
    }
    _readHere.addAll(marks);
    for (final MapEntry(key: address, value: at) in marks.entries) {
      await seat.running.chatReadUpTo(address, at);
      unawaited(seat.running.friendsRead(address, at));
    }
  }

  @override
  Future<Delivery> send(Peer peer, Envelope envelope, {bool metered = false, bool sealed = true, Set<String>? only}) async {
    sent.add((to: peer.address ?? '', id: peer.id, envelope: envelope, metered: metered, sealed: sealed, only: only));
    // A data text: on its way, and nothing more is known.
    if (only != null && only.contains('sms')) return Delivery(envelope.id, via: 'sms', handed: Handed.passed);
    // Someone who is not the other phone (a member of a group, in a test): the relay takes it, and that is all.
    if (peer.id != idAt(other.me)) return Delivery(envelope.id, via: 'hub', handed: Handed.passed);
    final why = refusedWhy;
    if (why != null) return Delivery(envelope.id, tried: ['hub: $why']);
    if (!up || refuses) {
      if (!metered) return Delivery(envelope.id, tried: const ['hub: not up']);
      other._arrive(me, envelope, sealed);
      return Delivery(envelope.id, via: 'sms', handed: Handed.passed);
    }
    if (lost) return Delivery(envelope.id, via: 'hub', handed: Handed.passed);
    if (!otherHere) {
      held.add(envelope);
      return Delivery(envelope.id, via: 'hub', handed: Handed.held);
    }
    other._arrive(me, envelope, sealed);
    return Delivery(envelope.id, via: 'hub', handed: Handed.passed, acked: envelope.ack);
  }

  /// [envelope] arrives at this phone again from [from], as a resend would bring it.
  void arriveAgain(String from, Envelope envelope) => _arrive(from, envelope, true);

  void _arrive(String from, Envelope envelope, bool sealed) => _in.add(Received(Peer(id: idAt(from), address: from), envelope, 'hub', sealed: sealed));

  /// [envelope] arrives sealed by the install named [id], which the routes hold under [address]: on Android, a member of
  /// a group under whatever its admin wrote.
  /// [device]: the device of this account the hub says sent it (one's own name only). [via]: the route it came by.
  void arriveFrom(String id, String address, Envelope envelope, {String? device, String via = 'hub'}) {
    if (id != 'mine') heldUnder.putIfAbsent(id, () => address);
    _in.add(Received(Peer(id: id, key: Uint8List(32), address: address), envelope, via, arrived: device == null ? null : Arrived(via, Uint8List(0), device: device)));
  }

  /// The other phone's app opens: what the relay server kept is handed over, and each is answered.
  void otherBack() {
    otherHere = true;
    for (final e in held) {
      other._arrive(me, e, true);
      _acks.add(e.id);
    }
    held.clear();
  }

  @override
  Stream<Received> get received => _in.stream;
  @override
  Stream<String> get acked => _acks.stream;

  /// How many times the records were read.
  int statesRead = 0;

  @override
  Future<List<E2eState>> states() async {
    statesRead++;
    return book.values.toList();
  }

  /// What [setFriend] was asked, in order.
  final friendSets = <({String address, String state})>[];

  @override
  Future<void> setFriend(String address, String state) async {
    friendSets.add((address: address, state: state));
    final s = book[address];
    if (s == null) return;
    book[address] = s.withFriend(state);
  }

  @override
  Future<void> offerKeys(String address) async {
    keysSent.add(address);
    // android E2e.offered: on where their key is already here, waiting for it where it is not.
    final s = book[address];
    book[address] = E2eState(address: address, state: s?.state == 'pending' ? 'on' : 'offered', friend: s?.friend ?? '', hasGhost: true, id: s?.id ?? idAt(address));
  }

  /// What the phone keeps of friends by number: what goes, by its row, and what came.
  final _texts = <int, ({String address, String words, String state})>{};
  final _textsIn = <({String address, String words})>[];

  @override
  Future<int> storeOut(String address, String words, {int? at, String? id}) async {
    final row = _texts.length + 1;
    _texts[row] = (address: address, words: words, state: 'sending');
    return row;
  }

  @override
  Future<void> rowState(int id, String state) async => _texts[id] = (address: _texts[id]!.address, words: _texts[id]!.words, state: state);
  @override
  Future<void> dropRow(int id) async {
    _texts.remove(id);
    dropped.add(id);
  }

  /// The phone keeps a text as often as it is told to, whatever its name (android Friends.storeIn).
  @override
  Future<void> storeIn(String address, String words, int at, {String? id, String? score}) async => _textsIn.add((address: address, words: words));

  @override
  Listenable get changed => _changed;
  @override
  Future<bool> probe() async => answers;

  /// The addresses whose last packet the relay said waits on it for their relay (each install named as [idAt] names it).
  final Set<String> waiting = {};
  @override
  bool waitingAtRelay(String id) => waiting.any((address) => idAt(address) == id);
}
