import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

import '../account/account.dart' show Account;
import '../account/strangers.dart';
import '../app_core.dart';
import '../app_state.dart';
import '../desktop/own_calls.dart' show DeskOwnCalls;
import '../me/call_sign.dart';
import '../me/me.dart' show Me;
import '../net/hub_link.dart';
import '../net/net.dart';
import '../net/own_room.dart' show OwnRoom;
import '../net/switchboard.dart';
import '../sms.dart';
import '../standalone/chats.dart';
import 'buddies.dart' show Buddies;
import 'friends_host.dart';
import 'own_devices.dart';

/// What [Friends] stands on: the app's routes (lib/net) and the phone. The app's own is [_AppPort]; a test gives two
/// of its own and lets what one sends reach the other.
abstract class FriendsPort {
  /// The core friends run in: the one that has this device's conversations.
  AppCore get seat;

  /// The routes' peer for the install named [id], or null where they don't reach it. It is asked by the id the record
  /// for an address names ([Friends.idOf]), never by an address: the routes' list can hold someone under an address
  /// that isn't theirs (on Android, a member of a group under whatever its admin wrote).
  Peer? peer(String id);

  /// Whether a route that costs nothing is up now: the relay server's, later the local network's; the direct route's
  /// only while a link to someone's device is open.
  bool get internet;

  /// Sends [envelope] to [peer] by the routes. [metered] lets it go by a route that costs (a text); [only] names
  /// the routes it may go by.
  Future<Delivery> send(Peer peer, Envelope envelope, {bool metered = false, bool sealed = true, Set<String>? only});

  /// What the routes bring, and the name of each thing sent as the other install says it has it, however late.
  Stream<Received> get received;
  Stream<String> get acked;

  /// Where encryption and friendship stand with everyone something has been exchanged with.
  Future<List<E2eState>> states();

  /// Whether this device keeps the records for numbers and acts on them: the Android phone. Every other device of an
  /// account (a computer paired with the phone, an iPhone or a computer of its own, a browser) carries friends by
  /// username alone, though what is sent to the account reaches it too: the phone's records for numbers, which a paired
  /// computer shows, are the phone's to act on, say nothing there of who an install is, and are never asked again or
  /// answered for from there.
  bool get numbers;

  /// The installs in this device's list of friends by username, whatever they stand at (asked, asking, friends, blocked),
  /// and the addresses of those who are blocked: Buddies'.
  List<String> get listed;
  List<String> get blocked;
  Future<void> setFriend(String address, String state);

  /// Sends this phone's key to [address] by text: what turns encryption on, or asks for it.
  Future<void> offerKeys(String address);

  /// Sends [envelope] to this account's other devices (the same identity, here under other connections): sealed with
  /// the account's own key, so only they open it. A delivery with nothing sent where there is no account here. The relay
  /// hands it to the devices connected to it and keeps it only while none is; [room] sends it to those on another relay
  /// too (lib/net/own_room.dart): `kept` has it kept for each device of the account, handed over once whenever that
  /// device is next there, and `live` reaches those there now and is kept for none. [relay] false sends it by the room
  /// alone: an answer to what came by the room goes back that way.
  Future<Delivery> sendMine(Envelope envelope, {bool hubOnly = false, String? room, bool relay = true});

  /// The relay this device is signed in on now, by its address; '' where that is not known.
  String get relay;

  /// Whether [peer] is this account's own other devices: what [sendMine] reaches, and what it comes from.
  bool isMine(Peer peer);

  /// This device's number on the account's list and its name; null where it is in no account.
  ({String device, String name})? get thisDevice;

  /// The name on the account's list of the device numbered [device], where it is listed now and is [hub] on the hub (the
  /// name the hub vouched for on what it sent); null where not (Account.vouches).
  Future<String?> vouch(String device, String hub);

  /// The numbers of the devices on the account's list, where this device can read it (it holds the account's key: not
  /// a browser); null where it can't.
  Future<List<String>?> listedDevices();

