// The sticker sheet (lib/ui/chat/sticker_picker.dart): what it shows with no stickers, and that it remembers the chosen
// pack. The app ships one pack, so the tests repeat its pictures to fill several tabs.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/stickers.dart';
import 'package:ghost_messaging/ui/chat/sticker_picker.dart';

import '../../support/list_harness.dart';

void main() {
  testWidgets('a missing sticker manifest replaces the loading grid with an empty state', (t) async {
    ListPhone([]).install();
    final read = Completer<List<StickerPack>>();
    final picker = StickerSheet(read: () => read.future, encrypted: true);
    await pumpScreen(t, await loadSheet(t), picker, AppState());
    expect(picker.usagePage, 'picker/sticker');
    expect(find.byType(GridView), findsOneWidget);
    read.completeError(StateError('manifest unavailable'));
    await settle(t);
    expect(find.byType(GridView), findsNothing);
    expect(find.text('No stickers in this copy of the app.'), findsOneWidget);
    expect(find.textContaining('picture messages'), findsOneWidget);
  });

  // The product currently bundles one pack. Reuse the bundled images to
  // exercise both sizes of tab strip with real assets and distinct pack ids.
  for (final count in [3, 8]) {
    testWidgets('pack tabs restore the saved selection and persist the next one ($count packs)', (t) async {
      ListPhone([]).install();
      final assets = (await t.runAsync(stickerPacks))!.first.stickers;
      final packs = [
        for (int i = 1; i <= count; i++) StickerPack('p$i', 'Pack $i', [assets[i % assets.length]]),
      ];
      final app = AppState()..set('sticker_pack', packs.last.id);
      await pumpScreen(t, await loadSheet(t), StickerSheet(packs: packs), app, size: const Size(360, 860));
      expect(find.byKey(ValueKey(packs.last.id)), findsOneWidget);
      expect(find.text(packs.last.name).hitTestable(), findsOneWidget);
      final previous = find.text(packs[count - 2].name);
      await t.ensureVisible(previous);
      await t.tap(previous);
      await settle(t);
      expect(app.choice('sticker_pack', ''), packs[count - 2].id);
      expect(find.byKey(ValueKey(packs[count - 2].id)), findsOneWidget);
      expect(find.byKey(ValueKey(packs.last.id)), findsNothing);
    });
  }
}
