import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' show addTearDown;
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/buddies.dart' show Buddy;
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show HubCarrier;
import 'package:ghost_messaging/net/switchboard.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_relay/hub.dart';
import 'package:uplink_core/uplink_core.dart' hide PastRow;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';

import 'hub_pair.dart';
import 'network.dart';

// A stand-in for the phone that Friends stands on (lib/friends/friends.dart, FriendsPort), on a network in memory
// (network.dart). For test/friends/friends_test.dart and the screens' pictures.
//
// The core, its network and the conversations with friends by username are the real ones, a device's own. What the tests look
// at of them here is what the device shows.

/// What was sent: to the address the peer was held under ([to]) and to whom by name ([id]); as a text where it cost something.
typedef Sent = ({String to, String id, Envelope envelope, bool sealed, bool text});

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
  /// [keys] are its own where another stand-in has it too.
  FakePort(this.me, {UsernameChats? chats, NetKeys? keys}) : _kept = chats {
    if (keys != null) _keys[me] = keys;
  }

  /// This phone's number.
  final String me;

  /// The one it writes to: nothing it sends to anyone else arrives.
  FakePort get other => _other!;
  set other(FakePort it) => _other = it;
  FakePort? _other;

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

  // The network ---------------------------------------------------------------------------------------------------------

  static MemoryHub? _relay;
  static MemoryHub _relayOfTest() {
    if (_relay == null) addTearDown(apart);
    return _relay ??= MemoryHub(Hub(now: Zone.current.bindCallback(clock.now)));
  }

  /// Those made from now on are on a relay of their own, which has nothing of what was before.
  static void apart() => _relay = null;

  /// This phone in the network.
  late final Device net = Device(
    _relayOfTest(),
    keys: keysAt(me),
    core: () => chats.seat,
    device: hubDevice,
    mine: NetCrypto.sha256(utf8.encode(me)),
    textsTo: (number) => number == _other?.me ? _other!.net : null,
  )
    ..fate = _fate
    ..onDial = ((pair) => pair.dropToApp = _isForAnother);

  /// Of an account's devices the relay hands what [other] writes to the one they write to: the rest have the copies.
  bool _isForAnother(Object said) {
    if (said is! List<int> || said[0] != 1 || _other == null) return false;
    return NetCrypto.hex(said.sublist(1, 17)) == other.net.id && other._other != null && !identical(other._other, this);
  }

  /// The key of the install at [address], and its name, which the routes and the record for that address know it by.
  static NetKeys keysAt(String address) => _keys[address] ??= NetKeys.fromScalar(NetCrypto.sha256(utf8.encode(address)));
  static String idAt(String address) => keysAt(address).id;
  static final _keys = <String, NetKeys>{};
  static NetKeys? _keysOf(String id) => _keys.values.where((it) => it.id == id).firstOrNull;

  /// The relay's route is up.
  bool get up => _up;
  bool _up = true;
  set up(bool up) {
    _up = up;
    if (_joined) unawaited(up ? net.hub.start() : net.hub.stop());
  }

  @override
  bool get internet => _joined && net.isUp;

  /// The relay hands what this phone sends the other to them; or keeps it, as for one who is away, until [otherBack].
  bool otherHere = true;

  /// It keeps it for them, and says that it waits for their relay.
  bool waits = false;

  /// It refuses what is sent to them, for this reason.
  String? refuses;

  /// It hands what it is given to a connection of the other's that has died: it says it passed it on, and nothing arrives or
  /// answers.
  bool lost = false;

  /// The same of the account's other device: it is away and what is sent the account's own name is kept until [twinBack]; its
  /// connection has died, for everything or for what [mineDrops] says; what [mineRefuses] says is refused, its mailbox full.
  FakePort? twin;
  bool twinAway = false, mineLost = false;
  bool Function(Envelope envelope)? mineDrops, mineRefuses;

  Fate _fate(Went it) {
    if (it.text) return Fate.goes;
    if (it.to == net.id) {
      if (mineRefuses?.call(it.envelope) ?? false) return Fate.refused;
      if (mineLost || (mineDrops?.call(it.envelope) ?? false)) return Fate.lost;
      return twinAway ? Fate.kept : Fate.goes;
    }
    if (it.to != _other?.net.id) return Fate.lost;
    net.refusal = refuses ?? 'full';
    if (waits) return Fate.waits;
    return refuses != null ? Fate.refused : lost ? Fate.lost : otherHere ? Fate.goes : Fate.kept;
  }

  /// The other phone's app opens, or the account's other device: what the relay kept is handed over, and each is answered.
  void otherBack() {
    otherHere = true;
    net.letOn(to: other.net.id);
  }

  void twinBack() {
    twinAway = false;
    net.letOn(to: net.id);
  }

  /// The account's relay lost what it had for the other device before it came back.
  void loseMine() => net.loseKept(to: net.id);

  /// The routes changed (one came up): what Friends listens for.
  void bump() {
    _meet();
    _changed.value++;
  }

  final _changed = ValueNotifier<int>(0);
  @override
  late final Listenable changed = Listenable.merge([_changed, net.hub.state]);

  /// What was sent to others, what to this account's other devices that the relay took, and what was kept for each.
  List<Sent> get sent => [
    for (final it in net.went)
      if (it.to != net.id) (to: net.byId(it.to)?.address ?? '', id: it.to, envelope: it.envelope, sealed: it.sealed, text: it.text),
  ];
  List<Envelope> get mineSent => [for (final it in net.went) if (it.to == net.id && net.wasTaken(it)) it.envelope];
  Iterable<Envelope> get held => net.onTheWay.where((it) => it.to != net.id).map((it) => it.envelope);
  Iterable<Envelope> get mineHeld => net.onTheWay.where((it) => it.to == net.id).map((it) => it.envelope);

  /// The empty texts that were sent, to whom by name and to which number.
  final woken = <({String id, String to})>[];
  @override
  void wake(String id, String address) => woken.add((id: id, to: address));

  /// The most a packet on the hub or the direct route carries, less sealing's few bytes: what is longer goes by no route.
  static const routeMost = HubCarrier.maxPacket - 64;

  /// Sends something to the account's other devices, as any part of the app does.
  Future<Delivery> sendMine(Envelope envelope) async {
    _join();
    await net.connect();
    return net.board!.sendToOwn(envelope, key: net.mine, hubOnly: true);
  }

  /// [envelope] arrives at this phone from [from], as a resend would bring it.
  void arriveAgain(String from, Envelope envelope) => arriveFrom(idAt(from), from, envelope);

  /// [envelope] arrives sealed by the install named [id], which the routes hold under [address]: on Android, a member of a group
  /// under whatever its admin wrote. 'mine' is the account's own, and [device] the one of its devices the hub says sent it.
  void arriveFrom(String id, String address, Envelope envelope, {String? device}) {
    final by = id == 'mine' ? net.keys : _keysOf(id)!;
    if (id != 'mine') heldUnder.putIfAbsent(id, () => address);
    _meet();
    net.given(by, envelope, device: device);
  }

  void stand(String address, {String state = 'on', String friend = '', bool hasGhost = true}) {
    book[address] = E2eState(address: address, state: state, friend: friend, hasGhost: hasGhost, id: idAt(address));
    if (_open) chats.directoryChanged();
    if (_joined) bump();
  }

  /// The address the routes hold an install under, where that is not its record's.
  final heldUnder = <String, String>{};

  /// The routes reach whoever encryption is on with, by the name of their key, under the address of their record; and on
  /// Android a member of a group ([arriveFrom]).
  void _meet() {
    if (!_joined) return;
    final all = {for (final s in book.values) if (s.on) ?s.id: s.address, ...heldUnder};
    for (final MapEntry(key: id, value: address) in all.entries) {
      if (_keysOf(id) case final keys? when net.byId(id)?.address != address) net.knows(keys, address: address);
    }
    for (final it in net.people.toList()) {
      if (!all.containsKey(it.id)) net.forgets(it.id);
    }
    net.hub.watch([for (final it in net.people) it.id]);
  }

  /// Whether a relay answers where the app would look for one.
  bool answers = false;

  final dropped = <int>[];
  final keysSent = <String>[];

  /// The relay this device is signed in on.
  @override
  String relay = 'wss://relay.test/hub';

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
    seat: makesCore(),
  );
  @protected
  AppCore makesCore() => AppCore(now: () => _zone.run(clock.now), timer: (after, then) => _zone.run(() => Timer(after, then)));

  /// The conversations of an app that is there already.
  final UsernameChats? _kept;

  StreamSubscription<ChatList>? _shown;
  bool _open = false;

  /// The device's core, with its conversations: the same one for as long as the device is there, however often its app is
  /// closed and opened.
  @override
  AppCore get seat {
    if (!_open) unawaited(open());
    return chats.seat;
  }

  /// The same, whose conversations are not open yet.
  AppCore get unopened {
    _join();
    return chats.seat;
  }

  /// Comes into the network, not connected yet.
  @protected
  void joins() => net.use(net.relay);
  bool _joined = false;

  void _join() {
    if (!_joined) {
      joins();
      _joined = true;
    }
    _meet();
    if (_up) unawaited(net.hub.start());
  }

  /// Opens the conversations, with what [record] has of them in the form from before the core kept them, and connects.
  Future<void> open({Map<String, Object?>? record}) {
    unawaited(_shown?.cancel());
    var opened = Future<void>.value();
    _open = true;
    _join();
    if (_kept == null) {
      chats.seat.onNotice = (thread, words, {score}) => _notices.add((thread: thread, words: words, tune: score as String?));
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
  List<({String address, String words, String? tune})> get told => [for (final it in _notices) (address: chats[it.thread]!.address, words: it.words, tune: it.tune)];
  final _notices = <({int thread, String words, String? tune})>[];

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

  /// How many times the records were read.
  int statesRead = 0;

  /// They are read once the relay is there, where it is: friends have begun on a device that is connected.
  @override
  Future<List<E2eState>> states() async {
    statesRead++;
    _meet();
    if (_up && _joined && !net.relay.down) await net.connect();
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
  Future<bool> probe() async => answers;
}
