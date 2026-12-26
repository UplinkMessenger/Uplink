import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/games/game_sense.dart';
import 'package:ghost_messaging/games/music_sense.dart';
import 'package:ghost_messaging/notes/notes_doc.dart';

void main() {
  final cases = jsonDecode(File('native/core/vectors/small_v1.json').readAsStringSync()) as Map;
  Iterable<List> rows(String group) => (cases[group] as List).cast<List>();

  test('library names, bundle names and explicit additions', () {
    for (final row in rows('games')) {
      expect(GameSense.gameOf(row[0] as String, also: (row[1] as List).cast<String>().toSet()), row[2], reason: row[0] as String);
    }
    for (final row in rows('players')) {
      expect(MusicSense.isMusicApp(row[0]), row[1]);
    }
  });

  test('folding Notes to self keeps paragraphs and attachment titles', () {
    for (final row in rows('paragraphs')) {
      expect(NotesDoc.foldedText((row[0] as List).cast<String>()), row[1]);
    }
  });

  test('shared theme bytes and their font flags', () {
    for (final row in rows('looks')) {
      final body = base64Url.encode((row[1] as List).cast<int>()).replaceAll('=', '');
      final code = '${row[0]}$body';
      final theme = CustomTheme.decode('Try this ($code).');
      expect(theme?.name, row[2]);
      expect(theme?.font, row[3]);
      if (theme != null) expect(theme.code, code);
    }
  });
}
