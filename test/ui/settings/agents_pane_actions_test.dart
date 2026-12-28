// The Agents page of the settings (lib/ui/settings/agents_pane.dart): making an agent, copying how to connect it, revoking it
// and removing it. No port is opened: every attempt to serve the local API is refused here.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/agents/agents.dart';
import 'package:ghost_messaging/api/api.dart';
import 'package:ghost_messaging/api/methods.dart' show agentApiMethods;
import 'package:ghost_messaging/api/server.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show PaneSection, SettingRow;
import 'package:uplink_crypto/crypto.dart';
import 'package:uplink_crypto/stores.dart' show MemoryFsStore;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/settings/agents_pane.dart';
import 'package:ghost_messaging/ui/settings/api_pane.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart' show settingsSectionsOn;
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;
import 'package:glacier/glacier.dart' show GlacierSwitch;

import '../../support/list_harness.dart' show loadSheet, pumpScreen, settle;

class _PendingSave extends MemoryFsStore {
  final writing = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<void> write(String name, String value) async {
    if (!writing.isCompleted) writing.complete();
    await resume.future;
    await super.write(name, value);
  }
}

/// Exercise the gateway's unavailable-port UI without opening a socket.
final class _Offline extends IOOverrides {
  final attempts = <(Object?, int)>[];

  @override
  Future<ServerSocket> serverSocketBind(Object? address, int port, {int backlog = 0, bool v6Only = false, bool shared = false}) async {
    attempts.add((address, port));
    throw const SocketException('Port unavailable in this fixture');
  }
}

Finder _row(String key) => find.byKey(ValueKey(key));

Finder _label(String text) => find.byWidgetPredicate((w) => w is SettingRow && w.label == text);

Future<void> _tap(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 140, scrollable: find.byType(Scrollable).first, maxScrolls: 15);
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump();
  await tester.tap(target);
  await settle(tester);
}

