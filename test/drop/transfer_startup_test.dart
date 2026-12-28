import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/drop/host.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;

import '../support/list_harness.dart';
import '../support/startup_choices.dart';

void main() {
  testWidgets('opening the two transfer inboxes does not start account services or replace the device session', (tester) async {
    ListPhone(const []).install();
    final app = StartupChoices();
    final host = Transfers.bind(app, (_) {});
    final device = AppCore.beforeStart(app);
    try {
      await device.running.settled;
      expect(app.starts, 0);
      expect(host.inbox(false), isEmpty);
      expect(host.inbox(true), isEmpty);

      // The session set before the rest of the app starts is still on the
      // same device after the account and relay services attach.
      final token = await device.running.dropArm(true);
      expect(token, isNotNull);
      expect(AppCore.of(app), same(device));
      expect(app.starts, 1);
      expect(await device.running.dropArmed(token: token!, visible: true, resumed: true, done: false), isTrue);
      host.armed = null;
      await device.running.settled;
      expect(await device.running.dropArmed(token: token, visible: true, resumed: true, done: false), isFalse);
    } finally {
      host.dispose();
      await device.running.settled;
      await device.end();
    }
  });
}
