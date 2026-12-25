import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/website.dart';

/// The app's links into gogho.st/docs (lib/ui/common/common.dart's openDocs and docsButton) go to pages the docs have
/// (website/docs/pages.mjs). The Marketplace's are
/// part of the app's contract with the docs: Marketplace › How to build a plugin, Settings › Developer's Plugins in
/// development, the submission form's guidelines row, and the Marketplace's own help.
void main() {
  if (withoutWebsite != null) return test('the docs have every page the app opens', () {}, skip: withoutWebsite);
  final pages = File('website/docs/pages.mjs').readAsStringSync();
  final slugs = {for (final m in RegExp(r"slug: '([a-z0-9-]+)'").allMatches(pages)) m.group(1)!};

  test('every docs page the app opens is in the docs', () {
    final asked = <String, String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in RegExp(r"(?:openDocs|docsButton)\(\s*'([^']*)'").allMatches(f.readAsStringSync())) {
        asked[m.group(1)!] = f.path;
      }
    }
    expect(asked, isNotEmpty, reason: 'the app links some docs pages by name');
    for (final e in asked.entries) {
      // openDocs('') is the docs' own front page.
      if (e.key.isEmpty) continue;
      expect(slugs, contains(e.key), reason: '${e.value} opens /docs/${e.key}/, and website/docs/pages.mjs has no page by that name');
    }
  });

  test('the pages the Marketplace links are there, each with its body', () {
    for (final slug in ['plugins', 'build-a-plugin', 'plugin-testing', 'plugin-guidelines']) {
      expect(slugs, contains(slug));
      expect(File('website/docs/pages/$slug.html').existsSync(), isTrue, reason: 'website/docs/pages/$slug.html');
    }
  });
}