Future<void> _pick(WidgetTester tester, String key, String choice) async {
  await _tap(tester, _row(key));
  await _tap(tester, find.text(choice).last);
  expect(find.descendant(of: _row(key), matching: find.text(choice)), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Api.instance.registerAll(agentApiMethods()));

  late AppState app;
  late AgentsManager manager;
  late Circles circles;
  late Circle engineering;
  late _Offline offline;
  late List<String> copies;

  setUp(() {
    final previous = AgentsManager.instance;
    final oldCircles = Circles.instance.all;
    final oldFiles = IOOverrides.current;
    final calls = Api.instance.calls;
    final server = ApiServer.instance;
    final oldCalls = calls.value;
    final addresses = server.addresses.value;
    final problem = server.problem.value;
    addTearDown(() {
      IOOverrides.global = oldFiles;
      AgentsManager.instance = previous;
      Circles.instance.all = oldCircles;
      calls.value = oldCalls;
      server.addresses.value = addresses;
      server.problem.value = problem;
    });
    offline = _Offline();
    IOOverrides.global = offline;
    expect(IOOverrides.current, same(offline));

    final owner = NetKeys.generate();
    final ownerId = NetCrypto.hex(owner.public);
    final spaces = [
      CircleSpace.make('People', kind: SpaceKind.text, order: 0, extra: {'agm': SpaceAgentMode.human.wire}),
      CircleSpace.make('Project', kind: SpaceKind.text, order: 1),
      CircleSpace.make('Builds', kind: SpaceKind.text, order: 2, extra: {'agm': SpaceAgentMode.agents.wire}),
    ];
    final manifest = CircleManifest(owner: ownerId, name: 'Engineering', version: 1, spaces: spaces);
    engineering = Circle(seed: 'ab' * 32, owner: ownerId, manifest: manifest, mine: true);
    circles = Circles.forTest(signer: KeysSigner(owner))..all = [engineering];
    Circles.instance.all = circles.all;
    manager = AgentsManager.forTest(circles: circles, roomLookup: (_) => null);
    AgentsManager.instance = manager;
    copies = [];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copies.add(call.arguments['text'] as String);
      return null;
    });
    app = AppState()..set('api_port', '9364');
  });

  Future<void> open(WidgetTester tester, String id, {Size size = const Size(480, 1420)}) async {
    final model = SettingsModel(app);
    addTearDown(model.dispose);
    final section = settingsSectionsOn(SettingsWhere.phone).singleWhere((s) => s.id == id);
    expect(settingsHere(section, model), isTrue);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      SectionPage(section: section, model: model),
      app,
      size: size,
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('Devices opens Agents without developer mode and reports only the local gateway address', (tester) async {
    for (final device in [SettingsWhere.phone, SettingsWhere.computer]) {
      final sections = settingsSectionsOn(device);
      expect(settingsOwner(sections, 'agents'), 'devices');
    }
    expect(app.flag('dev_mode', fallback: false), isFalse);
    await open(tester, 'devices');
    expect(find.descendant(of: _row('settings-part-agents'), matching: find.text('No agents')), findsOneWidget);
    await _tap(tester, _row('settings-part-agents'));
    final gateway = _row('agents-gateway-toggle');
    final toggle = find.descendant(of: gateway, matching: find.byType(GlacierSwitch));
    expect(find.descendant(of: gateway, matching: find.text('Off')), findsOneWidget);
    expect(_row('agents-create-row'), findsOneWidget);
    await _tap(tester, toggle);
    expect(offline.attempts, [(InternetAddress.loopbackIPv4, 9364)]);
    expect(agentsSummary(app), 'Gateway on · No agents');
    expect(find.textContaining("Couldn't serve the API on port 9364"), findsOneWidget);
    final server = ApiServer.instance;
    server.problem.value = null;
    server.addresses.value = ['127.0.0.1:9364', '192.0.2.7:9364'];
    await tester.pump();
    expect(find.text('Listening at 127.0.0.1:9364'), findsOneWidget);
    expect(find.textContaining('192.0.2.7'), findsNothing);
    await _tap(tester, toggle);
    expect(ApiServer.agentsOn(app), isFalse);
    expect(server.addresses.value, isNull);
    expect(find.descendant(of: gateway, matching: find.text('Off')), findsOneWidget);
    expect(offline.attempts, hasLength(1));
    await close(tester);
  });

  testWidgets('leaving the creation page during a pending save does not start the gateway or open another page', (tester) async {
    final store = _PendingSave();
    final pending = AgentsManager.forTest(secrets: store, circles: circles, roomLookup: (_) => null);
    AgentsManager.instance = pending;
    await open(tester, 'agents');
    await _tap(tester, _row('agents-create-row'));
    await tester.enterText(find.byType(EditableText), 'Draft');
    await _tap(tester, _row('new-agent-submit'));
    expect(store.writing.isCompleted, isTrue);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(NewAgentScreen), findsNothing);
    store.resume.complete();
    await settle(tester);
    expect(pending.active.single.name, 'Draft');
    expect(ApiServer.agentsOn(app), isFalse);
    expect(offline.attempts, isEmpty);
    expect(find.byType(AgentDetailScreen), findsNothing);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('creating a scoped agent from Settings opens its details and copies only the selected connection data', (tester) async {
    await open(tester, 'agents');
    await _tap(tester, _row('agents-create-row'));
    expect(find.byType(NewAgentScreen), findsOneWidget);
    await tester.enterText(find.byType(EditableText), '   ');
    await _tap(tester, _row('new-agent-submit'));
    final validation = find.text('Enter a name for this agent.');
    expect(validation, findsOneWidget);
    // Dismiss the validation toast before opening the bottom-sheet choices.
    await tester.tap(validation);
    await settle(tester);
    expect(validation, findsNothing);
    expect(manager.all, isEmpty);
    expect(offline.attempts, isEmpty);
    await tester.enterText(find.byType(EditableText), '  Release Helper  ');
    await _pick(tester, 'new-agent-kind', 'codex');
    await _pick(tester, 'new-agent-hue', 'amber');
    await _pick(tester, 'new-agent-circle', 'Engineering');
    await _pick(tester, 'new-agent-circle', 'All circles');
    await _pick(tester, 'new-agent-circle', 'Engineering');
    for (final label in ['24 hours', '30 days', 'Never (until revoked)', '7 days']) {
      await _pick(tester, 'new-agent-ttl', label);
    }
    await _tap(tester, _row('new-agent-submit'));
    final record = manager.active.single;
    final grant = record.delegation;
    expect(record.name, 'Release Helper');
    expect(record.kind, 'codex');
    expect(record.hue, 'amber');
    expect(grant.allCircles, isFalse);
    expect(grant.circles, [AgentDelegation.circleHandle(engineering.seed)]);
    expect(grant.expiresAt! - grant.issuedAt, const Duration(days: 7).inMilliseconds);
    expect(offline.attempts, [(InternetAddress.loopbackIPv4, 9364)]);
    expect(agentsSummary(app), '1 active · Gateway on');
    expect(find.byType(AgentDetailScreen), findsOneWidget);
    expect(_label('# Project'), findsOneWidget);
    expect(_label('# Builds'), findsOneWidget);
    expect(_label('# People'), findsNothing);
    expect(find.textContaining(record.token), findsNothing);

    await _tap(tester, _row('agent-copy-token'));
    expect(copies.single, record.token);
    await _tap(tester, _row('agent-copy-mcp'));
    expect(jsonDecode(copies.last), {
      'mcpServers': {
        'uplink-release-helper': {
          'command': 'node',
          'args': ['tool/uplink-agent-mcp.mjs'],
          'env': {'UPLINK_AGENT_URL': 'http://127.0.0.1:9364', 'UPLINK_AGENT_TOKEN': record.token},
        },
      },
    });
    await _tap(tester, _row('agent-copy-curl'));
    expect(copies, hasLength(3));
    expect(copies.last, contains('Bearer ${record.token}'));
    expect(copies.last, endsWith('http://127.0.0.1:9364/api/agent.spaces.list'));
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(NewAgentScreen), findsNothing);
    expect(find.descendant(of: _row('agent-row-${record.id}'), matching: find.textContaining('1 circle · Expires')), findsOneWidget);
    await close(tester);
  });

  testWidgets('the agent form stays open with its draft when the identity is unavailable', (tester) async {
    AgentsManager.instance = AgentsManager.forTest(circles: Circles.forTest());
    await open(tester, 'agents');
    await _tap(tester, _row('agents-create-row'));
    await tester.enterText(find.byType(EditableText), 'Draft');
    await _tap(tester, _row('new-agent-submit'));
    expect(find.textContaining('No Uplink identity is available'), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'Draft');
    expect(tester.widget<SettingRow>(_row('new-agent-submit')).onPress, isNotNull);
    expect(ApiServer.agentsOn(app), isFalse);
    expect(offline.attempts, isEmpty);
    await close(tester);
  });

  testWidgets('short phone drawers scroll to the last badge color, circle and expiry option', (tester) async {
    final owner = engineering.owner;
    Circles.instance.all = [
      for (var i = 1; i <= 18; i++)
        Circle(
          seed: i.toRadixString(16).padLeft(64, '0'),
          owner: owner,
          manifest: CircleManifest(owner: owner, name: 'Workshop $i'),
        ),
    ];
    await pumpScreen(tester, await loadSheet(tester), NewAgentScreen(app: app), app, size: const Size(420, 310));
    await _pick(tester, 'new-agent-hue', 'slate');
    await _pick(tester, 'new-agent-circle', 'Workshop 18');
    await _pick(tester, 'new-agent-ttl', '30 days');
    expect(tester.takeException(), isNull);
    expect(manager.all, isEmpty);
    expect(offline.attempts, isEmpty);
    await close(tester);
  });

  testWidgets('a cancelled revocation changes nothing, then revoking disables every copy action before removal', (tester) async {
    final record = await manager.create(name: 'Build Monitor');
    await open(tester, 'agents');
    expect(agentsSummary(app), '1 active');
    expect(find.text('All circles (mixed & agents-only)'), findsOneWidget);
    await _tap(tester, _row('agent-row-${record.id}'));
    await _tap(tester, _row('agent-revoke'));
    expect(find.text('Revoke Build Monitor?'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(manager.active.single.id, record.id);
    await _tap(tester, _row('agent-revoke'));
    await _tap(tester, find.text('Revoke agent'));
    expect(manager.active, isEmpty);
    expect(manager.all.single.revoked, isTrue);
    expect(manager.all.single.token, isEmpty);
    expect(_row('agent-revoke'), findsNothing);
    expect(_label('No accessible spaces yet'), findsOneWidget);
    for (final action in ['token', 'mcp', 'curl']) {
      expect(tester.widget<SettingRow>(_row('agent-copy-$action')).onPress, isNull);
    }
    expect(copies, isEmpty);
    await _tap(tester, _row('agent-remove'));
    expect(find.byType(AgentDetailScreen), findsNothing);
    expect(_row('agents-create-row'), findsOneWidget);
    expect(manager.all, isEmpty);
    await close(tester);
  });

  test('the expiration label reflects a custom delegation lifetime between presets', () async {
    final record = await manager.create(name: 'Short build', ttl: const Duration(days: 3));
    final grant = record.delegation;
    final lifetime = Duration(milliseconds: grant.expiresAt! - grant.issuedAt);
    expect(lifetime, const Duration(days: 3));
    expect(agentExpiryWords(lifetime), '3 days');
  });

  testWidgets('revoked and expired records can be removed separately without losing scoped agents', (tester) async {
    final past = DateTime.now().subtract(const Duration(days: 2));
    manager.now = () => past;
    final expired = await manager.create(name: 'Preview', ttl: const Duration(hours: 24));
    manager.now = DateTime.now;
    final revoked = await manager.create(name: 'Old CI');
    await manager.revoke(revoked.id);
    final seeds = engineering.spaces.map((space) => space.seed).toList();
    final one = await manager.create(name: 'One room', spacesScope: [seeds.last]);
    final rooms = await manager.create(name: 'Two rooms', spacesScope: seeds.skip(1).toList());
    final groups = await manager.create(name: 'Two groups', circlesScope: [engineering.seed, 'cd' * 32]);
    await open(tester, 'agents');
    expect(agentsSummary(app), '3 active');
    for (final (record, text) in [(one, '1 space'), (rooms, '2 spaces'), (groups, '2 circles')]) {
      expect(find.descendant(of: _row('agent-row-${record.id}'), matching: find.text(text)), findsOneWidget);
    }
    for (final (record, text) in [(expired, 'Expired'), (revoked, 'Revoked')]) {
      final row = _row('agent-revoked-${record.id}');
      expect(find.descendant(of: row, matching: find.text(text)), findsOneWidget);
      await _tap(tester, row);
      await _tap(tester, find.text('Remove from list'));
      expect(row, findsNothing);
      expect(manager.byId(record.id), isNull);
    }
    expect(manager.all, hasLength(3));
    expect(manager.active, hasLength(3));
    await close(tester);
  });

  testWidgets('a removed agent leaves no copy actions on a detail screen that is still open', (tester) async {
    final record = await manager.create(name: 'Migration');
    await manager.revoke(record.id);
    await pumpScreen(
      tester,
      await loadSheet(tester),
      AgentDetailScreen(agentId: record.id, app: app),
      app,
      size: const Size(480, 1250),
    );
    expect(_row('agent-remove'), findsOneWidget);
    await manager.removeRecord(record.id);
    await settle(tester);
    expect(find.text('Agent not found.'), findsOneWidget);
    expect(_row('agent-copy-token'), findsNothing);
    expect(_row('agent-remove'), findsNothing);
    await close(tester);
  });

  testWidgets('Developer links to the three agent API groups and previews local metadata without revealing the token', (tester) async {
    final record = await manager.create(name: 'Release Preview');
    app.setFlag('dev_mode', true);
    await open(tester, 'developer');
    await _tap(tester, _row('settings-part-api'));
    for (final (title, method) in [
      ('Delegated agent gateway', 'agent.me'),
      ('Agent management', 'agents.list'),
      ('Circles & spaces', 'circles.list'),
    ]) {
      final section = find.byWidgetPredicate((w) => w is PaneSection && w.title == title);
      expect(find.descendant(of: section, matching: _label(method)), findsOneWidget);
    }
    await _tap(tester, _label('agents.list'));
    expect(find.byType(ApiMethodPage), findsOneWidget);
    await _tap(tester, find.text('Run agents.list'));
    expect(find.text('Answer'), findsOneWidget);
    await _tap(tester, find.text('Copy the answer'));
    final metadata = (jsonDecode(copies.single) as List).single as Map;
    expect(metadata['id'], record.id);
    expect(metadata['name'], 'Release Preview');
    expect(metadata.containsKey('token'), isFalse);
    expect(copies.single, isNot(contains(record.token)));
    expect(offline.attempts, isEmpty);
    expect(Api.instance.calls.value.first.method, 'agents.list');
    await close(tester);
  });
}
