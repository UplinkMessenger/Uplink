// Messages found on the screen as native/core/vectors/search_v1.json says, which the core is held to as well.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/fold.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';

import '../../support/search_pilot.dart';

void main() {
  final data = jsonDecode(File('native/core/vectors/search_v1.json').readAsStringSync()) as Map;
  test('v1 limits and malformed UTF-16 round trips', () {
    expect(data['version'], 1);
    expect(data['limit'], CommandPalette.peopleMost);
    for (final row in data['dartOnly'] as List) {
      final raw = String.fromCharCodes((row['units'] as List).cast<int>());
      expect(fold(raw).codeUnits, row['folded']);
      expect(utf8.decode(utf8.encode(raw)), isNot(raw), reason: 'conversion would silently replace a code unit');
    }
  });

  test('fold keeps isolated surrogates between valid pairs and folds each surrounding span', () {
    const input = 'A\ud800B🚀\udfff\ud800’’\udfffZ';
    expect(fold(input).codeUnits, "a\ud800b🚀\udfff\ud800''\udfffz".codeUnits);
    expect(fold('A\u{10400}B'), 'a\u{10428}b');
  });

  testWidgets('a source edit during typing refreshes the latest query, then deletion removes the match', (t) async {
    InboxMessage message(String body) => InboxMessage(id: '7', text: body, date: DateTime.utc(2026), mine: false);
    final history = [message('Original')];
    final network = await openSearchPilot(t, {'0': history});
    await t.enterText(searchPilotField, 'original');
    await t.pump();
    expect(CommandPalette.live!.rows.single.command.label, 'Original');
    history[0] = message('Revised');
    network.notifyChat('0');
    await t.enterText(searchPilotField, 'rev');
    await t.enterText(searchPilotField, 'revised');
    await t.pump(const Duration(milliseconds: 500));
    expect(CommandPalette.live!.rows.single.command.label, 'Revised');
    history.clear();
    network.notifyChat('0');
    await t.pump(const Duration(milliseconds: 500));
    expect(CommandPalette.live!.rows, isEmpty);
    await closeSearchPilot(t, network);
  });

  for (final snapshot in data['snapshots'] as List) {
    testWidgets('Messages v1 — ${snapshot['name']}', (t) async {
      // The index reads the newest 30 per chat, in reverse storage order.
      final histories = <String, List<InboxMessage>>{};
      var n = 0;
      for (final row in snapshot['rows'] as List) {
        final sender = row['sender'] as String? ?? '';
        final detail = sender.isEmpty ? 'Harbor' : '$sender · Harbor';
        expect(fold(row['title'] as String), row['foldedTitle']);
        // _message uses the source title and an empty filename as keywords.
        expect(fold("${row['title']}\n$detail\nHarbor "), row['foldedSearch']);
        final copies = row['copies'] as int? ?? 1;
        for (var j = 0; j < copies; j++) {
          final group = '${n++ ~/ 30}';
          (histories[group] ??= []).insert(
            0,
            InboxMessage(
              id: '${row['id'] + j}',
              text: row['title'] as String,
              date: DateTime.fromMillisecondsSinceEpoch(row['atMs'] as int),
              sender: sender,
              mine: false,
            ),
          );
        }
      }
      final network = await openSearchPilot(t, histories);
      for (final query in snapshot['queries'] as List) {
        final folded = fold((query['typed'] as String).trim());
        expect(folded, query['folded']);
        expect(folded.toLowerCase().split(RegExp(r'\s+')).where((term) => term.isNotEmpty), query['terms']);
        await t.enterText(searchPilotField, query['typed'] as String);
        await t.pump();
        final ids = CommandPalette.live!.rows.map((row) => int.parse(row.id.split(':').last)).toList();
        expect(ids, query['ids'], reason: query['typed']);
        final total = query['total'] as int;
        expect(find.text(total == 1 ? '1 result' : '$total results', findRichText: true), findsOneWidget);
      }
      await closeSearchPilot(t, network);
    });
  }
}
