import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:uplink_routes/carrier.dart';

import '../analytics/analytics.dart';
import '../app/sounds.dart';
import '../app_core.dart';
import '../desktop/desk_stamp.dart';
import '../games/game_activity.dart';
import '../invites/pending_invites.dart';
import '../me/cosmetics.dart';
import '../me/me.dart';
import '../me/own_links.dart';
import '../me/pictures.dart';
import '../net/homes.dart';
import '../net/hub_carrier.dart';
import '../net/move_statement.dart';
import '../net/moves.dart';
import '../net/net.dart';
import '../net/own_room.dart';
import '../net/switchboard.dart';
import '../sms.dart';
import '../stardust/stardust_bridge_api.dart' show StardustBridgeApi;

part 'introductions.dart';
part 'people_host.dart';

/// Someone added by their username on Uplink, with no phone number between the two.
@immutable
class Buddy {
  const Buddy({required this.username, required this.id, required this.key, this.name = '', this.bio = '', this.state = 'yes', this.at = 0, this.picture = '', this.status = '', this.links = const {}, this.cosmetics = Cosmetics.none, this.home, this.check = '', this.banner = '', this.own = const [], this.was = const [], this.wallet, this.pay = ''});

  /// Their username, as the relay server's directory has it: `maya`, or `maya@relay.example` for someone who was
  /// added on another relay.
  final String username;

  /// Their home record, as they signed it (lib/net/home_record.dart): where they live, which this app's relay is
  /// given so it can pass packets on to theirs. Checked before it is kept; null where they have said none (a build
  /// from before relays talked to each other).
  final Map<String, Object?>? home;

  /// Their install's name (NetCrypto.idOf their key) and their public key in base64: what packets to them are sealed
  /// with, as the phone works it out (android Buddies.kt).
  final String id;
  final String key;

  /// What they said about themselves: sent by them, kept here, never asked of the server.
  final String name;
  final String bio;

  /// Their picture (a square base64 PNG: lib/me/pictures.dart) and how they are now, as they last said; '' for none.
  final String picture;
  final String status;

  /// Their number (`phone`) and the accounts they linked (network to handle), where they chose to tell friends.
  final Map<String, String> links;

  /// Where the two stand: `asked` (this phone asked them), `invited` (they asked this phone), `yes`; or `blocked`
  /// (GMFB-40): kept only so their friend requests and messages are dropped, never given a sealing key (android
  /// Buddies.kt and Chats.peersOf take only the other three).
  final String state;

  /// When this phone asked them or was asked, ms since 1970.
  final int at;

  /// Their name, else their username, with no "@" in front (bareName).
  String get shown => name.isEmpty ? bareName(username) : bareName(name);

  /// What their profile wears, as they last said (lib/me/cosmetics.dart).
  final Cosmetics cosmetics;

  /// Their own picture as their banner (GMFB-34; ProfilePictures.goodBanner), as they last said; '' for none, where
  /// the banner [cosmetics] names is drawn.
  final String banner;

  /// The links they typed for their profile (lib/me/own_links.dart), as they last said: theirs by their word alone.
  final List<OwnLink> own;

  /// The ids they had before they started over with new keys (lib/net/moves.dart; docs/security/compromise-recovery.md,
  /// section 5), the oldest first: packets and circle members under them fold into this person, and nothing is sealed
  /// to them.
  final List<String> was;

  /// The wallet they say is theirs, as they signed it; null where they said none. [Buddies.walletOf] says which it is.
  final Map<String, Object?>? wallet;

  /// What the relay's directory last said of [username], for a request (found in review, 2026-11-23): `ok`, it gives
  /// [id] for it; `other`, it gives it to another install; `nobody`, it knows no such name (it may be another relay's);
  /// '' not asked yet, or the relay couldn't be asked. A request names its own username, and anyone can send one: an
  /// accepted request that named itself "maya" took what was written to @maya. So a new request is not kept where the
  /// directory gives its name to someone else, and one is accepted only once it says `ok`; the rest are kept, shown as not
  /// checked, and asked about again. Someone this phone asked was looked up by the asking.
  final String check;

  /// The directory gives [username] for this install ([check]).
  bool get checked => check == 'ok';

  /// A request's payment to reach the one asked (GMFB-161, "Pay to DM me"; lib/stardust/pay_to_dm.dart): its id at
  /// the relay, which holds the Stardust until it is answered; '' for none.
  final String pay;

  Buddy copyWith({String? username, String? id, String? key, String? name, String? state, String? picture, String? status, List<String>? was}) => Buddy(
      username: username ?? this.username,
      id: id ?? this.id,
      key: key ?? this.key,
      name: name ?? this.name,
      bio: bio,
      state: state ?? this.state,
      at: at,
      picture: picture ?? this.picture,
      status: status ?? this.status,
      links: links,
      cosmetics: cosmetics,
      home: home,
      check: check,
      banner: banner,
      own: own,
      was: was ?? this.was,
      wallet: wallet,
      pay: pay);

  Map<String, Object> toJson() => {'u': username, 'i': id, 'k': key, 'n': name, 'b': bio, 's': state, 'a': at, if (picture.isNotEmpty) 'p': picture, if (status.isNotEmpty) 'st': status, if (links.isNotEmpty) 'l': links, if (!cosmetics.isEmpty) 'cx': cosmetics.toJson(), 'h': ?home, if (check.isNotEmpty) 'ck': check, if (banner.isNotEmpty) 'bp': banner, if (own.isNotEmpty) 'ol': [for (final l in own) l.toJson()], if (was.isNotEmpty) 'w': was, 'sw': ?wallet, if (pay.isNotEmpty) 'py': pay};

  /// [toJson] without when it was heard ([at]): the same for two that say the same.
  Map<String, Object> toJsonUndated() => toJson()..remove('a');

  /// Links as sent or kept: network to handle, short strings only; null where none were said.
  static Map<String, String>? _linksOf(Object? l) {
    if (l is! Map) return null;
    return {for (final e in l.entries.take(12)) if (e.key is String && e.value is String && (e.value as String).length <= 80) e.key as String: e.value as String};
  }

  /// The buddy [j] is; null without a username, an id and a key. A picture over the limit is left out.
  static Buddy? fromJson(Object? j) {
    if (j is! Map) return null;
    final u = j['u'], i = j['i'], k = j['k'];
    if (u is! String || i is! String || k is! String) return null;
    final p = j['p'] is String && (j['p'] as String).length <= ProfilePictures.most ? j['p'] as String : '';
    final ck = j['ck'];
    return Buddy(username: u, id: i, key: k, name: '${j['n'] ?? ''}', bio: '${j['b'] ?? ''}', state: '${j['s'] ?? 'yes'}', at: (j['a'] as num?)?.toInt() ?? 0, picture: p, status: '${j['st'] ?? ''}', links: _linksOf(j['l']) ?? const {}, cosmetics: Cosmetics.fromJson(j['cx']) ?? Cosmetics.none, home: j['h'] is Map ? (j['h'] as Map).cast<String, Object?>() : null, check: ck == true ? 'ok' : (const {'ok', 'other', 'nobody'}.contains(ck) ? ck as String : ''), banner: _bannerOf(j['bp']) ?? '', own: OwnLink.listOf(j['ol']) ?? const [], was: j['w'] is List ? [for (final w in (j['w'] as List).take(Moves.maxHops)) if (w is String) w] : const [], wallet: j['sw'] is Map ? (j['sw'] as Map).cast<String, Object?>() : null, pay: _payId(j['py']) ?? '');
  }

