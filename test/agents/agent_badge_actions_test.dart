// The badge on what an agent posts in a space (lib/ui/common/agent_badge.dart): who it acts for, its signed details,
// and its owner revoking it. The signatures are real, made with keys created here.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/agents/agents.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/common/common.dart' show Avatar;
import 'package:ghost_messaging/ui/common/agent_badge.dart';
import 'package:ghost_messaging/ui/common/assistant_badge.dart' show claudeClay, codexBlue;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/list_harness.dart';
import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;

Finder _row(String label) => find.byWidgetPredicate((w) => w is SettingRow && w.label == label);

Finder _value(String label, String text) => find.descendant(of: _row(label), matching: find.text(text));

BoxDecoration _lineWash(WidgetTester t, Finder line) => t
    .widgetList<Container>(find.descendant(of: line, matching: find.byType(Container)))
    .map((w) => w.decoration)
    .whereType<BoxDecoration>()
    .firstWhere((d) => d.border is BorderDirectional);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NetKeys owner;
  late HangoutRoom room;
  late Circle circle;
  late ListPhone phone;
  late AgentsManager manager;

  setUp(() {
    phone = ListPhone([])..install();
    owner = NetKeys.generate();
    final signer = KeysSigner(owner);
    final spaces = [
      for (final mode in SpaceAgentMode.values) CircleSpace.make(mode.name, kind: SpaceKind.text, extra: {'agm': mode.wire}),
    ];
    final manifest = CircleManifest(owner: NetCrypto.hex(owner.public), name: 'Test circle', spaces: spaces);
    circle = Circle(seed: 'ad' * 32, owner: manifest.owner, manifest: manifest, mine: true);
    final circles = Circles.instance;
    final previous = circles.all;
    final previousSigner = circles.signerOverride;
    final previousManager = AgentsManager.instance;
    circles.all = [circle];
    circles.signerOverride = signer;
    manager = AgentsManager.forTest(circles: circles, roomLookup: (_) => null);
    AgentsManager.instance = manager;
    addTearDown(() {
      AgentsManager.instance = previousManager;
      circles.all = previous;
      circles.signerOverride = previousSigner;
    });
    room = HangoutRoom(
      channel: circle.channelOf(spaces.singleWhere((s) => s.agentMode == SpaceAgentMode.mixed)),
      route: FakeRoute(FakeHub(), owner.id),
      name: 'Robin',
      signer: signer,
      store: MemoryHangoutStore(),
    );
    addTearDown(room.close);
  });

  // Use the normal issuance and message binding paths with fresh in-memory identities.
  Future<HangoutMessage> post(WidgetTester t, {String kind = 'codex', bool expired = false, bool mention = false}) async {
    return (await t.runAsync(() async {
      final agent = NetKeys.generate();
      final at = DateTime.now().subtract(Duration(days: expired ? 2 : 0)).millisecondsSinceEpoch;
      final delegation = await AgentDelegation.issue(
        signer: KeysSigner(NetKeys.generate()),
        agentPublicKey: agent.public,
        agentName: 'Scout',
        principalName: 'Lee',
        kind: kind,
        circles: expired ? [] : [circle.seed],
        spaces: expired ? [room.channel.seed, 'cb' * 32] : [],
        issuedAt: at - 1000,
        expiresAt: expired ? at + 60000 : null,
      );
      final bound = await AgentAttribution(
        delegation: delegation,
      ).bind(signer: KeysSigner(agent), chatRoom: room.channel.chatRoom, messageId: 'update', at: at);
      return HangoutMessage(
        id: 'update',
        from: agent.id,
        name: 'Scout (via Lee)',
        text: mention ? '@Robin check this' : 'Build complete',
        mentions: mention ? [Mention(0, 6, owner.id)] : const [],
        at: at,
        agent: bound,
      );
    }))!;
  }

  testWidgets('an agent line announces the current principal and opens the signed message details from the face', (t) async {
    final message = await post(t);
    final agent = message.agent!;
    room.present[agent.principalId] = HangoutPerson(agent.principalId, name: '  Lee Woods  ');
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: SpaceLine(room: room, message: message),
      ),
      AppState(),
      direction: TextDirection.rtl,
      size: const Size(440, 940),
    );
    final line = t.widget<FlatLine>(find.byType(FlatLine));
    expect(line.name, 'Scout');
    expect(line.nameInk, codexBlue);
    expect(line.nameplate, isEmpty);
    expect(line.nameEffect, isEmpty);
    expect(line.onPersonMenu, isNull);
    expect(find.byKey(const ValueKey('codex-mark')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Scout, agent on behalf of Lee Woods')), findsOneWidget);
    expect(find.text('on behalf of Lee Woods'), findsOneWidget);
    final face = find.byType(AgentFace);
    final avatar = t.widget<Avatar>(find.descendant(of: face, matching: find.byType(Avatar)));
    expect(avatar.people.single.address, 'space:${agent.principalId}');
    expect(avatar.people.single.name, 'Lee Woods');
    final wash = _lineWash(t, find.byType(FlatLine));
    expect(wash.color, codexBlue.withValues(alpha: .05));
    expect(Directionality.of(t.element(find.byType(FlatLine))), TextDirection.rtl);
    final border = wash.border! as BorderDirectional;
    expect(border.start.color, codexBlue.withValues(alpha: .55));
    expect(border.end, BorderSide.none);
    await t.tap(face);
    await settle(t);
    expect(find.text('Delegated on behalf of Lee Woods'), findsOneWidget);
    expect(_value('Message signature', 'Verified when sent'), findsOneWidget);
    expect(_value('Current delegation status', 'Active'), findsOneWidget);
    expect(_value('Scope', '1 circle'), findsOneWidget);
    expect(_value('Expires', 'Never (until revoked)'), findsOneWidget);
    expect(_row('Revoke this agent'), findsNothing);
    expect(_value('Agent ID', '${agent.agentId.substring(0, 14)}…'), findsOneWidget);
    await t.tap(_row('Agent ID'));
    await settle(t);
    expect(phone.copied, [agent.agentId]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a mention takes precedence over the agent tint and the chip separates past verification from expiry', (t) async {
    final message = await post(t, kind: 'claude', expired: true, mention: true);
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: SpaceLine(room: room, message: message),
      ),
      AppState(),
      size: const Size(420, 960),
    );
    final line = t.widget<FlatLine>(find.byType(FlatLine));
    expect(line.mentionsMe, isTrue);
    expect(line.accentTint, claudeClay);
    expect(find.byKey(const ValueKey('claude-mark')), findsOneWidget);
    final wash = _lineWash(t, find.byType(FlatLine));
    expect(Directionality.of(t.element(find.byType(FlatLine))), TextDirection.ltr);
    expect((wash.border! as BorderDirectional).start.width, 3);
    expect(wash.color, isNot(claudeClay.withValues(alpha: .05)));
    expect(find.text('on behalf of Lee'), findsOneWidget);
    await t.tap(find.byType(AgentDelegationChip));
    await settle(t);
    expect(_value('Message signature', 'Verified when sent'), findsOneWidget);
    expect(_value('Current delegation status', 'Expired'), findsOneWidget);
    expect(_value('Scope', '2 spaces'), findsOneWidget);
    expect(_value('Expires', 'Never (until revoked)'), findsNothing);
    expect(_row('Revoke this agent'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a message without a matching attribution uses the ordinary sender and has no agent actions', (t) async {
    final original = await post(t);
    final message = HangoutMessage(
      id: 'different',
      from: original.from,
      name: 'Sender',
      text: 'Another update',
      at: original.at,
      agent: original.agent,
    );
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: SpaceLine(room: room, message: message),
      ),
      AppState(),
    );
    final line = t.widget<FlatLine>(find.byType(FlatLine));
    expect(line.name, 'Sender');
    expect(line.accentTint, isNull);
    expect(find.byType(ChatFace), findsOneWidget);
    expect(find.byType(AgentTag), findsNothing);
    expect(find.byType(AgentDelegationChip), findsNothing);
    expect(find.byType(AgentFace), findsNothing);
    expect(find.bySemanticsLabel(RegExp('agent on behalf')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a custom agent can show a static attribution and its inspector links to the human profile', (t) async {
    final message = await post(t, kind: 'custom');
    final agent = message.agent!;
    final selected = <String>[];
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AgentFace(agent: agent, room: room, size: 24),
            AgentTag(agent: agent, small: true),
            AgentDelegationChip(agent: agent, room: room),
            Builder(
              builder: (context) => GestureDetector(
                onTap: () => showAgentAttributionSheet(
                  context,
                  agent: agent,
                  room: room,
                  messageAt: message.at,
                  messageId: message.id,
                  onPerson: selected.add,
                ),
                child: const Text('Inspect sender'),
              ),
            ),
          ],
        ),
      ),
      AppState(),
    );
    final face = find.byType(AgentFace);
    final icon = t.widget<AppIcon>(find.descendant(of: face, matching: find.byWidgetPredicate((w) => w is AppIcon && w.icon == LucideMore.cpu)));
    expect(t.widget<Text>(find.text('AGENT')).style!.color, icon.color);
    expect(t.widget<Avatar>(find.descendant(of: face, matching: find.byType(Avatar))).size, 14);
    expect(find.descendant(of: find.byType(AgentDelegationChip), matching: find.byType(GestureDetector)), findsNothing);
    await t.tap(find.text('Inspect sender'));
    await settle(t);
    expect(_value('Delegated by', 'Lee'), findsOneWidget);
    await t.tap(_row('Delegated by'));
    await settle(t);
    expect(selected, [agent.principalId]);
    expect(_row('Message signature'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the owner can revoke from a short landscape screen and inspect the historical post afterwards', (t) async {
    final message = (await t.runAsync(() async {
      final record = await manager.create(name: 'Builder', signer: KeysSigner(owner), principalName: 'Robin');
      final keys = (await manager.keysFor(record.id))!;
      final agent = await AgentAttribution(
        delegation: record.delegation,
      ).bind(signer: KeysSigner(keys), chatRoom: room.channel.chatRoom, messageId: 'post', at: record.createdAt);
      return HangoutMessage(id: 'post', from: record.id, name: 'Builder (via Robin)', text: 'Ready for review', at: record.createdAt, agent: agent);
    }))!;
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: SpaceLine(room: room, message: message),
      ),
      AppState(),
      size: const Size(780, 300),
    );
    expect(find.text('on your behalf'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Builder, agent on behalf of You')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('flat-line-name')));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.text('Delegated on your behalf'), findsOneWidget);
    expect(_value('Scope', 'All circles'), findsOneWidget);
    expect(t.widget<SettingRow>(_row('Delegated by')).onPress, isNull);
    final revoke = _row('Revoke this agent');
    await t.ensureVisible(revoke);
    await settle(t);
    expect(revoke.hitTestable(), findsOneWidget);
    await t.tap(revoke);
    await settle(t);
    expect(manager.byId(message.from)!.revoked, isTrue);
    expect(_row('Message signature'), findsNothing);
    await t.tap(find.byType(AgentDelegationChip));
    await settle(t);
    expect(_value('Message signature', 'Verified when sent'), findsOneWidget);
    expect(_value('Current delegation status', 'Revoked'), findsOneWidget);
    expect(_row('Revoke this agent'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('space headers and the stage show compact mode badges only for restricted spaces', (t) async {
    expect(spaceAgentModeIcon(SpaceAgentMode.mixed), Lucide.users);
    final sheet = await loadSheet(t);
    for (final mode in SpaceAgentMode.values) {
      final channel = circle.channelOf(circle.spaces.singleWhere((s) => s.agentMode == mode));
      for (final page in [HangoutScreen(channel: channel), HangoutStage(channel: channel)]) {
        await pumpScreen(t, sheet, page, AppState(), size: const Size(940, 900));
        final pill = find.byType(SpaceAgentModePill);
        if (mode == SpaceAgentMode.mixed) {
          expect(pill, findsNothing);
        } else {
          expect(t.widget<SpaceAgentModePill>(pill).compact, isTrue);
          expect(find.descendant(of: pill, matching: find.text(mode.label)), findsOneWidget);
          final icon = t.widget<AppIcon>(find.descendant(of: pill, matching: find.byType(AppIcon)));
          expect(icon.icon, mode == SpaceAgentMode.human ? Lucide.userCheck : LucideMore.cpu);
        }
        await t.pumpWidget(const SizedBox());
      }
    }
  });
}
