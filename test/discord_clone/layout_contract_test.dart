import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circle.dart';
import 'package:ghost_messaging/discord_clone/mapping.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;

Map<String, Object?> _plan(ClonePlan p) {
  // Only the fresh space seeds and role ids vary between two copies.
  final slots = {
    for (final (i, s) in p.spaces.indexed) s.seed: (i + 1).toRadixString(16).padLeft(64, '0'),
    for (final (i, role) in p.roles.indexed) role.id: (i + 1).toRadixString(16).padLeft(12, '0'),
  };
  Object? fixed(Object? value) => switch (value) {
    String word => slots[word] ?? word,
    List values => values.map(fixed).toList(),
    Map map => {for (final e in map.entries) (slots[e.key] ?? e.key.toString()): fixed(e.value)},
    _ => value,
  };
  final r = p.report;
  return {
    'name': p.name,
    'spaces': fixed([for (final s in p.spaces) s.toJson()]),
    'extra': fixed(p.extra()),
    'topics': fixed(p.topics),
    'spaceOf': fixed(p.spaceOf),
    'report': {
      'unmatched': fixed(r.unmatched),
      'hiddenBrought': r.hiddenBrought,
      'hiddenLeft': r.hiddenLeft,
      'rolesOver': r.rolesOver,
      'rolesManaged': r.rolesManaged,
      'memberOverwrites': r.memberOverwrites,
      'kindless': r.kindless,
      'notPicked': r.notPicked,
      'spacesOver': r.spacesOver,
      'threadsBrought': r.threadsBrought,
      'threadsLeft': r.threadsLeft,
    },
  };
}

void main() {
  test('the first manifest, topics and report match the same examples as the core', () {
    final cases = jsonDecode(File('native/core/vectors/clone_plan_v1.json').readAsStringSync()) as List;
    for (final row in cases.cast<Map<String, Object?>>()) {
      final layout = DiscordLayout.fromJson(row['layout']! as Map<String, Object?>);
      final picked = (row['picked'] as List?)?.cast<String>().toSet();
      final plan = mapLayout(layout, picked: picked, threads: row['threads']! as bool);
      expect(_plan(plan), row['output']);
    }
  });

  test('the picker and the copy agree on channel order and defaults', () {
    final cases = jsonDecode(File('native/core/vectors/clone_layout_v1.json').readAsStringSync()) as List;
    for (final row in cases.cast<Map<String, Object?>>()) {
      final layout = DiscordLayout.fromJson(row['layout']! as Map<String, Object?>);
      final spaces = layout.spaceChannels;
      expect([for (final c in spaces) c.id], row['order']);
      expect([for (final c in spaces) if (DiscordLayout.pickedByDefault(c)) c.id], row['chosen']);
      expect([
        for (final c in spaces)
          for (final t in layout.threadsOf(c.id)) [c.id, t.id, t.archived],
      ], row['threads']);
      final plan = mapLayout(layout);
      expect(plan.spaceOf.keys.toList(), row['chosen']);
      expect(plan.report.kindless, row['other']);
      expect(mapLayout(layout, picked: {}).spaces, isEmpty);
    }
  });

  test('the page fits in bytes and the next complete space would not fit', () {
    String heading(int i) => '${'🌵' * 35} $i';
    final plan = mapLayout(DiscordLayout.fromJson({
      'id': 'g',
      'name': 'Club',
      'channels': [
        for (var i = 0; i < 180; i++)
          {
            'id': 'c$i', 'type': 'text', 'name': heading(i), 'position': i, 'topic': '🌿',
            'overwrites': [
              {'id': 'g', 'allow': '2048'},
            ],
          },
      ],
    }));
    final count = plan.spaces.length;
    expect(count, inInclusiveRange(1, 179));
    expect(plan.report.spacesOver, [for (var i = count; i < 180; i++) heading(i)]);
    expect(plan.topics, hasLength(count));
    expect(plan.spaceOf, hasLength(count));
    expect(plan.overrides, hasLength(count));
    int size(List<CircleSpace> spaces, Map<String, Object?> extra) {
      final page = CircleManifest(owner: '0' * 66, version: 1, name: plan.name, spaces: spaces, extra: extra);
      return utf8.encode(page.body).length;
    }
    expect(size(plan.spaces, plan.extra()), lessThanOrEqualTo(54000));
    final next = CircleSpace.make(heading(count), kind: SpaceKind.text, order: count);
    final extra = plan.extra();
    (extra['po']! as Map)[next.seed] = {'@': 'w/'};
    expect(size([...plan.spaces, next], extra), greaterThan(54000));
  });
}
