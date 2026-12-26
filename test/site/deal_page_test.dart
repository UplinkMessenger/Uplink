// The website's viewer (website/public/d/) reads a deal room's link in the shape the app makes it
// (lib/files/deal_link.dart), and marks each file as the app does.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/files/file_kinds.dart';

import '../support/website.dart';

void main() {
  if (withoutWebsite != null) return test("the viewer reads a deal room's link", () {}, skip: withoutWebsite);

  test("the viewer reads exactly the app's link, and seals under the app's words", () {
    final viewer = File('website/public/d/deal.js').readAsStringSync();
    expect(viewer, contains(r"/^#([0-9a-f]{32})\.([A-Za-z0-9_-]{43})(?:@([a-z0-9.-]+(?::\d{1,5})?))?$/"));
    expect(viewer, contains("'uplink-share v1'"));
    expect(viewer, contains("'uplink-share view v1'"));
    expect(viewer, contains("'ghost-file v1'"), reason: 'a file\'s chunks are bound as packages/crypto/lib/file_seal.dart binds them');
  });

  test('the page marks a file as the app does: the same kind for every ending, and a mark for every kind', () {
    final viewer = File('website/public/d/deal.js').readAsStringSync();
    final page = File('website/public/d/index.html').readAsStringSync();
    final block = viewer.substring(viewer.indexOf('const ENDINGS = {'), viewer.indexOf('const ICONS = {'));
    final said = {
      for (final m in RegExp(r"(\w+): '([^']+)'").allMatches(block))
        for (final e in m.group(2)!.split(' ')) e: m.group(1)!,
    };
    for (final e in said.entries) {
      expect(FileKind.of('a.${e.key}').name, e.value, reason: '.${e.key}');
    }
    // Check the other direction too. The app now asks Kind::by_ending in the pinned core.
    final app = File('native/core/src/shared_files/kinds.rs').readAsStringSync();
    final start = app.indexOf('fn by_ending(');
    expect(start, isNonNegative);
    final list = app.substring(start, app.indexOf('fn by_type(', start));
    final known = {for (final m in RegExp(r'"([^"]+)"').allMatches(list)) m.group(1)!};
    expect(known, isNotEmpty);
    expect(said.keys.toSet(), known);
    for (final k in FileKind.values) {
      expect(viewer, contains("    ${k.name}: '<path"), reason: 'an icon for ${k.name}');
      expect(viewer, contains("${k.name}: '${k.label}'"));
      expect(page, contains('[data-kind="${k.name}"]'), reason: 'a colour for ${k.name}');
    }
  });
}
