import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/claude/uplink_project.dart';
import 'package:ghost_messaging/net/net.dart';

void main() {
  test('a fresh app selects the hub supplied at build time', () {
    const hub = String.fromEnvironment('GHOST_HUB', defaultValue: Net.defaultHub);
    expect(Net.instance.hubUrl, hub);
  });

  test('the embedded guide uses repository paths for the app, relay and website sources', () {
    final guide = UplinkProject.guide(push: false, prs: false);
    for (final path in ['apps/uplink/', 'services/relay/', 'apps/website/docs/']) {
      expect(guide, contains(path));
    }
    expect(guide, isNot(contains('apps/webapps/')));
  });
}
