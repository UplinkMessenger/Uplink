// Settings stays split into files that do not import each other in a circle, checked by reading their import lines. The
// names other files take from lib/ui/settings/settings.dart and lib/ui/settings/settings_panes.dart must stay.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/plugins/settings.dart' show pluginPagesGroup;
import 'package:ghost_messaging/sms.dart' show SmsStatus;
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_appearance.dart';
import 'package:ghost_messaging/ui/settings/settings_model.dart' as settings_model;
import 'package:ghost_messaging/ui/settings/settings_notifications.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart' as panes;
import 'package:glacier/glacier.dart';

Set<String> _importedUris(String relativePath) {
  final source = File(relativePath).readAsStringSync();
  final pattern = RegExp(r'''^\s*import\s+['"]([^'"]+)['"]''', multiLine: true);
  return {for (final match in pattern.allMatches(source)) match.group(1)!};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null));

  group('settings module boundaries', () {
    test('settings.dart and settings_panes.dart no longer import each other', () {
      final panesImports = _importedUris('lib/ui/settings/settings_panes.dart');
      expect(panesImports, isNot(contains('settings.dart')));
      expect(panesImports, containsAll([
        'settings_model.dart',
        'settings_appearance.dart',
        'settings_notifications.dart',
      ]));

      final modelImports = _importedUris('lib/ui/settings/settings_model.dart');
      expect(modelImports, isNot(contains('settings.dart')));
      expect(modelImports, isNot(contains('settings_panes.dart')));
      expect(modelImports, isNot(contains('settings_appearance.dart')));
      expect(modelImports, isNot(contains('settings_notifications.dart')));

      for (final featureFile in ['lib/ui/settings/settings_appearance.dart', 'lib/ui/settings/settings_notifications.dart']) {
        final imports = _importedUris(featureFile);
        expect(imports, contains('settings_model.dart'), reason: featureFile);
        expect(imports, isNot(contains('settings.dart')), reason: featureFile);
        expect(imports, isNot(contains('settings_panes.dart')), reason: featureFile);
      }
    });

    test('public exports on settings.dart and settings_panes.dart stay intact', () {
      expect(panes.appVersion, settings_model.appVersion);
      expect(panes.oldModelsKept, settings_model.oldModelsKept);
      expect(panes.bubblesKey, bubblesKey);
      expect(panes.bubbleSettingWords('all'), bubbleSettingWords('all'));
      expect(panes.bubbleSettingHint('none', on: true), bubbleSettingHint('none', on: true));
      final app = AppState();
      expect(panes.reachSection(app, battery: true, askBattery: () {}), isA<Widget>());
    });
  });

  group('extracted feature modules', () {
    test('appearanceSettings exposes all appearance sections and summaries', () {
      final model = SettingsModel(AppState());
      addTearDown(model.dispose);
      final sections = appearanceSettings(openSection: (_, _, _, {seek}) {});
      expect(
        sections.map((s) => s.id).toList(),
        ['manage-looks', 'appearance', 'background', 'emoji-effects', 'emoji', 'effects'],
      );
      for (final s in sections) {
        expect(s.where, SettingsWhere.everywhere, reason: s.id);
      }
      final appearance = sections.firstWhere((s) => s.id == 'appearance');
      expect(appearance.summary!(model), contains('bubbles'));
      final effects = sections.firstWhere((s) => s.id == 'effects');
      expect(effects.summary!(model), startsWith('On ·'));
      model.app.setEffects(false);
      expect(effects.summary!(model), 'Off');
    });

    test('notificationsSettings preserves device filters and summaries', () {
      final model = SettingsModel(AppState());
      addTearDown(model.dispose);
      final sections = notificationsSettings(openSection: (_, _, _, {seek}) {});
      expect(sections.map((s) => s.id).toList(), ['android-alerts', 'sounds', 'notifications']);
      expect(sections.firstWhere((s) => s.id == 'notifications').where, SettingsWhere.phone);
      expect(sections.firstWhere((s) => s.id == 'android-alerts').where, SettingsWhere.phone);
      expect(sections.firstWhere((s) => s.id == 'sounds').where, SettingsWhere.everywhere);

      final notifications = sections.firstWhere((s) => s.id == 'notifications');
      expect(notifications.summary!(model), '');
      model.status = const SmsStatus(isDefault: true, contacts: true, notifications: false, phone: true);
      expect(notifications.summary!(model), 'Off in Android');
      model.status = const SmsStatus(isDefault: true, contacts: true, notifications: true, phone: true);
      expect(notifications.summary!(model), 'Allowed · previews shown');
      model.app.setFlag('notif_preview', false);
      expect(notifications.summary!(model), 'Allowed · previews hidden');

      final sounds = sections.firstWhere((s) => s.id == 'sounds');
      expect(sounds.summary!(model), Sounds.instance.on ? 'On · ${Sounds.instance.quiet}%' : 'Off');
    });

    testWidgets('extracted appearance and notification sections open nested routes via callback', (tester) async {
      final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      installSettingsStyles(sheet);
      final app = AppState();
      final model = SettingsModel(app)
        ..status = const SmsStatus(isDefault: true, contacts: true, notifications: true, phone: true);
      addTearDown(model.dispose);
      final opened = <(String, String?)>[];
      void open(BuildContext _, SettingsModel _, String id, {String? seek}) => opened.add((id, seek));

      final appearance = appearanceSettings(openSection: open).firstWhere((s) => s.id == 'appearance');
      final notifications = notificationsSettings(openSection: open).firstWhere((s) => s.id == 'notifications');

      late BuildContext ctx;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: GlacierTheme(
          sheet: sheet,
          attrs: const {'platform': 'mobile', 'theme': 'light'},
          child: Builder(builder: (c) {
            ctx = c;
            return const SizedBox.shrink();
          }),
        ),
      ));

      final appearanceEntries = pageEntries(appearance.page(ctx, model)).map((e) => e.$1).toList();
      expect(appearanceEntries, containsAll(['Mode', 'Manage looks', 'Font', 'Text size', 'Animations', 'Chat background', 'Emoji & effects']));

      final notifEntries = pageEntries(notifications.page(ctx, model)).map((e) => e.$1).toList();
      expect(notifEntries, containsAll(['Message previews', 'Copy code button', 'Mentions in spaces', 'Joins in circles', 'Android alerts']));
    });

    test('catalog preserves section order, ownership, and deep links for extracted sections', () {
      final model = SettingsModel(AppState());
      addTearDown(model.dispose);
      final phone = panes.settingsSectionsOn(SettingsWhere.phone);
      final listed = [
        for (final s in phone)
          if (s.listed && settingsHere(s, model) && s.group != 'plugins' && s.group != pluginPagesGroup) s.label,
      ];
      expect(listed, [
        'Profile & account',
        'Presence',
        'Messages',
        'Notifications & sounds',
        'Voice & video',
        'Appearance',
        'Privacy & security',
        'Storage',
        'Devices & chat apps',
        'Work apps',
        'Routes & VPN',
        'General',
      ]);

      SettingsSection byId(String id) => phone.firstWhere((s) => s.id == id);
      for (final (id, owner, targetId, seek) in [
        ('appearance', 'look', 'look', null),
        ('manage-looks', 'look', 'manage-looks', null),
        ('background', 'look', 'background', null),
        ('emoji-effects', 'look', 'emoji-effects', null),
        ('emoji', 'look', 'emoji', null),
        ('effects', 'look', 'effects', null),
        ('notifications', 'alerts', 'alerts', null),
        ('sounds', 'alerts', 'alerts', 'Sounds'),
        ('android-alerts', 'alerts', 'android-alerts', null),
      ]) {
        expect(settingsOwner(phone, id), owner, reason: id);
        final (resolved, resolvedSeek) = settingsOpenedAt(byId(id), model, null, sections: phone);
        expect((resolved.id, resolvedSeek), (targetId, seek), reason: id);
      }

      final computerIds = panes.settingsSectionsOn(SettingsWhere.computer).map((s) => s.id).toSet();
      expect(computerIds, containsAll(['look', 'appearance', 'manage-looks', 'background', 'emoji', 'effects', 'alerts', 'sounds']));
      expect(computerIds, isNot(contains('notifications')));
      expect(computerIds, isNot(contains('android-alerts')));
    });
  });
}
