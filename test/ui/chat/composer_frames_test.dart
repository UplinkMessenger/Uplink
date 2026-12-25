// The message box going from empty to typing, frame by frame: it must pass through states in between. Run with
// --update-goldens, it also draws the frames into one picture in build/shots, to be looked at.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';

import '../../support/animation_frames.dart';
import '../../support/list_harness.dart';

final typingNow = ValueNotifier(false);

class _Box extends StatelessWidget {
  const _Box();
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(valueListenable: typingNow, builder: (context, typing, _) => _inner(typing));

  Widget _inner(bool typing) {
    final send = IconTap(icon: Lucide.arrowUp, label: 'Send', filled: true, size: 16, box: 36, onPressed: typing ? () {} : null);
    final mic = IconTap(icon: Lucide.mic, label: 'Mic', size: 19, box: 36, onPressed: () {});
    final sticker = IconTap(icon: Lucide.sticker, label: 'Stickers', size: 19, box: 36, onPressed: () {});
    return RepaintBoundary(
      key: const ValueKey('shot'),
      child: Container(
        color: const Color(0xFF000000),
        height: 130,
        alignment: Alignment.bottomCenter,
        child: ComposerBox(
          typing: typing,
          plus: IconTap(icon: Lucide.plus, label: 'Plus', size: 19, box: 36, onPressed: () {}),
          ends: typing ? [send] : [sticker, const SizedBox(width: 4), mic],
          below: [mic, send],
          field: SizedBox(height: 36, child: Align(alignment: Alignment.centerLeft, child: Text(typing ? 'On my way' : 'Text message', style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 16)))),
        ),
      ),
    );
  }
}

void main() {
  // The composer from empty to typing, a frame every 30 ms, drawn into one picture to be looked at.
  testWidgets('the composer\'s frames from empty to typing, drawn top to bottom', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const Align(alignment: Alignment.bottomCenter, child: _Box()), AppState());
    await tester.pump(const Duration(milliseconds: 400));
    final shots = <ui.Image>[];
    addTearDown(() {
      for (final shot in shots) {
        shot.dispose();
      }
    });
    Future<void> grab() async {
      final ro = tester.renderObject(find.byKey(const ValueKey('shot'))) as RenderRepaintBoundary;
      shots.add(await tester.runAsync(() => ro.toImage(pixelRatio: 1)) as ui.Image);
    }
    expect(find.text('Text message'), findsOneWidget);
    await grab();
    typingNow.value = true;
    for (final ms in [0, 30, 30, 30, 30, 30, 120]) {
      await tester.pump(Duration(milliseconds: ms));
      await grab();
    }
    expect(find.text('On my way'), findsOneWidget);
    expect(find.text('Text message'), findsNothing);
    await checkFrames(tester, shots, 'build/shots/22-composer-frames.png', gap: 4);
  });
}
