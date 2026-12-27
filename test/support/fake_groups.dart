import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' show Fake;
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/groups.dart';
import 'package:ghost_messaging/sms.dart' show E2eState;
import 'package:ghost_relay/hub.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;
import 'package:uplink_routes/carrier.dart';

import 'hub_pair.dart';
import 'network.dart';

// Stand-ins for the phone that Groups stands on (lib/friends/groups.dart, GroupsPort): several phones in one [World], each
// with its own records and conversation, on a network in memory (network.dart). A phone's friends are started in its core as
// it is first asked for.

/// The phones there are, by the names of their keys, and the relay they are all on.
class World {
  final Map<String, FakeGroupsPort> phones = {};
  final relay = MemoryHub(Hub(now: Zone.current.bindCallback(clock.now)));
}

class _Routes extends ChangeNotifier {
  void say() => notifyListeners();
}

/// What a phone's friends stand on: the routes of [phone], and a record for each friend.
class _FriendsPort extends Fake implements FriendsPort {
  _FriendsPort(this.phone);
  final FakeGroupsPort phone;

  @override
  AppCore get seat => phone.core;
  @override
  bool get numbers => true;
  @override
  List<String> get listed => const [];
  @override
  List<String> get blocked => const [];
  @override
  String get relay => 'wss://relay.test/hub';
  @override
  ({String device, String name})? get thisDevice => null;
  @override
  bool get internet => phone.isUp;
  @override
  late final Listenable changed = Listenable.merge([phone._routes, phone.hub.state]);
  @override
  void wake(String id, String address) => phone.woken.add(id);

  @override
  Future<List<E2eState>> states() async => [
    for (final number in phone.friends)
      if (phone._phoneAt(number) case final other?) E2eState(address: number, state: 'on', friend: 'yes', hasGhost: true, id: other.me),
  ];
}

class FakeGroupsPort extends Device implements GroupsPort {
  FakeGroupsPort(World world, String number) : this._(world, number, Zone.current, ValueNotifier(Duration.zero));
  FakeGroupsPort._(this.world, this.number, Zone zone, this._ahead)
    : super(world.relay, core: () => AppCore(now: () => zone.run(clock.now).add(_ahead.value), timer: (after, then) => zone.run(() => Timer(after, then)))) {
    world.phones[me] = this;
    fate = (it) => unreached.contains(it.to) ? Fate.refused : Fate.goes;
    use(relay);
  }

  final World world;

  /// This phone's number, and its name to the routes.
  final String number;
  @override
  String get me => id;
  String get key => base64Encode(keys.public);

  /// The numbers of this phone's friends (encryption on, and friends).
  final Set<String> friends = {};
  void befriend(String number) {
    friends.add(number);
    routesChanged();
  }

  /// How far this phone's clock is ahead.
  final ValueNotifier<Duration> _ahead;
  set ahead(Duration by) => _ahead.value = by;

  Friends? _friends;
  @override
  AppCore get seat {
    if (_friends == null) {
      board!.know();
      unawaited(hub.start());
      unawaited((_friends = Friends(_FriendsPort(this))).start());
    }
    return core;
  }

  Future<void> close() async {
    await _friends?.shutdown();
    await leave();
  }

  /// The phone's records are read again.
  Future<void> readAgain() => seat.running.groupsBegin();

  /// The address the routes hold another phone under here, by its name, where it is not that phone's own number: on
  /// Android, a member of a group is held under whatever the group's admin wrote for them.
  final Map<String, String> listedAs = {};

  /// Whether a route is up here.
  set up(bool up) => unawaited(up ? hub.start() : hub.stop());

  /// The phones no route reaches from here just now, by name, though one is up: as with no relay and the local network
  /// linked to some members and not others. What is sent to one is taken by no route.
  final Set<String> unreached = {};

  /// What is owed to members as this phone last kept it, and the routes changing (a test says when).
  String? keptOwed;
  int get owedCount => (jsonDecode(keptOwed ?? '[]') as List).length;
  final _routes = _Routes();

  /// The people or the routes changed, as when one comes up or a link to someone's device is made.
  void routesChanged() {
    board!.know();
    _routes.say();
  }

  @override
  Future<String?> owed() async => keptOwed;
  @override
  Future<void> keepOwed(String owed) async => keptOwed = owed;

  /// For a screen's picture: the conversation a group is on this phone, and who a number is in its contacts.
  final Map<String, int> threads = {};
  final Map<String, String> names = {};

  /// The groups as this phone keeps them, what is in each one's conversation, and who was sent the wake.
  final Map<String, Map<String, dynamic>> records = {};
  final Map<String, List<String>> lines = {};
  final rows = <int, ({String group, String words, String state})>{};
  final woken = <String>[];
  Iterable<Went> get sent => went;

  FakeGroupsPort? _phoneAt(String number) => world.phones.values.where((p) => p.number == number).firstOrNull;

  /// Whether the routes reach the phone named [id] from here: a friend, or a member of a group this phone is in.
  bool _reaches(String id) {
    final other = world.phones[id];
    if (other == null) return false;
    if (friends.contains(other.number)) return true;
    return records.values.any((r) => r['gone'] != true && (r['members'] as List).any((m) => (m as Map)['i'] == id));
  }

  /// Nothing is taken from a name the routes do not reach from here.
  @override
  Iterable<Peer> get people => [
    for (final it in world.phones.values)
      if (it != this && _reaches(it.id)) Peer(id: it.id, key: keyWith(it.keys), address: listedAs[it.id] ?? it.number),
  ];
  @override
  Peer? byId(String id) => people.where((it) => it.id == id).firstOrNull;

  Group _view(Map<String, dynamic> r) => Group.from({
        ...r,
        'thread': threads[r['id']] ?? 100 + records.keys.toList().indexOf(r['id'] as String),
        'members': [
          for (final m in (r['members'] as List).cast<Map>())
            {'id': m['i'], 'key': m['k'], 'address': m['a'], 'name': names[m['a']], 'admin': (r['admins'] as List).contains(m['i']), 'me': m['i'] == me},
        ],
      });

  @override
  Future<List<Group>> groups() async => records.values.map(_view).toList();

  @override
  Future<Map<String, dynamic>> draft(String id, String name, List<String> addresses) async => {
        'id': id,
        'name': name,
        'v': 1,
        'members': [
          {'i': me, 'k': key, 'a': ''},
          for (final a in addresses) await member(a),
        ],
        'admins': [me],
      };

  @override
  Future<Map<String, dynamic>> member(String address) async {
    final other = _phoneAt(address);
    if (other == null || !friends.contains(address)) throw Exception('No key is here for $address');
    return {'i': other.me, 'k': other.key, 'a': address};
  }

  @override
  Future<Group> save(Map<String, dynamic> state) async {
    final id = state['id'] as String;
    records[id] = {...state, 'members': [for (final m in (state['members'] as List)) Map<String, dynamic>.from(m as Map)], 'admins': List<String>.from(state['admins'] as List)};
    board!.know();
    return _view(records[id]!);
  }

  @override
  Future<int> storeOut(String id, String words) async {
    final row = rows.length + 1;
    rows[row] = (group: id, words: words, state: 'sending');
    (lines[id] ??= []).add('me: $words');
    return row;
  }

  @override
  Future<void> rowState(int row, String state) async => rows[row] = (group: rows[row]!.group, words: rows[row]!.words, state: state);
  @override
  Future<void> storeIn(String id, String from, String words, int at) async => (lines[id] ??= []).add('${world.phones[from]!.number}: $words');
  @override
  Future<void> note(String id, String words) async => (lines[id] ??= []).add('* $words');
}