  /// [p] where it is a payment's id (32 hex), else null.
  static String? _payId(Object? p) => p is String && RegExp(r'^[0-9a-f]{32}$').hasMatch(p) ? p : null;

  /// A banner picture as sent or kept: '' for none or one that can't be one; null where nothing was said.
  static String? _bannerOf(Object? bp) => bp is! String ? null : (ProfilePictures.goodBanner(bp) ? bp : '');
}

/// What [Buddies] stands on: the directory, the routes, the phone. The app's is [_AppBuddiesPort]; a test gives
/// two that reach each other.
abstract class BuddiesPort {
  /// This install's name and public key (base64).
  Future<({String id, String key})> me();

  /// This person's own username, name and line; and who has [username] in the relay's directory (null for nobody).
  String? get username;
  String get displayName;
  String get bio;
  Future<({String id, String key})?> whois(String username);

  /// Keeps the list where the phone works out each one's sealing key from, and reads the people again.
  Future<void> keep(String json);
  Future<String> kept();

  /// Sends [envelope]: sealed to someone a key is held for, or in the clear ([sealed] false, a request).
  Future<bool> send(String id, Envelope envelope, {bool sealed = true});

  /// What comes sealed from someone a key is held for, and the greetings in the clear from anyone.
  Stream<({String from, Envelope envelope})> get received;
  Stream<({String from, Envelope envelope})> get greetings;
}

/// What a [BuddiesPort] adds where the account can sign: the app's signs with the key the
/// routes sign with, kept where the install keeps its keys. A port without it can't vouch for anyone; it still keeps
/// and counts the vouches friends send and carry.
abstract class BuddiesSigner {
  /// The account's signature over [message]: r then s, 64 bytes.
  Future<Uint8List> sign(List<int> message);
}

/// What a [BuddiesPort] adds where the account has other devices of its own (GMFB-33): a sealed envelope to them, by
/// the way a message's copy goes (native/core/src/friends/copies.rs). What they send comes in [BuddiesPort.received]
/// under this account's own name. A port without it tells no other device anything, as every port did before.
abstract class BuddiesMine {
  /// Sends [envelope] to this account's other devices; false where nothing took it. [keep] false for an asking made as
  /// the app starts: what is kept for the devices that are away is what they were told, not each time another device
  /// opened.
  Future<bool> sendMine(Envelope envelope, {bool keep = true});

  /// Whether what the account's own room kept is still being handed to this device (OwnRoom.handingOver): what the
  /// account's other devices told it is not all here yet.
  bool get handingOver;
}

/// What a [BuddiesPort] adds where relays talk to each other (docs/network/open-network.md, section 4): this account's home
/// record and the giving of friends' records to the relay ([Homes]), and whether what was sent someone crossed to their
/// relay. A port without it knows one relay only, as every port did before: nobody on another relay can be added
/// through it, and nothing else changes.
abstract class BuddiesAcross {
  /// This account's home record and what the relay is told of where friends live; null until the routes are set up.
  Homes? get homes;

  /// Tells when [homes] is another one, or this account's record in it changed.
  Listenable get homesChanged;

  /// Whether the last thing sent to [id] was passed by this app's relay to another relay (or is kept for one). False
  /// where the relay only kept it here, as it does for someone who lives on it.
  bool passedOn(String id);

  /// Why the last thing sent to [id] was refused, as the relay said it (their relay refused it, can't be reached, is
  /// holding too much); null where it wasn't.
  String? refusedWhy(String id);

  /// Something small kept with the app's choices, and read back.
  String recall(String key);
  void remember(String key, String value);
}

/// What a [BuddiesPort] adds where the relay says what it did with what it was given: whether it keeps the last thing
/// sent to someone for when they are next there, whether it says that they are there now, and which relay that is, with
/// when it last started (ms since 1970; 0 where it didn't say), as what it keeps may go with a restart. A port without it
/// has every unanswered request sent again every five minutes, as every port did before.
abstract class BuddiesHeld {
  bool heldFor(String id);
  bool hereNow(String id);
  ({String relay, int since}) get holder;
}

/// What a username typed is: nobody's, this account's, someone's here, or a name on another relay, which is asked of
/// that relay only when the person asks to add them ([Buddies.add]), never as they type.
enum BuddyLookup { nobody, you, someone, elsewhere }

/// Friends by username on this install: the list, the requests either way, and what friends are told of this person.
///
/// The core keeps them and has every rule of theirs (native/core/src/people). This is the list as it is now, for whatever
/// shows it, and what a person does with it. What the core asks of the app for it is answered in people_host.dart.
///
/// The list is kept where the phone keeps it (`buddies`), which works out from it the key each pair seals with. A computer
/// that is paired with a phone, and has no friends of its own, asks the phone for everything.
class Buddies extends ChangeNotifier {
  /// [seat] is the core they are in; one of their own where none is given.
  Buddies(this._port, {AppCore? seat}) : _seat = seat;

  static Buddies? _instance;
  static Buddies get instance => _instance ??= Buddies(_AppBuddiesPort());

  @visibleForTesting
  static set instance(Buddies? b) => _instance = b;

  final BuddiesPort _port;

  /// Moves in with what else this device keeps in the core, before anything was asked here.
  void sitIn(AppCore seat) => _seat ??= seat;
  AppCore? _seat;

  /// Everyone a request has passed between, whatever its state. Always replaced by a new list, never changed in place:
  /// [byId] and [standingFor] keep what they worked out for as long as it is the same list.
  List<Buddy> get all => _all;
  List<Buddy> _all = [];

  /// Those in [all] as the core last told of them, by their ids.
  Map<String, _Row> _rows = {};

  @visibleForTesting
  set all(List<Buddy> list) {
    _all = list;
    _rows = {};
    _given = true;
  }

  /// [all] was set here, and the core has not been given it yet.
  bool _given = false;

  bool _started = false, _disposed = false;

  /// Whether the list has been read in ([start]).
  bool get started => _started;

  /// Whether the list is this device's own and has been read: not on a computer that asks its phone, nor while the
  /// reading waits.
  bool get keptHere => _running != null && !_remote;

  // --- the list as it is ---------------------------------------------------------------------------------------------

  /// Those who said yes, or were said yes to.
  List<Buddy> get friends => _in('yes');

  /// Those who asked this person and wait for an answer; and those this person asked.
  List<Buddy> get requests => _in('invited');
  List<Buddy> get asked => _in('asked');

