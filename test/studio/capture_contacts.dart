// flutter test --no-pub test/studio/capture_contacts.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';

import '../inbox/inbox_screens_test.dart' show ContactsNetwork;
import '../support/list_harness.dart';
import 'fixtures.dart' show names;

class _PreviewNetwork extends ContactsNetwork {
  _PreviewNetwork(super.id, super.name, super.people);

  @override
  String get lookupHint => switch (id) {
    'telegram' => 'Public name, @username or international phone number',
    'signal' => 'Full username (name.12) or +country code and number',
    'whatsapp' => 'Full phone number with +country code',
    'slack' => 'Workspace member or full email address',
    _ => 'Choose a synced server to search',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const out = 'build/contacts';
  setUpAll(() async {
    Directory(out).createSync(recursive: true);
    for (final (family, font) in [('Inter Variable', 'InterVariable-latin'), ('Arimo', 'ArimoVariable')]) {
      await (FontLoader(family)..addFont(rootBundle.load('assets/fonts/$font.ttf'))).load();
    }
  });
  tearDown(() => Inbox.instance = null);

  testWidgets('Capture all contact views from local Studio portraits', (tester) async {
    String photo(int i) => File('tool/design-studio/faces/$i.jpg').absolute.path;
    String number(int i) => '+1 555 010 0${120 + i}';
    final phone = ListPhone(const []);
    for (final i in [0, 1, 2, 4, 5]) {
      phone.contacts.add({'name': names[i], 'address': number(i), 'photo': photo(i)});
    }
    phone.install();
    Inbox.instance = Inbox.of([
      for (final (service, members) in [
        ('Telegram', [0, 2, 6, 7]),
        ('Signal', [1, 2, 4]),
        ('WhatsApp', [0, 4, 5, 6]),
        ('Slack', [3, 7]),
        ('Discord', [1, 6, 3]),
      ])
        _PreviewNetwork(service.toLowerCase(), service, [
          for (final i in members)
            InboxContact(
              network: service.toLowerCase(), id: '$i', name: names[i], avatar: photo(i),
              handle: service == 'Signal' || service == 'WhatsApp' ? null : '@${names[i].replaceAll(' ', '').toLowerCase()}',
              number: i == 3 || i == 7 ? null : number(i),
              workspaceName: service == 'Slack' ? 'Launch Studio' : null,
            ),
        ]),
    ]);
    final sheet = await loadSheet(tester);
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    await tester.runAsync(() => Future.wait([
      for (var i = 0; i < names.length; i++)
        for (final size in [36, 44, 68])
          precacheImage(ResizeImage.resizeIfNeeded(size * 4, null, FileImage(File(photo(i)))), context),
    ]));
    for (final (device, size, theme) in [('mobile', const Size(390, 844), 'light'), ('desktop', const Size(1000, 760), 'dark')]) {
      final frame = GlobalKey();
      final state = AppState()..setTheme(theme);
      await pumpScreen(tester, sheet, RepaintBoundary(key: frame, child: const ContactsScreen()), state, size: size, platform: device, theme: theme);
      for (final view in ['directory', 'cards', 'networks', 'search']) {
        if (view == 'search') {
          await tester.tap(find.byKey(const ValueKey('contacts-view-directory')));
          await tester.enterText(find.byType(EditableText), '@maya');
        } else {
          await tester.tap(find.byKey(ValueKey('contacts-view-$view')));
        }
        await settle(tester);
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final surface = frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await surface.toImage(pixelRatio: device == 'mobile' ? 2 : 1);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await File('$out/$device-$view.png').writeAsBytes(png!.buffer.asUint8List());
        });
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
