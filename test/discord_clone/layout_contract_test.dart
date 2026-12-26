import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/discord_clone/mapping.dart';

void main() {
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
}
