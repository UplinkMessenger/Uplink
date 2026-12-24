import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../../support/search_here.dart';
import '../../support/search_pilot.dart';

/// The search while messages go on arriving. It is read again beside what is on the screen, a chat each 4 ms, and
/// ranked by a worker: neither may take away the rows there, or keep the answer from someone who types.
void main() {
  const many = 60;
  InboxMessage item(String id, String text) => InboxMessage(id: id, text: text, date: DateTime.utc(2026), mine: false);
  late Map<String, List<InboxMessage>> chats;
  setUp(() {
    chats = {for (var c = 0; c < many; c++) '$c': [item('m$c', c == 7 ? 'The lantern' : 'Word $c')]};
    CommandPalette.debugSearchWorker = searchHere;
  });
  tearDown(() => CommandPalette.debugSearchWorker = null);
  List<String> labels() => CommandPalette.live!.rows.map((r) => r.command.label).toList();

  testWidgets('what is typed is answered while messages keep coming', (t) async {
    final network = await openSearchPilot(t, chats);
    CommandPalette.live!.scanStopwatch = _Slow.new;
    var said = 0;
    Future<void> busy(int ms) async {
      for (var at = 0; at < ms; at += 20) {
        if (at % 200 == 0) {
          chats['1'] = [...chats['1']!, item('n${said++}', 'News')];
          network.notifyChat('1');
        }
        await t.pump(const Duration(milliseconds: 20));
      }
    }

    await busy(1000);
    await t.enterText(searchPilotField, 'lantern');
    await busy(1000);
    expect(labels(), ['The lantern']);
    // And it is opened at the first Enter.
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await busy(200);
    expect(AppShellState.live!.paletteOpen, isFalse);
    expect(network.read, ['7']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}

/// A chat takes as long to read as the search reads at a time, so it reads one of them every 4 ms.
class _Slow extends Fake implements Stopwatch {
  @override
  void start() {}
  @override
  int get elapsedMicroseconds => 1 << 30;
  @override
  int get elapsedMilliseconds => 1 << 20;
  @override
  Duration get elapsed => const Duration(days: 1);
}
