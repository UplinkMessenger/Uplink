import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/shown_store.dart';
import 'package:ghost_messaging/plugins/translate.dart';
import 'package:ghost_messaging/ui/common/common.dart' show showChoices;
import 'package:ghost_messaging/ui/chat/translated_card.dart';

import 'translate_test.dart' show FakeHost;
import '../support/list_harness.dart';

/// A network message can expose Translate actions, but it does not own an
/// SMS conversation. Check the host boundary even if a plugin asks for one.
class _NetworkTranslation extends TranslatePlugin {
  bool opened = false;
  @override
  List<SlotFill> get slots => [
    Slots.messageMenu.fill(
      (place, prefs) => [
        PluginAction(
          label: 'Test network context',
          icon: Lucide.copy,
          run: (host) async {
            host.open(place.facts.thread);
            host.write('local text');
            host.move(place.facts.thread, 'archive');
            host.present((_) {
              opened = true;
              return const Text('Unexpected page');
            });
            await host.markRead(place.facts.thread);
            await host.deleteThread(place.facts.thread);
            await host.reload();
            host.say('Stayed on the current network');
          },
        ),
      ],
    ),
  ];
}

void main() {
  const original = 'Hola, ¿cómo estás? ¿Vienes a la fiesta esta noche?';
  const translation = 'Hello, will you come to the party tonight?';
  final facts = MessageFacts(
    thread: 9,
    senders: const ['riley'],
    text: original,
    contact: true,
    outgoing: false,
    id: 'telegram:planning:9',
    network: 'telegram',
  );
  late ListPhone phone;
  late AppState app;
  setUp(() {
    final registry = PluginRegistry.instance;
    final textHost = PluginRegistry.textHost;
    final shown = ShownStore.instance;
    addTearDown(() {
      PluginRegistry.instance = registry;
      PluginRegistry.textHost = textHost;
      ShownStore.instance = shown;
      TranslatePlugin.asked.clear();
    });
    app = AppState();
    phone = ListPhone([ListPhone.conversation(9, '+15550100010', 'Unrelated', unread: true)])..install();
    ShownStore.instance = ShownStore();
    PluginRegistry.textHost = FakeHost({original: const DeviceTranslation('done', text: translation, from: 'es')});
  });
  Future<void> open(WidgetTester t, {TranslatePlugin plugin = const TranslatePlugin()}) async {
    final registry = PluginRegistry.instance = PluginRegistry([plugin]);
    registry.setOn(plugin, AppStore(app), true);
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: ShownWords(
          facts: facts,
          builder: (context, view) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(view?.bubble ?? original),
              if (view != null) TranslationMark(view: view, ink: const Color(0xff111111)),
              GestureDetector(
                onTap: () => showChoices(context, choices: translateChoices(context, facts)),
                child: const Text('Message menu'),
              ),
            ],
          ),
        ),
      ),
      app,
      size: const Size(700, 900),
    );
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.tap(find.text(label).last);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('A translation context menu copies the original and toggles without changing the source words', (
    t,
  ) async {
    await open(t);
    expect(find.text(translation), findsOneWidget);
    await t.tap(find.byType(TranslationMark), buttons: kSecondaryButton);
    await settle(t);
    await tap(t, 'Copy original');
    expect(phone.copied, [original]);
    await tap(t, 'Message menu');
    await tap(t, 'Show untranslated');
    expect(find.text(original), findsOneWidget);
    await tap(t, 'Message menu');
    await tap(t, 'Copy translation');
    expect(phone.copied, [original, translation]);
    expect(find.textContaining('Copied'), findsWidgets);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, 'Message menu');
    await tap(t, 'Show translated');
    expect(find.text(translation), findsOneWidget);
    expect(facts.text, original);
    await close(t);
  });
  testWidgets('The keyboard can copy a translation from its inline action menu', (t) async {
    await open(t);
    final icon = find.descendant(of: find.byType(TranslationMark), matching: find.byType(AppIcon));
    Focus.of(t.element(icon)).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(t);
    await tap(t, 'Copy translation');
    expect(phone.copied, [translation]);
    expect(facts.text, original);
    await close(t);
  });

  testWidgets('Network translation actions cannot write, open, file or alter a phone thread', (t) async {
    final plugin = _NetworkTranslation();
    await open(t, plugin: plugin);
    await tap(t, 'Message menu');
    await tap(t, 'Test network context');
    expect(find.text('Stayed on the current network'), findsOneWidget);
    expect(plugin.opened, isFalse);
    expect(phone.asked, isEmpty);
    expect(phone.lots, isEmpty);
    expect(phone.threads, isEmpty);
    expect(phone.conversations.single['unread'], isTrue);
    expect(phone.conversations.single['archived'], isFalse);
    expect(find.text(translation), findsOneWidget);
    await close(t);
  });
}
