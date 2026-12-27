import 'dart:typed_data';

import 'package:uplink_core/uplink_core.dart' as core;
import 'package:uplink_crypto/crypto.dart';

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
  static String addressOf(String username) => core.usernameAddress(username);
  static bool isUsername(String address) => core.usernameContact(address) != null;

  static List<Buddy> read(String text) => [
    for (final row in core.usernameDirectoryEntries(text))
      Buddy(id: row.id, username: row.username, key: row.key, state: row.state, name: row.name, at: row.at, picture: row.picture),
  ];

  static core.DirectoryRows _rows(List<Buddy> list, [String query = '']) => core.directoryRows(
    [for (final b in list) (state: b.state, name: b.name, username: b.username)],
    query,
  );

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
    final devices = core.usernameDevices([
      for (final b in list) (id: b.id, username: b.username, at: b.at, state: b.state),
    ]);
    for (final device in devices) {
      final b = list[device.place];
      _byName[device.name] = b;
      _devices[b.username] = device.others;
    }
    _indexed = list;
    _indexedCount = list.length;
  }

  /// The friend by username [address] stands for, as [states] has them: of those who said yes under that username, the
  /// newest (usernameDevices). Never a request not yet answered, or someone blocked, whatever username it gave:
  /// one could name itself after a friend and give the conversation with them its own name (found in review,
  /// 2026-11-23). Null for anyone else.
  Buddy? buddyAt(String address) {
    final name = core.usernameContact(address);
    if (name == null) return null;
    _index();
    return _byName[name];
  }

  /// The friend at [address] in the shape the phone gives a person of a conversation.
  Map<String, Object?> person(String address) => _person(address, buddyAt(address));

  Map<String, Object?> _person(String address, Buddy? b) {
    final person = core.usernamePerson(
      address: address,
      card: b == null ? null : (username: b.username, name: b.name, id: b.id, picture: b.picture.isNotEmpty),
      photos: photos,
    );
    return {'address': address, 'name': person.notes ? 'Notes'.t : person.name, 'photo': ?person.photo};
  }

  /// Where things stand with each friend, as the phone's encryption record has it: on, and friends. One for each
  /// username, by the install it stands for (the newest: usernameDevices), which is where what is written to them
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
        'others': List.of(_devices[b.username]!),
      };

  /// The phone's own records (android E2e.list) with any whose address is a username's left out: a number's record
  /// can't be one, and a text from a sender named "@maya" (some networks let a sender name itself) would otherwise
  /// stand for the friend by username with that name.
  static List<Object?> phoneRecords(List<Object?>? list) {
    final records = list ?? const <Object?>[];
    final keep = core.usernamePhoneRecords([for (final row in records) row is Map ? '${row['address'] ?? ''}' : null]);
    return [for (final i in keep) records[i]];
  }

  NetKeys? _identity;
  Future<List<core.UsernamePeer>>? _building;
  List<Buddy>? _buildingFor;

  void changed() {
    _buildingFor = null;
    _building = null;
    _indexed = null;
    _byName.clear();
    _devices.clear();
  }

  void forgetPeers() {
    _identity = null;
    changed();
  }

  /// Share the worker request for this exact directory and identity. Never
  /// give a phone channel the cached key buffers or a previous account's answer.
  Future<List<Map<String, Object>>> peers(NetKeys keys) async {
    final list = buddies();
    if (!identical(_identity, keys) || !identical(_buildingFor, list)) {
      _identity = keys;
      _buildingFor = list;
      _building = null;
    }
    final request = _building ??= core.usernamePeers(keys.scalar, [
      for (final b in list) (id: b.id, username: b.username, key: b.key, state: b.state),
    ]);
    late final List<core.UsernamePeer> result;
    try {
      result = await request;
    } catch (_) {
      if (identical(_building, request)) _building = null;
      rethrow;
    }
    if (!identical(_identity, keys)) return [];
    if (!identical(_building, request)) return peers(keys);
    return [
      for (final p in result) {'id': p.id, 'address': p.address, 'key': Uint8List.fromList(p.key)},
    ];
  }

  /// Friends by username whose name or username has [query] in it, as the phone's contacts are searched.
  List<Map<String, String>> search(String query) {
    final list = buddies();
    return [for (final i in _rows(list, query).friends) {'name': list[i].shown, 'address': addressOf(list[i].username)}];
  }
}
