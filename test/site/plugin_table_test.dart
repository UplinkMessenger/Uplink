// The table of built-in features on the docs' plugins page is the app's own list (lib/plugins/catalog.dart).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/bundled.dart';
import 'package:ghost_messaging/plugins/networks.dart';

import '../support/website.dart';

void main() {
  test('the plugins page lists every feature as this build ships it', () {
    final features = shippedPlugins.where((p) => p is! NetworkPlugin);
    final rows = File('website/docs/pages/plugins.html').readAsLinesSync().where((s) => s.contains('data-feature='));
    expect(rows, hasLength(features.length));
    for (final p in features) {
      final row = rows.singleWhere((s) => s.contains('data-feature="${p.id}"'));
      final cells = RegExp('<td>(.*?)</td>').allMatches(row).map((m) => m[1]!.replaceAll(RegExp('<[^>]+>'), '').replaceAll('&amp;', '&'));
      expect(cells, [p.name, p.home.label, p.onByDefault ? 'On' : 'Off', p.scopes.map((s) => s.name).join(', ')]);
    }
  }, skip: withoutWebsite);
}