  /// The words of a friend by number, kept with the phone's messages (android Friends.kt): going, what became of them,
  /// taken back, and come. [id] is the message's own name (its envelope's).
  Future<int> storeOut(String address, String words, {int? at, String? id});
  Future<void> rowState(int id, String state);
  Future<void> dropRow(int id);
  Future<void> storeIn(String address, String words, int at, {String? id, String? score});

  /// Tells when the people or the routes change.
  Listenable get changed;

  /// Whether a relay server answers where the app would look for one. Asked before anyone is a friend, when the
  /// routes have had nobody to dial for.
  Future<bool> probe();

  /// Whether what was last sent to the install [id] waits on this app's relay for theirs to be reached (it said so:
  /// `waiting` in its answer): what is unanswered for them is sent again only now and then meanwhile, since every copy
  /// would wait beside the first.
  bool waitingAtRelay(String id);
}

/// Friends, and what is written to them and by them. The core has every rule of it (native/core/src/friends): who can be a
/// friend and how two become it, what is sent again until the other app has it, and what the account's devices hand one
/// another. This tells it what the person does and what the routes bring, answers what it asks ([FriendsHost]), and has
/// where everyone stands now, for the screens.
///
/// **Who someone is** comes from the records that say so, by the name of their key: a number friend is the encryption
/// record for that number, whose key gives an id (android E2e.state); a friend by username is the record their username
/// stands for (FriendDirectory.states), by the ids of their installs. The address the routes have for someone is never
/// asked: on Android they reach the members of this phone's groups too, each under whatever address the group's admin
/// wrote, which may be a friend's number or "@friend".
class Friends extends ChangeNotifier {
  Friends(this.port);

  static Friends? _instance;
  static Friends get instance => _instance ??= Friends(_AppPort());

  /// A stand-in for the app's own, for a test of a screen; null puts the app's own back.
  @visibleForTesting
  static set instance(Friends? f) => _instance = f;

  /// The one the app runs, where it has been started; null before then, and where nothing has asked for one (a test
  /// of something else). For what only has something to tell it ([noteRead]) and should not be what makes it.
  static Friends? get ifStarted => _instance?._seat == null ? null : _instance;

  final FriendsPort port;

  /// Match a claimed device to a hub-authenticated sender, just as for history sync.
  Future<String?> vouchOwn(String device, String hub) => port.vouch(device, hub);

  AppState? _app;

  /// What it runs in, from [start] to [shutdown].
  AppCore? _seat;
  CorePart? _part;
  final List<StreamSubscription<dynamic>> _subs = [];

  /// What the core keeps from one run to the next, with the app's choices.
  static const _kept = [
    'friends_out', 'friends_in', 'friends_seen', 'copies_out', 'read_out', //
    'since_last', 'since_by', 'since_asks', 'since_done', 'since_reset', 'since_again',
    'history_n', 'history_done', 'history_tries', 'history_last', 'history_answered', 'history_note', 'history_empty', 'history_partial',
  ];

  /// Starts friends in the core, and listens to the routes. Asked for once, as the app opens, after the routes are set up. It is
  /// done when where everyone stands has been read, or can't be just now.
  Future<void> start([AppState? app]) async {
    if (_seat != null) return;
    _app = app;
    final seat = _seat = port.seat..friends = this;
    seat.running.add(
      _part = CorePart(
        kept: {for (final name in _kept) name: app?.choice(name, '') ?? ''},
        // The screens follow what is said of the history, and whether friends are to be offered.
        keep: (name, value) => name.startsWith('history_') || name == 'friends_seen' ? app?.set(name, value) : app?.keep(name, value),
        begin: (core) {
          seat.letGo();
          core.friendsBegin(port.numbers, _routes()).ignore();
        },
      ),
    );
    final read = _read = Completer<void>();
    _subs.add(
      seat.core.friends().listen((now) {
        _show(now);
        _wasRead();
      }),
    );
    _subs.add(port.received.listen(_take));
    _subs.add(port.acked.listen((id) => _tell((core) => core.friendsAcked(id))));
    port.changed.addListener(_changed);
    _early.forEach(_tell);
    _early.clear();
    // The account's own room moves the time it is asked from next only once what came from it is kept here.
    if (port is _AppPort) Net.instance.ownHandled = _ownSettled;
    await read.future;
  }

