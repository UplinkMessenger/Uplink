// Exercise the same account database used by the running app. Each test has
// its own directory, and each simulated device has its own database.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;
import 'package:ghost_messaging/app_core.dart';

Future<AppCore> summaryStorage({AppCore? host}) async {
  final root = await Directory.systemTemp.createTemp('uplink_recaps_');
  final seat = host ?? AppCore();
  addTearDown(() async {
    await seat.end();
    await root.delete(recursive: true);
  });
  final opened = await seat.running.chatsBegin(file: '${root.path}/test.db', base: 0, again: false);
  expect(opened.needs, isNull);
  return seat;
}
