import 'dart:io';
import 'dart:typed_data';

import 'package:ghost_messaging/mcp_images/provider.dart';
import 'package:ghost_messaging/mcp_images/mcp.dart' show McpImageProblem;
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/market/review_item.dart' show lookClosely;
import 'package:ghost_messaging/ui/market/submit_screen.dart' show packSummary;
import 'package:ghost_messaging/ui/market/try_pack.dart' show trialLines, TryPackSection;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/mcp_images/session.dart';
import 'package:ghost_messaging/ui/common.dart' show showPanel;
import 'package:ghost_messaging/ui/mcp_image_panel.dart';
import 'package:http/testing.dart' show MockClient;

import 'support/list_harness.dart';
import 'support/mcp_images.dart';
import 'support/space_call_harness.dart';

class _Session extends McpImageSession {
  _Session([McpImageProvider? service]) : super(service ?? fixtureProvider, 'test', () => true);

  @override
  Future<void> connect({String? token, Future<bool> Function(String)? browser}) async {
    if (token == 'invalid') throw McpImageProblem.auth;
    if (token == 'failure') throw StateError('fixture');
    signedIn = true;
  }

  @override
  Future<void> connectCodex(Future<bool> Function(String) open) async {
    signedIn = true;
  }

  bool signedIn = true;
  final calls = <(McpImageKind, String)>[];
  final fixture = MockClient.pngResponse().bodyBytes;
  @override
  Future<bool> connected() async => signedIn;
  @override
  Future<Uint8List> generate(McpImageKind kind, String prompt) async {
    calls.add((kind, prompt));
    return fixture;
  }

  @override
  Future<void> disconnect() async {
    signedIn = false;
  }
}