  /// Those this person blocked, and those whose move to new keys is contested, waiting for this person to pick.
  List<Buddy> get blocked => _in('blocked');
  List<Buddy> get contested => _in(contestedState);

  List<Buddy> _in(String state) => [for (final b in all) if (b.state == state) b];

  /// The state of a friend whose old keys were moved twice, to two different new keys: kept, shown, and sent nothing.
  static const contestedState = 'contested';

  /// [friends] as a list shows them: one each, by username. The same person can be here twice, under two ids; the newest
  /// stands for them. [friends] keeps every id, for what is sent to each.
  List<Buddy> get shownFriends => onePerUsername(friends);

  /// [shownFriends] who can come into a room on this app's relay: a circle's, a space's, a call's.
  List<Buddy> get roomFriends => [for (final b in shownFriends) if (!beyond(b)) b];

  /// How often a list was gone through for one of each username, and [all] for its ids.
  @visibleForTesting
  static int debugPasses = 0;
  @visibleForTesting
  static int debugIdScans = 0;

  /// [list] with one [Buddy] for each username (letters' case aside), the latest ([Buddy.at]) of each, in [list]'s order.
  static List<Buddy> onePerUsername(List<Buddy> list) {
    debugPasses++;
    return [for (final i in core.friendsShown([for (final b in list) (username: b.username, at: b.at)])) list[i]];
  }

  /// How many requests and introductions wait for this person's answer: the number the Contacts ring and the dock icon wear.
  int get waiting => requests.length + introductions.waiting;

  late final introductions = Introductions._(this);

  // Who each id is and who stands for each username, worked out once for a list: every face asks both at every build.
  List<Buddy>? _idsOf, _standingOf;
  Map<String, Buddy> _ids = const {}, _standing = const {};

  /// Whoever has the id [id] in [all], the first of them; null for nobody.
  Buddy? byId(String id) {
    if (!identical(all, _idsOf)) {
      debugIdScans++;
      _ids = {for (final b in all.reversed) b.id: b};
      _idsOf = all;
    }
    return _ids[id];
  }

  bool isBlocked(String id) => byId(id)?.state == 'blocked';

  /// The friend by username [username] stands for: of those who said yes under it, the one [onePerUsername] picks, which
  /// is the record a conversation with `@username` is. Never one who only asked, or was asked.
  Buddy? standingFor(String username) {
    if (!identical(all, _standingOf)) {
      _standing = {for (final b in shownFriends) b.username.toLowerCase(): b};
      _standingOf = all;
    }
    return _standing[tidyHandle(username)];
  }

  /// The person blocked under username [username], if any: what a conversation with `@username` offers to unblock.
  Buddy? blockedFor(String username) {
    final name = tidyHandle(username);
    return blocked.where((b) => b.username.toLowerCase() == name).firstOrNull;
  }

  /// The friend a conversation by username is with ([address] `@maya`, or `@maya@relay`): of every record under that
  /// username, a friend first, then one contested; null where there is none.
  Buddy? byAddress(String address) {
    if (!address.startsWith('@')) return null;
    final name = address.substring(1).toLowerCase();
    Buddy? of(String state) => _all.where((b) => b.state == state && b.username.toLowerCase() == name).lastOrNull;
    return of('yes') ?? of(contestedState);
  }

  /// Whether [address], an `@username`, is someone blocked: no friend has the name now, and one blocked does.
  bool isBlockedAddress(String address) {
    if (!address.startsWith('@')) return false;
    final name = address.substring(1).toLowerCase();
    return blocked.any((b) => b.username.toLowerCase() == name) && byAddress(address) == null;
  }

  /// The wallet [id] signed as theirs on [chain]; null where they said none.
  String? walletOf(String id, {required int chain}) => switch (_rows[id]?.at.wallet) {
    (chain: final its, :final address) when its == chain => address,
    _ => null,
  };

  // --- where they are ------------------------------------------------------------------------------------------------

  BuddiesAcross? get _across => _port is BuddiesAcross ? _port as BuddiesAcross : null;
  Homes? get _homes => _across?.homes;

  /// Whether [b] lives on another relay than this app's, and which that is (`relay.example`), for their card; '' where it is
  /// this one, or isn't known.
  bool elsewhere(Buddy b) => relayOf(b).isNotEmpty;
  String relayOf(Buddy b) => _rows[b.id]?.at.relay ?? '';

  /// Whether [b] is off this app's network: on a relay of someone's own, or this app is. What Uplink's relays keep for all
  /// of them (pictures and files, Stardust, who is here, rooms and calls) reaches a friend on another of them as it does
  /// one here; only a friend beyond is out of reach of those.
  bool beyond(Buddy b) => _rows[b.id]?.at.beyond ?? false;

  /// Whether this app's relay passes messages to other relays, as it said itself.
  bool get relayTalks => _homes?.relayTalks ?? false;

  /// Whether [b] is on another relay as far as who is here and calls go. Where this app's relay talks to no other, a friend
  /// can be reached through it only on it, so in doubt they are taken to be here.
  bool apart(Buddy b) => beyond(b) && relayTalks;

  /// Whether the friend request to [b], who lives on another relay, could not be passed to their relay when it was last
  /// sent, and why, as the relay said it. It is sent again by itself.
  bool unreached(Buddy b) => _rows[b.id]?.at.unreached ?? false;
  String? unreachedWhy(Buddy b) => _across?.refusedWhy(b.id);

  /// A username as it can be added: `maya`, or `maya@relay.example` (with or without an `@` in front).
  static bool goodAddress(String typed) {
    final (:name, :relay) = core.usernameSplit(typed);
    return Me.goodUsername(name) && (relay == null || core.relayIsHost(relay));
  }

  // --- who was taken off the list, on every device of the account ------------------------------------------------------

  static const goneKey = 'buddies_gone';

  /// When each person taken off the list went (ms since 1970), by id.
  Map<String, int> get gone {
    final kept = _recall(goneKey);
    // Asked of every friend in turn ([outdated]), and read once.
    if (kept != _goneRead.kept) _goneRead = (kept: kept, gone: Map.unmodifiable(readGone(kept)));
    return _goneRead.gone;
  }

  ({String kept, Map<String, int> gone}) _goneRead = (kept: '', gone: const {});

  static Map<String, int> readGone(Object? json) {
    try {
      final j = json is String ? jsonDecode(json) : json;
      return {for (final e in (j as Map).entries) if (e.key is String && e.value is int) e.key as String: e.value as int};
    } catch (_) {
      return {};
    }
  }

  /// Whether [b], as another copy of the list has them, is someone taken off it since; or a key someone here moved on from,
  /// which whoever copied it holds too.
  bool outdated(Buddy b) => (gone[b.id] ?? -1) >= b.at || Moves.instance.retired(b.id) || _all.any((o) => o.was.contains(b.id));

  /// The whole list as it is kept.
  String get json {
    final out = StringBuffer('[');
    for (final (i, b) in _all.indexed) {
      if (i > 0) out.write(',');
      final row = _rows[b.id];
      row == null ? out.write(jsonEncode(b.toJson())) : row.write(out);
    }
    return (out..write(']')).toString();
  }

