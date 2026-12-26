import 'dart:convert';
import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

import '../chat/notes_to_self.dart';
import '../friends/buddies.dart';
import '../l10n/words.dart';

/// The friends by username, as the calls of a phone have people: who an address stands for, how things stand with each,
/// and the key each one's routes seal with.
class FriendDirectory {
  FriendDirectory(this.buddies, {this.photos = false});

  /// The friends by username, as they are kept now.
  final List<Buddy> Function() buddies;

  /// Whether a friend's own picture, from their profile, is their face in a conversation ([person]): on an iPhone or
  /// iPad of its own, which has no contacts' photos to give. Drawn from the friend kept here (lib/ui/common/common.dart), never
  /// asked of a phone.
  final bool photos;

  /// How a person's photo names a friend's own picture: this, then the friend's id.
  static const photoPrefix = 'friend:';

  /// A friend's address here is their username with an @ before it, which no phone number has.
  static String addressOf(String username) => '@$username';
  static bool isUsername(String address) => address.startsWith('@');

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

  /// The list of friends is another.
  void changed() {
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
        final results = await _derive(keys.scalar, missing);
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

  static Future<Map<(String, String), Uint8List>> _derive(Uint8List own, List<(String, String)> missing) async {
    final public = {for (final id in missing) id: ?_publicKey(id.$1, id.$2)};
    final made = await core.routeKeys(own, [...public.values]);
    return {for (final (i, id) in public.keys.indexed) id: ?made[i]};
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
