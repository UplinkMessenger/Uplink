import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/chat/stickers.dart';
import 'package:ghost_messaging/ui/common/avatar.dart' show Avatar;
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart' show FaceToProfile;
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/chat/sticker_picker.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/ui/wallet/wallet_home.dart';
import 'package:ghost_messaging/wallet/wallet.dart';
import 'package:uplink_core/uplink_core.dart' as core;

import '../../support/list_harness.dart';
import '../../support/wallet_harness.dart';

// Whole screens, measured in bones
// and again once what they wait for has come. With --update-goldens the pictures are build/bones/*.png.

Future<void> _fonts() async {
  final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
  await loader.load();
}

Future<void> shot(String name) async {
  if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/bones/$name.png'));
}

/// A keychain that answers only when told to.
class _SlowVault implements WalletVault {
  final go = Completer<void>();
  @override
  Future<String?> read() async {
    await go.future;
    return null;
  }

  @override
  Future<void> write(String value) async {}
}

Future<core.WebSaid> _monad(Uri url, String body) async {
      final j = jsonDecode(body) as Map;
      final result = switch (j['method']) { 'eth_getBalance' => hexQuantity(BigInt.parse('250000000000000000')), _ => '0x0' };
      return chainSaid({'jsonrpc': '2.0', 'id': 1, 'result': result});
    }