  /// Done once the records were read for the first time, or could not be.
  Completer<void>? _read;
  void _wasRead() {
    if (_read case final read? when !read.isCompleted) read.complete();
  }

  Future<void> shutdown() async {
    final seat = _seat;
    if (seat == null) return;
    _seat = null;
    port.changed.removeListener(_changed);
    if (port is _AppPort && Net.instance.ownHandled == _ownSettled) Net.instance.ownHandled = null;
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    seat.running.remove(_part!);
    if (identical(seat.friends, this)) seat.friends = null;
    seat.letGo();
    _records = const [];
    _now.clear();
    _by = {};
    _byId = {};
    _offered = false;
    _wasRead();
    hearAgain();
    // One that failed has let go of them.
    await seat.running.friendsEnd().catchError((_) {});
  }

  Routes _routes() => _said = (up: port.internet, relay: port.relay, device: port.thisDevice?.device);
  Routes? _said;

  /// What the core is to be told as soon as friends are started.
  final List<Future<void> Function(Core core)> _early = [];

  /// Tells the core something nobody waits for; [early], what is said before friends are started too.
  Future<void> _tell(Future<void> Function(Core core) what, {bool early = false}) async {
    final seat = _seat;
    if (seat == null) {
      if (early) _early.add(what);
      return;
    }
    try {
      await what(seat.core);
    } on CoreFault {
      // It has begun again without this.
    }
  }

  /// The people or the routes changed.
  void _changed() => _tell((core) => core.friendsRoutes(_routes()));

  /// Something is to go now. Not every route says so as it goes down, or as someone's device can be reached by it.
  void lookAtRoutes() {
    if (_seat != null && _said != _routes()) _changed();
  }

  // --- what comes ----------------------------------------------------------------------------------------------------

  /// The kinds of envelope that are for friends and for groups. Much else comes by the routes: a call, a file's parts.
  static const _kinds = {
    'friend', 'text', 'typing', 'group', OwnRoom.helloKind, 'mine', 'mine-read', //
    'mine-ask', 'mine-past', 'mine-got', 'mine-since', 'mine-more', 'mine-end',
  };

  /// What the account's other devices sent, until it is kept here ([_ownSettled]).
  final Set<Future<void>> _ownWork = {};

  /// Done when the core is to be given again what it could not take yet. No more than [_most] wait to be.
  Completer<void> _again = Completer();
  int _waiting = 0;
  static const _most = 1000;

  void hearAgain() {
    final again = _again;
    _again = Completer();
    again.complete();
  }

  void _take(Received r) {
    if (!r.sealed || !_kinds.contains(r.envelope.kind)) return;
    final handling = _hear(r);
    if (!port.isMine(r.peer)) return;
    _ownWork.add(handling);
    unawaited(handling.whenComplete(() => _ownWork.remove(handling)));
  }

  /// Gives the core something until it is taken: the routes have said that it came.
  Future<void> _hear(Received r) async {
    var failed = 0;
    for (var seat = _seat; seat != null; seat = _seat) {
      var next = _again.future;
      try {
        if (await seat.core.friendsHeard(from: r.peer.id, mine: port.isMine(r.peer), device: r.device, via: r.via, envelope: r.envelope.encode())) return;
      } on CoreFault {
        // A disk that is full is tried for some eight minutes. Something else may have been the core's undoing, too.
        if (failed == 9) return;
        next = Future.delayed(Duration(seconds: 1 << failed++));
      }
      if (_waiting == _most) return;
      _waiting++;
      await next;
      _waiting--;
    }
  }

