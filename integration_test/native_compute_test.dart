import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/compute/native_compute.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/topics/chat_topics.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart' show RailMark;
import 'package:integration_test/integration_test.dart';

import '../test/compute/compute_asset_test.dart' as contract;

/// Run with `flutter test integration_test/native_compute_test.dart -d <device>`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  contract.main();

  testWidgets('native history, chat map and file worker run together in the installed app', (tester) async {
    final thread = ChatThread.fromJson({
      'id': 1,
      'a': '@test',
      'ra': 450,
      'rows': [
        for (var i = 1; i <= 500; i++) {'i': i, 't': i, 'b': 'Meeting $i', 's': 'received', 'o': false},
      ],
    });
    final pages = thread.coldPageCount;
    expect(pages, greaterThan(0));
    final unread = thread.notificationRows(8);
    expect(unread.total, 50);
    expect(unread.rows.first.body, 'Meeting 493');
    expect(thread.coldPageCount, pages);

    final before = ChatTopics.debugNativeSections;
    final sections = ChatTopics.sectionsOf([
      for (final row in unread.rows.reversed) RailMark(at: row.at, who: 'test', mine: false, text: row.body),
    ]);
    expect(sections.single.count, 8);
    expect(ChatTopics.debugNativeSections, before + 1);

    // Resolve the packaged asset from a second isolate as the real file grid does.
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    final preview = await tester.runAsync(() => FilesStore.thumbnailOf(png));
    expect(preview?.png.take(4), [137, 80, 78, 71]);
  }, skip: !useNativeCompute);
}
