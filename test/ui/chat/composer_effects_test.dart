// Sparks at the caret from an effect plugin (lib/ui/chat/composer_effects.dart): drawn only once allowed on this device, no
// more of them than the plugin declares, and gone when it is removed.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/chat/composer_effects.dart';

import '../../support/list_harness.dart';

void main() {
  final sparks = find.byKey(const ValueKey('typing-sparks'));
  final pack = parsePackJson({
    'format': effectFormat,
    'id': 'trail',
    'name': 'Trail',
    'version': '1.0.0',
    'description': 'A small blue trail',
    'tagline': 'Test effects',
    'hue': 'blue',
    'shelf': 'messages',
    'labels': ['replies'],
    'permissions': [
      {'permission': 'perm.composer.typing'},
      {
        'permission': 'perm.renderer.write',
        'scope': {
          'surfaces': ['window.content'],
          'operations': ['particles'],
        },
      },
    ],
    'rules': {
      'effects': [
        {
          'operation': 'particles',
          'surface': 'window.content',
          'on': 'composer.typed',
          'origin': 'composer.caret',
          'durationMs': 310,
          'gravity': 100,
          'count': 4,
        },
      ],
    },
  }, appVersion: '1.0.0').pack!;
  late PackPlugin plugin;
  setUp(() {
    plugin = PackPlugin(pack, source: PluginSource.dev);
    final old = PluginRegistry.instance;
    PluginRegistry.instance = PluginRegistry([plugin]);
    addTearDown(() => PluginRegistry.instance = old);
  });
  final field = find.byType(EditableText);

  Future<AppState> draw(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    final state = AppState();
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      ComposerEffects(
        child: Center(
          key: const ValueKey('chat'),
          child: ComposerField(controller: controller, focusNode: focus, hint: 'Message', onSubmitted: () {}),
        ),
      ),
      state,
    );
    await tester.showKeyboard(field);
    return state;
  }

  testWidgets('local permission, removal and the declared particle budget are enforced', (tester) async {
    final state = await draw(tester);
    final registry = PluginRegistry.instance;
    registry.setOn(plugin, AppStore(state), true);
    await tester.pump();
    await tester.enterText(field, 'a');
    await tester.pump();
    await tester.pump();
    expect(sparks, findsNothing);
    plugin.effectsGranted = true;
    registry.setOn(plugin, AppStore(state), false);
    registry.setOn(plugin, AppStore(state), true);
    await tester.pump();
    tester.testTextInput.enterText('ab');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 12));
    expect(sparks, paintsExactlyCountTimes(#drawRRect, 4));
    registry.uninstall(plugin.id);
    await tester.pump();
    expect(sparks, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
