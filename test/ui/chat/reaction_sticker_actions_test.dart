// Reactions stuck on a message bubble (lib/ui/chat/reaction_stickers.dart), and the list of who reacted. The list is fetched
// when asked for, and must not appear on a message that has since taken the bubble's place.
import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/ui/chat/reaction_stickers.dart';

import '../../support/list_harness.dart';

void main() {
  final card = find.byKey(const ValueKey('reaction-who'));

  Future<void> show(WidgetTester t, Widget child) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(child: child),
      AppState(),
      platform: 'desktop',
      size: const Size(1040, 720),
    );
  }

  // A sticker hangs over the edge. Target the part still inside its bubble.
  Offset sticker(WidgetTester t, Finder target) =>
      t.getRect(target).topCenter + Offset(0, t.getSize(target).height * .3);

  Future<TestGesture> hover(WidgetTester t, Finder target) async {
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    await mouse.moveTo(sticker(t, target));
    await t.pump(ReactionWhoHover.wait);
    await t.pump();
    return mouse;
  }

  testWidgets('The last of eight sticker slots shows the remaining count and resolves each reaction list on demand', (
    t,
  ) async {
    final later = Completer<List<String>>();
    final names = <String>[];
    var opened = false;
    await show(
      t,
      ReactionStickers(
        bubble: const SizedBox(width: 620, height: 128),
        seed: 'album',
        kinds: const [(emoji: '⭐', count: 9), (emoji: '🎨', count: 3)],
        onTap: () => opened = true,
        loadWho: {
          '⭐': () async {
            names.add('stars');
            return ['Ana', 'Peter'];
          },
          '🎨': () {
            names.add('art');
            return later.future;
          },
        },
      ),
    );
    expect(find.byType(ReactionWhoHover), findsNWidgets(8));
    expect(find.text('+4'), findsOneWidget);
    expect(find.text('🎨'), findsNWidgets(3));
    expect(find.text('⭐'), findsNWidgets(5));
    expect(names, isEmpty);
    final last = find.byType(ReactionWhoHover).last;
    final mouse = await hover(t, last);
    expect(names, ['stars', 'art']);
    expect(find.text('Ana, Peter'), findsOneWidget);
    later.complete(['Fran', 'Kelly']);
    await settle(t);
    expect(find.text('Fran, Kelly'), findsOneWidget);
    expect(find.text('Ana, Peter'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await settle(t);
    expect(card, findsNothing);
    await t.tapAt(sticker(t, last));
    expect(opened, isTrue);
  });

  testWidgets('A delayed reaction list cannot reveal the previous message’s names on a replacement bubble', (t) async {
    final first = Completer<List<String>>();
    final seed = ValueNotifier<String>('first');
    final requests = <String>[];
    addTearDown(seed.dispose);
    await show(
      t,
      ValueListenableBuilder<String>(
        valueListenable: seed,
        builder: (_, id, child) => ReactionStickers(
          bubble: const SizedBox(width: 92, height: 110),
          seed: id,
          kinds: const [(emoji: '⭐', count: 1)],
          loadWho: {
            '⭐': () {
              requests.add(id);
              return id == 'first' ? first.future : Future.value(['Robin']);
            },
          },
        ),
      ),
    );
    final target = find.byType(ReactionWhoHover);
    final mouse = await hover(t, target);
    expect(requests, ['first']);
    seed.value = 'second';
    await t.pump();
    first.complete(['Original author']);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Original author'), findsNothing);
    await mouse.moveTo(Offset.zero);
    await t.pump();
    await mouse.moveTo(sticker(t, target));
    await settle(t);
    expect(find.text('Robin'), findsOneWidget);
    expect(find.text('Original author'), findsNothing);
  });
}
