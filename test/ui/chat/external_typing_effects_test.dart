// Typing effects that come from an installed plugin (lib/ui/chat/composer_effects.dart): sparks at the caret and a shake.
// Only typing sets them off, not a paste, a deletion or a restored draft, and reduced motion turns them off.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/ui/market/try_pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/chat/composer_effects.dart';

import '../../support/plugin_modules.dart';
import '../../support/list_harness.dart';

void main() {
  final sparks = find.byKey(const ValueKey('typing-sparks'));
  final field = find.byType(EditableText);
  final json = effectModule();
  final bytes = canonicalBytes(json);
  final parsed = parsePack(bytes, appVersion: '1.0.0');
  late PackPlugin plugin;
  setUp(() {
    expect(parsed.ok, isTrue, reason: parsed.issues.toString());
    plugin = PackPlugin(parsed.pack!, source: PluginSource.dev)..effectsGranted = true;
    final original = PluginRegistry.instance;
    PluginRegistry.instance = PluginRegistry([plugin]);
    addTearDown(() => PluginRegistry.instance = original);
  });

  test('the installable file comes from the manifest and passes submission checks with a publisher', () {
    expect(bytes, canonicalBytes(json));
    expect(shippedPlugins.any((p) => p.id == 'sparkdemo'), isFalse);
    expect(plugin.id, 'xsparkdemo');
    final submission = parsePackJson({...json, 'developer': 'exampledev'}, appVersion: '1.0.0', submission: true);
    expect(submission.ok, isTrue, reason: submission.issues.toString());
  });

  testWidgets('the local installer loads the file, waits for consent and removes it during typing', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    final state = AppState()..set('dev_mode', 'on');
    final registry = PluginRegistry.instance = PluginRegistry([]);
    final dir = Directory.systemTemp.createTempSync('uplink-effects-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final installer = InstalledPlugins(root: dir, registry: registry, devAllowed: true);
    await installer.load(state, appVersion: '1.0.0');
    final outcome = await installer.loadDev(bytes, const DevSource('paste'));
    expect(outcome.needsConsent, isTrue);
    final loaded = outcome.plugin! as PackPlugin;
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await pumpScreen(tester, await loadSheet(tester), ComposerEffects(child: Center(
      child: ComposerField(controller: controller, focusNode: focus, hint: 'Message', onSubmitted: () {}),
    )), state);
    await tester.showKeyboard(field);
    await tester.enterText(field, 'a');
    await tester.pump();
    expect(sparks, findsNothing);
    final agreed = await installer.agreeDev(loaded.pack.id, expected: loaded.pack);
    expect(agreed.ok, isTrue);
    await tester.pump();
    tester.testTextInput.enterText('ab');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 12));
    expect(sparks, paintsExactlyCountTimes(#drawRRect, 9));
    await installer.removeDev(loaded.pack.id);
    await tester.pump();
    expect(sparks, findsNothing);
    expect(controller.text, 'ab');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the review sample works in isolation before installation', (tester) async {
    final state = AppState();
    await pumpScreen(tester, await loadSheet(tester), Center(child: TryPackSection(plugin.pack, keyPrefix: 'review')), state);
    await tester.showKeyboard(field);
    tester.testTextInput.enterText('a');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 12));
    expect(sparks, paintsExactlyCountTimes(#drawRRect, 9));
    expect(PluginRegistry.instance.isOn(plugin, AppStore(state)), isFalse);
    await tester.pumpWidget(const SizedBox());
  });
  final page = find.byKey(const ValueKey('chat'));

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

  testWidgets('only an enabled plugin shakes the page, then settles without losing the draft', (tester) async {
    final state = await draw(tester);
    final origin = tester.getTopLeft(page);
    await tester.enterText(field, 'a');
    await tester.pump();
    expect(tester.getTopLeft(page), origin);

    PluginRegistry.instance.setOn(plugin, AppStore(state), true);
    await tester.pump();
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    tester.testTextInput.enterText('ab');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 8));
    final offset = tester.getTopLeft(page) - origin;
    expect(offset.dx.abs(), inExclusiveRange(0, 3.1));
    expect(offset.dy.abs(), inExclusiveRange(0, 2.1));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getTopLeft(page), origin);
    expect(tester.widget<EditableText>(field).controller.text, 'ab');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sparks can run alone, stay bounded during bursts and expire', (tester) async {
    final state = await draw(tester);
    final origin = tester.getTopLeft(page);
    final store = AppStore(state);
    PluginRegistry.instance.setOn(plugin, store, true);
    PluginRegistry.instance.prefsOf(plugin, store).setFlag('shake', false);
    await tester.pump();
    for (var n = 1; n <= 20; n++) {
      tester.testTextInput.enterText('a' * n);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 8));
      expect(tester.getTopLeft(page), origin);
      if (n == 1) expect(sparks, paintsExactlyCountTimes(#drawRRect, 9));
    }
    expect(sparks, paintsExactlyCountTimes(#drawRRect, 144));
    await tester.pump(const Duration(milliseconds: 530));
    expect(sparks, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sparks originate at the new caret when inserting mid-line during recoil', (tester) async {
    final state = await draw(tester);
    PluginRegistry.instance.setOn(plugin, AppStore(state), true);
    await tester.pump();
    final editor = tester.state<EditableTextState>(field);
    editor.widget.controller.value = const TextEditingValue(text: 'First\nend', selection: TextSelection.collapsed(offset: 6));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'First\nXend', selection: TextSelection.collapsed(offset: 7)),
    );
    await tester.pump();
    await tester.pump();
    final render = editor.renderEditable;
    final caret = render.getLocalRectForCaret(const TextPosition(offset: 7));
    final center = render.localToGlobal(caret.center) - tester.getTopLeft(sparks);
    expect(
      sparks,
      paints
        ..rrect(rrect: RRect.fromRectAndRadius(Rect.fromCenter(center: center, width: 3, height: 3), const Radius.circular(.6))),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a restored draft, paste and deletions do not fire, an IME commit fires once', (tester) async {
    final state = await draw(tester);
    final origin = tester.getTopLeft(page);
    PluginRegistry.instance.setOn(plugin, AppStore(state), true);
    await tester.pump();
    final editor = tester.state<EditableTextState>(field);
    editor.widget.controller.value = const TextEditingValue(text: 'abc', selection: TextSelection.collapsed(offset: 3));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': 'x'};
      return null;
    });
    Actions.invoke(editor.widget.focusNode.context!, const PasteTextIntent(SelectionChangedCause.keyboard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(editor.widget.controller.text, 'abcx');
    expect(sparks, findsNothing);
    expect(tester.getTopLeft(page), origin);
    tester.testTextInput.enterText('abc');
    await tester.pump();
    tester.testTextInput.enterText('abc pasted text');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(sparks, findsNothing);

    const composing = TextEditingValue(
      text: '文',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange(start: 0, end: 1),
    );
    tester.testTextInput.updateEditingValue(composing);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(sparks, findsNothing);
    tester.testTextInput.updateEditingValue(composing.copyWith(composing: TextRange.empty));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(sparks, paintsExactlyCountTimes(#drawRRect, 9));
    editor.widget.focusNode.unfocus();
    await tester.pump();
    await tester.pump();
    expect(sparks, findsNothing);
    expect(tester.getTopLeft(page), origin);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a single emoji uses the chosen intensity and accent, reduced motion clears everything', (tester) async {
    final state = await draw(tester);
    final origin = tester.getTopLeft(page);
    final store = AppStore(state);
    PluginRegistry.instance.setOn(plugin, store, true);
    PluginRegistry.instance.prefsOf(plugin, store)
      ..set('intensity', 'extreme')
      ..set('palette', 'accent');
    await tester.pump();
    final accent = tester.element(page).tokens.color('app-accent');
    tester.testTextInput.enterText('👨‍👩‍👧');
    await tester.pump();
    await tester.pump();
    expect(sparks, paintsExactlyCountTimes(#drawRRect, 18));
    expect(sparks, paints..rrect(color: accent));
    expect((tester.getTopLeft(page) - origin).dx.abs(), 6);

    state.set('interface_motion', 'off');
    await tester.pump();
    expect(tester.getTopLeft(page), origin);
    expect(sparks, findsNothing);
    tester.testTextInput.enterText('👨‍👩‍👧a');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(sparks, findsNothing);
    expect(tester.getTopLeft(page), origin);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shake alone accepts a new keystroke on the settling frame and stops when disabled', (tester) async {
    final state = await draw(tester);
    final origin = tester.getTopLeft(page);
    final store = AppStore(state);
    PluginRegistry.instance.setOn(plugin, store, true);
    PluginRegistry.instance.prefsOf(plugin, store)
      ..setFlag('sparks', false)
      ..set('intensity', 'subtle');
    await tester.pump();
    for (final text in ['a', 'ab']) {
      tester.testTextInput.enterText(text);
      await tester.pump(const Duration(milliseconds: 90));
      await tester.pump();
      expect((tester.getTopLeft(page) - origin).dx.abs(), 1.5);
      expect(sparks, findsNothing);
    }
    PluginRegistry.instance.setOn(plugin, store, false);
    await tester.pump();
    expect(tester.getTopLeft(page), origin);
    expect(tester.widget<EditableText>(field).controller.text, 'ab');
    await tester.pumpWidget(const SizedBox());
  });
}
