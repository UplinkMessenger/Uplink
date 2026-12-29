import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/pack/checked.dart' as host;
import 'package:uplink_plugin_kit/sdk.dart' as kit;

void main() {
  test('the public author kit and the host sign exactly the same bytes', () {
    final data = File('native/core/vectors/plugin_author_v1.json').readAsStringSync();
    for (final row in (jsonDecode(data) as List).cast<Map>()) {
      final template = switch (row['template']) {
        'tool' => kit.starterTool,
        'music' => kit.starterMusic,
        'sounds' => kit.starterBoard,
        'usernames' => kit.starterUsernames,
        _ => throw StateError('Unknown author template'),
      };
      final source = template('devstarter');
      final expected = utf8.encode(row['bytes'] as String);
      for (final checked in [
        kit.parsePackJson(source, appVersion: ''),
        host.parsePackJson(source, appVersion: ''),
      ]) {
        expect(checked.ok, isTrue, reason: checked.issues.join(', '));
        expect(checked.canonical, expected);
        expect(checked.sha256, row['sha256']);
      }
    }
  });
}
