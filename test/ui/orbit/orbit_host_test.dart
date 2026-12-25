// The welcome window's Orbit scene (lib/ui/orbit/orbit_scene.dart) in the computer app's own small window: it pauses
// while hidden, follows reduced motion, and never rebuilds the form in front of it.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/window_size.dart';
import 'package:ghost_messaging/ui/orbit/orbit_scene.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart';

import '../../support/list_harness.dart';

void main() {
  testWidgets(
    'A native compact window pauses its islands when hidden, resumes on return and honors the motion control',
    (t) async {
      final welcome = DeskWindow.orbitWelcome.value, extended = DeskWindow.extended, seen = AppSeen.now.value;
      final chrome = MacChrome.stripEnabled;
      addTearDown(() {
        DeskWindow.orbitWelcome.value = welcome;
        DeskWindow.extended = extended;
        MacChrome.stripEnabled = chrome;
        AppSeen.set(seen);
      });
      DeskWindow.extended = false;
      DeskWindow.orbitWelcome.value = true;
      MacChrome.stripEnabled = true;
      final strips = <Map>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/window'), (
        call,
      ) async {
        if (call.method == 'chrome') strips.add(call.arguments as Map);
        return null;
      });
      final host = ValueNotifier(true);
      addTearDown(host.dispose);
      await pumpScreen(
        t,
        await loadSheet(t),
        ValueListenableBuilder<bool>(
          valueListenable: host,
          builder: (_, native, child) => OrbitScene(welcome: true, nativeWindow: native, child: child!),
          child: const OrbitFrame(action: null, child: Center(child: Text('Welcome'))),
        ),
        AppState(),
        theme: 'dark',
        platform: 'desktop',
        size: const Size(684, 760),
      );
      final scene = t.state(find.byType(OrbitScene));
      expect(strips.last['height'], closeTo(60 * DeskWindow.orbitWidth / 684, 0.01));
      expect(strips.last['dark'], isTrue);
      Rect island() => t.getRect(find.image(const AssetImage('assets/art/orbit/island.webp')));
      final play = find.byKey(const ValueKey('orbit-play'));
      Future<void> advance() async {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 32)));
        await t.pump(const Duration(milliseconds: 84));
      }

      AppSeen.set(true);
      await advance();
      AppSeen.set(false);
      await t.pump();
      final still = island();
      await advance();
      expect(island(), still);
      AppSeen.set(true);
      await advance();
      expect(island(), isNot(still));
      await t.tap(play);
      await t.pump();
      final paused = island();
      await advance();
      expect(island(), paused);
      await t.tap(play);
      await advance();
      expect(island(), isNot(paused));
      host.value = false;
      await t.pump();
      final moved = island();
      await t.pump(const Duration(milliseconds: 500));
      expect(island(), isNot(moved));
      expect(t.state(find.byType(OrbitScene)), same(scene));
      expect(find.text('Welcome'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('The shoreline remains a single shared painting over a reachable form across pause and resume', (
    t,
  ) async {
    final extended = DeskWindow.extended;
    DeskWindow.extended = true;
    addTearDown(() => DeskWindow.extended = extended);
    const frame = Size(684 + DeskWindow.orbitMargin * 2, 760);
    var taps = 0;
    await pumpScreen(
      t,
      await loadSheet(t),
      OrbitScene(
        welcome: true,
        child: OrbitFrame(
          action: null,
          child: Center(
            child: GestureDetector(onTap: () => taps++, child: const Text('Continue')),
          ),
        ),
      ),
      AppState(),
      size: frame,
      theme: 'dark',
      platform: 'desktop',
    );
    final foreground = find.byKey(const ValueKey('orbit-foreground'));
    for (var i = 0; i < 180 && foreground.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 12)));
      await t.pump();
    }
    expect(foreground, findsOneWidget);
    List<CustomPaint> paintings() =>
        t.widgetList<CustomPaint>(find.descendant(of: foreground, matching: find.byType(CustomPaint))).toList();
    expect(paintings().first.foregroundPainter, isNotNull);
    final play = find.byKey(const ValueKey('orbit-play'));
    await t.tap(play);
    await t.pump();
    final still = paintings();
    await t.tap(play);
    await t.pump();
    final again = paintings();
    expect(again.length, still.length);
    expect(again.last.painter!.shouldRepaint(still.last.painter!), isFalse);
    expect(again.first.foregroundPainter!.shouldRepaint(still.first.foregroundPainter!), isFalse);
    final turbine = t.widget<ClipPath>(
      find.descendant(of: find.byType(OrbitScene), matching: find.byType(ClipPath)).first,
    );
    final clip = turbine.clipper!;
    expect(clip.getClip(const Size(820, 820)).contains(const Offset(201, 216)), isFalse);
    expect(clip.getClip(const Size(820, 820)).contains(const Offset(24, 741)), isTrue);
    expect(clip.shouldReclip(clip), isFalse);
    await t.tap(find.text('Continue'));
    expect(taps, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('An existing launch scene gains the side illustrations when the native inset becomes available', (
    t,
  ) async {
    final inset = ValueNotifier(0.0);
    addTearDown(inset.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder<double>(
        valueListenable: inset,
        builder: (_, value, _) => OrbitLaunch(world: const Size(300, 340), inset: value),
      ),
      AppState(),
      size: const Size(300, 340),
      platform: 'desktop',
    );
    final launch = find.byType(OrbitLaunch);
    final scene = t.state(launch);
    final paintings = find.descendant(of: launch, matching: find.byType(CustomPaint));
    final outside = find.descendant(of: launch, matching: find.image(const ResizeImage(AssetImage('assets/art/orbit/debris.webp'), width: 240)));
    expect(outside, findsNothing);
    final background = t.widget<CustomPaint>(paintings.first).painter!;
    inset.value = DeskWindow.orbitMargin;
    await t.pump();
    expect(t.state(launch), same(scene));
    expect(outside, findsNWidgets(2));
    expect(t.widget<CustomPaint>(paintings.first).painter!.shouldRepaint(background), isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Direct sign-in picks up reduced motion changes without remounting its form', (t) async {
    final reduced = ValueNotifier(true);
    addTearDown(reduced.dispose);
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder<bool>(
        valueListenable: reduced,
        builder: (context, disabled, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: disabled),
          child: child!,
        ),
        child: const OrbitFrame(action: null, child: Center(child: Text('Sign in'))),
      ),
      AppState(),
      theme: 'dark',
    );
    final label = find.text('Sign in');
    final field = t.element(label);
    final play = find.byKey(const ValueKey('orbit-play'));
    expect(play, findsNothing);
    reduced.value = false;
    await t.pump();
    expect(play, findsOneWidget);
    expect(t.element(label), same(field));
    reduced.value = true;
    await t.pump();
    expect(play, findsNothing);
    expect(t.element(label), same(field));
    await t.pumpWidget(const SizedBox());
  });
}
