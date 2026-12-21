// Run explicitly to rebuild the local review gallery. No production accounts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:glacier/glacier.dart';

import '../support/list_harness.dart';
import 'color_studies.dart';
import 'fixtures.dart';

const out = 'build/color-studies';

Future<void> save(WidgetTester tester, GlobalKey frame, String filename) async {
  final boundary = frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File('$out/$filename.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final data = StudioData();
  setUpAll(() async {
    Directory(out).createSync(recursive: true);
    File('$out/catalog.json').writeAsStringSync(jsonEncode([for (final study in studies) study.describe()]));
    for (final (family, path) in [
      ('Inter Variable', 'fonts/InterVariable-latin.ttf'),
      ('Arimo', 'fonts/ArimoVariable.ttf'),
      ('JetBrains Mono Variable', 'fonts/JetBrainsMonoVariable-latin.ttf'),
      ('Ghost Emoji Noto', 'emoji/NotoColor.ttf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load('assets/$path'))).load();
    }
    String encode(String name) => base64Encode(File(name).readAsBytesSync());
    FilesStore.instance = FilesStore.forTest(base: null, signer: KeysSigner(data.keys), data: Directory(out));
    await data.start(
      images: {
        for (var i = 0; i < names.length; i++) '$i': encode('../../tool/design-studio/faces/$i.jpg'),
        'cover': encode('../../apps/website/public/art/space/hero.webp'),
      },
    );
    final cover = FilesStore.instance.of(data.files).files.values.first;
    final path = FilesStore.instance.cachedPath(cover);
    File(path).parent.createSync(recursive: true);
    File('../../apps/website/public/art/space/desktop.webp').copySync(path);
    final phone = data.phone;
    phone.rows.removeWhere((row) => [3, 7].contains(row['id']));
    phone.rows.first['snippet'] = 'Can you make it by six?';
    phone.rows[1]['people'] = [person(7)];
    phone.rows[1]['snippet'] = 'See you at the trailhead.';
    phone.history[1] = [
      for (final (i, line) in const [
        'The prints came in this morning.',
        'How does the blue look on paper?',
        'A little darker than on screen. I love it.',
        'Let’s use that one for the show.',
        'I’ll bring both sizes to the studio.',
        'Great. I can pick up the frames on my way.',
        'Can you make it by six?',
      ].indexed)
        {
          'id': 100 + i,
          'kind': 'sms',
          'address': i.isOdd ? '' : number(0),
          'body': line,
          'date': ago(34 - i * 5),
          'outgoing': i.isOdd,
          'state': i.isOdd ? 'delivered' : 'received',
        },
    ].reversed.toList();
    data.state.setFlag('emoticons', false);
    addInboxSettings();
  });

  testWidgets('Render color studies', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(2304, 1440);
    addTearDown(tester.view.reset);
    final shadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      final frame = GlobalKey();
      final shell = GlobalKey<AppShellState>();
      final screen = RepaintBoundary(
        key: frame,
        child: AppShell(key: shell),
      );
      final base = await loadSheet(tester);
      final sheets = [base, for (final study in studies) study.apply(base)];
      Future<void> paint(int index) async {
        final study = index == 0 ? null : studies[index - 1];
        final theme = study?.dark == false ? 'light' : 'dark';
        data.state.setTheme(theme);
        data.state.setBubble(index == 0 ? 'white' : 'theme');
        await tester.pumpWidget(
          AppScope(
            state: data.state,
            child: WidgetsApp(
              color: const Color(0xff151515),
              debugShowCheckedModeBanner: false,
              pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) =>
                  PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
              builder: (_, child) => GlacierTheme(
                sheet: sheets[index],
                attrs: study?.attributes('desktop') ?? const {'theme': 'dark', 'platform': 'desktop'},
                typography: ghostTypography('noto'),
                child: InkOverrides(child: GlacierToastProvider(child: child!)),
              ),
              home: screen,
            ),
          ),
        );
      }

      await paint(0);
      await settle(tester);
      final app = shell.currentState!;
      final attachment = FilesStore.instance.of(data.files).files.values.first;
      final pixels = (app.context.tokens.lenOf('17rem') * tester.view.devicePixelRatio).round();
      final source = ResizeImage.resizeIfNeeded(pixels, null, FileImage(File(FilesStore.instance.cachedPath(attachment))));
      await tester.runAsync(() => precacheImage(source, app.context));
      for (final (scene, open) in <(String, VoidCallback)>[
        ('messages', () => app.openThread(1, [Person.from(person(0))])),
        ('settings', () => app.settings('conversations')),
        ('circle', () => app.openSpace(data.room.channel)),
      ]) {
        open();
        await settle(tester);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 160)));
        await settle(tester);
        for (var index = 0; index < sheets.length; index++) {
          await paint(index);
          await settle(tester);
          expect(tester.takeException(), isNull);
          await save(tester, frame, '$index-$scene');
        }
        await paint(0);
        await settle(tester);
        if (scene == 'settings') app.closeSettings();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    } finally {
      debugDisableShadows = shadows;
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
