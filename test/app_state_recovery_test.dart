import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:uplink_core/uplink_core.dart';

import 'support/list_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('silent preference changes invalidate the displayed text scale and bubble colour', () async {
    ListPhone([]).install();
    final app = AppState();
    final original = (app.textPercent, app.bubble);
    app.keep('text_scale', '125');
    app.keep('bubble', 'pink');
    expect((app.textPercent, app.bubble), (125, 'pink'));
    app.keep('text_scale', '');
    app.keep('bubble', '');
    expect((app.textPercent, app.bubble), original);
    await Sms.instance.prefsWritten();
  });

  test('When phone settings are unavailable, publish the saved choices together and keep newer edits', () async {
    final folder = await Directory.systemTemp.createTemp('uplink-settings-');
    final host = AppCore();
    final core = host.running;
    final previous = AppState.choicesChanged;
    addTearDown(() async {
      AppState.choicesChanged = previous;
      await host.end();
      await folder.delete(recursive: true);
    });
    ListPhone([]).install();
    await core.chatsBegin(file: '${folder.path}/settings.db', base: 0, again: false);
    await core.settingsBegin([(name: 'theme', value: 'dark'), (name: 'filter_words', value: 'old')]);
    final app = AppState()..set('filter_words', 'new');
    await Sms.instance.prefsWritten();
    final recovered = Completer<void>();
    final filters = <(int, String, Look)>[];
    AppState.choicesChanged = (a) => filters.add((a.pluginsStamp, a.choice('filter_words', ''), a.defaultLook));
    app.addListener(() {
      if (!recovered.isCompleted) recovered.complete();
    });
    app.keepSettings(core);
    await recovered.future.timeout(const Duration(seconds: 5));
    expect(filters, [(1, 'new', Look.orbit)]);
    app.set('filter_words', 'edited');
    app.set('filter_words', 'edited');
    expect(filters, [(1, 'new', Look.orbit), (1, 'edited', Look.orbit)]);
    await Sms.instance.prefsWritten();
    app.endSettings(core);
  });
}
