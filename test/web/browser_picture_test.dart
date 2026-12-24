import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/me/picture_make.dart';
import 'package:ghost_messaging/me/pictures.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/circles/circle_picture.dart' show ChosenPicture, pickProfilePicture;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/people/profile.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:image/image.dart' as img;

import '../support/list_harness.dart';

/// A profile picture in a browser (GMFB-169, from @davidb: "When using Browser edition, can't add or edit profile
/// picture to my knowledge"): the ways in were left out there, and the cropper gave up without a word, since a browser's
/// engine can't say how large a picture is before it is opened.
Finder _key(String k) => find.byKey(ValueKey(k));

/// Red on its left half and blue on its right.
Uint8List _halves(int w, int h) {
  final p = img.Image(width: w, height: h);
  for (final x in p) {
    x.setRgb(x.x < w / 2 ? 220 : 20, 20, x.x < w / 2 ? 20 : 220);
  }
  return img.encodePng(p);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => Sms.browser = true);
  tearDown(() {
    Sms.browser = false;
    opensWhole = false;
  });

  Future<void> me(WidgetTester tester, [Map<String, String> more = const {}]) async {
    ListPhone([ListPhone.conversation(1, '+15551230001', 'See you at 7', name: 'Maya Chen')]).install();
    final store = MemoryMeStore()..set('me_username', 'matt')..set('me_display', 'Matt');
    more.forEach(store.set);
    await tester.runAsync(() => Me.instance.start(store, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
  }

  testWidgets('the profile page in a browser offers a picture, and to change or remove the one there', (tester) async {
    await me(tester);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const ProfileScreen(), AppState(), size: const Size(412, 892));
    // On a phone the picture controls follow the profile and presence fields.
    await tester.scrollUntilVisible(_key('profile-picture'), 320, scrollable: find.byType(Scrollable).first);
    await settle(tester);
    expect(_key('profile-picture'), findsOneWidget);
    expect(find.text('Choose a picture'), findsOneWidget);
    expect(find.text('Remove your picture'), findsNothing);

    final made = (await tester.runAsync(() => profilePictureOf(_halves(300, 300))))!;
    Me.instance.setPicture(made);
    await settle(tester);
    expect(find.text('Change your picture'), findsOneWidget);
    await tester.ensureVisible(find.text('Remove your picture'));
    await settle(tester);
    await tester.tap(find.text('Remove your picture'));
    await settle(tester);
    expect(Me.instance.picture, isEmpty);
    expect(find.text('Choose a picture'), findsOneWidget);
  });

  testWidgets('the card from your face offers it in a browser too', (tester) async {
    await me(tester);
    final state = AppState()..set(NavStyle.pref, NavStyle.rail.name);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state, size: const Size(1000, 760));
    await tester.tap(_key('rail-profile'));
    await settle(tester);
    expect(_key('profile-peek-picture'), findsOneWidget);
    await tester.tap(_key('rail-profile'));
    await settle(tester);
  });

  Future<ProfilePicture? Function()> choose(WidgetTester tester, ChosenPicture? file) async {
    final sheet = await loadSheet(tester);
    ProfilePicture? got;
    await pumpScreen(
      tester,
      sheet,
      Builder(
        builder: (context) => Center(
          child: GestureDetector(
            key: const ValueKey('ask'),
            onTap: () async => got = await pickProfilePicture(context, choose: () async => file),
            child: const SizedBox(width: 40, height: 40, child: ColoredBox(color: Color(0xFF888888))),
          ),
        ),
      ),
      AppState(),
      size: const Size(800, 700),
      platform: 'desktop',
    );
    await tester.tap(_key('ask'));
    // The picture is opened off the test's own clock.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    return () => got;
  }

  testWidgets('a picture chosen is positioned, and made the one friends see', (tester) async {
    opensWhole = true;
    final got = await choose(tester, (name: 'me.png', bytes: _halves(900, 600)));
    expect(_key('picture-crop'), findsOneWidget);
    await tester.tap(_key('picture-crop-use'));
    for (var i = 0; i < 40 && got() == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    final sharp = img.decodeJpg(base64Decode(got()!.sharp))!;
    expect((sharp.width, sharp.height), (ProfilePictures.sharpSide, ProfilePictures.sharpSide));
    expect(sharp.getPixel(20, 128).r, greaterThan(180), reason: 'the middle square: red to its left');
    expect(sharp.getPixel(236, 128).b, greaterThan(180), reason: 'and blue to its right');
  });

  testWidgets('a file that is no picture is said to be none, by its name', (tester) async {
    opensWhole = true;
    final got = await choose(tester, (name: 'notes.heic', bytes: Uint8List.fromList(utf8.encode('not a picture'))));
    expect(_key('picture-crop'), findsNothing);
    expect(find.textContaining('notes.heic isn\'t a picture this device can read'), findsOneWidget);
    expect(got(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('opened whole and made smaller after, as a browser has it, a picture comes out as it does elsewhere', (tester) async {
    final bytes = _halves(2400, 1600);
    const crop = Rect.fromLTWH(0, 0, 0.25, 0.375);
    expect(await tester.runAsync(() => pictureSizeOf(bytes)), const Size(2400, 1600));
    final native = (await tester.runAsync(() => profilePictureOf(bytes, crop: crop)))!;
    opensWhole = true;
    expect(await tester.runAsync(() => pictureSizeOf(bytes)), const Size(2400, 1600));
    final page = (await tester.runAsync(() => profilePictureOf(bytes, crop: crop)))!;
    for (final (a, b) in [(native.sharp, page.sharp), (native.small, page.small), (native.full, page.full)]) {
      final x = img.decodeJpg(base64Decode(a))!, y = img.decodeJpg(base64Decode(b))!;
      expect((y.width, y.height), (x.width, x.height));
      expect(y.getPixel(y.width ~/ 2, y.height ~/ 2).r, greaterThan(180), reason: 'the red part chosen');
    }
  });
}
