// Every row in Settings' list has the same round icon and starts its words at the same place, whether the app, the
// Assistant or a plugin added it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/plugins/settings.dart';
import 'package:ghost_messaging/ui/assistant/claude_settings.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../../support/list_harness.dart';

void main() {
  for (final desktop in [false, true]) {
    testWidgets(
      'Assistant and plugin icons align with Settings on ${desktop ? "desktop" : "mobile"}',
      (tester) async {
        ListPhone(const []).install();
        final app = AppState()..setFlag('settings_all_plugins', true);
        final model = SettingsModel(app);
        addTearDown(model.dispose);
        final sections = [
          SettingsSection(
            id: 'look',
            label: 'Appearance',
            icon: const AppIcon(Lucide.eye),
            hue: 'blue',
            group: 'preferences',
            page: (_, _) => [],
          ),
          ...claudeSettingsSections(),
          SettingsSection(
            id: 'plugin-art',
            label: 'Artwork',
            icon: const SizedBox.square(dimension: 18),
            hue: 'rose',
            group: pluginPagesGroup,
            page: (_, _) => [],
          ),
        ];
        await pumpScreen(
          tester,
          await loadSheet(tester),
          SingleChildScrollView(
            child: SettingsList(
              model: model,
              sections: sections,
              beside: desktop,
              chosen: 'local',
            ),
          ),
          app,
          platform: desktop ? 'desktop' : 'mobile',
          theme: desktop ? 'dark' : 'light',
          size: const Size(340, 600),
        );
        final left = tester.getTopLeft(find.text('Appearance')).dx;
        for (final section in sections) {
          final row = find.byKey(ValueKey('settings-nav-${section.id}'));
          final circle = find.descendant(
            of: row,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).shape == BoxShape.circle,
            ),
          );
          expect(circle, findsOneWidget, reason: section.id);
          expect(tester.getSize(circle), const Size.square(28));
          expect(tester.getTopLeft(find.text(section.label)).dx, left);
        }
      },
    );
  }
}
