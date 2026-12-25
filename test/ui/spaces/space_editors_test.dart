// Small edits and fallbacks around spaces: renaming a file or group, a space's description, and thread portraits.
// Also the legal links on the store build's first page, and a profile effect whose art is missing.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/cosmetics.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/look/cosmetics_ui.dart';
import 'package:ghost_messaging/files/ui/file_actions.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/spaces/space_groups_ui.dart';
import 'package:ghost_messaging/ui/chat/thread_aside.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

Future<void> _show(WidgetTester tester, Widget child) async {
  ListPhone(const []).install();
  await pumpScreen(tester, await loadSheet(tester), child, AppState());
  await settle(tester);
}

Finder _key(String id) => find.byKey(ValueKey(id));

void main() {
  for (final file in [false, true]) {
    testWidgets(file ? 'file renaming selects the stem and keeps the extension' : 'a group cannot save an empty name', (tester) async {
      await _show(tester, const Text('Library'));
      final context = tester.element(find.text('Library'));
      String? saved;
      if (file) {
        askFileWords(context, title: 'Rename', initial: 'release.notes.txt', then: (s) => saved = s);
      } else {
        askGroupName(context, title: 'Rename', initial: 'Team', then: (s) => saved = s);
      }
      await settle(tester);
      final input = find.byType(EditableText);
      final controller = tester.widget<EditableText>(input).controller;
      if (file) expect(controller.selection.textInside(controller.text), 'release.notes');
      await tester.enterText(input, '   ');
      final save = file ? _key('file-words-save') : find.text('Save');
      await tester.tap(save);
      await settle(tester);
      expect(saved, isNull);
      expect(input, findsOneWidget);
      final name = file ? 'Notes.txt' : 'Design';
      await tester.enterText(input, ' $name ');
      await tester.tap(save);
      await settle(tester);
      expect(saved, name);
      expect(input, findsNothing);
    });
  }
  testWidgets('a space description may be drafted and discarded without publishing it', (tester) async {
    final h = await SpaceHarness.load(tester);
    final room = h.room();
    addTearDown(room.dispose);
    await _show(tester, const Text('Chat'));
    editSpaceAbout(tester.element(find.text('Chat')), room);
    await settle(tester);
    expect(_key('about-save'), findsOneWidget);
    await tester.enterText(_key('about-words'), 'Temporary description');
    await tester.pump();
    Navigator.of(tester.element(_key('about-words'))).pop();
    await settle(tester);
    editSpaceAbout(tester.element(find.text('Chat')), room);
    await settle(tester);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
  });
  testWidgets('a missing thread portrait falls back to the first character or a question mark', (tester) async {
    final opened = <String>[];
    await _show(
      tester,
      Column(
        children: [
          for (final who in ['  maya', '   ']) ThreadLine(count: 2, who: who, at: DateTime.now(), words: 'Any news?', onOpen: () => opened.add(who)),
        ],
      ),
    );
    expect(find.text('?'), findsOneWidget);
    await tester.tap(find.text('M'));
    expect(opened, ['  maya']);
  });
  testWidgets('a thread is as thick as it is long, and fans out under the pointer', (tester) async {
    Future<double> tall(int count) async {
      await _show(tester, Center(child: ThreadLine(count: count, who: 'Maya', at: DateTime.now(), words: 'Any news?', onOpen: () {})));
      await tester.pumpAndSettle();
      return tester.getSize(_key('thread-sheets')).height;
    }

    final one = await tall(1);
    expect([for (final n in [2, 5, 12, 30, 400]) await tall(n) - one], [4, 8, 12, 16, 16]);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final card = tester.getSize(_key('thread-sheets'));
    CustomPainter? sheets() => tester.widget<CustomPaint>(_key('thread-sheets')).painter;
    final still = sheets()!;
    await mouse.moveTo(tester.getCenter(_key('thread-sheets')));
    await tester.pumpAndSettle();
    expect(sheets()!.shouldRepaint(still), isTrue);
    expect(tester.getSize(_key('thread-sheets')), card, reason: 'nothing round it moves');
    await mouse.removePointer();
  });
  testWidgets('the store build shows both legal links before account creation', (tester) async {
    StoreBuild.testAs(true);
    addTearDown(() => StoreBuild.testAs(null));
    bool finished = false;
    await _show(tester, StandaloneWelcome(onDone: () => finished = true));
    expect(_key('welcome-terms'), findsOneWidget);
    expect(find.text('Terms of use'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(finished, isFalse);
  });
  testWidgets('missing custom art uses the border and moving particles without replacing the face', (tester) async {
    final old = CosmeticCatalog.testPieces;
    addTearDown(() => CosmeticCatalog.testPieces = old);
    CosmeticCatalog.testPieces = const [
      Cosmetic(CosmeticKind.border, 'test-border', 'Outline', Color(0xffd39cff)),
      Cosmetic(CosmeticKind.effect, 'test-light', 'Glow', Color(0xffc4fdff)),
    ];
    await _show(
      tester,
      const Center(
        child: SizedBox.square(
          dimension: 180,
          child: Stack(
            children: [
              Positioned.fill(child: ProfileEffectLayer(id: 'test-light')),
              Center(
                child: DressedFace(
                  size: 64,
                  face: Text('MJ'),
                  cosmetics: Cosmetics(border: 'test-border'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(_key('border-test-border'), findsOneWidget);
    expect(find.text('MJ'), findsOneWidget);
    final layer = find.descendant(of: _key('effect-test-light'), matching: find.byType(CustomPaint));
    final oldPainter = tester.widget<CustomPaint>(layer).painter!;
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<CustomPaint>(layer).painter!.shouldRepaint(oldPainter), isTrue);
  });
}