  /// Joins [list], as another device or a copy of the account has it, to the one here, and [gone], whom it let go of and
  /// when. Nothing is said to any of them. How many friends are new.
  Future<int> join(String list, {Map<String, int> gone = const {}}) async {
    if (_remote) return 0;
    final friends = await (await _up()).friendsJoin(list, jsonEncode(gone));
    await _keeping;
    return friends;
  }

  // --- the core ------------------------------------------------------------------------------------------------------

  /// This account's own id and identity key, once read; null on a computer showing its phone's friends: what a friend's
  /// safety number is made from.
  ({String id, String key})? get me => _me;
  ({String id, String key})? _me;

  core.Core? _running;
  Future<core.Core>? _begun;
  final _subs = <StreamSubscription<Object?>>[];

  /// The core, begun with the list and told how this account stands.
  Future<core.Core> _up() async {
    final it = _running ?? await (_begun ??= _begin());
    // Where it was not known who this is, it is asked again.
    if (_me == null && await _whoAmI()) {
      _moveIn(it);
    } else if (_given) {
      _open(it);
    }
    _tell(it);
    return it;
  }

  /// Finds out who this is. True where nobody had before.
  Future<bool> _whoAmI() async {
    try {
      final me = await _port.me();
      if (_me != null) return false;
      _me = me;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<core.Core> _begin() async {
    try {
      _kept = await _port.kept();
    } catch (_) {}
    await _whoAmI();
    final seat = _seat ??= AppCore();
    seat.people = this;
    // Before it begins, so that nothing that happens to the list as it does goes untold.
    _subs.add(seat.running.friendList().listen(_show));
    _moveIn(seat.running);
    await seat.running.settled;
    return _running = seat.running;
  }

  /// Gives the core what is kept of friends beside the list, some of it under this account's own name.
  void _moveIn(core.Core it) {
    if (_part case final before?) it.remove(before);
    final names = ['buddies_gone', 'me_untold', namesKey, 'friend_devices', if (_me case final me?) for (final name in const ['vouches', 'introductions', 'buddies_wallet', 'buddies_home_told2']) '$name:${me.id}'];
    it.add(_part = core.CorePart(kept: {for (final name in names) name: _recall(name)}, keep: _remember, begin: _open));
  }

  core.CorePart? _part;

  /// The list as it was kept, until the core has read it.
  String? _kept;

  void _open(core.Core it) {
    final list = _given ? null : _kept;
    _given = false;
    _giveUp();
    it.peopleBegin(_me ?? (id: '', key: ''), list ?? json).ignore();
    _said = null;
    _pictures = null;
    _relay = null;
    _tell(it);
    _tellMoves(it).ignore();
    if (_started) it.peopleStart().ignore();
  }

  /// What the core was last told of this account's profile, of its pictures and of its relay.
  String? _said;
  core.MyPictures? _pictures;
  core.RelayHere? _relay;
  Homes? _homesTold;
  static const _nowhere = (address: '', dialled: '', up: false, since: 0, home: '');

  /// Tells the core what changed of this account and its relay.
  void _tell(core.Core it) {
    final me = Me.instance;
    final port = _port;
    final (:index, :of) = port is _AppBuddiesPort ? port.device : (index: 0, of: 1);
    final pictures = (picture: me.picture, sharp: me.pictureSharp, banner: me.banner);
    final mine = (
      username: _port.username ?? '',
      name: _port.displayName,
      bio: _port.bio,
      status: me.status,
      pictures: pictures == _pictures ? null : pictures,
      links: jsonEncode(me.shareLinks ? me.links : const {}),
      cosmetics: jsonEncode(me.cosmetics.toJson()),
      own: jsonEncode([for (final l in me.ownLinks) l.toJson()]),
      parts: [for (final part in Me.ownParts) (part: part, at: me.ownAt(part))],
      device: index,
      devices: of,
    );
    final said = [mine.username, mine.name, mine.bio, mine.status, mine.links, mine.cosmetics, mine.own, mine.parts, index, of].join('\n');
    if (said != _said || mine.pictures != null) {
      _said = said;
      _pictures = pictures;
      introductions._mine = mine.username;
      it.peopleMine(mine).ignore();
    }

    final homes = _homes, hub = homes?.hub, held = _port is BuddiesHeld ? (_port as BuddiesHeld).holder : null;
    if (!identical(homes, _homesTold)) {
      _homesTold = homes;
      homes?.beforeLeaving = () => _do((it, number) => it.friendsTellLeaving(number));
      // The new routes know nobody's home yet.
      if (_relay != null) it.peopleRelay(_relay = _nowhere).ignore();
    }
    final relay = (
      address: homes?.here ?? '',
      dialled: hub?.url ?? held?.relay ?? '',
      up: hub == null || hub.state.value == CarrierState.up,
      since: held?.since ?? 0,
      home: homes?.mine == null ? '' : jsonEncode(homes!.mine!.toJson()),
    );
    if (relay != _relay) it.peopleRelay(_relay = relay).ignore();
  }

  /// Tells it of every account that is known to have started over with new keys.
  Future<void> _tellMoves(core.Core it) {
    final moves = Moves.instance;
    core.AccountKey? now(String old) => switch ((moves.current(old), moves.currentKey(old))) {
      (final id?, final key?) when !moves.contested(old) => (id: id, key: base64Encode(NetCrypto.unhex(key))),
      _ => null,
    };
    return it.peopleMoved([
      for (final old in moves.olds)
        (old: old, to: now(old), claims: [if (moves.contested(old)) for (final m in moves.claims(old)) (id: m.n, key: base64Encode(m.nk))]),
    ]);
  }

  Moves? _movesHeard;

  /// The last choice made between accounts that claim to be a friend's new one: done once it is kept.
  Future<void>? _chosen;
  void _moved() => _up().then(_tellMoves).ignore();
  void _changed() => unawaited(_up());

  /// What the core said of the list: only whoever changed, but for the first time.
  void _show(core.FriendList said) {
    final had = said.whole ? const <String, _Row>{} : _rows, gone = said.gone.toSet();
    final list = [if (!said.whole) for (final b in _all) if (!gone.contains(b.id)) b];
    final at = {for (final (i, b) in list.indexed) b.id: i};
    var kept = gone.isNotEmpty, told = said.whole || gone.isNotEmpty;
    _rows = {for (final e in had.entries) if (!gone.contains(e.key)) e.key: e.value};
    for (final row in said.friends) {
      final before = _rows[row.id], now = _rows[row.id] = _Row(row, before);
      final i = at[row.id];
      if (i != null && before != null && !now.isNews) {
        told = true;
        continue;
      }
      final b = now.buddy;
      if (b == null) continue;
      ProfilePictures.instance.keep(b.id, b.picture);
      kept = told = true;
      i == null ? list.add(b) : list[i] = b;
    }
    _all = list;
    _kept = null;
    if (kept && !said.whole) _keep();
    if (told) _heard();
  }

  /// The list is being kept. What goes to somebody waits for it, as the phone works out from it which key that is sealed with.
  Future<void>? _keeping;
  bool _keepWaits = false;
  void _keep() {
    // The one that waits takes the list as it is by then.
    if (_keepWaits) return;
    _keepWaits = true;
    final before = _keeping;
    late final Future<void> now;
    _keeping = now = () async {
      await before;
      _keepWaits = false;
      try {
        await _port.keep(json);
      } catch (_) {}
      if (identical(_keeping, now)) _keeping = null;
    }();
  }

  void _heard() {
    // The account can close while something is on its way.
    if (!_disposed) notifyListeners();
  }

  /// Something small that the core keeps with the app's choices.
  String _recall(String name) => switch (_port) {
    final BuddiesAcross it => it.recall(name),
    final IntroductionPort it => it.recall(name),
    _ => _here[name] ?? '',
  };
  void _remember(String name, String value) => switch (_port) {
    final BuddiesAcross it => it.remember(name, value),
    final IntroductionPort it => it.remember(name, value),
    _ => _here[name] = value,
  };
  final _here = <String, String>{};

  /// What a person began that is not done yet, by the numbers it was given.
  final _doing = <int, Completer<core.Did>>{};
  int _number = 0;

  /// Has the core do something, and waits for what came of it.
  Future<core.Did> _do(Future<void> Function(core.Core it, int number) what) async {
    final it = await _up();
    final number = ++_number, did = (_doing[number] = Completer()).future..ignore();
    // Where the turn fails, it is begun again, and what was asked of it is told so there.
    what(it, number).ignore();
    return did;
  }

  /// The same, where a refusal is said in words.
  Future<core.Did> _doOr(Future<void> Function(core.Core it, int number) what) async {
    final did = await _do(what);
    if (did.no case final no?) throw MeError(_why(no, did));
    return did;
  }

  /// The core has forgotten what it was asked to do.
  void _giveUp() {
    for (final did in _doing.values) {
      did.completeError(MeError('That did not work. Try again.'));
    }
    _doing.clear();
  }

  static String _why(core.No no, [core.Did did = _nothing]) {
    final name = '@${did.name}', host = did.host;
    return switch (no) {
      .chooseName => 'Choose your own username first.',
      .notAnAddress => 'That isn\'t a username on another relay. It looks like maya@relay.example.',
      .unlinked => 'People on other relays can\'t be added from here.',
      .nobody || .elsewhere => host.isEmpty ? 'Nobody has the username $name.' : 'Nobody has the username $name on $host.',
      .notPassedOn => '$name is on $host, which doesn\'t pass messages to other relays.',
      .oldVersion => '$name@$host can\'t be reached from another relay yet. They need a newer version of Uplink.',
      .otherKey => 'The relay gave $name to a different key than the link names, so nothing was sent. Ask them for their link again, or check their username with them.',
      .you => 'That\'s you.',
      .notTheirs => 'The relay gives $name to someone else, so this request didn\'t come from them. It stays until you decline it.',
      .unknown => 'The relay doesn\'t know the username $name, so this request can\'t be checked. It waits here.',
      .busy => _busyWords(did.name, did.minutes),
      .trouble when did.words.isNotEmpty => did.words,
      .trouble => 'The relay server can\'t be asked about $name right now.',
      .cannotCheck => '$name can\'t be checked with the relay server right now, so the request waits until it can be. Try again once you\'re connected.',
      .notHere => _notHere,
      .onlyFriends => 'You can vouch only for a friend.',
      .notSigned => _notSigned,
      .gone => 'This introduction is no longer available.',
      .question => 'Enter a question and choose up to ${Introductions.maxFriends} friends.',
      .settings => 'Your messaging settings prevent this introduction.',
    };
  }

  static const _nothing = (no: null, id: '', name: '', host: '', minutes: 0, words: '');
  static const _notHere = 'That friend request is no longer here.';
  static const _notSigned = 'Vouching is done on the device your friends are on.';

  /// What Accept says where the relay refused the lookup as one too many in the hour: that limit, and in how many minutes
  /// one frees up at the latest, never to connect.
  static String _busyWords(String username, int minutes) {
    final within = minutes >= 60 ? 'within the hour' : (minutes <= 1 ? 'within a minute' : 'within $minutes minutes');
    return 'The relay answers only so many lookups an hour, and this account has used them up for now, so @$username can\'t be checked yet. One frees up $within: try Accept again then. The request waits here.';
  }

  // --- what a person does --------------------------------------------------------------------------------------------

  /// Who [username] is, as the add-friend drawer shows it while it is typed. Asks the same server [add] asks.
  Future<BuddyLookup> lookup(String username) async {
    if (_remote) return BuddyLookup.values.asNameMap()['${(await _ask({'op': 'lookup', 'u': username}))['found']}'] ?? BuddyLookup.nobody;
    final did = await _do((it, number) => it.friendFind(number, username));
    switch (did.no) {
      case null:
        _foundIds[username] = did.id;
        return BuddyLookup.someone;
      case core.No.you:
        return BuddyLookup.you;
      case core.No.elsewhere:
        return BuddyLookup.elsewhere;
      case core.No.trouble:
        throw MeError(_why(.trouble, did));
      default:
        return BuddyLookup.nobody;
    }
  }

  /// The account name [lookup] last found for [username], or null: what the add-friend drawer asks a price of without a
  /// second lookup.
  String? foundIdOf(String username) => _foundIds[username];
  final Map<String, String> _foundIds = {};

  /// Asks [username] to be friends, or says yes where they asked already. Throws a [MeError] where that can't be.
  ///
  /// [keyPrefix], from an add-me link (lib/friends/add_link.dart): the first hex digits of the account name the person who
  /// shared it has. The relay's answer is refused where its key doesn't make a name that begins so.
  ///
  /// [pay], where [username] asks a price of someone new: the id of the Stardust paid for this request to reach them
  /// (lib/stardust/pay_to_dm.dart), said with it.
  Future<Buddy> add(String username, {String? keyPrefix, String? pay}) async {
    if (_remote) return Buddy.fromJson((await _ask({'op': 'add', 'u': username, 'kp': ?keyPrefix}))['buddy'])!;
    return _now(await _doOr((it, number) => it.friendAdd(number: number, username: username, key: keyPrefix, pay: pay ?? '')));
  }

  /// Says yes to [b]: only where the relay's directory says their username is theirs, asked now if it hasn't said so.
  /// Where it doesn't, a [MeError] says why, and the request stays as it is.
  Future<Buddy> accept(Buddy b) async {
    if (_remote) return Buddy.fromJson((await _ask({'op': 'accept', 'id': b.id}))['buddy'])!;
    return _now(await _doOr((it, number) => it.friendAccept(number, b.id)));
  }

  Buddy _now(core.Did did) => byId(did.id) ?? (throw MeError(_notHere));

  Future<void> decline(Buddy b) async {
    _remote ? await _ask({'op': 'decline', 'id': b.id}) : await _do((it, number) => it.friendDecline(number, b.id));
  }

  /// No longer friends: removed here, and they are told.
  Future<void> remove(Buddy b) async {
    _remote ? await _ask({'op': 'remove', 'id': b.id}) : await _do((it, number) => it.friendRemove(number, b.id));
  }

  /// Blocks the Uplink person [id] ([username], [key] where known): no longer friends, which they are told, and their
  /// friend requests and messages are dropped here from now on. Asking them to be friends again ([add]) takes the block
  /// away.
  Future<void> block(String id, {String username = '', String key = ''}) async {
    _remote
        ? await _ask({'op': 'block', 'id': id, 'u': username, 'k': key})
        : await _do((it, number) => it.friendBlock(number: number, id: id, key: key, username: username));
  }

  /// Takes the block on [b] away: they are forgotten here, as if never met.
  Future<void> unblock(Buddy b) async {
    _remote ? await _ask({'op': 'unblock', 'id': b.id}) : await (await _up()).friendUnblock(b.id);
  }

  /// The new keys claimed for contested [b]: each claimant's id and key (base64), the first heard first.
  List<({String id, String key})> claimsFor(Buddy b) => _rows[b.id]?.at.claims ?? const [];

  /// Contested [b] as claimant [c] would be: what a safety number is compared against.
  Buddy claimant(Buddy b, ({String id, String key}) c) => b.copyWith(id: c.id, key: c.key);

  /// This person compared a safety number with [b] and says [newId] is really them: [b] becomes that id, and every other
  /// claimant is blocked.
  Future<void> chooseMove(Buddy b, String newId) async {
    if (_remote) return;
    final it = await _up();
    await it.friendChoose(b.id, newId);
    // What is told of the moves is to have the choice in it.
    await _chosen;
    await _tellMoves(it);
  }

  /// This account started over with new keys (lib/account/recovery.dart): [mv] said to each friend not in [done], in the
  /// clear, since a friend can open nothing sealed by the new keys until they know them. Each told is added to [done]. How
  /// many of how many friends are told.
  Future<({int told, int of})> tellMoved(MoveStatement mv, Set<String> done) async {
    final to = [for (final b in [...friends, ...contested]) b.id];
    for (final id in to) {
      if (done.contains(id)) continue;
      try {
        if (await _port.send(id, Envelope(kind: 'moved', body: {'m': mv.toJson()}), sealed: false)) done.add(id);
      } catch (_) {}
    }
    return (told: to.where(done.contains).length, of: to.length);
  }

  /// Tells every friend this phone's name and line, after they changed.
  Future<void> shareProfile() async {
    _remote ? await _ask({'op': 'share'}) : await (await _up()).friendsTell();
  }

  /// Tells every friend what this person is playing ([game]), or that they are not (null): lib/games/game_activity.dart.
  Future<void> sayActivity(GameActivity? game) async {
    _remote ? await _ask({'op': 'ga', 'ga': game?.toJson()}) : await (await _up()).friendsTellPlaying(game == null ? '' : jsonEncode(game.toJson()));
  }

  /// This account's own wallet is [address], one this device holds the key of: signed, and each friend told once.
  Future<void> sayWallet(int chain, String address) async {
    if (!_remote && _port is BuddiesSigner) await (await _up()).friendsTellWallet(chain, address);
  }

  // --- vouches -------------------------------------------------------------------------------------------------------
  //
  // A friend says, signed, that an account is really someone's. Whose it is carries that to its own friends, and each of
  // them counts only those who are their friends too.

  /// Whether vouching is done here: not on a computer that speaks through its phone, where the phone's friends are.
  bool get vouchesHere => !_remote && _port is BuddiesSigner;

  /// Whether friends are not told who vouches for this account; null until that is read.
  bool? get vouchesHidden => _vouchesHidden;
  bool? _vouchesHidden;

  /// Who vouches for each person whose card was opened, by their id, and until when this account does; for this account
  /// under ''. Only the last few looked at are kept up to date.
  final _vouches = <String, ({core.FriendVouches now, StreamSubscription<Object?>? watch})>{};
  static const _vouchesWatched = 8;

  core.FriendVouches _vouchesOf(String id) {
    const none = (by: <String>[], until: null);
    final had = _vouches[id];
    final it = _running;
    if (had?.watch != null || it == null || _disposed) return had?.now ?? none;
    if (_vouches.entries.where((e) => e.value.watch != null).toList() case final all when all.length >= _vouchesWatched) {
      unawaited(all.first.value.watch!.cancel());
      _vouches[all.first.key] = (now: all.first.value.now, watch: null);
    }
    _vouches.remove(id);
    final watch = it.friendVouches(id).listen((now) {
      final had = _vouches[id];
      _vouches[id] = (now: now, watch: had?.watch);
      if (had == null || had.now.until != now.until || !listEquals(had.now.by, now.by)) _heard();
    });
    _vouches[id] = (now: had?.now ?? none, watch: watch);
    return _vouches[id]!.now;
  }

  /// Until when this account vouches for [b]; null where it does not. Vouching again renews it for another year.
  DateTime? vouchRunsOut(Buddy b) => switch (_vouchesOf(b.id).until) {
    final at? => DateTime.fromMillisecondsSinceEpoch(at),
    null => null,
  };

  /// Which of this account's own friends vouch for [b] (or for this account, where [b] is null), one a username.
  List<Buddy> vouchersOf(Buddy? b) => [for (final id in _vouchesOf(b?.id ?? '').by) ?byId(id)];

  /// Vouches for [b] (or takes this account's vouch back: [on] false), and tells them.
  Future<void> vouch(Buddy b, {bool on = true}) async {
    if (!vouchesHere) throw MeError(_notSigned);
    await _doOr((it, number) => it.friendVouch(number: number, id: b.id, on: on));
  }

  /// Whether this account carries the vouches it holds to its friends, who are told with the next carrying.
  Future<void> hideVouches(bool hide) async {
    if (!_remote) await (await _up()).vouchesHide(hide);
  }

  // --- what is heard of friends' names and devices --------------------------------------------------------------------

  /// What the watch on usernames found: whether the relay still gives each friend's, and this account's own, to whom it did.
  /// Null on a computer that asks its phone, and until it is read.
  final names = ValueNotifier<core.NamesWatched?>(null);

  /// What it found of the friend [id].
  core.NameChange? nameChangeOf(String id) => names.value?.friends.where((it) => it.friend == id).firstOrNull?.change;

  /// Told once of each thing that is wrong with this account's own username.
  static Stream<core.NameChange> get nameNotices => _nameNotices.stream;
  static final _nameNotices = StreamController<core.NameChange>.broadcast();

  static const namesKey = 'name_watch';

  /// When new devices of the friend [id] were heard from, the oldest first.
  Stream<List<core.NewDevices>> newDevicesOf(String id) => _remote ? const Stream.empty() : Stream.fromFuture(_up()).asyncExpand((it) => it.friendDevices(id));

  /// Something came from a device of [id]: its name, and which it says it takes the place of; [unnamedOld] where the account
  /// had one lately that says no name. With no [device], it is such a one itself.
  Future<void> heardDevice(String id, String? device, {String? replaces, bool unnamedOld = false}) async {
    if (_remote) return;
    final it = await _up();
    device == null ? await it.friendDeviceUnnamed(id) : await it.friendDevice(id: id, device: device, replaces: replaces, unnamedOld: unnamedOld);
  }

  /// Lets go of what is only this account's own, as it leaves this device: its introductions, even those on their way, and
  /// what was found of names.
  static Future<void> forget() async {
    final b = _instance;
    if (b == null || b._remote || b._begun == null) return;
    try {
      await (await b._up()).peopleForget();
    } on core.CoreFault catch (_) {}
  }

  /// Told as a request paid to reach this account is answered, with whose it was and the payment: `keep` where it was
  /// blocked (the Stardust is this account's), else it goes back to them. lib/main.dart sets it to PayToDm.
  static void Function(String id, String pay, bool keep)? onPaidAnswer;

  // --- on a computer paired with a phone -----------------------------------------------------------------------------
  //
  // Friends by username are the phone's: its routes reach them and its keys seal to them. A paired computer asks the
  // phone for each thing done (android DeskCalls "buddies", answered by the phone's [forComputer]) and holds the list
  // the phone answers with, asked again every little while so a request made to the phone shows here.

  /// Whether this is a computer's, speaking through its phone.
  bool get _remote => !Sms.ownNetwork && _port is _AppBuddiesPort;
  Timer? _poll;

  /// What the phone last said its friends are, as it said it.
  String? _lastSaid;

  /// Asks the phone to do [what], and takes the list it answers with. A refusal comes as a [MeError].
  Future<Map<String, Object?>> _ask(Map<String, Object?> what) async {
    final Map<String, dynamic> r;
    try {
      r = await Sms.instance.buddies(what);
    } on MeError {
      rethrow;
    } catch (e) {
      final m = RegExp(r'^PlatformException\([^,]*, (.*?), .*\)$', dotAll: true).firstMatch('$e');
      throw MeError(m?.group(1) ?? '$e');
    }
    if (_disposed) return r;
    final list = r['list'];
    if (list is List) {
      // Asked of the phone every twenty seconds: the listeners (the rail, people's faces) are told only when the
      // friends are different from the last asking.
      final said = jsonEncode(list);
      final same = said == _lastSaid;
      _lastSaid = said;
      _all = [for (final j in list) ?Buddy.fromJson(j)];
      if (!same) notifyListeners();
    }
    // What the phone's friends are playing (lib/games/game_activity.dart): said to the phone, so told here by it.
    if (r['ga'] is Map) GameActivities.instance.heardAll(r['ga']);
    if (r.containsKey('introductions')) introductions._fromPhone(r['introductions']);
    return r;
  }

  /// The phone's list read again, on a computer; nothing anywhere else.
  Future<void> refresh() async {
    if (!_remote) return;
    try {
      final r = await _ask({'op': 'list', if (_phoneStamp != null) 'have': _phoneStamp});
      _phoneStamp = r['stamp'] is String ? r['stamp'] as String : null;
    } catch (_) {}
  }

  /// The mark of the list the phone gave last (lib/desktop/desk_stamp.dart), said back to it, so that an unchanged one
  /// comes as a word. An old phone gives none.
  String? _phoneStamp;

  /// On the phone: what a paired computer asks of friends by username ([_ask] there). Each answer carries the list.
  Future<Object?> forComputer(Map<String, Object?> what) async {
    Buddy want() => byId('${what['id']}') ?? (throw MeError(_notHere));
    List<Object> list() => [for (final b in _all) b.toJson()];
    switch (what['op']) {
      case 'introductions':
        await introductions._onPhone(what);
      case 'lookup':
        return {'found': (await lookup('${what['u'] ?? ''}')).name, 'list': list()};
      case 'add':
        final b = await add('${what['u'] ?? ''}', keyPrefix: what['kp'] is String ? what['kp'] as String : null);
        return {'buddy': b.toJson(), 'list': list()};
      case 'accept':
        final b = await accept(want());
        return {'buddy': b.toJson(), 'list': list()};
      case 'decline':
        await decline(want());
      case 'remove':
        await remove(want());
      case 'block':
        await block('${what['id'] ?? ''}', username: '${what['u'] ?? ''}', key: '${what['k'] ?? ''}');
      case 'unblock':
        await unblock(want());
      case 'share':
        await shareProfile();
      case 'ga':
        // The computer's game, said to friends in this phone's name: the phone is who they are friends with.
        await sayActivity(GameActivity.fromJson(what['ga']));
    }
    final answer = <String, Object?>{
      'list': list(),
      'ga': GameActivities.instance.all(),
      if (what['op'] == 'list' || what['op'] == 'introductions') 'introductions': introductions._forComputer(),
    };
    // The computer's asking every twenty seconds, answered in a word where it has all of this already ([stampedFor]).
    return what['op'] == 'list' ? stampedFor(what['have'], answer) : answer;
  }

  // --- from its beginning to its end ---------------------------------------------------------------------------------

  /// On a phone: reads the kept list, listens to the routes, and begins asking unanswered requests again. On a
  /// paired computer: reads the phone's list, now and every twenty seconds.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    if (_remote) {
      await refresh();
      if (!_disposed) _poll = Timer.periodic(const Duration(seconds: 20), (_) => refresh());
      return;
    }
    // Invites texted to this phone's number before it had the app, waiting on the relay: taken once the number is
    // verified in Settings › Me (lib/invites/pending_invites.dart).
    if (identical(this, _instance) && _port is _AppBuddiesPort) PendingInvites.instance.start();
    final begun = _running != null, it = await _up();
    if (_disposed) return;
    if (begun) await it.peopleStart();
    _subs.addAll([
      _port.greetings.listen((g) => _came(g.from, g.envelope, sealed: false)),
      _port.received.listen((r) => _came(r.from, r.envelope, sealed: true)),
      Me.instance.ownChanged.listen((part) async => (await _up()).peopleChangedMine(part)),
      it.vouchesHidden().listen((hidden) {
        final told = _vouchesHidden != null;
        _vouchesHidden = hidden;
        if (told) _heard();
      }),
      it.namesWatched().listen((now) => names.value = now),
      it.introductions().listen(introductions._show),
    ]);
    Me.instance.addListener(_changed);
    _movesHeard = Moves.instance..addListener(_moved);
    _across?.homesChanged.addListener(_changed);
    _changed();
  }