  /// Completes once everything the account's other devices sent that has come so far is kept here: until then the
  /// account's own room is asked again from where it was (Net.ownHandled), so what was handed over and not kept yet as
  /// the app was closed is handed over again.
  Future<void> _ownSettled() async {
    while (_ownWork.isNotEmpty) {
      await Future.wait(List.of(_ownWork));
    }
  }

  // --- who is who ----------------------------------------------------------------------------------------------------

  /// The records as they were last read; by [digits], where the core has each of their people and the record as that has it;
  /// and whose record names each install.
  List<E2eState> _records = const [];
  final Map<String, FriendNow> _now = {};
  Map<String, E2eState> _by = {};
  Map<String, String> _byId = {};
  bool _offered = false;

  /// The records, as the core asks for them.
  Future<FriendRecords> records() async {
    final List<E2eState> all;
    try {
      all = _records = await port.states();
    } catch (_) {
      _wasRead();
      rethrow;
    }
    return (
      all: [for (final s in all) (address: s.address, on: s.on, stands: _standing(s.friend), id: s.id, others: s.otherIds)],
      listed: port.listed,
      blocked: port.blocked,
    );
  }

  /// Where friendship stands, as the records have it.
  static String nameOf(Stands stands) => stands == Stands.nothing ? '' : stands.name;
  static Stands _standing(String name) => Stands.values.asNameMap()[name] ?? Stands.nothing;

  void _show(FriendsNow news) {
    if (news.whole) _now.clear();
    news.gone.map(digits).forEach(_now.remove);
    for (final one in news.people) {
      _now[digits(one.address)] = one;
    }
    _offered = news.offered;
    _by = {
      for (final s in _records)
        if (digits(s.address) case final key) key: _as(s, nameOf(_now[key]?.stands ?? _standing(s.friend))),
    };
    _byId = {
      for (final MapEntry(:key, :value) in _now.entries)
        for (final id in value.installs) id: key,
    };
    notifyListeners();
  }

  static E2eState _as(E2eState s, String friend) => s.friend == friend ? s : s.withFriend(friend);

  /// A number as two phones agree on it whatever each wrote before it: its last ten digits. A username (`@name`) is
  /// never read as a number, whatever digits it holds: usernames may (Me.goodUsername), and "@ben.5550002222" is
  /// not Ben's number.
  static String digits(String address) {
    final t = address.trim();
    if (isGmPlaceholder(t)) return t;
    if (t.startsWith('@')) return t.toLowerCase();
    final d = address.replaceAll(RegExp(r'[^0-9]'), '');
    return d.length >= 7 ? (d.length > 10 ? d.substring(d.length - 10) : d) : t.toLowerCase();
  }

  /// Whether friends can be offered at all: a relay server has answered this phone, now or before.
  bool get available => _offered;

  /// Looks whether a relay server answers, where that is not known: a conversation with someone who has the app
  /// asks as it opens. Listeners are told when the answer is yes.
  Future<void> look() async {
    if (!_offered && (_app?.flag('net_on') ?? true)) await _tell((core) => core.friendsLook());
  }

  /// Where [address] stands, where anything has been exchanged with them; their friend state ('' for none); and
  /// whether they are a friend.
  E2eState? of(String address) => _by[digits(address)];
  String stateOf(String address) => of(address)?.friend ?? '';
  bool isFriend(String address) => of(address)?.isFriend ?? false;

  /// The install the record for [address] names, while encryption is on with it: who that address is to the routes
  /// (a number's key, or the install a username stands for). Null where there is no such record, or it names no key.
  String? idOf(String address) {
    final s = of(address);
    return s != null && s.on ? s.id : null;
  }

  /// The address of the record that names the install [id] ([idOf] the other way): a number, or `@username`. Null
  /// where no record encryption is on with names it: a member of a group, say, is nobody's by an address an admin wrote.
  String? addressOf(String id) => _whose(id)?.address;

  /// The record that names the install [id], while encryption is on with it; null for anyone else.
  E2eState? _whose(String id) {
    final s = _by[_byId[id]];
    return s != null && s.on ? s : null;
  }

