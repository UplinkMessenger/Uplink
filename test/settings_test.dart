import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/backgrounds.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/plugins/settings.dart' show pluginPagesGroup;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/settings.dart';
import 'package:ghost_messaging/ui/network.dart' show routesPageIds;
import 'package:ghost_messaging/ui/settings_panes.dart';
import 'package:glacier/glacier.dart';

import 'support/space_call_harness.dart';

/// Settings without a screen: what Updates says, what the search finds, and the chat background's choices.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Android is not there: every call is answered with nothing, as a phone that knows nothing would.
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null));

  testWidgets('Messages sets the output language separately from the interface', (tester) async {
    final h = await SpaceHarness.load(tester);
    await h.shoot(tester, const SettingsSectionScreen('conversations'), 'summary-language', size: const Size(390, 950), dir: '../build/settings');
    final row = find.byKey(const ValueKey('summary-language'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: row, matching: find.text('English')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Messages lists the three local models and lets you use another download', (tester) async {
    Qwen.debugInference = true;
    addTearDown(() => Qwen.debugInference = null);
    final h = await SpaceHarness.load(tester);
    final q = Qwen.instance;
    final dir = Directory.systemTemp.createTempSync('qwen-settings-');
    Qwen.folder = dir.path;
    q.debugReset();
    addTearDown(() {
      Qwen.folder = null;
      q.debugReset();
      dir.deleteSync(recursive: true);
    });
    Directory('${dir.path}/models').createSync();
    for (final model in [QwenModel.qwen25, QwenModel.qwen35Four]) {
      File('${dir.path}/models/${model.file}').openSync(mode: FileMode.write)
        ..truncateSync(model.bytes)
        ..closeSync();
    }
    await tester.runAsync(q.look);
    await h.shoot(tester, const SettingsSectionScreen('conversations'), 'model-choices', size: const Size(375, 1120), dir: '../build/settings');
    for (final name in ['Qwen2.5 1.5B', 'Qwen3.5 2B', 'Qwen3.5 4B']) {
      expect(find.descendant(of: find.byKey(const ValueKey('settings-qwen')), matching: find.text(name)), findsOneWidget);
    }
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Use'), findsOneWidget);
    expect(q.active, QwenModel.qwen25);
    final quality = find.byKey(const ValueKey('summary-quality'));
    expect(find.descendant(of: quality, matching: find.text('Automatic')), findsOneWidget);
    if (SummarySync.instance.desktop) {
      final send = find.byKey(const ValueKey('summary-send'));
      final toggle = find.descendant(of: send, matching: find.byType(GlacierSwitch));
      expect(tester.widget<GlacierSwitch>(toggle).checked, isFalse);
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<GlacierSwitch>(toggle).checked, isTrue);
    }
    await tester.tap(quality);
    await h.again(tester, 'summary-choices', dir: '../build/settings');
    expect(find.textContaining('Download 1.3 GB'), findsOneWidget);
    if (SummarySync.instance.desktop) {
      expect(find.text('Very high'), findsOneWidget);
      expect(find.textContaining('Download 5.7 GB'), findsOneWidget);
      expect(find.text('Ultra'), findsOneWidget);
      expect(find.text('Ultra · Ollama'), findsOneWidget);
      expect(find.textContaining('Download 16.7 GB'), findsOneWidget);
    }
    await tester.tap(find.text('High').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('more CPU, memory and battery'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(q.summaryOverride, isNull);
    await tester.tap(quality);
    await tester.pumpAndSettle();
    await tester.tap(find.text('High').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use Qwen3.5 4B anyway'));
    for (var i = 0; i < 50 && q.summaryOverride == null; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    await h.again(tester, 'summary-high', dir: '../build/settings');
    expect(q.active, QwenModel.qwen25);
    expect(q.summaryModel, QwenModel.qwen35Four);
    expect(find.descendant(of: quality, matching: find.text('High')), findsOneWidget);
    final action = find.byKey(const ValueKey('qwen-action-qwen35Four'));
    await Scrollable.ensureVisible(tester.element(action), alignment: .5);
    await tester.pump();
    expect(action.hitTestable(), findsOneWidget);
    await tester.tap(find.text('Use'));
    for (var i = 0; i < 50 && q.active != QwenModel.qwen35Four; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    await tester.pump();
    expect(q.active, QwenModel.qwen35Four, reason: 'Busy ${q.busy}, error ${q.error}');
    expect(find.descendant(of: find.byKey(const ValueKey('qwen-qwen35Four')), matching: find.textContaining('In use')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('updates', () {
    UpdateState failed(String error) => UpdateState(phase: 'failed', error: error, source: 'https://gogho.st');

    test('a site that is not there to ask is said plainly, not as Java said it', () {
      const said = 'gogho.st isn\'t serving updates yet.';
      // What Updater.kt says from 0.4.0, and what a TLS, DNS, connection or 404 failure reads as without it.
      for (final error in [
        'notServing',
        'java.security.cert.CertPathValidatorException: Trust anchor for certification path not found.',
        'Handshake failed',
        'Read error: ssl=0x7b1c: Failure in SSL library, usually a protocol error',
        'Unable to resolve host "gogho.st": No address associated with hostname',
        'Failed to connect to gogho.st/149.248.47.151:443',
        'The update server answered 404.',
      ]) {
        expect(updateLine(failed(error)), said, reason: error);
        expect(updateSummary(failed(error)), 'gogho.st isn\'t serving updates yet', reason: error);
      }
    });

    test('other failures keep their own words', () {
      expect(updateLine(failed('offline')), startsWith('This phone is offline.'));
      expect(updateLine(failed('The download does not match the release\'s hash.')), 'Couldn\'t update: The download does not match the release\'s hash.');
      expect(updateLine(failed('The update server answered 500.')), 'Couldn\'t update: The update server answered 500.');
      expect(updateLine(failed('The download is not signed by this app\'s key.')), contains('Install the release from gogho.st once'));
      expect(updateLine(const UpdateState(phase: 'upToDate')), 'Up to date.');
    });
  });

  group('search', () {
    test('every word typed starts a word of what is found, in any order', () {
      expect(settingsMatch('read rec', 'Read receipts On picture and group messages.'), isTrue);
      expect(settingsMatch('receipts read', 'Read receipts'), isTrue);
      expect(settingsMatch('eceipts', 'Read receipts'), isFalse);
      expect(settingsMatch('', 'Read receipts'), isFalse);
    });

    testWidgets('finds sections by name and settings on their pages', (tester) async {
      // The pages are read under the app's theme, as Settings reads them.
      final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      installSettingsStyles(sheet);
      late BuildContext context;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: GlacierTheme(
          sheet: sheet,
          attrs: const {'platform': 'mobile', 'theme': 'light'},
          child: Builder(builder: (c) {
            context = c;
            return const SizedBox.shrink();
          }),
        ),
      ));
      final model = SettingsModel(AppState());
      addTearDown(model.dispose);
      List<String> find(String q) => [for (final h in searchSettings(context, model, settingsSections, q)) h.setting == null ? h.section.label : '${h.section.label} › ${h.setting}'];

      expect(find('encryption').first, 'Encryption method');
      expect(find('encryption'), contains('Security › Post-quantum encryption'));
      expect(find('quantum'), containsAll(['Security › Post-quantum encryption', 'Encryption method › Post-quantum']));
      expect(find('encrypted texts').first, 'Encrypted texts');
      // Every switch on Security's page, and what the pages they open hold, found too: Tor was nowhere while its rows
      // were a widget of their own (Matt, 2026-12-05: "Searching for Tor in the settings yields nothing").
      expect(find('tor'), containsAll(['Security › Route through Tor', 'Mask my IP address › Through Tor']));
      expect(find('another relay'), containsAll(['Security › Route through another relay', 'Mask my IP address › Through another relay']));
      expect(find('mask'), containsAll(['Mask my IP address', 'Security › Mask my IP address']));
      expect(find('hide relay'), contains('Mask my IP address › Hide it from your relay too'));
      expect(find('lock'), contains('Security › Lock the app'));
      expect(find('pin'), contains('Lock the app › Set a PIN'));
      expect(find('enter'), contains('Messages › Enter sends'));
      expect(find('preview'), contains('Notifications › Message previews'));
      expect(find('new key'), contains('Encrypted texts › New key for this phone'));
      expect(find('text size'), contains('Appearance › Text size'));
      expect(find('pool tile'), contains('Appearance › Theme'));
      expect(find('surroundings'), contains('Appearance › Theme'));
      expect(find('confetti'), contains('Effects › Confetti'));
      expect(find('background').first, 'Chat background');
      expect(find('background').where((label) => label.endsWith('Chat background')), hasLength(1));
      expect(find('appearance').where((label) => label == 'Appearance'), hasLength(1));
      expect(find('voice and video'), contains('Voice & video'));
      expect(find('keyboard codes'), contains('Ghost Keyboard › Offer sign-in codes to Ghost Keyboard'));
      // Matt, 2026-11-25: "if I search css or styles i don't see anything in settings" (GMFB-41).
      expect(find('css'), contains('Manage looks › Custom CSS'));
      expect(find('styles'), contains('Manage looks › Custom CSS'));
      expect(find('theme'), contains('Manage looks › Custom CSS'));
      expect(find('zzzz'), isEmpty);
      // Found once, as the part's, not again as the page it is drawn on (GMFB-112).
      expect(find('new key').where((h) => h.startsWith('Privacy ›') || h.startsWith('Security ›')), isEmpty);
    });

    // GMFB-112 (tintin): "Settings - million options, remove things that aren't important, better sorting". Related
    // sections are parts of one page, each still opened by its own id, and found once by a search.
    test('fewer sections listed, the rest parts of their pages, opened there at their heading', () {
      final model = SettingsModel(AppState());
      addTearDown(model.dispose);
      final listed = [for (final s in settingsSections) if (s.listed && settingsHere(s, model) && s.group != 'plugins' && s.group != pluginPagesGroup) s.label];
      expect(listed, ['Profile & account', 'Presence', 'Messages', 'Notifications & sounds', 'Voice & video', 'Appearance', 'Privacy & security', 'Storage', 'Devices & chat apps', 'Routes & VPN', 'General']);
      SettingsSection byId(String id) => settingsSections.firstWhere((s) => s.id == id);
      (String, String?) opened(String id, [String? seek]) {
        final (s, at) = settingsOpenedAt(byId(id), model, seek);
        return (s.id, at);
      }

      // Security (Matt, 2026-12-05: "add a security section in the app to configure all this in settings"): its page
      // is the switches, and each switch's own page, and Encrypted texts, are pages of their own off it ("rework the
      // security page to be smaller ... like a vpn app").
      expect(opened('security-switches'), ('security', null));
      expect(opened('encryption'), ('encryption', null));
      expect(opened('encryption', 'New key for this phone'), ('encryption', 'New key for this phone'));
      expect([opened('encryption-method'), opened('ip-mask'), opened('app-lock')], [('encryption-method', null), ('ip-mask', null), ('app-lock', null)]);
      // Routes, the same way (Matt, 2026-12-05: "clean up the routes settings page ... like the security tab"): its page
      // is the switches, and each row's page is one of its own.
      expect(opened('routes-switches'), ('network', null));
      for (final id in routesPageIds) {
        expect(opened(id), (id, null), reason: id);
        expect(byId(id).inside, 'network', reason: id);
      }
      if (settingsSections.any((s) => s.id == 'usage')) expect(opened('usage'), ('security', 'Share usage'));
      expect(opened('privacy').$1, 'security');
      expect(opened('notifications'), ('alerts', null));
      expect(opened('sounds'), ('alerts', 'Sounds'));
      for (final (id, owner) in [('android', 'devices'), ('archived', 'conversations'), ('ip-mask', 'security'), ('wallet', 'you'), ('language', 'about-app'), ('manage-looks','look'), ('vpn','network'), ('developer','about-app')]) {
        expect(settingsOwner(settingsSections, id), owner, reason: id);
      }
      expect(opened('computers'), ('computers', null));
      // Called what its page is: the page's top, with no heading of its own.
      expect(opened('me'), ('you', null));
      expect(opened('appearance'), ('look', null));
      // A long list, or a screen of its own, keeps its page: a row on its section's page leads to it.
      expect(opened('blocked'), ('blocked', null));
      expect(opened('archived'), ('archived', null));
      expect(opened('language'), ('language', null));
      expect(opened('shortcuts'), ('shortcuts', null));
    });

    testWidgets('a folded page draws each part under its heading and a row for each that keeps its own page', (tester) async {
      final h = await SpaceHarness.load(tester);
      // Security: the shield and a switch for each protection, with a row to Encrypted texts' page.
      await h.shoot(tester, const SettingsSectionScreen('security'), 'settings-security', dir: '../build/settings');
      for (final key in ['security-shield', 'security-pq', 'security-ip-mask', 'security-tor', 'security-hop', 'security-lock', 'settings-part-encryption']) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: '$key is on Security\'s page');
      }
      expect(find.byType(GlacierSwitch), findsNWidgets(5), reason: 'one switch for each protection');
      expect(find.text('Privacy & security'), findsWidgets, reason: 'the page is Security\'s');
      for (final id in ['encryption-method', 'ip-mask', 'app-lock']) {
        expect(find.byKey(ValueKey('settings-part-$id')), findsNothing, reason: '$id is opened by its switch\'s row, not a row of its own');
      }
      // Share usage only where the app reports usage at all (a build with a PostHog key).
      await h.shoot(tester, const SettingsSectionScreen('privacy'), 'settings-privacy', dir: '../build/settings');
      for (final id in ['blocked', 'reports']) {
        expect(find.byKey(ValueKey('settings-part-$id')), findsOneWidget, reason: '$id is a row on Privacy\'s page');
      }
      expect(find.text('Privacy & security'), findsWidgets);
      expect(find.byKey(const ValueKey('settings-part-archived')), findsNothing);
      await h.shoot(tester, const SettingsSectionScreen('look'), 'settings-look', dir: '../build/settings');
      expect(find.byKey(const ValueKey('settings-part-manage-looks')), findsOneWidget);
      expect(find.byKey(const ValueKey('make-own-look')), findsNothing);
      expect(find.byKey(const ValueKey('interface-motion')), findsOneWidget);
      await h.shoot(tester, const SettingsSectionScreen('alerts'), 'settings-alerts', dir: '../build/settings');
      expect(find.byKey(const ValueKey('settings-notification-preview')), findsOneWidget);
      await h.shoot(tester, const SettingsSectionScreen('conversations'), 'settings-messages', dir: '../build/settings');
      expect(find.byKey(const ValueKey('settings-part-archived')), findsOneWidget);
      await h.shoot(tester, const SettingsSectionScreen('phone'), 'settings-phone', dir: '../build/settings');
      await tester.pump(const Duration(seconds: 1));
    });

    test('every section has an id of its own, and the ones the handoff asked for are there', () {
      final ids = [for (final s in settingsSections) s.id];
      expect(ids.toSet().length, ids.length);
      expect(ids, containsAll(['appearance', 'emoji', 'effects', 'messages', 'receipts', 'notifications', 'encryption', 'blocked', 'archived', 'android', 'keyboard', 'updates', 'about']));
      // No "Your number": the phone's number is Me › Number's (Matt, 2026-11-19: "remove the duplicate \"your number\" setting").
      expect(ids, isNot(contains('number')));
    });
  });

  group('sections from outside, and a section for one kind of device', () {
    // Matt, 2026-11-14: "desktop and mobile should also share the same settings pages": one list, with the few
    // sections that are about a phone or a computer alone left out on the other.
    SettingsSection made(String id, {SettingsWhere where = SettingsWhere.everywhere}) =>
        SettingsSection(id: id, label: id, icon: const SizedBox.shrink(), hue: 'blue', group: 'made', where: where, page: (context, m) => const []);
    List<SettingsSection> before() => [made('before'), made('mac', where: SettingsWhere.computer)];
    List<SettingsSection> after() => [made('after'), made('handset', where: SettingsWhere.phone)];
    tearDown(() {
      SettingsSources.remove(before);
      SettingsSources.remove(after);
    });

    test('a source\'s sections stand before or after the app\'s own, and go when it is taken out', () {
      final own = [for (final s in settingsSections) s.id];
      SettingsSources.add(before, first: true);
      SettingsSources.add(after);
      final ids = [for (final s in settingsSections) s.id];
      // Plugins first of all, even before a source's own (Matt, 2026-11-17: "move plugins to the very top of settings
      // list"), then the source's, the app's own and the source's after.
      expect(ids.take(2), ['plugins', 'before']);
      // The plugins' own pages last of all (GMFB-174), after a source's own.
      final plugins = [for (final s in settingsSections) if (s.group == pluginPagesGroup) s.id];
      expect(plugins, isNotEmpty);
      expect(ids.sublist(ids.length - plugins.length), plugins);
      ids.removeRange(ids.length - plugins.length, ids.length);
      expect(ids.sublist(ids.length - 2), ['after', 'handset']);
      expect(ids, isNot(contains('mac')), reason: 'a computer\'s section is not on a phone');
      expect(ids.sublist(2, ids.length - 2), [for (final id in own.skip(1)) if (!plugins.contains(id)) id]);
      // Added twice, it is there once.
      SettingsSources.add(after);
      expect([for (final s in settingsSections) s.id].where((id) => id == 'after').length, 1);
      SettingsSources.remove(before);
      SettingsSources.remove(after);
      expect([for (final s in settingsSections) s.id], own);
    });

    test('on a computer the phone\'s own sections are left out, and the rest are the phone\'s', () {
      final phone = [for (final s in settingsSections) s.id];
      SettingsSources.add(before, first: true);
      SettingsSources.add(after);
      final ids = [for (final s in settingsSectionsOn(SettingsWhere.computer)) s.id];
      expect(ids, containsAll(['before', 'mac', 'after', 'me', 'appearance', 'background', 'emoji', 'effects', 'messages', 'plugins', 'encryption', 'blocked', 'archived']));
      // Developer is on both, shown once developer mode is on (twelve taps on Version; Matt, 2026-11-20), and E2E & Unit
      // Tests beside it (Matt, 2026-12-11).
      expect(ids, containsAll(['developer', 'tests']));
      for (final id in ['developer', 'tests']) {
        final section = settingsSectionsOn(SettingsWhere.computer).firstWhere((s) => s.id == id);
        expect(section.when!(SettingsModel(AppState())), isFalse, reason: '$id: hidden until developer mode is on');
      }
      for (final id in ['handset', 'receipts', 'notifications', 'android', 'keyboard', 'computers', 'updates', 'about']) {
        expect(ids, isNot(contains(id)), reason: '$id is the phone\'s alone');
        if (id != 'handset') expect(phone, contains(id));
      }
      // Routes go wherever the app's own network runs, a computer of its own among them (Matt, 2026-12-01: "routes
      // doesn't show up on desktop"): listed on both, and shown where Sms.ownNetwork says so.
      expect(ids, contains('network'));
      final routes = settingsSectionsOn(SettingsWhere.computer).firstWhere((s) => s.id == 'network');
      final model = SettingsModel(AppState());
      addTearDown(model.dispose);
      expect(routes.when!(model), isTrue, reason: 'VPN remains accessible when message routes are unsupported');
    });

    test('Settings is drawn again when what a source is read from changes', () {
      final link = ValueNotifier(0);
      addTearDown(link.dispose);
      SettingsSources.add(before, watch: [link]);
      final model = SettingsModel(AppState())..start();
      var drawn = 0;
      model.addListener(() => drawn++);
      link.value = 1;
      expect(drawn, 1);
      // Gone, it no longer listens.
      model.dispose();
      link.value = 2;
      expect(drawn, 1);
    });
  });

  group('chat backgrounds', () {
    test('a choice is read back as it was kept', () {
      for (final raw in ['none', 'wallpaper', 'preset:dusk', 'color:#DCE8FB', 'image:/data/user/0/app/files/backgrounds/all-1.jpg', 'wash:#EEF2F7,#DCE5F0,#0F141B,#172230']) {
        expect(ChatBackground.parse(raw).raw, raw);
      }
      // What is not one of them is none, never an error: a preset since removed, a colour mistyped.
      for (final raw in [null, '', 'preset:gone', 'color:blue', 'image:', 'nonsense', 'wash:#EEF2F7,#DCE5F0', 'wash:a,b,c,d']) {
        expect(ChatBackground.parse(raw).isNone, isTrue, reason: '$raw');
      }
    });

    test('a conversation wears its own, else every chat\'s', () {
      final app = AppState();
      expect(ChatBackground.of(app, 4).isNone, isTrue);
      app.set('chat_bg', 'preset:mint');
      expect(ChatBackground.of(app, 4).raw, 'preset:mint');
      expect(ChatBackground.own(app, 4), isNull);
      app.set(ChatBackground.threadKey(4), 'color:#1B2433');
      expect(ChatBackground.of(app, 4).raw, 'color:#1B2433');
      expect(ChatBackground.of(app, 5).raw, 'preset:mint');
      // "Same as every chat" is kept as nothing.
      app.set(ChatBackground.threadKey(4), '');
      expect(ChatBackground.of(app, 4).raw, 'preset:mint');
      // None, chosen for one conversation, is its own: it does not fall back to every chat's.
      app.set(ChatBackground.threadKey(4), 'none');
      expect(ChatBackground.of(app, 4).isNone, isTrue);
    });

    test('what goes to the other phone is what it can wear', () {
      // Someone else's "Match my wallpaper" arrives as its four colours: light's two, then dark's.
      final wash = ChatBackground.parse('wash:#EEF2F7,#DCE5F0,#0F141B,#172230');
      expect(wash.colors(false), (const Color(0xFFEEF2F7), const Color(0xFFDCE5F0)));
      expect(wash.colors(true), (const Color(0xFF0F141B), const Color(0xFF172230)));
      expect(wash.label, 'Shared colours');
      // Everything but the wallpaper's colours goes as it is; those go as a wash, and not at all from a phone that
      // has none (before Android 12, and here).
      for (final raw in ['none', 'preset:dusk', 'color:#DCE8FB', 'image:/x.jpg']) {
        expect(ChatBackground.parse(raw).shareable?.raw, raw);
      }
      PhonePalette.current = null;
      expect(ChatBackground.wallpaper.shareable, isNull);
    });

    test('only a picture or a colour of the person\'s puts small words on a pill', () {
      expect(ChatBackground.parse('image:/x.jpg').busy, isTrue);
      expect(ChatBackground.parse('color:#123456').busy, isTrue);
      expect(ChatBackground.parse('preset:dusk').busy, isFalse);
      expect(ChatBackground.wallpaper.busy, isFalse);
      expect(ChatBackground.none.busy, isFalse);
    });

    test('a bubble\'s words read on its colour, and a conversation\'s own colour comes first', () {
      // White and grey are among them, as asked.
      expect(bubbleColors.map((b) => b.id), containsAll(['ghost', 'ink', 'white', 'gray']));
      expect(bubbleColors.map((b) => b.id).toSet().length, bubbleColors.length);
      for (final b in bubbleColors.where((b) => b.color != null)) {
        final ink = inkOn(b.color!);
        final contrast = (b.color!.computeLuminance() + 0.05) / (ink.computeLuminance() + 0.05);
        expect(contrast > 3 || 1 / contrast > 3, isTrue, reason: '${b.name}: ${contrast.toStringAsFixed(2)}');
      }
      expect(inkOn(const Color(0xFFFFFFFF)), const Color(0xFF16181D));
      expect(inkOn(const Color(0xFF3A3D42)), const Color(0xFFFFFFFF));
      // A white bubble on a white page needs a line round it; a blue one does not.
      expect(bubbleNeedsRim(const Color(0xFFFFFFFF), const Color(0xFFFDFDFD)), isTrue);
      expect(bubbleNeedsRim(const Color(0xFF0A84FF), const Color(0xFFFDFDFD)), isFalse);
      final app = AppState();
      // Orbit starts with the theme bubble. An explicit choice still wins.
      expect(bubbleChoice(app, 4), 'theme');
      app.setBubble('gray');
      expect(bubbleChoice(app, 4), 'gray');
      app.set('bubble_4', 'white');
      expect(bubbleChoice(app, 4), 'white');
      expect(bubbleChoice(app, 5), 'gray');
      // "Same as everywhere" is kept as nothing.
      app.set('bubble_4', '');
      expect(bubbleChoice(app, 4), 'gray');
    });

    test('every wash has a pale light pair and a deep dark pair', () {
      double light(Color c) => c.computeLuminance();
      for (final p in chatPresets) {
        expect(light(p.lightTop), greaterThan(0.75), reason: p.name);
        expect(light(p.lightBottom), greaterThan(0.7), reason: p.name);
        expect(light(p.darkTop), lessThan(0.03), reason: p.name);
        expect(light(p.darkBottom), lessThan(0.04), reason: p.name);
      }
    });
  });
}