  static const _kinds = {'hello', 'moved', 'buddy', 'home', 'vouch', 'name', Introductions.kind, OwnRoom.helloKind, ..._ownKinds};

  /// What the account's devices tell each other of the vouches it gave, of its profile, and of where it lives.
  static const _ownKinds = {'vouch-mine', 'profile-mine', 'home-mine'};

  void _came(String from, Envelope e, {required bool sealed}) {
    if (_kinds.contains(e.kind)) unawaited(_up().then((it) => it.personSaid(from: from, kind: e.kind, body: jsonEncode(e.body), sealed: sealed)));
  }

  @override
  void dispose() {
    _disposed = true;
    _started = false;
    _poll?.cancel();
    Me.instance.removeListener(_changed);
    _movesHeard?.removeListener(_moved);
    _across?.homesChanged.removeListener(_changed);
    for (final it in [..._subs, for (final v in _vouches.values) ?v.watch]) {
      it.cancel();
    }
    introductions._dispose();
    if (_part case final part?) {
      _seat!
        ..people = null
        ..running.remove(part)
        ..running.peopleEnd().ignore();
    }
    _giveUp();
    names.dispose();
    super.dispose();
  }
}

/// Someone in the list as the core last told of them, and as they are kept.
class _Row {
  _Row(this.at, _Row? before)
    : line = at.line ?? before?.line ?? '',
      picture = at.picture ?? before?.picture ?? '',
      banner = at.banner ?? before?.banner ?? '';

