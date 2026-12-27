// Replay the shared choices captured before the host began using the Rust part readers and writers.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/shared_choices.dart';
import 'package:ghost_messaging/account/shared_parts.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/net/net.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  test('the host keeps the recorded settings, blocked names, marks, and portable topic references byte for byte', () {
    final file = File('native/core/vectors/account_install_v1.json');
    final fixture = jsonDecode(file.readAsStringSync()) as Map;
    final was = Net.instance.id;
    addTearDown(() => Net.instance.id = was);
    for (final row in fixture['parts'] as List) {
      final [String id, Map before, bool damaged, String sent, Map incoming, Map after, String next] = row as List;
      if (id == 'topics') Net.instance.id = 'fixture-local';
      final app = AppState();
      before.cast<String, String>().forEach(app.keep);
      final SharedPart part = switch (id) {
        'blocked_names' => BlockedNamesPart(app),
        'workspaces_off' => WorkspacesPart(app, 'off', (_, _, _) {}),
        _ => sharedLook(app).singleWhere((p) => p.id == id),
      };
      expect(part.snapshot, (lines: sent, damaged: damaged), reason: id);
      part.apply(incoming.cast());
      expect(app.withPrefix(''), after, reason: id);
      expect(jsonEncode(part.read()), next, reason: id);
    }
  });

  test('an empty shop list still receives a first saved item', () {
    final app = AppState();
    final part = ShopSavedPart(app);
    part.apply({'badge': true});
    expect(part.read(), {'badge': true});
    expect(app.choice('shop_saved_', ''), 'badge');
  });
}
