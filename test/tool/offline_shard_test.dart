// Every test file runs exactly once in CI, in Chrome or in one of four shards (tool/ci/offline_shard.dart). A file that
// fell between them would never run and nobody would notice.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/ci/browser_tests.dart' show browserOnly, sound;
import '../../tool/ci/offline_shard.dart' show selectShard;
import '../../tool/ci/test_status.dart' show unitPaths;

void main() {
  test('Chrome and the four offline VM shards partition every non-live test exactly once', () {
    final paths = unitPaths(Directory.current.path);
    final chrome = paths.where(browserOnly).toList();
    final vm = paths.where((p) => !browserOnly(p)).toList();
    final all = [for (var i = 0; i < 4; i++) ...selectShard(vm, i, 4)];
    expect(chrome, containsAll([sound, 'test/browser/world_overview_test.dart', 'test/browser/composer_semantics_test.dart']));
    expect(all, contains('test/ui/chat/composer_accessibility_test.dart'));
    expect(all, containsAll(['test/release_ui_test.dart', 'test/tool/live_once_test.dart', 'test/plugins/performance_test.dart']));
    expect(all, isNot(contains('test/net/relay_media_browser_test.dart')));
    expect([...all, ...chrome]..sort(), paths);
    expect(all.toSet(), hasLength(all.length));
    expect(() => selectShard(vm, 4, 4), throwsArgumentError);
    expect(() => selectShard(vm, -1, 4), throwsArgumentError);
    expect(() => selectShard([], 0, 1), throwsArgumentError);
  });
}
