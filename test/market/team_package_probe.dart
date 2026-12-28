// Optional conformance check against an actual canonical team package.
// UPLINK_TEAM_TORRENTS=/path/to/torrents.uplinkplugin flutter test --no-pub test/market/team_package_probe.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_version.dart';
import 'package:ghost_messaging/plugins/pack/checked.dart' as host;
import 'package:uplink_plugin_kit/sdk.dart' as kit;

void main() {
  test('the reviewed bytes of the Torrents team package round-trip unchanged', () {
    final source = File(Platform.environment['UPLINK_TEAM_TORRENTS']!).readAsBytesSync();
    final packed = kit.parsePack(source, appVersion: appVersion, submission: true);
    final parsed = host.parsePack(source, appVersion: appVersion, submission: true);
    for (final result in [packed, parsed]) {
      expect(result.ok, isTrue, reason: result.issues.join(', '));
      expect(result.canonical, source);
      expect(result.pack!.core, kit.CoreFeature.torrents);
      expect(result.pack!.developer, 'matt');
      expect(result.pack!.readsMessages, isFalse);
    }
    expect(parsed.sha256, packed.sha256);
    expect(host.parsePack(source, appVersion: '0.17.1').ok, isFalse);
  });
}
