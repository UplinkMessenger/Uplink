/// A workspace's channels arranged as the person likes them (asked where the order goes, he
/// chose "Uplink only" for Discord and Uplink's own sections for Slack). Nothing is written to the service: Discord's
/// order stays the server's (changing it there needs Manage Channels and changes it for everyone), and Slack's own
/// sidebar sections are not read or written.
///
/// The service's order is the start: Discord's categories, and its channels in their places in them; Slack's channels
/// in one list by name. Over it the person may put a channel in another group or another place in its group, put the
/// groups in another order, and make groups of their own (Slack's sections, as its sidebar has them; Discord may have
/// them too). Only what the person changed is kept, so a channel or category new in the service still comes in where
/// the service puts it: a group not placed by the person comes after those placed, in the service's order; a channel
/// not placed comes after those placed in its group, in the service's order.
///
/// Group `''` is no group: the channels in no category (Discord's, listed before every category) or all of Slack's
/// until the person makes a section. It appears under Channels.
///
/// Kept per workspace with the app's choices (`workspace_layout:<network>:<id>`), and the same on every device of the
/// account (lib/account/shared_parts.dart).
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app_state.dart';

/// One channel as the service places it: its group (Discord's category; `''` for none) with that group's name and
/// place, and its own place in the group.
@immutable
class LayoutItem {
  const LayoutItem({required this.id, this.group = '', this.groupName = '', this.groupPosition = -1, this.position = 0, this.name = '', this.voice = false});
  final String id;
  final String group;
  final String groupName;
  final int groupPosition;
  final int position;

  /// Discord numbers text and voice channels separately within a category.
  final bool voice;

  /// Its name, which orders those of a group with the same place (Slack's, all at 0).
  final String name;
}

/// A group as drawn: its id, its name, whether the person made it, and its channels' ids in order.
@immutable
class LayoutGroup {
  const LayoutGroup({required this.id, required this.name, this.own = false, required this.items});
  final String id;
  final String name;
  final bool own;
  final List<String> items;

  @override
  String toString() => '$id:$name$items';
}

/// What the person changed of one workspace's list.
class WorkspaceLayout {
  WorkspaceLayout({List<String>? groups, Map<String, String>? placed, Map<String, List<String>>? order, Map<String, String>? own})
      : groups = groups ?? [],
        placed = placed ?? {},
        order = order ?? {},
        own = own ?? {};

  /// The groups' order, as the person last left it.
  final List<String> groups;

  /// The group each channel the person moved is in, by its id.
  final Map<String, String> placed;

  /// Each group's channels in the order the person last left them.
  final Map<String, List<String>> order;

  /// The groups the person made, by id, with their names.
  final Map<String, String> own;

  bool get isEmpty => groups.isEmpty && placed.isEmpty && order.isEmpty && own.isEmpty;

  Map<String, Object> toJson() => {'groups': groups, 'placed': placed, 'order': order, 'own': own};

  static WorkspaceLayout fromJson(Object? j) {
    if (j is! Map) return WorkspaceLayout();
    List<String> strings(Object? l) => [for (final s in (l is List ? l : const [])) if (s is String) s];
    Map<String, String> pairs(Object? m) => {for (final e in (m is Map ? m.entries : const <MapEntry>[])) if (e.key is String && e.value is String) e.key as String: e.value as String};
    final order = j['order'];
    return WorkspaceLayout(
      groups: strings(j['groups']),
      placed: pairs(j['placed']),
      order: {for (final e in (order is Map ? order.entries : const <MapEntry>[])) if (e.key is String) e.key as String: strings(e.value)},
      own: pairs(j['own']),
    );
  }

  /// [items] in their groups, in order: the service's arrangement with the person's changes over it.
  List<LayoutGroup> arrange(List<LayoutItem> items) {
    // The service's groups, in its order (no group first), and each channel's place in it.
    final service = <String, ({String name, int position})>{};
    for (final i in items) {
      service.putIfAbsent(i.group, () => (name: i.groupName, position: i.group.isEmpty ? -1 << 30 : i.groupPosition));
    }
    final serviceOrder = service.keys.toList()
      ..sort((a, b) {
        final c = service[a]!.position.compareTo(service[b]!.position);
        return c != 0 ? c : a.compareTo(b);
      });
    bool exists(String g) => g.isEmpty || service.containsKey(g) || own.containsKey(g);
    final byGroup = <String, List<LayoutItem>>{};
    for (final i in items) {
      final moved = placed[i.id];
      byGroup.putIfAbsent(moved != null && exists(moved) ? moved : i.group, () => []).add(i);
    }
    // The groups: as the person put them, then the rest in the service's order, then the person's own not yet placed.
    // A group of the person's is drawn even with nothing in it, so a channel can be put in it.
    final ids = <String>{
      for (final g in groups) if (exists(g)) g,
      if (byGroup.containsKey('') && !groups.contains('')) '',
    };
    for (final g in [...serviceOrder, ...own.keys]) {
      ids.add(g);
    }
    final out = <LayoutGroup>[];
    for (final g in ids) {
      final members = byGroup[g] ?? const <LayoutItem>[];
      if (members.isEmpty && !own.containsKey(g)) continue;
      final kept = order[g] ?? const <String>[];
      final rank = {for (final (n, id) in kept.indexed) id: n};
      final sorted = [...members]..sort((a, b) {
          final ra = rank[a.id], rb = rank[b.id];
          if (ra != null || rb != null) return ra == null ? 1 : (rb == null ? -1 : ra.compareTo(rb));
          var c = a.group == b.group ? 0 : (service[a.group]?.position ?? 0).compareTo(service[b.group]?.position ?? 0);
          if (c == 0 && a.voice != b.voice) return a.voice ? 1 : -1;
          if (c == 0) c = a.position.compareTo(b.position);
          if (c == 0) c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          return c != 0 ? c : a.id.compareTo(b.id);
        });
      out.add(LayoutGroup(id: g, name: own[g] ?? service[g]?.name ?? '', own: own.containsKey(g), items: [for (final i in sorted) i.id]));
    }
    return out;
  }

