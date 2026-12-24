// Who may write in a space, people, agents or both, chosen as it is made or in its settings
// (lib/ui/circles/circle_settings.dart). Choosing agents only also has to undo read-only, SMS and an open web link.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/agents/agent.dart' show SpaceAgentMode;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/ui/circles/circle_device.dart';
import 'package:ghost_messaging/ui/circles/circle_list.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/circle_view.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;
import 'package:glacier/glacier.dart' show GlacierPressable, GlacierSwitch;

import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

class _TextingDevice extends CircleDevice {
  const _TextingDevice();

  @override
  bool get canHostSms => true;
}

void main() {
  final circles = Circles.instance;
  late Circle circle;
  late CircleSpace lounge, dispatch, workshop, files;

  setUp(() async {
    circles.signerOverride = KeysSigner(NetKeys.generate());
    lounge = CircleSpace.make('Lounge', kind: SpaceKind.text, extra: {'agm': SpaceAgentMode.human.wire});
    dispatch = CircleSpace.make('Dispatch', kind: SpaceKind.text, order: 1, extra: {'agm': SpaceAgentMode.agents.wire});
    workshop = CircleSpace.make('Workshop', kind: SpaceKind.text, order: 2);
    files = CircleSpace.make('Archive', kind: SpaceKind.files, order: 3);
    circle = (await circles.make(name: 'Studio', spaces: [lounge, dispatch, workshop, files]))!;
  });

  tearDown(() async {
    circles.signerOverride = null;
    await circles.clear();
  });

  Circle current() => circles.bySeed(circle.seed)!;
  Finder key(String name) => find.byKey(ValueKey(name));
  Finder toggle(String name) => find.descendant(of: key(name), matching: find.byType(GlacierSwitch));

  Future<void> show(WidgetTester t, Widget page, {Size size = const Size(1260, 1420)}) async {
    final h = await SpaceHarness.load(t);
    await pumpScreen(t, h.sheet, page, AppState(), size: size);
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pump();
    await t.tap(target);
    await settle(t);
  }

  Future<void> changed(WidgetTester t, bool Function(Circle) done) async {
    for (var i = 0; i < 200 && !done(current()); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    }
    await settle(t);
    expect(done(current()), isTrue);
  }

  Future<void> choose(WidgetTester t, String row, SpaceAgentMode mode) async {
    await tap(t, key(row));
    await tap(t, find.text(mode.label).last);
  }

  Future<void> finish(WidgetTester t) async {
    await t.pump(const Duration(seconds: 7));
    await settle(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('space rows announce restrictions and still open an agents-only space for reading', (t) async {
    final opened = <String>[];
    await show(
      t,
      Column(
        children: [
          for (final s in [lounge, dispatch, workshop])
            CircleSpaceTile(
              space: CircleSpaceView(space: s, channel: circle.channelOf(s), unread: 3),
              selected: s == dispatch,
              onPress: () => opened.add(s.name),
            ),
        ],
      ),
    );
    String? label(CircleSpace s) => t.widget<GlacierPressable>(key('circle-space-${s.seed}')).semanticLabel;
    expect(label(lounge), contains('human only'));
    expect(label(dispatch), contains('agents only'));
    expect(label(dispatch), contains('3 unread'));
    expect(label(workshop), isNot(contains('mixed')));
    expect(label(workshop), isNot(contains('only')));
    await tap(t, key('circle-space-${dispatch.seed}'));
    expect(opened, ['Dispatch']);
    await finish(t);
  });

  testWidgets('choosing agents clears the pending SMS bridge even after switching back to humans', (t) async {
    await show(
      t,
      NewCircleSpaceScreen(circle: circle, device: const _TextingDevice()),
      size: const Size(720, 2460),
    );
    expect(find.text(SpaceAgentMode.mixed.label), findsOneWidget);
    final sms = toggle('new-space-sms');
    await tap(t, sms);
    expect(t.widget<GlacierSwitch>(sms).checked, isTrue);
    await choose(t, 'new-space-agent-mode', SpaceAgentMode.agents);
    expect(key('new-space-sms'), findsNothing);
    expect(find.text(SpaceAgentMode.agents.hint), findsOneWidget);
    await choose(t, 'new-space-agent-mode', SpaceAgentMode.human);
    expect(t.widget<GlacierSwitch>(sms).checked, isFalse);
    await t.enterText(find.byType(EditableText).first, 'Quiet room');
    await tap(t, key('circle-space-add'));
    await changed(t, (c) => c.spaces.length == 5);
    final added = current().spaces.last;
    expect(added.name, 'Quiet room');
    expect(added.kind, SpaceKind.text);
    expect(added.agentMode, SpaceAgentMode.human);
    expect(added.extra.containsKey('sms'), isFalse);
    await finish(t);
  });

  testWidgets('an agents-only text space is created without SMS or the read-only flag', (t) async {
    await show(
      t,
      NewCircleSpaceScreen(circle: circle, device: const _TextingDevice()),
      size: const Size(720, 2460),
    );
    await tap(t, toggle('new-space-sms'));
    await choose(t, 'new-space-agent-mode', SpaceAgentMode.agents);
    await t.enterText(find.byType(EditableText).first, 'Build reports');
    await tap(t, key('circle-space-add'));
    await changed(t, (c) => c.spaces.length == 5);
    final added = current().spaces.last;
    expect(added.name, 'Build reports');
    expect(added.agentMode, SpaceAgentMode.agents);
    expect(added.extra.containsKey('sms'), isFalse);
    expect(readOnlyOf(added), isFalse);
    await finish(t);
  });

  testWidgets('switching a draft to Files omits the previous chat permission', (t) async {
    await show(t, NewCircleSpaceScreen(circle: circle), size: const Size(720, 2460));
    await choose(t, 'new-space-agent-mode', SpaceAgentMode.agents);
    await tap(t, key('space-kind-files'));
    expect(key('new-space-agent-mode'), findsNothing);
    await tap(t, key('circle-space-add'));
    await changed(t, (c) => c.spaces.length == 5);
    final added = current().spaces.last;
    expect(added.kind, SpaceKind.files);
    expect(added.extra.containsKey('agm'), isFalse);
    await finish(t);
  });

  testWidgets('the spaces list distinguishes restricted modes, and mixed reopens the read-only control', (t) async {
    await show(t, CircleSettingsPage(seed: circle.seed, section: CircleSettingsSection.spaces));
    Finder row(CircleSpace s) => key('circle-settings-space-${s.seed}');
    expect(find.descendant(of: row(lounge), matching: find.textContaining('Human only')), findsOneWidget);
    expect(find.descendant(of: row(dispatch), matching: find.textContaining('Agents only')), findsOneWidget);
    expect(find.descendant(of: row(workshop), matching: find.textContaining('Mixed')), findsNothing);
    await tap(t, row(dispatch));
    expect(key('space-read-only'), findsNothing);
    expect(key('space-web'), findsNothing);
    expect(find.text(SpaceAgentMode.agents.hint), findsOneWidget);
    await choose(t, 'space-agent-mode', SpaceAgentMode.mixed);
    await changed(t, (c) => c.space(dispatch.seed)!.agentMode == SpaceAgentMode.mixed);
    expect(current().space(dispatch.seed)!.extra.containsKey('agm'), isFalse);
    expect(key('space-read-only'), findsOneWidget);
    expect(t.widget<GlacierSwitch>(toggle('space-read-only')).checked, isFalse);
    await finish(t);
  });

  testWidgets('agents-only clears read-only and closes a dormant website link permanently', (t) async {
    final space = (await t.runAsync(() => circles.addSpace(circle, 'Notices', kind: SpaceKind.text, extra: {'web': 1234, 'rdo': true})))!;
    final before = current();
    await show(t, SpaceSettingsPage(seed: circle.seed, spaceSeed: space.seed));
    expect(t.widget<GlacierSwitch>(toggle('space-read-only')).checked, isTrue);
    await choose(t, 'space-agent-mode', SpaceAgentMode.agents);
    await changed(t, (c) => c.space(space.seed)!.agentMode == SpaceAgentMode.agents);
    final restricted = current().space(space.seed)!;
    expect(readOnlyOf(restricted), isFalse);
    expect(restricted.web, 0);
    expect(key('space-read-only'), findsNothing);
    expect(key('space-web'), findsNothing);
    // Neither an older read-only switch nor an older system-space picker
    // can reinstate read-only after this editor chose agents only.
    final saved = current().manifest;
    expect(await circles.setReadOnly(before, space.seed, true), isFalse);
    expect(current().manifest.raw, saved.raw);
    expect(await circles.setSystemSpace(before, space.seed), isFalse);
    expect(current().manifest.raw, saved.raw);
    await choose(t, 'space-agent-mode', SpaceAgentMode.human);
    await changed(t, (c) => c.space(space.seed)!.agentMode == SpaceAgentMode.human);
    expect(current().space(space.seed)!.webOpen, isFalse);
    expect(key('space-web-link'), findsNothing);
    expect(key('space-read-only'), findsOneWidget);
    await finish(t);
  });

  testWidgets('an existing SMS space can restrict agents without losing the phone that relays texts', (t) async {
    final host = circles.signer!.id;
    final sms = (await t.runAsync(
      () => circles.addSpace(
        circle,
        'Text bridge',
        kind: SpaceKind.text,
        extra: {
          'sms': {'by': host},
        },
      ),
    ))!;
    final saved = current();
    expect(await circles.setAgentMode(saved, sms.seed, SpaceAgentMode.agents), isFalse);
    expect(current().manifest.raw, saved.manifest.raw);
    expect(current().space(sms.seed)!.agentMode, SpaceAgentMode.mixed);
    await show(t, SpaceSettingsPage(seed: circle.seed, spaceSeed: sms.seed));
    await tap(t, key('space-agent-mode'));
    expect(find.text(SpaceAgentMode.human.label), findsOneWidget);
    expect(find.text(SpaceAgentMode.agents.label), findsNothing);
    await tap(t, find.text(SpaceAgentMode.human.label).last);
    await changed(t, (c) => c.space(sms.seed)!.agentMode == SpaceAgentMode.human);
    expect(current().space(sms.seed)!.extra['sms'], {'by': host});
    await choose(t, 'space-agent-mode', SpaceAgentMode.mixed);
    await changed(t, (c) => c.space(sms.seed)!.agentMode == SpaceAgentMode.mixed);
    expect(current().space(sms.seed)!.extra['sms'], {'by': host});
    await finish(t);
  });

  testWidgets('system notices require a human writer in both the welcome picker and space settings', (t) async {
    await show(t, CircleSettingsPage(seed: circle.seed, section: CircleSettingsSection.welcome));
    await tap(t, key('circle-system-space'));
    expect(find.text('# Lounge'), findsOneWidget);
    expect(find.text('# Workshop'), findsOneWidget);
    expect(find.text('# Dispatch'), findsNothing);
    expect(find.text('# Archive'), findsNothing);
    await tap(t, find.text('# Workshop').last);
    await changed(t, (c) => c.manifest.systemSpace == workshop.seed);
    // The owner could still have the previous manifest open in another view.
    final saved = current().manifest;
    expect(await circles.setAgentMode(circle, workshop.seed, SpaceAgentMode.agents), isFalse);
    expect(current().manifest.raw, saved.raw);
    await tap(t, key('circle-readonly-${workshop.seed}'));
    expect(t.widget<GlacierSwitch>(toggle('space-read-only')).checked, isTrue);
    await tap(t, key('space-agent-mode'));
    expect(find.text(SpaceAgentMode.agents.label), findsNothing);
    await tap(t, find.text(SpaceAgentMode.human.label).last);
    await changed(t, (c) => c.space(workshop.seed)!.agentMode == SpaceAgentMode.human);
    expect(current().manifest.systemSpace, workshop.seed);
    expect(readOnlyOf(current().space(workshop.seed)!), isTrue);
    await finish(t);
  });

  testWidgets('the mode picker rechecks permission when the signed-in user changes before confirmation', (t) async {
    await show(t, SpaceSettingsPage(seed: circle.seed, spaceSeed: workshop.seed));
    await tap(t, key('space-agent-mode'));
    circles.signerOverride = KeysSigner(NetKeys.generate());
    await tap(t, find.text(SpaceAgentMode.agents.label).last);
    expect(find.textContaining("Couldn't change Workshop"), findsOneWidget);
    expect(current().manifest.version, circle.manifest.version);
    expect(current().space(workshop.seed)!.agentMode, SpaceAgentMode.mixed);
    expect(key('space-read-only'), findsOneWidget);
    await finish(t);
  });

  for (final blend in [false, true]) {
    testWidgets('${blend ? 'Shared' : 'Files'} spaces have no participant selector', (t) async {
      if (blend) expect(await t.runAsync(() => circles.blends.enable(circle, workshop.seed)), isTrue);
      await show(t, SpaceSettingsPage(seed: circle.seed, spaceSeed: blend ? workshop.seed : files.seed));
      expect(key('space-settings-chat'), findsOneWidget);
      expect(key('space-agent-mode'), findsNothing);
      expect(key('space-read-only'), findsNothing);
      await finish(t);
    });
  }
}
