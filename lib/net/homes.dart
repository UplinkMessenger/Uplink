import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_core.dart';
import 'home_record.dart';
import 'hub_carrier.dart';
import 'hub_link.dart';

/// Someone found by their username on a relay ([Homes.whois]).
class FoundOnRelay {
  FoundOnRelay(WhoThere it) : id = it.id, key = it.key, home = it.home == null ? null : HomeRecord(it.home!), here = it.here, talks = it.talks;

  /// Their name (NetCrypto.idOf their key) and their public key in base64.
  final String id;
  final String key;

  /// Where they live, by their own signature. Null where the relay asked has no record of theirs: they can't be reached
  /// from another relay then.
  final HomeRecord? home;

  /// The relay asked is this app's own: they are someone here.
  final bool here;

  /// Whether their relay passes messages to other relays at all.
  final bool talks;
}

/// Why nobody could be asked for a username, in words to show.
class HomeError implements Exception {
  HomeError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Where this account lives, as it signs it, and what its relay is told of where its friends live
/// (docs/network/open-network.md, section 4). The core sees to both (native/core/src/net/homes.rs): this shows its record,
/// and tells it of friends' records and of a move to another relay.
///
/// It tells its listeners when the record changes, so friends can be told (lib/friends/buddies.dart).
class Homes extends ChangeNotifier {
  /// For the account of [signer], whose record and count are read with [read] and given to [write]. [dial]: how a relay is
  /// reached that is not the account's. [pace]: how long things are given, for a test.
  Homes({required this.signer, required String Function(String key) read, required void Function(String key, String value) write, DateTime Function()? now, HubDial? dial, AppCore? core, this.pace})
      : _alone = core == null,
        _core = core ?? AppCore(now: now) {
    final host = _host;
    host._homes?._letGo();
    host._homes = this;
    _core.signer = signer;
    if (dial != null) _core.dialElsewhere = dial;
    _core.running.add(_part = CorePart(kept: {for (final name in const ['net_home', 'net_home_n', 'net_home_others']) name: read(name)}, keep: write, begin: _begin));
    _said = _core.running.homes().listen(_is);
  }

  final NetSigner signer;
  final HomesPace? pace;
  final AppCore _core;
  final bool _alone;
  HomesHost get _host => _core;
  late final CorePart _part;
  late final StreamSubscription<HomesNow> _said;

  void _begin(Core core) {
    _host._none();
    unawaited(core.homesBegin(me: signer.id, key: signer.publicKey, pace: pace));
    unawaited(core.homesAt(_hub?.link));
    _tell(_friends.values);
  }

  /// This account's own record; null until one is made.
  HomeRecord? mine;

  /// The highest count that this account is known to have used for one.
  int count = 0;

  /// Why the last record could not be made, in words to show; null where nothing went wrong.
  String? problem;

  void _is(HomesNow now) {
    mine = now.mine == null ? null : HomeRecord(now.mine!);
    count = now.count;
    problem = now.unsigned ? 'Where this account lives could not be signed: ${_core.unsigned}' : null;
    notifyListeners();
  }

  /// The account's way to its relay.
  HubCarrier? get hub => _hub;
  HubCarrier? _hub;

  /// Follows [hub], the account's way to its relay.
  void attach(HubCarrier hub) {
    if (identical(hub, _hub)) return;
    _hub = hub;
    unawaited(_core.running.homesAt(hub.link));
  }

  void _letGo() {
    unawaited(_said.cancel());
    _core.running.remove(_part);
    _host._none();
    _host._homes = null;
    unawaited(_core.running.homesAt(null));
  }

  @override
  void dispose() {
    if (identical(_host._homes, this)) _letGo();
    if (_alone) unawaited(_core.running.end());
    super.dispose();
  }

  // The relay in use.

  static RelayInUse _at(HubRelay? relay, String dialled) => (url: dialled, id: relay?.id, own: relay?.url, via: relay?.via);
  RelayInUse? get _here => _hub == null ? null : _at(_hub!.relay, _hub!.url);

  /// Whether the relay this app uses passes packets to other relays, as it said in its hello.
  bool get relayTalks => _hub?.relay?.fed ?? false;

  /// The address that a record names for the relay this app uses.
  String? get here => _here == null ? null : relayHere(_here!);

  /// The same for a relay dialled at [dialled] that said [relay] of itself; null where it has no address.
  static String? addressOf(HubRelay? relay, String dialled) => relayHere(_at(relay, dialled));

  /// Whether the relay at [host] (as written after a username's `@`) is the one this app uses, or has the same usernames.
  bool isHere(String host) => _here != null && relayHostIsHere(_here!, host);

  /// Where a plain username is asked from here: null for this relay's own directory; the box's name where this app is on
  /// another official relay, since the box keeps the usernames of them all.
  String? get directoryHost => _here == null ? null : relayNames(_here!);

