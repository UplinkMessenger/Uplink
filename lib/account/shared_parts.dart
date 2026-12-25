/// The things the account's devices keep the same (lib/account/shared_choices.dart), each read from and put back into
/// the store that has it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:uplink_crypto/crypto.dart';

import '../app_state.dart';
import '../circles/circles.dart';
import '../friends/buddies.dart';
import '../friends/friends.dart';
import '../ui/shell/rail_sync.dart';
import '../voice/channels.dart';
import '../voice/voice.dart';
import '../voice/space_groups.dart';
import 'shared_choices.dart';

/// How the app is arranged and set, for [SharedChoices.startApp].
List<SharedPart> sharedParts(AppState app) => [
  RailPart(() => RailSync.instance),
  SpaceGroupsPart(SpaceGroups.instance),
  SharedNames('archived_spaces', names: () => Voice.instance.archivedSeeds, put: Voice.instance.archiveSeed, isReady: () => Voice.instance.started),
  SharedNames('silenced', names: () => Voice.instance.silencedIds, put: Voice.instance.setSilenced, isReady: () => Voice.instance.started),
];

/// Who and what the person is with: a record of their own, as they take the most room.
List<SharedPart> sharedPeople() => [FriendsPart(Buddies.instance, taken: (n) => n > 0 ? Friends.instance.catchUpAgain() : null), CirclesPart(Circles.instance), SpacesPart(Voice.instance)];

/// Friends, those blocked, and those taken off the list. The account's kept copy has friends too, with their names and
/// pictures (Buddies.takeFromAccount); that one is sealed only where the password was typed, half an hour later at the
/// soonest, and nothing is ever taken out of it. This is what a removal and a block go by. Of a friend it says their id,
/// key and username, and where they live if it is on another relay; the rest they tell a device themselves.
class FriendsPart extends SharedStanding {
  const FriendsPart(this._book, {this.taken});
  final Buddies _book;

  /// Told how many friends were new here.
  final void Function(int friends)? taken;

  @override
  String get id => 'friends';
  @override
  bool get ready => _book.keptHere;

  /// Blocked stands over gone, and gone over a friend, where all are of the same moment.
  @override
  int weight(Object? value) => value is Map && value['s'] == 'blocked' ? 2 : super.weight(value);

  @override
  Map<String, Object?> read() => {
    for (final e in _book.gone.entries) e.key: {'gone': e.value},
    for (final b in _book.all)
      if (b.state == 'yes' || b.state == 'blocked')
        b.id: {'at': b.at, 'u': b.username, 'k': b.key, if (b.state == 'blocked') 's': 'blocked', if (b.state == 'yes' && b.username.contains('@') && b.home != null) 'h': b.home},
  };

  @override
  void apply(Map<String, Object?> lines) {
    final gone = <String, int>{}, held = <Buddy>[];
    for (final e in lines.entries) {
      final said = SharedStanding.standing(e.value);
      if (said == null) continue;
      if (said.gone) {
        gone[e.key] = said.at;
        continue;
      }
      final v = e.value as Map, k = v['k'], u = v['u'];
      // The key must be the one the id is made of, or something else would be sealed to than was agreed on.
      if (k is! String || u is! String) continue;
      try {
        if (NetCrypto.idOf(base64Decode(k)) != e.key) continue;
      } catch (_) {
        continue;
      }
      held.add(Buddy(username: u, id: e.key, key: k, state: v['s'] == 'blocked' ? 'blocked' : 'yes', at: said.at, home: v['h'] is Map ? (v['h'] as Map).cast<String, Object?>() : null));
    }
    unawaited(_book.takeStandings(taken: gone, held: held).then((n) => taken?.call(n)));
  }
}

/// The circles this account is in, and those it left. As with friends, the account's kept copy has the whole of each.
class CirclesPart extends SharedStanding {
  const CirclesPart(this._circles);
  final Circles _circles;

  @override
  String get id => 'circles';
  @override
  bool get ready => _circles.started;

  @override
  Map<String, Object?> read() => {
    for (final e in _circles.standings.said.entries) e.key: {'gone': e.value},
    for (final c in _circles.all) c.seed: {'at': _circles.joinedAt(c.seed), 'l': '${c.seed}.${base64Url.encode(utf8.encode(c.name)).replaceAll('=', '')}${c.owner.isEmpty ? '' : '.${c.owner}'}', if (c.mine) 'mine': 1},
  };

