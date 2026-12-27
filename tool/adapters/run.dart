import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ghost_messaging/inbox/office_runtime.dart';

/// The app can still start helpers that answer v1 themselves. This generation
/// passes v1 requests and device results back to the app's Rust core.
Future<void> runAdapter(String provider) async {
  void send(Map packet) => stdout.writeln(jsonEncode({'office': packet}));
  final ports = OfficePorts(send);
  try {
    await for (final line in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
      final packet = jsonDecode(line) as Map;
      if (packet['io'] case final Map task) {
        unawaited(ports.perform(task));
      } else if (packet['provider'] != null && packet['provider'] != provider) {
        stdout.writeln(jsonEncode({'reply': packet['id'], 'failed': true}));
      } else {
        send(packet);
      }
    }
  } finally {
    ports.dispose();
  }
}
