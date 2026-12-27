import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/appearance/look_file.dart';
import 'package:ghost_messaging/kit/fold.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';

void main() {
  test('Settings displays the answers recorded before moving the rules to the core', () {
    final cases = jsonDecode(File('native/core/vectors/settings_panes_v1.json').readAsStringSync()) as List;
    for (final row in cases.cast<List>()) {
      switch (row.first) {
        case 'update':
          final state = UpdateState(
            phase: row[1] as String, available: row[2] as String?, progress: row[3] as double?,
            error: row[4] as String?, auto: row[5] as bool, canInstall: row[6] as bool, source: row[7] as String,
          );
          expect(updateLine(state), row[8], reason: '$row');
          expect(updateSummary(state), row[9], reason: '$row');
        case 'background':
          final bg = ChatBackground.parse(row[1] as String?);
          expect([bg.kind, bg.value, bg.raw, bg.busy], row.sublist(2));
        case 'fold':
          expect(fold(row[1] as String), row[2]);
        case 'sealed':
          expect(sealedWords(row[1] as String), row[2]);
        case 'look':
          final css = row[1] as String?;
          final theme = CustomTheme(
            name: 'Uplink ☃', dark: true, paper: const Color(0xff000000), surface: const Color(0xff102030),
            ink: const Color(0xffffffff), accent: const Color(0xffaa11ff), font: css == null ? null : 'readable',
          );
          expect(LookFile.write(theme, css: css), row[2]);
      }
    }
  });
}
