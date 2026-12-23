// The Mac's launch scene on film: small on a desktop, widened over the window's own frame, and gone off the app.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/ui/launch_splash.dart';
import 'package:ghost_messaging/ui/shell.dart';

import '../studio/fixtures.dart';
import 'film.dart';

void main() {
  late StudioData data;
  setUpAll(() async => data = await filmSet());

  film('launch', 'Uplink opens on a Mac', (f) async {
    const stage = Size(1360, 860), window = Size(1180, 760);
    // The app's faces and pictures are read once off camera, as they are not on a computer that has been used before.
    await f.open(size: stage);
    final ready = ValueNotifier(false);
    final step = ValueNotifier<SplashStep>((words: 'Starting Uplink', progress: null));
    addTearDown(ready.dispose);
    addTearDown(step.dispose);
    await f.open(
      size: stage,
      screen: DecoratedBox(
        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xff8f9bb0), Color(0xffc9bdb4)])),
        child: Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox.fromSize(
              size: window,
              child: ValueListenableBuilder(
                valueListenable: ready,
                builder: (_, up, _) => LaunchHandoff(
                  splash: (exit) => LaunchSplash(step: step, inset: 30, exit: exit),
                  app: up ? AppShell(key: f.shell) : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await f.shoot('launch', Offset.zero & stage, () async {
      await f.roll(500);
      ready.value = true;
      await f.roll(1900);
    }, title: 'Uplink opens on a Mac');
  }, () => data);
}
