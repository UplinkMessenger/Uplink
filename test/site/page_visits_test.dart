// Reads the website's own files and tool/release/deploy-site.mjs as text.
// It fails if a page stops counting visits, or the counting script could send more than the visit.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/website.dart';

void main() {
  // The site's visits (website/public/stats.js):
  // every page of satellite.im reports, to the one PostHog address the app's own policy already lets it speak to (so
  // /app/ and the pages around it are held to one place), and from the site's own script, never a CDN's; nothing
  // typed, no #fragment (a deal room's or an invite's key), and nothing from a browser that asks not to be tracked.
  test('the site\'s pages report their visits to PostHog\'s address in the app\'s policy, and nothing more', () {
    final stats = File('website/public/stats.js').readAsStringSync();
    final csp = RegExp(r'const APP_CSP = "([^"]+)";').firstMatch(File('tool/release/deploy-site.mjs').readAsStringSync())!.group(1)!;
    final connect = csp.split(';').map((p) => p.trim()).firstWhere((p) => p.startsWith('connect-src ')).split(' ');
    final sent = RegExp(r'''https://[a-z0-9.-]+/[A-Za-z0-9/_.-]*''').allMatches(stats).map((m) => m.group(0)!).toSet();
    expect(sent, {'https://us.i.posthog.com/batch/'});
    expect(connect, contains('https://us.i.posthog.com/batch/'));
    // The project's write-only key, the same one the app is built with (lib/analytics/analytics.dart, POSTHOG_KEY).
    expect(RegExp(r"const KEY = 'phc_[A-Za-z0-9]{20,}';").hasMatch(stats), isTrue);
    expect(stats, isNot(contains('i.posthog.com/static')));
    expect(stats, isNot(contains('assets.i.posthog.com')));
    expect(stats, isNot(contains('location.hash')));
    expect(stats, isNot(contains('document.title')));
    expect(stats, isNot(contains('.value')));
    expect(stats, contains("nav.doNotTrack === '1'"));
    expect(stats, contains('nav.globalPrivacyControl === true'));
    expect(stats, contains(r'$process_person_profile: false'));
    final pages = Directory('website/public').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.html'));
    for (final page in pages) {
      final html = page.readAsStringSync();
      if (html.contains('http-equiv="refresh"')) continue;
      expect(html, contains('<script src="/stats.js" defer></script>'), reason: page.path);
      expect(html, isNot(contains('posthog.com')), reason: '${page.path} loads PostHog from elsewhere');
    }
    expect(File('website/tool/build-docs.mjs').readAsStringSync(), contains('<script src="/stats.js" defer></script>'));
  }, skip: withoutWebsite);
}