  final core.FriendRow at;
  final String line, picture, banner;

  /// Whether anything that is kept of them is new.
  bool get isNews => at.line != null || at.picture != null || at.banner != null;

  /// Writes the line with their pictures in it, which are base64.
  void write(StringBuffer out) {
    out.write(line.substring(0, line.length - 1));
    for (final (name, it) in [('p', picture), ('bp', banner)]) {
      if (it.isNotEmpty) out.writeAll([',"', name, '":"', it, '"']);
    }
    out.write('}');
  }

  Buddy? get buddy => Buddy.fromJson({...jsonDecode(line) as Map, 'p': picture, 'bp': banner});
}

/// The port in the app: the routes ([Net]) and their hub, followed as they start again.
class _AppBuddiesPort implements BuddiesPort, BuddiesAcross, IntroductionPort, BuddiesMine, BuddiesHeld {
  @override
  Future<bool> allowsIntroduction(String id) async {
    final api = StardustBridgeApi.live();
    return api.me == id && await api.allowsUnpaidDm(id);
  }

  _AppBuddiesPort() {
    Net.instance.listen((r) => _in.add((from: r.peer.id, envelope: r.envelope)));
    Net.instance.addListener(_follow);
    _follow();
  }

  /// Tells when the routes' [Homes] or their hub is another one, when the hub comes or goes, and when this account's record
  /// changed.
  final _homesChanged = ValueNotifier<int>(0);
  Homes? _homes;
  HubCarrier? _hub;
  void _homeMoved() => _homesChanged.value++;