  /// Everyone who is a friend.
  List<E2eState> get friends => _by.values.where((s) => s.isFriend).toList();

  /// Whether the conversation with someone who stands at [e] should offer Add friend: both have the app, nothing
  /// has been said about being friends, and friends can be offered.
  bool offers(E2eState e) => available && e.friend.isEmpty && (e.on || e.offerable);

  // --- becoming friends ------------------------------------------------------------------------------------------------

  /// Add friend. With no keys exchanged yet this phone's goes first, by text, and the asking waits for theirs.
  Future<void> add(String address) async {
    final did = await _seat?.doing((core, ticket) => core.contactAdd(ticket, address));
    if (did?.went != true) throw _offerRefused ?? StateError('no connection');
  }

  /// Why this phone's key did not go, for whoever asked to be friends.
  Object? _offerRefused;

  Future<bool> offerKeys(String address) async {
    _offerRefused = null;
    try {
      await port.offerKeys(address);
      return true;
    } catch (e) {
      _offerRefused = e;
      return false;
    }
  }

  /// Yes or no to someone who asked; and no longer being friends, or a request taken back: what is written to them goes as a
  /// text again.
  Future<void> accept(String address) async => _seat?.running.contactAccept(address);
  Future<void> decline(String address) async => _seat?.running.contactDecline(address);
  Future<void> remove(String address) async => _seat?.running.contactRemove(address);

  // --- what goes -----------------------------------------------------------------------------------------------------

  /// Whether a route that costs nothing is up now, for groups of friends too (groups.dart).
  bool get online => port.internet;

  /// Why the last words to a friend weren't taken by any route, as the routes said it (their relay refused them, or
  /// can't be reached from this app's): shown in the conversation in place of a reason of its own. Null where nothing
  /// was refused.
  String? lastRefusal;

  /// Sends [words] to a friend by the routes. True when a route took them: they are kept with the conversation and
  /// nothing more is to be done. False when [address] is not a friend or no route that costs nothing is up: the
  /// caller sends them as a text. Notes to self are kept, and go to this account's other devices alone.
  Future<bool> sendText(String address, String words) async {
    lastRefusal = null;
    final me = Me.instance, key = address.startsWith('@') ? me.callsignKey(me.callsignOwner) : '';
    final did = await _seat?.doing(
      (core, ticket) => core.friendSend(ticket: ticket, address: address, words: words, tune: key.isEmpty ? null : CallSign(key).score),
      // Kept in the conversation in the same moment, and sent again from there.
      keeps: address.startsWith('@'),
    );
    lastRefusal = did?.said;
    return did?.went ?? false;
  }

  /// Whether the install [id] is using the app now, so a typing mark is worth sending it: one sent to someone away
  /// would be held for them by the relay, and wake their phone. A test puts its own here.
  static bool Function(String id) hereNow = (id) => Net.instance.presenceOfId(id)?.online ?? false;

  /// Tells a friend this device is typing to them ([on]) or stopped (lib/chat/typing.dart): no answer asked, nothing kept,
  /// nothing at all where they aren't using the app now or no route that costs nothing is up.
  Future<void> sendTyping(String address, bool on) => _typing(address, on);

  /// The same of their chat being open on this device ([here], lib/chat/here.dart), with whether it is being typed in: an
  /// Uplink from before reads that alone.
  Future<void> sendHere(String address, bool here, {required bool typing}) => _typing(address, typing, here);

  Future<void> _typing(String address, bool on, [bool? here]) {
    lookAtRoutes();
    return _tell((core) => core.friendTypes(address: address, on: on, here: here));
  }

  /// What went to [peerId] as [id] and is still waiting for an answer, as it went (the same name, words and time): a
  /// device of theirs said over a direct link that it never came, and it goes again straight (lib/net/ledger.dart).
  /// Null where it was answered, given up on, or went to someone else.
  Future<Envelope?> heldFor(String peerId, String id) async {
    final held = await _seat?.running.friendsHeldFor(peerId, id);
    return held == null ? null : Envelope.decode(held);
  }