  /// Puts channel [id] into group [group] ([group] as drawn now in [drawn]), before [before] (null: at its end).
  void move(List<LayoutGroup> drawn, String id, String group, {String? before}) {
    _keepGroups(drawn);
    for (final g in drawn) {
      order[g.id] = [for (final i in g.items) if (i != id) i];
    }
    final list = order[group] ??= [];
    final at = before == null ? -1 : list.indexOf(before);
    at < 0 ? list.add(id) : list.insert(at, id);
    placed[id] = group;
  }

  /// Puts group [group] at [index] among the groups as drawn now in [drawn].
  void moveGroup(List<LayoutGroup> drawn, String group, int index) {
    _keepGroups(drawn);
    groups.remove(group);
    groups.insert(index.clamp(0, groups.length), group);
  }

  /// A move in the list as one column of rows (lib/ui/workspace/arrange_channels.dart): each group's heading, then its
  /// channels. Row [from] taken out and put back at [to] (counted with it out). A heading moved moves its group, its
  /// channels with it; a channel moved goes into the group whose heading is above where it lands.
  void reorderRows(List<LayoutGroup> drawn, int from, int to) {
    final rows = <({String group, String? item})>[
      for (final g in drawn) ...[(group: g.id, item: null), for (final i in g.items) (group: g.id, item: i)],
    ];
    if (from < 0 || from >= rows.length || to < 0 || to > rows.length - 1 || from == to) return;
    final moved = rows.removeAt(from);
    rows.insert(to, moved);
    if (moved.item == null) {
      final headings = [for (final r in rows) if (r.item == null) r.group];
      moveGroup(drawn, moved.group, headings.indexOf(moved.group));
      return;
    }
    var group = drawn.first.id;
    for (var k = to - 1; k >= 0; k--) {
      if (rows[k].item == null) {
        group = rows[k].group;
        break;
      }
    }
    final next = to + 1 < rows.length ? rows[to + 1] : null;
    move(drawn, moved.item!, group, before: next?.item);
  }

  /// Makes a group of the person's called [name], placed at the end; gives its id.
  String addGroup(List<LayoutGroup> drawn, String name, {String? id}) {
    final gid = id ?? 'own:${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    own[gid] = name;
    _keepGroups(drawn);
    groups.add(gid);
    return gid;
  }

  void renameGroup(String group, String name) {
    if (own.containsKey(group)) own[group] = name;
  }

  /// Takes away a group the person made: its channels go back to where the service has them.
  void removeGroup(String group) {
    if (own.remove(group) == null) return;
    groups.remove(group);
    order.remove(group);
    placed.removeWhere((_, g) => g == group);
  }

  /// Back to the service's order.
  void reset() {
    groups.clear();
    placed.clear();
    order.clear();
    own.clear();
  }

  // The groups' order as drawn, kept whole, so one moved or made later does not shuffle the rest.
  void _keepGroups(List<LayoutGroup> drawn) {
    final now = [for (final g in drawn) g.id];
    for (final g in groups) {
      if (!now.contains(g)) now.add(g);
    }
    groups
      ..clear()
      ..addAll(now);
  }
}

/// Every workspace's layout, kept with [AppState]'s choices; tells its listeners when one changes.
class WorkspaceLayouts extends ChangeNotifier {
  WorkspaceLayouts(this._app);
  final AppState _app;
  final Map<String, WorkspaceLayout> _read = {};

  static final _of = Expando<WorkspaceLayouts>();

  /// The layouts kept with [app]'s choices.
  static WorkspaceLayouts of(AppState app) => _of[app] ??= WorkspaceLayouts(app);

  /// The choice a workspace's layout is kept under; [workspace] is its key ("discord:100").
  static String pref(String workspace) => 'workspace_layout:$workspace';

  /// [workspace]'s layout, to read or to change and then [save].
  WorkspaceLayout layoutOf(String workspace) => _read[workspace] ??= () {
        final kept = _app.choice(pref(workspace), '');
        if (kept.isEmpty) return WorkspaceLayout();
        try {
          return WorkspaceLayout.fromJson(jsonDecode(kept));
        } catch (_) {
          return WorkspaceLayout();
        }
      }();

  /// How many times a layout has been changed: what was arranged by them stands while this is the same.
  int get version => _version;
  int _version = 0;

  /// The choice [key] ([pref]) was changed by another device of the account: read anew.
  void reread(String key) {
    _read.remove(key.substring(pref('').length));
    _version++;
    notifyListeners();
  }

  /// Keeps [workspace]'s layout as changed and tells the listeners.
  void save(String workspace) {
    final l = layoutOf(workspace);
    _version++;
    _app.set(pref(workspace), l.isEmpty ? '' : jsonEncode(l.toJson()));
    notifyListeners();
  }
}