  @override
  Homes? get homes => Net.instance.homes;
  @override
  Listenable get homesChanged => _homesChanged;
  @override
  bool passedOn(String id) => Net.instance.hub?.passedOn(id) ?? false;
  @override
  String? refusedWhy(String id) => Net.instance.hub?.refusedWhy[id];
  @override
  String recall(String key) => Net.instance.recall(key);
  @override
  void remember(String key, String value) => Net.instance.remember(key, value);

  final _in = StreamController<({String from, Envelope envelope})>.broadcast();
  final _hellos = StreamController<({String from, Envelope envelope})>.broadcast();
  Switchboard? _board;
  StreamSubscription<Object?>? _boardSub;

  /// Listens to the switchboard's strangers (greetings in the clear), and again each time the routes are set up anew.
  void _follow() {
    final homes = Net.instance.homes;
    if (!identical(homes, _homes)) {
      _homes?.removeListener(_homeMoved);
      _homes = homes;
      homes?.addListener(_homeMoved);
      _homeMoved();
    }
    final hub = Net.instance.hub;
    if (!identical(hub, _hub)) {
      _hub?.state.removeListener(_homeMoved);
      _hub = hub;
      hub?.state.addListener(_homeMoved);
      _homeMoved();
    }
    final board = Net.instance.board;
    if (identical(board, _board)) return;
    _boardSub?.cancel();
    _board = board;
    _boardSub = board?.strangers.listen((s) => _hellos.add((from: s.from, envelope: s.envelope)));
  }