void main() {
  testWidgets('marketplace preview shows the destination and never offers a connection', (t) async {
    ListPhone([]).install();
    final plugin = imagePack().pack;
    expect(packSummary(plugin), contains('MCP images'));
    expect(lookClosely(plugin).join(' '), contains('https://images.example.org/mcp'));
    expect(trialLines(plugin, tryPack(plugin, text: '', from: '')), contains(contains('sticker')));
    await pumpScreen(t, await loadSheet(t), TryPackSection(plugin, keyPrefix: 'preview'), AppState());
    expect(find.text('Art Room'), findsOneWidget);
    expect(find.byKey(const ValueKey('mcp-image-token')), findsNothing);
  });

  testWidgets('the picker entry uses the active service logo and handles multiple services', (t) async {
    ListPhone([]).install();
    final app = chatWithImagePlugin();
    var taps = 0;
    final sheet = await loadSheet(t);
    Widget entry(bool reaction) => McpImageEntry(reaction: reaction, onCreate: () => taps++);
    await pumpScreen(t, sheet, entry(false), app);
    await t.tap(find.text('Create with Art Room'));
    expect(taps, 1);
    final second = imagePack(id: 'studio', name: 'Studio', domain: 'example.com');
    PluginRegistry.instance = PluginRegistry([imagePack(), second]);
    app.set(PluginRegistry.switchKey(second), 'on');
    await pumpScreen(t, sheet, entry(true), app);
    expect(find.text('Create a reaction image'), findsOneWidget);
    expect(createImageChoice(t.element(find.byType(McpImageEntry)), () {}).label, 'Create image');
    await pumpScreen(t, sheet, entry(false), app);
    expect(find.text('Create image'), findsOneWidget);
    await pumpScreen(t, sheet, entry(false), AppState());
    expect(find.text('Create image'), findsNothing);
  });

  for (final desktop in [true, false]) {
    testWidgets('${desktop ? "desktop" : "phone"} preview requires an explicit Add to draft', (t) async {
      // The selector's width depends on the real text metrics.
      final harness = await SpaceHarness.load(t);
      ListPhone([]).install();
      final app = chatWithImagePlugin();
      const file = String.fromEnvironment('TEST_MCP_PACKAGE');
      final session = _Session(
        file.isEmpty
            ? null
            : McpImageProvider(parsePack(File(file).readAsBytesSync(), appVersion: '0.15.19', submission: true).pack!),
      );
      addTearDown(session.close);
      McpImageMedia? result;
      final opener = Builder(
        builder: (context) => Center(
          child: GestureDetector(
            onTap: () async {
              expect(mcpImagesEnabled(context), isTrue);
              result = await showPanel<McpImageMedia>(
                context,
                (_) => RepaintBoundary(child: McpImagePanel(session: session)),
                popover: true,
                localOnTouch: true,
                slideMs: 0,
              );
            },
            child: const Text('Launch'),
          ),
        ),
      );
      await pumpScreen(
        t,
        harness.sheet,
        opener,
        app,
        size: desktop ? const Size(1150, 740) : const Size(320, 640),
        platform: desktop ? 'desktop' : 'mobile',
        theme: 'dark',
      );
      if (autoUpdateGoldenFiles) {
        final context = t.element(find.text('Launch'));
        await t.runAsync(() => precacheImage(MemoryImage(session.provider.cover!), context));
      }
      await t.tap(find.text('Launch'));
      await settle(t);
      final prompt = find.byKey(const ValueKey('mcp-image-prompt'));
      final composer = find.byKey(const ValueKey('mcp-image-composer'));
      expect(find.descendant(of: composer, matching: prompt), findsOneWidget);
      final row = [for (final kind in McpImageKind.values) find.byKey(ValueKey('mcp-image-${kind.name}'))];
      for (final option in row) {
        expect(find.descendant(of: composer, matching: option), findsOneWidget);
        expect(t.getTopLeft(option).dy, greaterThan(t.getBottomLeft(prompt).dy));
        expect(t.getTopLeft(option).dy, equals(t.getTopLeft(row.first).dy));
        if (!desktop) expect(t.getSize(option).height, greaterThanOrEqualTo(44));
      }
      expect(t.getTopLeft(find.byKey(const ValueKey('mcp-image-generate'))).dy, greaterThan(t.getBottomLeft(composer).dy));
      final cover = find.byKey(const ValueKey('mcp-image-cover'));
      await t.tap(find.byKey(const ValueKey('mcp-image-generate')));
      await settle(t);
      expect(session.calls, isEmpty);
      expect(cover, findsOneWidget);
      expect(find.byKey(ValueKey('mcp-image-logo-${session.provider.name}')), findsOneWidget);
      expect(t.widget<EditableText>(find.descendant(of: prompt, matching: find.byType(EditableText))).maxLines, 5);
      if (autoUpdateGoldenFiles) {
        await t.enterText(
          find.descendant(of: prompt, matching: find.byType(EditableText)),
          'An artist painting the rings of a planet above a sea of clouds',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await settle(t);
        await expectLater(
          find.byType(McpImagePanel),
          matchesGoldenFile('../build/mcp-tests/create-${desktop ? "desktop" : "phone"}.png'),
        );
      }
      await t.enterText(find.descendant(of: prompt, matching: find.byType(EditableText)), 'an excited cat');
      await t.tap(find.byKey(const ValueKey('mcp-image-reaction')));
      await settle(t);
      expect(find.text('an excited cat'), findsOneWidget);
      final generate = find.byKey(const ValueKey('mcp-image-generate'));
      expect(find.text('Generate reaction'), findsOneWidget);
      if (!desktop) expect(t.getSize(generate).height, greaterThanOrEqualTo(44));
      expect(t.getCenter(find.text('Uses ${session.provider.title} credits')).dy, closeTo(t.getCenter(generate).dy, 1));
      await t.tap(find.byKey(const ValueKey('mcp-image-generate')));
      await settle(t);
      expect(session.calls, [(McpImageKind.reaction, 'an excited cat')]);
      expect(result, isNull);
      expect(cover, findsNothing);
      expect(find.byKey(const ValueKey('mcp-image-add')), findsOneWidget);
      await t.tap(find.text('Edit prompt'));
      await settle(t);
      expect(find.text('an excited cat'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('mcp-image-sticker')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('mcp-image-generate')));
      await settle(t);
      expect(result, isNull);
      await t.tap(find.byKey(const ValueKey('mcp-image-add')));
      await settle(t);
      expect(result?.bytes, session.fixture);
      expect(result?.kind, McpImageKind.sticker);
      expect(session.calls.length, 2);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('disabled by default and disconnect returns to a protected token field', (t) async {
    ListPhone([]).install();
    final session = _Session();
    addTearDown(session.close);
    await pumpScreen(
      t,
      await loadSheet(t),
      McpImagePanel(session: session, settings: true),
      AppState(),
      size: const Size(320, 500),
    );
    expect(mcpImagesEnabled(t.element(find.byType(McpImagePanel))), isFalse);
    await t.tap(find.text('Disconnect'));
    await settle(t);
    expect(session.signedIn, isFalse);
    final input = find.descendant(of: find.byKey(const ValueKey('mcp-image-token')), matching: find.byType(EditableText));
    expect(t.widget<EditableText>(input).obscureText, isTrue);
    for (final text in ['invalid', 'failure', 'accepted']) {
      await t.enterText(input, text);
      await settle(t);
      if (text == 'invalid') {
        await t.testTextInput.receiveAction(TextInputAction.done);
      } else {
        final button = find.byKey(const ValueKey('mcp-image-connect'));
        await t.ensureVisible(button);
        await t.tap(button);
      }
      await settle(t);
      expect(session.signedIn, text == 'accepted');
    }
    expect(session.calls, isEmpty);
    expect(t.takeException(), isNull);
  });
}
