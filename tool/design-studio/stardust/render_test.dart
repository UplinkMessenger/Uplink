import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/ui/people/referral_page.dart';
import 'package:ghost_messaging/ui/wallet/stardust_pass.dart';

import '../../../test/support/space_call_harness.dart';

// Leave room for the artwork switcher without changing the app widget.
class _Backdrop extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key != StardustIcon.image.assetName) return rootBundle.load(key);
    return ByteData.sublistView(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg==',
      ),
    );
  }
}

void main() {
  testWidgets('render Studio invite layouts with artwork positions', (tester) async {
    final h = await SpaceHarness.load(tester);
    await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'matt'), ValueNotifier(0), () => null));
    final out = Directory('build/stardust')..createSync(recursive: true);
    final layouts = <String, Object>{};
    for (final entry in const <String, Widget>{
      'Invite': ReferralPass(standing: {'code': 'K7PQ2MXR'}),
      'Signup': StardustPass(
        compact: true,
        headline: 'Invited by @maya',
        detail: 'New accounts get 1,000 locked Stardust. Your friend earns Stardust too.',
      ),
      'Compact': StardustPass(compact: true, headline: 'Invite friends and earn up to 750 Stardust'),
    }.entries) {
      final frame = GlobalKey();
      final name = entry.key;
      final content = DefaultAssetBundle(
        bundle: _Backdrop(),
        child: Center(
          child: SizedBox(
            width: name == 'Invite' ? 388 : 324,
            child: RepaintBoundary(key: frame, child: entry.value),
          ),
        ),
      );
      await h.shoot(tester, content, name, size: const Size(420, 420), dark: true);
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(() => precacheImage(const AssetImage('assets/art/stardust-sky.webp'), frame.currentContext!));
      await tester.pump();
      final root = frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final icons = find.descendant(of: find.byKey(frame), matching: find.byType(StardustIcon));
      expect(icons, findsNWidgets(2));
      final origin = tester.getTopLeft(find.byKey(frame));
      final star = tester.getRect(icons.last).shift(-origin);
      final badge = tester.getRect(icons.first).shift(-origin);
      layouts[name] = {
        'width': root.size.width,
        'height': root.size.height,
        'x': star.left,
        'y': star.top,
        'art': star.width,
        'badge': [badge.left, badge.top, badge.width, badge.height],
      };
      await tester.runAsync(() async {
        final image = await root.toImage(pixelRatio: 3);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('${out.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    File('${out.path}/layouts.json').writeAsStringSync(jsonEncode(layouts));
  });
}
