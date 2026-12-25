// The emoji picker (lib/ui/chat/emoji_picker.dart) loads its catalog by itself, and recovers from an empty search.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/emoji/emoji.dart';
import 'package:ghost_messaging/ui/chat/emoji_picker.dart';

import '../../support/list_harness.dart';

void main() {
  testWidgets('The picker loads its own catalog and recovers from an empty search', (t) async {
    final picked = <String>[];
    await pumpScreen(
      t,
      await loadSheet(t),
      Stack(
        children: [
          const SizedBox.expand(),
          EmojiSheet(onPick: picked.add),
        ],
      ),
      AppState(),
      size: const Size(590, 840),
    );
    // The sheet starts the asset read in the widget test zone. Let that
    // zone process the completion between bursts of real asset I/O.
    expect(t.widget<EmojiSheet>(find.byType(EmojiSheet)).usagePage, 'picker/emoji');
    for (var i = 0; i < 500 && EmojiData.loaded == null; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(EmojiData.loaded, isNotNull);
    await settle(t);
    final search = find.byKey(const ValueKey('emoji-search'));
    await t.enterText(search, 'zzznomatches999');
    await settle(t);
    expect(find.textContaining('No emoji for "zzznomatches999"'), findsOneWidget);
    expect(picked, isEmpty);
    await t.enterText(search, 'pizza');
    await settle(t);
    expect(find.textContaining('No emoji for'), findsNothing);
    await t.tap(find.byKey(const ValueKey('emoji-🍕')));
    await settle(t);
    expect(picked, ['🍕']);
    await t.pumpWidget(const SizedBox());
  });
}
