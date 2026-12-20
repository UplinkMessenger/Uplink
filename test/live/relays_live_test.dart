// ignore_for_file: avoid_print
/// Every official relay, as an install meets it (lib/net/official_relays.dart): each signs a new identity in, each
/// answers its own /mesh with every other relay linked. Build parity is checked by network_live_test.dart.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/official_relays.dart';

import 'live_kit.dart';

void main() {
  setUpAll(openNetwork);

  test('a new identity signs in on every relay', () async {
    final slow = <String>[];
    await Future.wait([
      for (final r in liveRelays)
        () async {
          final t0 = DateTime.now();
          await LiveInstall.up(r);
          final ms = DateTime.now().difference(t0).inMilliseconds;
          print('${r.code} signed in in $ms ms');
          if (ms > 8000) slow.add('${r.code} $ms ms');
        }(),
    ]);
    expect(slow, isEmpty, reason: 'sign-ins over 8 s');
  }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 2)));

  test('every relay keeps a link to every other (/mesh)', () async {
    final problems = <String>[];
    for (final r in liveRelays) {
      final ({int status, Object? body, String text}) m;
      try {
        m = await relayGet(r, '/mesh');
      } on Exception catch (e) {
        problems.add('${r.code} /mesh failed: $e');
        continue;
      }
      if (m.status != 200 || m.body is! Map) {
        problems.add('${r.code}: /mesh ${m.status}');
        continue;
      }
      final mesh = (m.body! as Map).cast<String, Object?>();
      if (mesh['url'] != r.hub) problems.add('${r.code} answered as ${mesh['url']}');
      final links = OfficialRelays.linksFrom(mesh);
      for (final other in officialRelays.where((o) => o != r)) {
        if (links[other.code]?.up != true) {
          problems.add('${r.code} → ${other.code} missing or down');
        }
      }
      print('${r.code}: ${links.values.where((l) => l.up).length} links up');
    }
    expect(problems, isEmpty);
  }, skip: unlessLive, timeout: const Timeout(Duration(minutes: 2)));
}
