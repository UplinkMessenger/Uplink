// The live share viewer's check (test/live/files_live_test.dart) takes any version the website's repository has had, and
// nothing else. Held here with a small repository made for it, since the check itself needs the live site.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/website.dart';

void main() {
  late Directory dir;

  void git(List<String> args) {
    final ran = Process.runSync('git', ['-C', dir.path, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', '-c', 'commit.gpgsign=false', ...args]);
    if (ran.exitCode != 0) throw StateError('git ${args.join(' ')}: ${ran.stderr}');
  }

  /// Commits [text] as the file, or its removal.
  void commit(String? text) {
    final file = File('${dir.path}/public/d/deal.js');
    if (text == null) {
      file.deleteSync();
    } else {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    }
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'a change']);
  }

  void publish() => git(['update-ref', 'refs/remotes/origin/main', 'HEAD']);

  Future<List<String>> versions() async => [for (final v in await versionsOf('public/d/deal.js', repo: dir.path)) utf8.decode(v.bytes)];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('website-versions');
    git(['init', '-q']);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('every version on the website\'s main, newest first, and no other', () async {
    commit('first');
    commit('second');
    publish();
    commit('not pushed');
    File('${dir.path}/public/d/deal.js').writeAsStringSync('not committed');
    expect(await versions(), ['second', 'first']);
  });

  test('a commit that removed the file is passed over', () async {
    commit('first');
    commit(null);
    commit('again');
    publish();
    expect(await versions(), ['again', 'first']);
  });

  test('a folder with no main of the website\'s says so', () async {
    commit('first');
    await expectLater(versions(), throwsStateError);
  });
}
