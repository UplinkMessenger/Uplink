// flutter test --no-pub --reporter expanded test/support/command_palette_bench.dart
//
// Time a synchronous edit in the mounted desktop palette. Flutter tests use a
// virtual frame clock, so measure only the editing callback with a real
// Stopwatch. Pump each frame outside it and never assert a time limit.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';

import 'search_pilot.dart';

void main() {
  for (final chats in [10, 34, 125, 334, 1667]) {
    testWidgets('Messages tab with $chats linked chats', (t) async {
      // One more than the broad-search limit, so a change in scope is visible.
      final base = DateTime.utc(2026);
      final histories = {
        for (var c = 0; c < chats; c++)
          '$c': [
            for (var i = 0; i < 31; i++)
              InboxMessage(
                id: '$i',
                text: i == 0 ? 'excluded' : 'Boarding pass for flight $c, seat $i. Please meet at the gate.',
                date: base.add(Duration(seconds: 31 * c + i)),
                mine: false,
              ),
          ],
      };
      final network = await openSearchPilot(t, histories);
      final expected = 30 * chats;
      final initialReads = CommandPalette.debugMessagesRead;
      expect(initialReads, expected);
      final state = t.state<EditableTextState>(searchPilotField);
      final times = <int>[];
      const terms = ['b', 'bo', 'board', 'pass', 'flight 1', 'harbor gate', 'excluded', 'missing'];
      for (var run = 0; run < 7; run++) {
        for (final term in terms) {
          final value = TextEditingValue(
            text: term,
            selection: TextSelection.collapsed(offset: term.length),
          );
          final timer = Stopwatch()..start();
          state.updateEditingValue(value);
          timer.stop();
          if (run > 0) times.add(timer.elapsedMicroseconds);
          await t.pump(const Duration(milliseconds: 80));
          final hits = CommandPalette.live!.rows;
          if (term == 'excluded' || term == 'missing') {
            expect(hits, isEmpty);
          } else {
            expect(hits, isNotEmpty);
          }
        }
      }
      expect(CommandPalette.debugMessagesRead, initialReads, reason: 'warm edits must reuse the source data');
      // Replace an existing ID in one chat. Wait for the result to actually
      // change before reporting the amount of work attributed to this update.
      histories['0']!.last = InboxMessage(id: '30', text: 'Missing boarding pass', date: base, mine: false);
      network.notifyChat('0');
      await t.pump(const Duration(seconds: 3));
      expect(CommandPalette.live!.rows.single.command.label, 'Missing boarding pass');
      final reloadReads = CommandPalette.debugMessagesRead - initialReads;
      times.sort();
      // ignore: avoid_print
      print(
        jsonEncode({
          'chats': chats,
          'initialReads': initialReads,
          'warmEdits': times.length,
          'p50EditUs': times[(times.length * .50).ceil() - 1],
          'p95EditUs': times[(times.length * .95).ceil() - 1],
          'singleEditReloadReads': reloadReads,
        }),
      );
      await closeSearchPilot(t, network);
    });
  }
}