void main() {
  setUpAll(_fonts);

  for (final slow in [false, true]) {
    testWidgets('Home reserves its grid before a ${slow ? 'delayed' : 'local'} message read', (tester) async {
      final sheet = await loadSheet(tester);
      final phone = ListPhone([ListPhone.conversation(1, '+15551230001', 'Hello', unread: true)]);
      if (slow) phone.held.add('conversationsPage');
      phone.install();
      final open = ValueNotifier<bool>(false);
      addTearDown(open.dispose);
      await pumpScreen(tester, sheet, ValueListenableBuilder<bool>(
        valueListenable: open,
        builder: (_, visible, _) => visible ? const TldrDashboard() : const SizedBox(),
      ), AppState());
      final panel = find.byKey(const ValueKey('tldr-widget-mentions'));
      final loading = find.byKey(const ValueKey('tldr-reading'));
      final cards = find.byType(TldrCardView);
      open.value = true;
      await tester.pump();
      expect(loading, findsOneWidget);
      expect(cards, findsNothing);
      final reserved = tester.getSize(panel);
      expect(reserved.height, greaterThan(0));
      await tester.pump();
      if (slow) {
        expect(find.descendant(of: loading, matching: cards), findsWidgets);
        expect(tester.getSize(panel), reserved);
        phone.release();
        await settle(tester);
      }
      expect(loading, findsNothing);
      expect(find.byKey(const ValueKey('tldr-card-text:1')), findsOneWidget);
      expect(tester.getSize(panel), reserved);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  }

  for (final (size, name) in [(const Size(1280, 800), 'desktop'), (const Size(412, 892), 'phone')]) {
    for (final way in [TextDirection.ltr, TextDirection.rtl]) {
      testWidgets('the wallet is laid out before it is read: every card where it will be ($name, ${way.name})', (tester) async {
        final sheet = await loadSheet(tester);
        ListPhone(const []).install();
        final relay = FakeWcRelay();
        final vault = _SlowVault();
        final w = Wallet(config: testConfig, vault: vault, dial: relay.dial, open: (_) async => true, post: _monad, write: (_, _) async => true, words: () async => 'test test test test test test test test test test test junk'.split(' '));
        unawaited(w.load());
        await pumpScreen(tester, sheet, WalletHome(wallet: w, open: (_) async => true), AppState(), size: size, direction: way);
        expect(w.loaded, isFalse);
        expect(find.text('Not connected'), findsNothing, reason: 'not said before it is known');
        const keys = ['holdings', 'stardust', 'action-deposit', 'action-withdraw', 'action-send', 'action-activity'];
        Map<String, Rect> places() => {for (final k in keys) if (find.byKey(ValueKey('wallet-home-$k')).evaluate().isNotEmpty) k: tester.getRect(find.byKey(ValueKey('wallet-home-$k')))};
        final bones = places();
        expect(bones.length, keys.length);
        await shot('wallet-$name-${way.name}-bones');
        vault.go.complete();
        for (var i = 0; i < 100 && find.byType(Boned).evaluate().isNotEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(w.loaded, isTrue);
        expect(find.byType(Boned), findsNothing, reason: 'everything has come');
        await shot('wallet-$name-${way.name}-real');
        final real = places();
        for (final k in keys) {
          expect(real[k], rectMoreOrLessEquals(bones[k]!, epsilon: 0.01), reason: k);
        }
        await tester.runAsync(w.shut);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });
    }
  }

  testWidgets('a link\'s card stands in bones while the site is asked, as tall as the one that comes, and is there at once the next time', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    final was = Embeds.fetch;
    addTearDown(() {
      Embeds.fetch = was;
      Embeds.forget();
    });
    Embeds.forget();
    var held = Completer<void>();
    Embeds.fetch = (url) async {
      await held.future;
      if (url.host == 'www.youtube.com') return (status: 200, body: jsonEncode({'title': 'Never Gonna Give You Up', 'author_name': 'Rick Astley', 'thumbnail_url': 'https://i.ytimg.com/vi/x/hq.jpg'}));
      if (url.host == 'publish.twitter.com') return (status: 200, body: jsonEncode({'author_name': 'Uplink', 'html': '<blockquote><p lang="en">Hello &amp; welcome</p>&mdash; Uplink</blockquote>'}));
      return (status: 404, body: '');
    };
    Widget card(String url) => Align(alignment: Alignment.topLeft, child: EmbedCard(key: ValueKey(url), url: url));
    for (final (url, name) in [('https://youtu.be/dQw4w9WgXcQ', 'youtube'), ('https://x.com/ghost/status/1', 'x')]) {
      held = Completer<void>();
      await pumpScreen(tester, sheet, card(url), AppState());
      expect(find.byKey(const ValueKey('embed-waiting')), findsOneWidget);
      final bones = tester.getSize(find.byType(EmbedView));
      await shot('embed-$name-bones');
      held.complete();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await settle(tester);
      expect(find.byKey(const ValueKey('embed-waiting')), findsNothing);
      await shot('embed-$name-real');
      expect(tester.getSize(find.byType(EmbedView)), bones, reason: name);
      // Scrolled away and back: its card in the first frame.
      await tester.pumpWidget(const SizedBox());
      await pumpScreen(tester, sheet, card(url), AppState());
      expect(find.byKey(const ValueKey('embed-waiting')), findsNothing);
    }
    // One that says nothing worth a card leaves nothing.
    held = Completer<void>()..complete();
    await pumpScreen(tester, sheet, card('https://gone.example/404'), AppState());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await settle(tester);
    expect(find.byType(EmbedView), findsNothing);
    while (tester.takeException() != null) {}
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('the stickers stand in their squares before the packs are read', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    await pumpScreen(tester, sheet, StickerSheet(key: const ValueKey('a'), read: () => Completer<List<StickerPack>>().future), AppState());
    Rect grid() => tester.getRect(find.byType(GridView));
    Size cell() => tester.getSize(find.descendant(of: find.byType(GridView), matching: find.byType(AnimatedScale)).first);
    await shot('stickers-bones');
    final (g, c) = (grid(), cell());
    final some = await tester.runAsync(stickerPacks);
    expect(some, isNotEmpty);
    // A saved preference for the retired pack should open the first available pack.
    final state = AppState()..set('sticker_pack', 'mischief');
    await pumpScreen(tester, sheet, StickerSheet(key: const ValueKey('b'), packs: some), state);
    expect(find.byKey(const ValueKey('uplink')), findsOneWidget);
    expect(find.text('Mischief'), findsNothing);
    if (autoUpdateGoldenFiles) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await settle(tester);
      await shot('stickers-real');
    }
    expect(grid(), g);
    expect(cell(), c);
  });

  for (final view in ['directory', 'cards', 'networks']) {
    testWidgets('the first two rows of contacts stay in place in $view', (tester) async {
      final sheet = await loadSheet(tester);
      for (final (platform, size) in [('mobile', const Size(412, 892)), ('desktop', const Size(1100, 800))]) {
        for (final way in TextDirection.values) {
          final phone = ListPhone(const [])
            ..contacts.addAll([for (var i = 0; i < 16; i++) {'name': 'Person $i', 'address': '+155501012${i.toString().padLeft(2, '0')}'}])
            ..held.addAll(['searchContacts', 'conversationsPage'])
            ..install();
          final state = AppState()..set('contacts_view', view);
          await pumpScreen(tester, sheet, const ContactsScreen(), state, size: size, platform: platform, direction: way);
          // Only loaded contacts have a profile action. Measure the avatar in both states.
          final loading = find.byWidgetPredicate((w) => w is Boned && w.label == 'Reading your contacts…');
          final placeholders = find.descendant(of: loading, matching: find.byType(Avatar));
          expect(placeholders, findsWidgets);
          expect(find.descendant(of: loading, matching: find.byType(FaceToProfile)), findsNothing);
          final first = tester.getRect(placeholders.first);
          final columns = placeholders.evaluate().takeWhile((e) => tester.getRect(find.byWidget(e.widget)).top == first.top).length;
          final name = 'contacts-$view-$platform-${way.name}';
          final before = [for (var i = 0; i < columns * 2; i++) tester.getRect(placeholders.at(i))];
          await shot('$name-bones');
          phone.release();
          await settle(tester);
          await shot('$name-real');
          expect(find.bySemanticsLabel('Reading your contacts…'), findsNothing);
          expect(loading, findsNothing);
          final faces = find.descendant(of: find.byType(FaceToProfile), matching: find.byType(Avatar));
          for (var i = 0; i < before.length; i++) {
            expect(tester.getRect(faces.at(i)), rectMoreOrLessEquals(before[i], epsilon: .01), reason: '$name, contact $i');
          }
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(minutes: 1));
        }
      }
    });
  }

  testWidgets('settings sections in a skeleton are visible at their final position', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    const section = SettingsRise(index: 3, child: Text('Section heading'));
    await pumpScreen(tester, sheet, const Boned(child: section), AppState());
    final heading = find.text('Section heading');
    final before = tester.getRect(heading);
    for (final fade in tester.widgetList<Opacity>(find.descendant(of: find.byType(SettingsRise), matching: find.byType(Opacity)))) {
      expect(fade.opacity, 1);
    }
    await pumpScreen(tester, sheet, section, AppState());
    expect(tester.getRect(heading), before);
  });

  testWidgets('a settings row in bones is a settings row: as tall with and without its line under it, in both directions', (tester) async {
    final sheet = await loadSheet(tester);
    ListPhone(const []).install();
    for (final way in TextDirection.values) {
      Widget icon() => const SizedBox.square(dimension: 18);
      await pumpScreen(
        tester,
        sheet,
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PaneSection(key: const ValueKey('bones'), title: 'Devices', children: [
            BonedRow(icon: icon(), label: 12),
            BonedRow(icon: icon(), label: 12, hint: 20, press: true),
            BonedRow(icon: icon(), label: 12, hint: 20, value: 6),
          ]),
          PaneSection(key: const ValueKey('real'), title: 'Devices', children: [
            SettingRow(icon: icon(), label: 'Somewhere'),
            SettingRow(icon: icon(), label: 'Somewhere', hint: const Text('A line under it'), onPress: () {}),
            SettingRow(icon: icon(), label: 'Somewhere', hint: const Text('A line under it'), value: const Text('Value')),
          ]),
        ]),
        AppState(),
        direction: way,
      );
      await shot('rows-${way.name}');
      expect(tester.getSize(find.byKey(const ValueKey('bones'))), tester.getSize(find.byKey(const ValueKey('real'))));
    }
  });

  testWidgets('the day, the contacts and Settings before the phone has answered: their own layouts, nothing said that isn\'t known', (tester) async {
    final sheet = await loadSheet(tester);
    for (final (screen, name, calls, wrong) in <(Widget, String, List<String>, List<String>)>[
      (const TldrDashboard(), 'tldr', ['conversationsPage', 'messages'], ['Nothing in the last 24 hours', 'Nothing missed']),
      (const ContactsScreen(), 'contacts', ['searchContacts', 'conversationsPage'], ['No contacts']),
      // The status now lives in the Android alerts pane. The settings index is static.
      (const SettingsSectionScreen('android-alerts'), 'settings', ['status'], ['Allowed']),
    ]) {
      for (final (theme, size) in [('dark', const Size(412, 892)), ('light', const Size(1100, 800))]) {
        ListPhone(const []).install();
        final phone = ListPhone(const [])..held.addAll(calls);
        phone.install();
        await pumpScreen(tester, sheet, screen, AppState(), size: size, platform: size.width > 900 ? 'desktop' : 'mobile', theme: theme);
        expect(tester.takeException(), isNull, reason: '$name $theme');
        expect(find.byType(Boned), findsWidgets, reason: name);
        for (final w in wrong) {
          expect(find.bySemanticsLabel(RegExp(w)), findsNothing, reason: w);
        }
        await shot('$name-$theme-bones');
        phone.release();
        await settle(tester);
        await shot('$name-$theme-real');
        expect(tester.takeException(), isNull, reason: '$name $theme, answered');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      }
    }
  });
}