  @override
  Future<({String id, String key})> me() async {
    final m = await Sms.instance.netIdentity();
    return (id: m.id, key: base64Encode(m.key));
  }

  @override
  Future<Uint8List> sign(List<int> message) => Sms.instance.netSign(message);

  @override
  String? get username => Me.instance.username;
  @override
  String get displayName => Me.instance.displayName;
  @override
  String get bio => Me.instance.bio;
  @override
  Future<({String id, String key})?> whois(String username) => Me.instance.whois(username);

  @override
  Future<void> keep(String json) async {
    // Quietly, on an iPhone too, where the word drew every page again (lib/main.dart): who shows a friend's picture
    // follows it (lib/ui/common/avatar.dart).
    await Sms.instance.buddiesKeep(json, quiet: true);
    await Net.instance.refresh();
  }

  @override
  Future<String> kept() => Sms.instance.buddiesKept();

  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    _held.remove(id);
    final board = Net.instance.board;
    if (board == null) return false;
    final peer = Net.instance.byId(id) ?? Peer(id: id);
    final d = await board.send(peer, envelope, sealed: sealed, only: const {'hub'});
    if (d.handed == Handed.held) _held.add(id);
    return d.sent;
  }

  /// Sends [envelope] by every way that is open to the friend [id].
  Future<bool> sendEveryWay(String id, Envelope envelope) async {
    final board = Net.instance.board, peer = Net.instance.byId(id);
    if (board == null || peer?.key == null) return false;
    return (await board.sendEveryWay(peer!, envelope)).any((d) => d.sent);
  }

  /// Which of the account's devices this one is, among those that were heard from this week, and how many there are: they
  /// share the lookups that the relay answers them.
  ({int index, int of}) get device {
    final all = {HubCarrier.device, for (final it in Net.instance.siblings) it.device}.where((it) => it.isNotEmpty).toList()..sort();
    final at = all.indexOf(HubCarrier.device);
    return at < 0 ? (index: 0, of: 1) : (index: at, of: all.length);
  }

  /// Those the relay said it keeps the last thing sent for ([heldFor]).
  final _held = <String>{};
  @override
  bool heldFor(String id) => _held.contains(id);
  @override
  bool hereNow(String id) => Net.instance.hub?.here.value.contains(id) ?? false;
  @override
  ({String relay, int since}) get holder => (relay: Net.instance.hub?.url ?? '', since: Net.instance.hub?.relayStartedAt ?? 0);

  /// By the relay, which hands it to the account's devices on it and keeps it for those that are away, straight to one that
  /// is linked, and by the account's own room (lib/net/own_room.dart), for those that are away or on another relay. Without
  /// [keep], that room has it only for the devices in it now.
  @override
  Future<bool> sendMine(Envelope envelope, {bool keep = true}) async => (await Net.instance.sendMine(envelope, room: keep ? 'kept' : 'live')).sent;

  @override
  bool get handingOver => Net.instance.own?.handingOver ?? false;

  @override
  Stream<({String from, Envelope envelope})> get received => _in.stream;
  @override
  Stream<({String from, Envelope envelope})> get greetings => _hellos.stream;
}
