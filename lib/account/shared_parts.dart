/// The things the account's devices keep the same (lib/account/shared_choices.dart), each read from and put back into
/// the store that has it.
library;

import '../app_state.dart';
import '../ui/shell/rail_sync.dart';
import '../voice/space_groups.dart';
import 'shared_choices.dart';

/// All of the app's, for [SharedChoices.startApp].
List<SharedPart> sharedParts(AppState app) => [
  RailPart(() => RailSync.instance),
  SpaceGroupsPart(SpaceGroups.instance),
];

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
