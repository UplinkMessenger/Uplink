import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/catalog.dart';
import 'package:ghost_messaging/plugins/networks.dart';

import '../support/test_plugins.dart';

/// Measure batches rather than individual sub-microsecond operations. Always
/// check the result, but leave comparisons to runs on the same machine.
void _measure(String name, int Function() work) {
  final expected = work();
  final samples = <int>[];
  for (var i = 0; i < 36; i++) {
    final watch = Stopwatch()..start();
    final actual = work();
    watch.stop();
    expect(actual, expected);
    if (i >= 5) samples.add(watch.elapsedMicroseconds);
  }
  samples.sort();
  // ignore: avoid_print
  print('PERF|shared rules|$name|${samples[samples.length ~/ 2]}|us');
}

void main() {
  testWidgets('warm screen decisions use the same rules on repeated reads', (tester) async {
    final app = AppState();
    final inbox = Inbox.instance;
    final plugins = [
      TicketsPlugin(),
      const NetworkPlugin('slack', 'Slack', hue: 'blue'),
      const NetworkPlugin('discord', 'Discord', hue: 'blue'),
      const NetworkPlugin('missing', 'Missing', hue: 'gray'),
    ];
    _measure('1000 switch reads', () {
      var count = 0;
      for (var i = 0; i < 250; i++) {
        if (app.effects) count++;
        if (app.enterSends) count++;
        if (app.bigEmoji) count++;
        if (app.readReports) count++;
      }
      return count;
    });
    _measure('1000 network lookups', () {
      var count = 0;
      for (var i = 0; i < 250; i++) {
        for (final id in const ['telegram', 'discord', 'slack', 'missing']) {
          if (inbox.named(id) != null) count++;
        }
      }
      return count;
    });
    _measure('200 network lists', () {
      var count = 0;
      for (var i = 0; i < 50; i++) {
        count += inbox.available.length + inbox.ready.length + inbox.official.length + inbox.plugins.length;
      }
      return count;
    });
    _measure('100 plugin cards', () {
      var count = 0;
      for (var i = 0; i < 25; i++) {
        for (final plugin in plugins) {
          if (plugin.circleOnly) count++;
          if (plugin.availableHere) count++;
          count += plugin.addLabel.length + (plugin.scopeHint?.length ?? 0);
        }
      }
      return count;
    });
  });
}