  // What it is told.

  /// Told as a move is made, before the relay being left is left (lib/friends/buddies.dart): the friends on it are told
  /// where this account lives now while they can still be reached through it. Waited for, a few seconds at most.
  Future<void> Function()? beforeLeaving;

  /// Sees to it that there is a record for the relay in use, and new enough. Done once there is, or it could not be made.
  Future<void> ensure() => _host._wait(_host._done, _core.running.homesEnsure);

  /// The account is about to move to the relay at [address] (what a record names for it: [addressOf]), dialled at
  /// [dialled]. A record is made for it and given to the new relay first, then to the one being left, and then to the
  /// friends there ([beforeLeaving]). [pass]: the pass phrase the new relay asks for, where it asks one.
  Future<void> moveTo(String address, {String? dialled, String? pass}) => _host._wait(_host._done, (number) => _core.running.homesMove(number: number, address: address, url: dialled ?? address, pass: pass));

  /// A record of this account's own, made by another of its devices and told by it (lib/friends/buddies.dart): the relay it
  /// names first is that device's, named in this one's from now on.
  void fromOwnDevice(Object? json) => unawaited(_core.running.homesOfMine(jsonEncode(json)));

  /// The records of friends, by their name.
  final _friends = <String, Map<String, Object?>>{};

  /// A friend's record ([rec], already checked): given to the relay where they live on another, so that it can route to
  /// them. Only friends' and those this account asked, never a stranger's who only asked.
  void give(Map<String, Object?> rec) {
    if (rec['a'] case final String id) {
      _friends[id] = rec;
      _tell([rec]);
    }
  }

  void _tell(Iterable<Map<String, Object?>> recs) {
    if (identical(_host._homes, this)) unawaited(_core.running.homesGive([...recs.map(jsonEncode)]));
  }

  /// [id] is no longer a friend (or never was one): their record is no longer given.
  void forget(String id) {
    if (_friends.remove(id) != null && identical(_host._homes, this)) unawaited(_core.running.homesForget([id]));
  }

  /// Who has the username [name] on the relay at [host] (`relay.example`, as written after the `@`): asked when the person
  /// asks to add them, never while they type. Of this app's own relay where it talks to others; else of that relay itself,
  /// under a key made for the one question, but not where [dial] is false (a request checked as it comes: the host is a
  /// stranger's to name). Null where nobody has the name there; a [HomeError] where nobody could be asked.
  Future<FoundOnRelay?> whois(String name, String host, {bool dial = true}) async {
    final it = await _host._wait(_host._asked, (number) => _core.running.homesWhois(number: number, name: name, host: host, through: !dial));
    if (it.no case final no?) throw HomeError(_whoisNoWords(no, host, it.said));
    return it.who == null ? null : FoundOnRelay(it.who!);
  }
}

String _whoisNoWords(WhoisNo no, String host, String? said) => switch (no) {
      WhoisNo.noAddress => '"$host" isn\'t a relay\'s address.',
      WhoisNo.mayNot => '"$host" isn\'t a relay this app can ask: a relay\'s address is a name on the internet, on the usual port.',
      WhoisNo.off => 'Your relay doesn\'t pass messages to $host.',
      WhoisNo.refused => '$host doesn\'t take messages from your relay.',
      WhoisNo.notNow => '$host can\'t be asked through your relay just now.',
      WhoisNo.said => said ?? 'That did not work.',
      WhoisNo.unreached => 'That relay couldn\'t be reached.',
      WhoisNo.turnedAway => 'That relay refused this app.',
      WhoisNo.closed => 'That relay closed the connection.',
      WhoisNo.silent => 'That relay didn\'t answer.',
      WhoisNo.unknown => said ?? 'That relay couldn\'t say.',
    };

/// What the core asks and says of where accounts live (native/core/src/net/homes.rs).
mixin HomesHost implements Host {
  Homes? _homes;

  // What was asked under a number.
  final _done = <int, Completer<void>>{}, _asked = <int, Completer<Whois>>{};
  int _number = 0;

  Future<T> _wait<T>(Map<int, Completer<T>> all, Future<void> Function(int number) ask) {
    final number = ++_number, done = all[number] = Completer<T>();
    unawaited(ask(number));
    return done.future;
  }

  /// Nothing comes any more of what was asked.
  void _none() {
    _done.keys.toList().forEach(homesDone);
    _asked.keys.toList().forEach((number) => whoisSaid(number, (no: WhoisNo.closed, said: null, who: null)));
  }

  @override
  void homesDone(int number) => _done.remove(number)?.complete();
  @override
  void whoisSaid(int number, Whois who) => _asked.remove(number)?.complete(who);
  @override
  Future<bool> beforeLeaving() async {
    await _homes?.beforeLeaving?.call();
    return true;
  }
}
