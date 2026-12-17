import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/motion_preview.dart';
import 'motion_bench.dart';
import 'motion_studies.dart';

void main() {
  testWidgets('shipping UI gets the identical control with no motion wrapper', (tester) async {
    const button = SizedBox.square(dimension: 32);
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          final control = button.previewMotion(context, MotionTarget.attachment);
          expect(control, same(button));
          return control;
        },
      ),
    );
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('every study replays on its own target and returns to rest without changing layout', (tester) async {
    final director = MotionDirector();
    expect(studies.map((s) => s.target), unorderedEquals(MotionTarget.values));
    final keys = [for (final s in studies) GlobalKey(debugLabel: s.target.name)];
    await tester.pumpWidget(
      MaterialApp(
        home: MotionPreview(
          wrap: director.wrap,
          child: Builder(
            builder: (context) => Center(
              child: Wrap(
                children: [
                  for (final (i, s) in studies.indexed) SizedBox.square(key: keys[i], dimension: 34).previewMotion(context, s.target),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    for (final (i, s) in studies.indexed) {
      final original = keys[i].currentContext;
      final rect = tester.getRect(find.byKey(keys[i]));
      expect(director.replay(s), 1, reason: s.title);
      await tester.pump();
      await tester.pump(Duration(milliseconds: s.ms ~/ 3));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      expect(keys[i].currentContext, same(original), reason: s.title);
      expect(tester.getRect(find.byKey(keys[i])), rect, reason: s.title);
    }
    await tester.pumpWidget(const SizedBox());
    expect(director.replay(studies.first), 0);
  });

  testWidgets('real presses work during replay, and system reduce motion and the comparison switch stop playback', (tester) async {
    final director = MotionDirector()..speed = .25;
    int taps = 0;
    Widget scene(bool reduced) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: MotionPreview(
          wrap: director.wrap,
          child: Builder(
            builder: (context) => Center(
              child: GestureDetector(onTap: () => taps++, child: const Text('Press')).previewMotion(context, MotionTarget.send),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(scene(false));
    final send = studyFor(MotionTarget.send);
    director.replay(send);
    await tester.pump();
    await tester.pump(Duration(milliseconds: send.ms));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.tap(find.text('Press'));
    expect(taps, 1);
    await tester.pumpWidget(scene(true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.text('Press'));
    expect(taps, 2);
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pumpWidget(scene(false));
    director.enabled = false;
    expect(director.replay(send), 0);
    await tester.tap(find.text('Press'));
    expect(taps, 3);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('review transport fits narrow screens and cancels pending play on close', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: MotionBench(
          scene: initialStudy.scene,
          open: (_) async {},
          onBrowse: () async {},
          onExit: () {},
          child: Builder(
            builder: (context) => Center(child: const SizedBox.square(dimension: 40).previewMotion(context, initialStudy.target)),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(find.text('Replay'), findsOneWidget);
    await tester.tap(find.byTooltip('Play all'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });
}
