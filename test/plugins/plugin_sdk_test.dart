// What a plugin package may ask of the app (lib/plugins/pack/pack.dart): the SDK version it names, what its previews
// can reach, and that a tool loses its access once it is switched off, replaced or removed.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/market/market_models.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/pack/portable_ui.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:uplink_plugin_kit/sdk.dart' show starterMusic, starterTool;
import 'package:uplink_plugin_sdk/uplink_plugin_sdk.dart';

import '../support/list_harness.dart';

class _Host extends Fake implements PluginHost {
  WidgetBuilder? page;
  final copied = <String>[];
  @override
  void present(WidgetBuilder page) => this.page = page;
  @override
  void copy(String text, {String? say}) => copied.add(text);
}

class _FuturePlugin extends UplinkPlugin {
  const _FuturePlugin() : super(id: 'future', name: 'Future', apiVersion: 2);
  @override
  String get description => 'Needs a newer host';
}

PluginPack _timer() => parsePackJson(starterTool('roundtable'), appVersion: '0.10.1').pack!;

void main() {
  test('every shipped entry uses the current SDK and future SDK versions fail closed', () {
    expect(shippedPlugins, hasLength(39));
    expect(shippedPlugins.every((p) => p.apiVersion == UplinkPlugin.currentApi), isTrue);
    expect(() => PluginRegistry(const [_FuturePlugin()]), throwsArgumentError);
    expect(PluginRegistry([]).install(const _FuturePlugin()), 'unsupported_sdk');
  });

  test('relay format negotiation round-trips and works with legacy relays', () {
    final old = MarketInfo.fromJson({'format': packFormat});
    expect(old.supports(packFormat), isTrue);
    expect(old.supports(sdkFormat), isFalse);
    final info = MarketInfo.fromJson({
      'format': packFormat,
      'formats': [packFormat, formFormat, sdkFormat],
    });
    expect(MarketInfo.fromJson(info.toJson()).supports(sdkFormat), isTrue);
  });

  testWidgets('music review simulates a queue without a call or desktop player', (tester) async {
    ListPhone([]).install();
    final pack = parsePackJson(starterMusic('listeningroom'), appVersion: '0.14.4').pack!;
    await pumpScreen(tester, await loadSheet(tester), PortableToolPage(pack: pack), AppState());
    await tester.enterText(find.byType(EditableText), 'spotify:track:4cOdK2wGLETKBW3PvgPWqT');
    await tester.pump();
    final button = find.text('Request a song');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Queue preview only'), findsOneWidget);
    expect(find.text('1 waiting'), findsOneWidget);
  });

  testWidgets('Try it previews a button effect without access to a host', (tester) async {
    final phone = ListPhone([])..install();
    await pumpScreen(tester, await loadSheet(tester), PortableToolPage(pack: _timer()), AppState());
    await tester.enterText(find.byType(EditableText), '39');
    await tester.tap(find.text('Add person'));
    await tester.pump();
    expect(find.text('13 min'), findsOneWidget);
    await tester.tap(find.text('Copy time'));
    await tester.pump();
    expect(find.text('Clipboard preview'), findsOneWidget);
    expect(find.text('13 min'), findsNWidgets(2));
    expect(phone.copied, isEmpty);
  });

  testWidgets('a live tool gets fresh state and loses its host after disable, replace or uninstall', (tester) async {
    ListPhone([]).install();
    final sheet = await loadSheet(tester);
    final plugin = PackPlugin(_timer(), source: PluginSource.dev);
    final registry = PluginRegistry([plugin]);
    final store = MemoryStore({'plugin_xroundtable': 'on'});
    final host = _Host();
    PluginAction action() => registry
        .actions(Slots.composer, const ComposerPlace(thread: 1, senders: ['secret'], text: 'secret draft'), store)
        .single
        .action;
    final pending = action();
    await pending.run(host);
    await pumpScreen(tester, sheet, Builder(builder: host.page!), AppState());
    expect(find.textContaining('secret'), findsNothing);
    expect(find.text('2'), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '24');
    await tester.pump();
    expect(find.text('Copies to clipboard'), findsOneWidget);
    expect(find.text('12 min'), findsNWidgets(2));
    await tester.tap(find.text('Copy time'));
    await tester.pump();
    expect(host.copied, ['12 min']);
    registry.setOn(plugin, store, false);
    registry.setOn(plugin, store, true);
    await tester.tap(find.text('Copy time'));
    await tester.pump();
    expect(host.copied, ['12 min']);
    expect(find.text('This plugin is no longer active.'), findsOneWidget);
    host.page = null;
    await pending.run(host);
    expect(host.page, isNull);
    final beforeUpdate = action();
    expect(registry.replace(PackPlugin(_timer(), source: PluginSource.dev)), isNull);
    await beforeUpdate.run(host);
    expect(host.page, isNull);
    final beforeRemoval = action();
    expect(registry.uninstall(plugin.id), isTrue);
    await beforeRemoval.run(host);
    expect(host.page, isNull);
  });

  testWidgets('computed cards are attributed and the host filters private conversations and codes', (tester) async {
    final pack = parsePackJson({
      ...starterTool('echoes'),
      'name': 'Echo',
      'permissions': ['sms.read', 'ui.card'],
      'rules': {
        'messages': {
          'compute': {
            'summary': [
              ['read', 'text'],
              ['upper'],
            ],
          },
          'card': 'summary',
        },
      },
    }, appVersion: '0.10.1').pack!;
    final plugin = PackPlugin(pack, source: PluginSource.dev);
    final registry = PluginRegistry([plugin]);
    final store = MemoryStore({'plugin_xechoes': 'on'});
    MessageFacts facts({
      bool contact = false,
      bool group = false,
      bool encrypted = false,
      bool outgoing = false,
      bool waiting = false,
      String? network,
      String text = 'Our meeting',
    }) => MessageFacts(
      thread: 2,
      senders: const ['101'],
      text: text,
      contact: contact,
      group: group,
      encrypted: encrypted,
      outgoing: outgoing,
      network: network,
      codeWaiting: waiting,
    );
    final allowed = facts();
    final tags = registry.classify(allowed, store);
    expect(plugin.cardFor(allowed, tags), 'OUR MEETING');
    for (final denied in [
      facts(contact: true),
      facts(group: true),
      facts(encrypted: true),
      facts(outgoing: true),
      facts(waiting: true),
      facts(network: 'matrix'),
      facts(text: 'Your verification code is 123456'),
    ]) {
      expect(registry.classify(denied, store).detail(tagNameOf(pack.id, 'summary')), isNull);
      expect(plugin.cardFor(denied, tags), isNull);
    }
    ListPhone([]).install();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Builder(builder: (context) => registry.widgets(Slots.underMessage, context, MessagePlace(allowed, tags), store).single),
      AppState(),
    );
    expect(find.text('Echo'), findsOneWidget);
    expect(find.text('OUR MEETING'), findsOneWidget);
  });
}