  // --- this account's other devices --------------------------------------------------------------------------------------

  /// Spaces' read marks, which Voice keeps (lib/voice/channels.dart): a mark that came for the space with this seed,
  /// answering whether it moved the one here; and every mark held, for a device catching up. Set as Voice starts.
  static bool Function(String seed, int at)? spaceRead;
  static Map<String, int> Function()? spaceMarks;

  /// A space (`s:` and its seed) has been read on this device up to [at]: this account's other devices are told, a moment from
  /// now, with whatever else is read meanwhile. The core sees for itself what is read of the conversations it keeps.
  void noteRead(String key, int at) => _tell((core) => core.friendsRead(key, at), early: true);

  /// Friends were taken in from the account's kept copy: what they had said was passed over while they were nobody here, so
  /// all of it is asked for again.
  void catchUpAgain() => _tell((core) => core.friendsCatchUpAgain(), early: true);

  /// This device has just become one of an account's: it asks for all that the others hold.
  void nowOfAccount() {
    _changed();
    _tell((core) => core.friendsNowOfAccount(), early: true);
  }

  /// The account is signed out of here: what this device had yet to tell or to hear from its others is nobody's.
  Future<void> forget() {
    _early.clear();
    return _tell((core) => core.friendsForget());
  }

  /// The conversations here were handed to the account's device of that name (lib/ui/account/account_screens.dart says so).
  void historySent(String name) =>
      _app?.set('history_note', 'History sent to ${name.trim().isEmpty ? 'a device' : name.trim()} on ${DateTime.now().toIso8601String().substring(0, 10)}');
}

/// The app's own: the routes as the app holds them (lib/net/net.dart) and the phone.
class _AppPort implements FriendsPort {
  _AppPort() {
    Net.instance.listen((r) {
      if (_in.hasListener) {
        _in.add(r);
        return;
      }
      // Before Friends listens ([Friends.start]): kept for it, the newest [earlyMost]. The routes have answered that
      // it arrived, so passed over here it was gone (a copy the relay had kept for this device, handed over as the app
      // opened without a screen).
      _early.add(r);
      if (_early.length > earlyMost) _early.removeAt(0);
    });
    Net.instance.direct.addListener(() => _up.value = internet);
  }

  @override
  late final AppCore seat = UsernameChats.app?.seat ?? AppCore();

  static const earlyMost = 400;
  final List<Received> _early = [];
  late final StreamController<Received> _in = StreamController<Received>.broadcast(onListen: () {
    final early = List.of(_early);
    _early.clear();
    // After the listener is in place: a broadcast stream hands on nothing that came before it.
    scheduleMicrotask(() => early.forEach(_in.add));
  });

  /// Which devices are this account's own (lib/friends/own_devices.dart).
  late final _own = OwnDevices(
    address: () => Account.instance.address,
    device: () => Account.instance.device,
    name: () => Account.instance.profiles.deviceName,
    holdsKey: () {
      final id = Net.instance.id;
      return id != null && Net.instance.byId(id) != null;
    },
    linked: () => (StrangerWatch.instance?.devices ?? StrangerDevices(Account.instance.store)).linkedNames,
    phoneAddress: () {
      final calls = Sms.calls;
      return calls is DeskOwnCalls ? calls.phoneAccount?.address : null;
    },
    listed: (account, device, hub) => Account.instance.vouchesFor(account, device, hub),
  );
  final _acks = StreamController<String>.broadcast();
  StreamSubscription<String>? _boardAcks;
  Switchboard? _board;

  /// The switchboard is made as the routes are set up, and again where they are set up again.
  void _follow() {
    final board = Net.instance.board;
    if (identical(board, _board)) return;
    _boardAcks?.cancel();
    _board = board;
    _boardAcks = board?.acked.listen(_acks.add);
  }

  @override
  Peer? peer(String id) => Net.instance.byId(id);