  @override
  void apply(Map<String, Object?> lines) {
    final left = <String, int>{}, held = <({Circle circle, int at})>[];
    for (final e in lines.entries) {
      final said = SharedStanding.standing(e.value);
      if (said == null) continue;
      if (said.gone) {
        left[e.key] = said.at;
        continue;
      }
      final v = e.value as Map, c = Circle.fromLink('c.${v['l']}');
      if (c != null && c.seed == e.key) held.add((circle: v['mine'] == 1 ? c.copyWith(mine: true) : c, at: said.at));
    }
    _circles.takeStandings(left: left, held: held);
  }
}

/// The spaces of the person's own, made or shared by a friend, that are in no circle and no group; and those removed.
class SpacesPart extends SharedStanding {
  const SpacesPart(this._voice);
  final Voice _voice;

  @override
  String get id => 'spaces_own';
  @override
  bool get ready => _voice.started;

  @override
  Map<String, Object?> read() => {
    for (final e in _voice.standings.said.entries) e.key: {'gone': e.value},
    for (final c in _voice.own)
      if (c.group == null && c.circle == null) c.seed: {'at': _voice.cameAt(c.seed), 'c': c.toJson()},
  };

  @override
  void apply(Map<String, Object?> lines) {
    final left = <String, int>{}, held = <({VoiceChannel space, int at})>[];
    for (final e in lines.entries) {
      final said = SharedStanding.standing(e.value);
      if (said == null) continue;
      if (said.gone) {
        left[e.key] = said.at;
        continue;
      }
      final c = VoiceChannel.fromJson((e.value as Map)['c']);
      if (c != null && c.seed == e.key) held.add((space: c, at: said.at));
    }
    unawaited(_voice.takeStandings(left: left, held: held));
  }
}

/// The rail's order and folders. They also go straight from device to device (lib/ui/shell/rail_sync.dart), which a
/// page in a browser has too; here is what a device finds that was away, or signed in after. One line, the whole order
/// with when the person last changed it, by which the newer is told.
class RailPart extends SharedPart {
  const RailPart(this._rail);
  final RailSync? Function() _rail;

  @override
  String get id => 'rail';
  @override
  bool get ready => _rail() != null;
  @override
  bool get removes => false;

  @override
  Map<String, Object?> read() {
    final said = _rail()!.said;
    return {if (said['order'] != '[]') 'order': said};
  }

  @override
  void apply(Map<String, Object?> lines) {
    if (lines['order'] case final Map said) _rail()!.heard({'at': said['at'], 'order': said['order']});
  }

  @override
  int? newer(String name, Object? a, Object? b) => RailSync.newer(a, b);
}

/// The groups of spaces: a line for each group's name, one for each space in one, and one for the groups' order. Which
/// are folded is each device's own, as the rail's open folders are.
class SpaceGroupsPart extends SharedPart {
  const SpaceGroupsPart(this._groups);
  final SpaceGroups _groups;

  @override
  String get id => 'spaces';
  @override
  bool get ready => _groups.started;

  @override
  Map<String, Object?> read() => {
    if (_groups.groups.isNotEmpty) 'order': [for (final g in _groups.groups) g.id],
    for (final g in _groups.groups) 'g:${g.id}': g.name,
    for (final e in _groups.filed.entries) 'in:${e.key}': e.value,
  };

  @override
  void apply(Map<String, Object?> lines) {
    final names = <String, String>{}, of = <String, String>{};
    for (final e in lines.entries) {
      final value = e.value;
      if (value is! String || value.isEmpty) continue;
      if (e.key.startsWith('g:')) names[e.key.substring(2)] = value;
      if (e.key.startsWith('in:')) of[e.key.substring(3)] = value;
    }
    final order = lines['order'];
    final ids = {
      if (order is List)
        for (final id in order)
          if (names.containsKey(id)) id as String,
      ...names.keys.toList()..sort(),
    };
    _groups.take([for (final id in ids) SpaceGroup(id, names[id]!)], of);
  }
}
