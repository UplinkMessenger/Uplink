// Settings for looks, language, fonts, emoji and sounds, pressed one by one. A look or theme being tried out changes
// nothing until it is saved.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/custom_theme.dart';
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/emoji/emoji_sets.dart';
import 'package:ghost_messaging/files/file_platform.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/packs/resource_pack.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/site.dart';
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/look/background_picker.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/look/custom_css_editor.dart';
import 'package:ghost_messaging/ui/look/custom_theme_editor.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart';
import 'package:ghost_messaging/ui/settings/settings_sound_previews.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../../support/list_harness.dart';
import '../../support/settings_actions.dart';

const _dusk = CustomTheme(
  name: 'City dusk',
  dark: true,
  paper: Color(0xff101418),
  surface: Color(0xff1c222b),
  ink: Color(0xffe6eaf0),
  accent: Color(0xff7aa2f7),
);

class _Pack extends Fake implements ResourcePack {
  @override
  PackEntry get entry =>
      const PackEntry(id: 'pack-amber', name: 'Amber', author: 'Local', commit: '0123456789abcdef0123456789abcdef01234567');
}

class _Packs extends Fake implements ResourcePacks {
  @override
  ResourcePack? usedBy(AppState app) => _Pack();
}

void main() {
  late AppState app;
  late SettingsModel model;
  late ListPhone phone;
  setUp(() {
    phone = ListPhone([])..install();
    app = AppState();
    model = SettingsModel(app);
  });
  tearDown(() => model.dispose());
  SettingsSection section(String id) => settingsSectionsOn(SettingsWhere.phone).firstWhere((s) => s.id == id);
  Future<void> show(WidgetTester tester, String id, {bool desktop = false, Size size = const Size(550, 1350)}) async {
    await drawSettings(
      tester,
      SectionPage(section: section(id), model: model),
      app: app,
      desktop: desktop,
      size: size,
    );
  }

  test('appearance summary describes the selected pictures or custom look, size and reading font', () {
    final original = ResourcePacks.instance;
    addTearDown(() => ResourcePacks.instance = original);
    ResourcePacks.instance = _Packs();
    final describe = section('appearance').summary!;
    expect(describe(model), contains('Amber'));
    CustomTheme.save(app, _dusk);
    app
      ..setFont('readable')
      ..setTextPercent(120);
    expect(describe(model), 'City dusk · Readable font · ${app.textPercent}% text');
  });
  testWidgets('choosing a language persists its code and Automatic restores device language', (tester) async {
    await show(tester, 'language');
    await press(tester, keyed('language-fr'));
    expect(app.choice(Words.key, ''), 'fr');
    expect(section('language').summary!(model), contains('Français'));
    await press(tester, keyed('language-${Words.automatic}'));
    expect(app.choice(Words.key, ''), Words.automatic);
  });
  testWidgets('both the chat background row and its direct settings page reach the background picker', (tester) async {
    await show(tester, 'appearance');
    final context = tester.element(keyed('settings-part-background'));
    final screen = section('background').screen!(context, model);
    expect(screen, isA<BackgroundPicker>());
    await press(tester, keyed('settings-part-background'));
    expect(find.byType(BackgroundPicker), findsOneWidget);
  });
  testWidgets('theme and CSS editor can be opened and left without changing the current look', (tester) async {
    await show(tester, 'manage-looks');
    final original = app.look;
    await press(tester, keyed('make-own-look'));
    expect(tester.widget<CustomThemeEditor>(find.byType(CustomThemeEditor)).pasted, isFalse);
    await popPage(tester);
    await press(tester, keyed('custom-css'));
    expect(find.byType(CustomCssEditor), findsOneWidget);
    await popPage(tester);
    expect(app.look, original);
    expect(CustomTheme.saved(app), isEmpty);
  });
  testWidgets('pasting a shared theme shows a preview and leaves the existing look unchanged until saved', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData' ? {'text': _dusk.code} : null,
    );
    await show(tester, 'manage-looks');
    await press(tester, keyed('paste-look'));
    final editor = tester.widget<CustomThemeEditor>(find.byType(CustomThemeEditor));
    expect(editor.pasted, isTrue);
    expect(editor.start, _dusk);
    expect(CustomTheme.used(app), isNull);
  });
  testWidgets('the appearance file action handles a cancelled native picker', (tester) async {
    await show(tester, 'manage-looks');
    if (!lookFilesHere) {
      expect(keyed('import-look'), findsNothing);
      return;
    }
    final commands = <(String, List<String>)>[];
    final run = FilePlatform.runPicker;
    FilePlatform.runPicker = (command, args) async {
      commands.add((command, args));
      return ProcessResult(0, 1, '', '');
    };
    addTearDown(() => FilePlatform.runPicker = run);
    final requested = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/system'), (call) async {
      requested.add(call);
      return <String>[];
    });
    await press(tester, keyed('import-look'));
    if (PlatformInfo.isLinux) {
      expect(commands.single.$1, 'zenity');
      expect(commands.single.$2, isNot(contains('--multiple')));
      expect(requested, isEmpty);
    } else {
      expect(requested.single.method, 'pickFiles');
      expect(requested.single.arguments, {'most': 1});
      expect(commands, isEmpty);
    }
    expect(find.byType(CustomThemeEditor), findsNothing);
    expect(CustomTheme.saved(app), isEmpty);
  });
  testWidgets('a retired emoji choice selects the fallback that is actually drawing the text', (tester) async {
    app.setEmoji('retired-font');
    await show(tester, 'emoji-effects', size: const Size(550, 3100));
    final picks = tester.widgetList<Pick>(find.byType(Pick)).where((p) => p.label.endsWith(' emoji'));
    expect(picks.where((p) => p.checked).single.label, "Use This phone's emoji");
    expect(app.emoji, 'retired-font', reason: 'a preview must not overwrite a synced choice');
    await press(tester, find.byWidget(picks.singleWhere((p) => p.label == 'Use Twemoji emoji')));
    expect(app.emoji, 'twemoji');
  });
  testWidgets('a lazy loader receives each preview font but never the system family', (tester) async {
    final prior = ensureEmojiFont;
    final requests = <String>{};
    ensureEmojiFont = (name) async => requests.add(name);
    addTearDown(() => ensureEmojiFont = prior);
    await show(tester, 'emoji-effects', size: const Size(550, 3100));
    expect(requests, emojiFontAssets.keys.toSet());
    expect(app.emoji, 'system');
  });
  testWidgets('the combined emoji and effects page plays a preview and then removes it', (tester) async {
    await show(tester, 'emoji-effects', size: const Size(550, 3100));
    expect(find.text('Large emoji'), findsOneWidget);
    expect(find.text('Message effects'), findsOneWidget);
    const effect = ScreenEffect.echo;
    await tester.runAsync(() => EffectSprites.of(effect));
    final preview = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is EffectPainter);
    expect(preview, findsNothing);
    await selectText(tester, effectLabel(effect));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    final painter = tester.widget<CustomPaint>(preview).painter! as EffectPainter;
    expect(painter.effect, effect);
    expect(painter.text, effectLabel(effect));
    await tester.pump(effectDuration(effect));
    await settle(tester);
    expect(preview, findsNothing);
  });
  testWidgets('a zero secondary volume disables Activity and Problems previews but keeps New message playable', (tester) async {
    Sounds.instance
      ..start(app)
      ..setQuiet(0);
    addTearDown(() => Sounds.instance.start(AppState()));
    await drawSettings(tester, const SingleChildScrollView(child: SoundPreviews()), app: app);
    GlacierPressable play(UiSound sound) => tester.widget<GlacierPressable>(keyed('preview-${sound.file}'));
    expect(play(UiSound.messageIn).onPressed, isNotNull);
    expect(play(UiSound.notification).onPressed, isNull);
    expect(play(UiSound.messageFailed).onPressed, isNull);
  });
  testWidgets('Stereo motion switches all Orbit previews and remembers the selection on a narrow phone', (tester) async {
    final s = Sounds.instance..start(app);
    addTearDown(() => s.start(AppState()));
    await show(tester, 'sounds', size: const Size(360, 900));
    expect(s.motion, SoundMotion.bounce);
    final control = keyed('sound-motion');
    for (final mix in SoundMotion.values) {
      final label = mix.name[0].toUpperCase() + mix.name.substring(1);
      await press(tester, find.descendant(of: control, matching: find.text(label)).first);
      expect(app.choice('sound_motion', ''), mix.name);
      expect(tester.widget<SoundPreviews>(find.byType(SoundPreviews)).motion, mix);
      expect(tester.takeException(), isNull);
    }
    s.start(app);
    expect(s.motion, SoundMotion.orbit);
  });

  testWidgets('Quiet hours opens its plugin settings from Sounds', (tester) async {
    await show(tester, 'sounds');
    await selectText(tester, 'Quiet hours');
    expect(find.text('Quiet from 10 PM to 7 AM'), findsOneWidget);
  });
  testWidgets('Voice and video links to the audio processing settings', (tester) async {
    await show(tester, 'voice');
    await selectText(tester, 'Audio processing');
    expect(tester.widget<SectionPage>(find.byType(SectionPage)).section.id, 'processing');
  });
  testWidgets('Archived chats opens the archive instead of the active inbox', (tester) async {
    phone.conversations.add(ListPhone.conversation(2, '+12025550155', 'Old message', archived: true));
    model.archived = 1;
    await show(tester, 'conversations');
    await press(tester, keyed('settings-part-archived'));
    expect(tester.widget<ConversationsScreen>(find.byType(ConversationsScreen)).archived, isTrue);
    expect(find.textContaining('Old message'), findsOneWidget);
  });
  testWidgets('a narrow desktop Routes view puts diagnostics above services', (tester) async {
    final controls = SettingsSection(
      id: 'controls',
      label: 'Controls',
      inside: 'network',
      group: 'app',
      hue: 'blue',
      icon: const SizedBox(),
      page: (_, _) => const [
        Text('Local controls'),
        PaneSection(
          title: 'Diagnostics',
          children: [SettingRow(label: 'Round trip')],
        ),
      ],
    );
    final service = SettingsSection(
      id: 'service',
      label: 'My service',
      inside: 'network',
      group: 'app',
      hue: 'blue',
      icon: const SizedBox(),
      apart: true,
      page: (_, _) => const [],
    );
    await drawSettings(
      tester,
      Builder(builder: (context) => Column(children: settingsPartsPage(context, model, [controls, service]))),
      app: app,
      desktop: true,
      size: const Size(410, 800),
    );
    expect(tester.getRect(find.text('Round trip')).bottom, lessThan(tester.getRect(find.text('My service')).top));
  });
  testWidgets('the store About page opens privacy and terms without developer controls', (tester) async {
    StoreBuild.testAs(true);
    addTearDown(() => StoreBuild.testAs(null));
    final links = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'openLink') return null;
      links.add((call.arguments as Map)['url'] as String);
      return true;
    });
    await show(tester, 'about');
    await selectText(tester, 'Privacy policy');
    await selectText(tester, 'Terms of use');
    expect(links, ['$siteUrl/docs/privacy/', '$siteUrl/docs/terms/']);
    expect(find.text("What's new"), findsNothing);
  });
  test('search can match the title and metadata of a section header', () {
    expect(pageEntries(const [PaneHero(title: 'Relay server', meta: Text('Seattle'))]), [('Relay server', 'Seattle')]);
  });
}