  /// A route of live links (the direct route) counts only while it reaches someone: a link to a friend's device open
  /// now. Up and ready to dial is not reaching anyone, and a text would wait five seconds on it before going as SMS.
  @override
  bool get internet {
    _follow();
    final board = Net.instance.board;
    if (board == null || !Net.instance.on) return false;
    return board.carriers.any((c) => !c.traits.metered && c.state.value == CarrierState.up && (c is! LiveLinks || (c as LiveLinks).linkedToSomeone));
  }

  @override
  Future<Delivery> send(Peer peer, Envelope envelope, {bool metered = false, bool sealed = true, Set<String>? only}) {
    final board = Net.instance.board;
    if (board == null) return Future.value(Delivery(envelope.id, tried: const ['the routes are not set up']));
    return board.send(peer, envelope, metered: metered, sealed: sealed, only: only);
  }

  @override
  Stream<Received> get received => _in.stream;

  @override
  Stream<String> get acked {
    _follow();
    return _acks.stream;
  }

  @override
  Future<List<E2eState>> states() => Sms.instance.e2eList();

  /// The Android phone's alone (Sms.remote: a computer, an iPhone, a browser, paired or not).
  @override
  bool get numbers => !Sms.remote;

  @override
  List<String> get listed => [for (final b in Buddies.instance.all) b.id];
  @override
  List<String> get blocked => [for (final b in Buddies.instance.blocked) if (Buddies.instance.isBlockedAddress('@${b.username}')) '@${b.username}'];

  @override
  Future<void> setFriend(String address, String state) => Sms.instance.friendSet(address, state);

  @override
  Future<void> offerKeys(String address) => Sms.instance.e2eOffer(address);

  @override
  Future<int> storeOut(String address, String words, {int? at, String? id}) => Sms.instance.netTextOut(address, words, at: at, mid: id);

  @override
  Future<Delivery> sendMine(Envelope envelope, {bool hubOnly = false, String? room, bool relay = true}) =>
      // By the relay, which keeps it for the devices that are away from it; straight to one that is linked, or to all
      // of them where the relay can't be reached (the direct route, lib/net/p2p; the local network route, packages/uplink_routes/lib/lan);
      // and by the account's own room as [room] says, for the devices on another relay (Net.sendMine, sendToOwn).
      Net.instance.sendMine(envelope, hubOnly: hubOnly, room: room, relay: relay);

  @override
  String get relay => Net.instance.hubUrl;

  @override
  bool isMine(Peer peer) => peer.id == Net.instance.id && peer.key != null;

  @override
  ({String device, String name})? get thisDevice => _own.here;

  @override
  Future<String?> vouch(String device, String hub) => _own.vouch(device, hub);

  @override
  Future<List<String>?> listedDevices() async {
    if (!Account.keepsWords) return null;
    try {
      return [for (final d in await Account.instance.devices()) d.id];
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> rowState(int id, String state) => Sms.instance.netTextState(id, state);

  @override
  Future<void> dropRow(int id) => Sms.instance.netTextDrop(id);

  @override
  Future<void> storeIn(String address, String words, int at, {String? id, String? score}) => Sms.instance.netTextIn(address, words, at, mid: id, score: score);

  @override
  late final Listenable changed = Listenable.merge([Net.instance, _up]);

  /// Whether a route is up, looked at as links to someone's device open and close too, of which [Net] tells nobody else.
  late final _up = ValueNotifier(internet);

  @override
  bool waitingAtRelay(String id) => Net.instance.hub?.waitingFor.contains(id) ?? false;

  @override
  Future<bool> probe() async {
    HubLink? socket;
    try {
      socket = await dialHub(Net.instance.hubUrl).timeout(const Duration(seconds: 5));
      // A hub says hello first (services/relay/lib/hub.dart).
      final first = await socket.said.first.timeout(const Duration(seconds: 5));
      return first is String && first.contains('"hello"');
    } catch (_) {
      return false;
    } finally {
      try {
        await socket?.close();
      } catch (_) {}
    }
  }
}
