// Two things a build must not get wrong: the relay a fresh app connects to, and the repository paths in the guide given
// to the app's coding assistant (lib/claude/uplink_project.dart), which go stale when folders move.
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
    for (final path in ['lib/main.dart', 'services/relay/', 'website/public/docs/']) {
      expect(guide, contains(path));
    }
    expect(guide, isNot(contains('apps/')));
  });
}
