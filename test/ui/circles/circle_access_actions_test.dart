// Roles, permissions, invite words and links in a circle's settings (lib/ui/circles/circle_settings.dart). The person's
// rights are checked again as each change is made, so a page left open after they are lost changes nothing.
import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/analytics/analytics.dart' show UsagePage;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/invites/invite_relay.dart' show InviteRelayError;
import 'package:ghost_messaging/kit/settings_kit.dart' show SettingRow;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/record_call.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/soundboard.dart';
import 'package:ghost_messaging/ui/spaces/automod_screens.dart';
import 'package:ghost_messaging/ui/circles/access_commands.dart';
import 'package:ghost_messaging/ui/circles/arrange_spaces.dart';
import 'package:ghost_messaging/ui/circles/perm_toggle.dart';
import 'package:ghost_messaging/ui/circles/blend_ui.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart';
import 'package:ghost_messaging/ui/calls/soundboard_screen.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierSwitch, GlacierContext;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart';

void main() {
  final cs = Circles.instance;
  late NetKeys owner;
  late Circle circle;
  late CircleSpace general;
  late CircleRole leaders, members, guests;
  const sam = CirclePerson(id: 'sam-1', name: 'Sam');
  final host = GlobalKey();
  Circle getCircle() => cs.bySeed(circle.seed)!;
  // An invite word's slow key made in place: a widget test's clock is its own, and another isolate's answer would wait on it.
  Finder key(String text) => find.byKey(ValueKey(text));

  setUp(() async {
    owner = NetKeys.generate();
    final pub = NetCrypto.hex(owner.public);
    general = CircleSpace.make('General', kind: SpaceKind.text);
    leaders = CircleRole.make('Leads', hue: 'blue', perms: {CirclePerm.roles});
    members = CircleRole.make('Writers', hue: 'green', perms: {CirclePerm.write});
    guests = CircleRole.make('Visitors', hue: 'amber');
    final basic = CircleManifest(
      owner: pub,
      version: 1,
      name: 'Orbit',
      spaces: [
        general,
        CircleSpace.make('Lounge', order: 1),
        CircleSpace.make('Library', kind: SpaceKind.files, order: 2),
        CircleSpace.make('Archive', kind: SpaceKind.files, order: 3),
        CircleSpace.make('Visitors chat', kind: SpaceKind.text, order: 4, extra: const {'web': 100}),
      ],
    );
    final assigned = basic.next(
      extra: basic.withRoles(
        roles: [leaders, members, guests],
        assignments: {
          sam.id: [guests.id],
          'rowan-1': [members.id],
        },
      ),
    );
    final customized = assigned.next(
      extra: assigned.withOverrides({
        general.seed: {
          guests.id: const CircleOverride(deny: {CirclePerm.write}),
          CircleManifest.everyoneId: const CircleOverride(deny: {CirclePerm.invite}),
        },
      }),
    );
    final signed = await customized.signedBy(owner.id, owner.public, (b) async => NetCrypto.sign(owner, b));
    circle = Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: pub, manifest: signed, mine: true);
    cs.signerOverride = KeysSigner(owner);
    await cs.join(circle);
    cs.noteSeen(circle, {sam.id: sam.name, 'rowan-1': 'Rowan'});
  });
  tearDown(() async {
    cs.signerOverride = null;
    await cs.clear();
  });

  Future<void> show(WidgetTester tester, {bool matrix = true, CircleSettingsSection section = CircleSettingsSection.roles}) async {
    final h = await SpaceHarness.load(tester);
    await pumpScreen(
      tester,
      h.sheet,
      KeyedSubtree(
        key: host,
        child: matrix ? CircleSettingsPage(seed: circle.seed, section: section) : const Center(child: Text('Space')),
      ),
      AppState(),
      size: const Size(1580, 1210),
    );
  }

  Future<void> tap(WidgetTester tester, Finder target, {bool hold = false}) async {
    await tester.ensureVisible(target);
    await settle(tester);
    if (hold) {
      await tester.longPress(target);
    } else {
      await tester.tap(target);
    }
    await settle(tester);
  }

  Future<void> changed(WidgetTester tester, bool Function(CircleManifest m) check) async {
    for (var i = 0; i < 100 && !check(getCircle().manifest); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await settle(tester);
    expect(check(getCircle().manifest), isTrue);
  }

  testWidgets('the permission filter searches the labels, clearing it restores the full matrix', (tester) async {
    await show(tester);
    final search = find.byType(EditableText).last;
    await tester.enterText(search, 'missing-permission');
    await settle(tester);
    expect(find.text('No matching permissions'), findsOneWidget);
    await tester.enterText(search, 'Write');
    await settle(tester);
    final cell = key('grant-circle-role-${members.id}-w');
    expect(cell, findsOneWidget);
    expect(key('grant-circle-role-${members.id}-f'), findsNothing);
    // Before there is a mouse: with one, a phone's is this mode already, and nothing is told of it.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(cell));
    await settle(tester);
    // Come to by the keyboard, it is ringed.
    Iterable<Border> rings() => [
          for (final e in find.descendant(of: cell, matching: find.byType(DecoratedBox)).evaluate())
            if ((e.widget as DecoratedBox).decoration case BoxDecoration(border: final Border border)) border,
        ];
    expect(rings(), isEmpty);
    Focus.of(tester.element(find.descendant(of: cell, matching: find.byType(AppIcon)))).requestFocus();
    await settle(tester);
    expect(rings().single.top.color, tester.element(cell).tokens.color('app-accent'));
    await tap(tester, cell);
    expect(find.textContaining('Other roles, @everyone'), findsOneWidget);
    await tap(tester, find.text('Cancel').first);
    expect(getCircle().manifest.roles[1].perms, contains(CirclePerm.write));
    await tester.enterText(search, '');
    await settle(tester);
    expect(key('grant-circle-role-${members.id}-f'), findsOneWidget);
    await tap(tester, find.descendant(of: key('circle-role-${guests.id}'), matching: find.text('1')));
    expect(find.text('Sam'), findsWidgets);
  });

  testWidgets('a grant of admin authority and removal of that authority explain the consequences before signing', (tester) async {
    await show(tester);
    await tap(tester, find.text('Admin').first);
    await tap(tester, key('grant-circle-role-${guests.id}-r'));
    expect(find.textContaining('gives holders admin signing authority'), findsOneWidget);
    await tap(tester, find.text('Cancel').first);
    await tap(tester, key('grant-circle-role-${leaders.id}-r'));
    expect(find.textContaining('will lose signing authority'), findsOneWidget);
    await tap(tester, find.text('Apply changes'));
    await changed(tester, (m) => !m.roles.first.signs);
  });

  testWidgets('duplicating a role copies permissions but gives it a separate identity and no members', (tester) async {
    await show(tester);
    await tap(tester, key('circle-role-menu-${members.id}'));
    await tap(tester, find.text('Duplicate role'));
    await tester.enterText(find.byType(EditableText).last, 'Contributors');
    await tap(tester, key('words-save'));
    await changed(tester, (m) => m.roles.length == 4);
    final now = getCircle().manifest;
    final copy = now.roles.singleWhere((r) => r.name == 'Contributors');
    expect(copy.id, isNot(members.id));
    expect(copy.perms, members.perms);
    expect(copy.hue, members.hue);
    expect(now.holdersOf(copy.id), 0);
    expect(now.holdersOf(members.id), 1);
  });

  testWidgets('Alt and arrows move the focused role up and down without opening its editor', (tester) async {
    await show(tester);
    final row = key('circle-role-${members.id}');
    Future<void> move(LogicalKeyboardKey arrow, int position) async {
      final focus = Focus.of(tester.element(row));
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(arrow);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await changed(tester, (m) => m.roles[position].id == members.id);
    }

    await move(LogicalKeyboardKey.arrowUp, 0);
    await move(LogicalKeyboardKey.arrowDown, 1);
    expect(key('circle-role-new'), findsOneWidget);
  });

  testWidgets('check access names the space override and applies direct grants only after review', (tester) async {
    await show(tester);
    await tap(tester, find.text('Check access').first);
    await tap(tester, find.text('Sam').last);
    await tap(tester, find.text('#General').last);
    expect(find.textContaining('Space override · Visitors'), findsWidgets);
    await tap(tester, find.text(CirclePerm.write.label).last);
    expect(find.textContaining('Only in #General'), findsOneWidget);
    expect(getCircle().manifest.directAccess(sam.id, general), isEmpty);
    await tap(tester, find.text('Grant permission').last);
    await changed(tester, (m) => m.directAccess(sam.id, general).contains(CirclePerm.write));
    expect(getCircle().manifest.directAccess(sam.id, circle.spaces.last), isEmpty);
  });

  testWidgets('a member menu explains existing permissions and a slash command can revoke a direct grant', (tester) async {
    await show(tester, matrix: false);
    circleMemberActions(host.currentContext!, circle, sam);
    await settle(tester);
    await tap(tester, find.text('Check access'));
    await tap(tester, find.text('#General'));
    await tap(tester, find.text(CirclePerm.write.label).last);
    await tap(tester, find.text('Grant permission').last);
    await changed(tester, (m) => m.directAccess(sam.id, general).contains(CirclePerm.write));
    await tester.pump(const Duration(seconds: 7));
    await settle(tester);
    final items = accessCommands(host.currentContext!, cs, getCircle(), '/check @sam chat.write #general', (_) {}, () {});
    items.single.choose();
    await settle(tester);
    expect(find.text('Direct grant'), findsOneWidget);
    await tap(tester, find.text('Revoke direct grant'));
    await tap(tester, find.text('Revoke direct grant').last);
    await changed(tester, (m) => m.directAccess(sam.id, general).isEmpty);
  });

  testWidgets('a complete role command opens review, while suggestions only fill the next argument', (tester) async {
    await show(tester, matrix: false);
    final filled = <String>[];
    var cleared = false;
    CommandItem command(String input) => accessCommands(host.currentContext!, cs, getCircle(), input, filled.add, () => cleared = true).single;
    command('/ad').choose();
    command('/add @sa').choose();
    command('/check @sam chat.write #gen').choose();
    expect(filled, ['/add ', '/add @sam ', '/check @sam chat.write #general ']);
    expect(find.text('Apply changes'), findsNothing);
    command('/add @sam writers').choose();
    await settle(tester);
    expect(find.textContaining('Add role · Writers'), findsOneWidget);
    expect(getCircle().manifest.rolesOf(sam.id).single.id, guests.id);
    expect(cleared, isFalse);
    await tap(tester, find.text('Apply changes'));
    await changed(tester, (m) => m.rolesOf(sam.id).any((r) => r.id == members.id));
    expect(cleared, isTrue);
  });

  testWidgets('command suggestions separate identical roles and never execute a partial match', (tester) async {
    await show(tester, matrix: false);
    final manager = Circles.forTest(signer: KeysSigner(owner));
    addTearDown(manager.clear);
    final other = CircleRole.make('Writers', hue: 'blue');
    final roles = circle.manifest.roles;
    final snapshot = circle.copyWith(
      manifest: circle.manifest.next(extra: circle.manifest.withRoles(roles: [...roles, other])),
    );
    await manager.join(snapshot);
    manager.noteSeen(snapshot, {sam.id: sam.name});
    final filled = <String>[];
    List<CommandItem> items(String text) => accessCommands(host.currentContext!, manager, snapshot, text, filled.add, () {});
    final choices = items('/add @sam writers');
    expect(choices.map((i) => i.label), containsAll(['writers~${members.id}', 'writers~${other.id}']));
    choices.first.choose();
    expect(filled.single, startsWith('/add @sam writers~'));
    expect(items('/check @sam chat').any((i) => i.detail == CirclePerm.write.label), isTrue);
    expect(snapshot.manifest.rolesOf(sam.id).single.id, guests.id);
  });

  testWidgets('an ineligible assignment and an empty space list explain why they cannot proceed', (tester) async {
    await show(tester, matrix: false);
    reviewRoles(host.currentContext!, cs, circle, [sam], RoleAction.add, guests);
    await settle(tester);
    expect(find.text('This role change is unavailable.'), findsOneWidget);
    final empty = circle.copyWith(manifest: circle.manifest.next(spaces: []));
    checkMember(host.currentContext!, empty, sam);
    await settle(tester);
    expect(find.text('No individual spaces to check.'), findsOneWidget);
    expect(getCircle().manifest.rolesOf(sam.id).single.id, guests.id);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('cancelled owner rights prevent editing a role from a stale menu', (tester) async {
    await show(tester);
    await tap(tester, key('circle-role-menu-${members.id}'));
    await tap(tester, find.text('Duplicate role'));
    await tester.enterText(find.byType(EditableText).last, 'New copy');
    cs.signerOverride = KeysSigner(NetKeys.generate());
    await tap(tester, key('words-save'));
    expect(find.textContaining('create the role'), findsOneWidget);
    expect(getCircle().manifest.roles, hasLength(3));
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('moving a role after management was revoked leaves ranks unchanged', (tester) async {
    await show(tester);
    await tap(tester, key('circle-role-menu-${members.id}'));
    cs.signerOverride = KeysSigner(NetKeys.generate());
    await tap(tester, find.text('Move down'));
    expect(find.textContaining('Move roles only'), findsOneWidget);
    expect(getCircle().manifest.roles[1].id, members.id);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('the everyone row opens the baseline permissions even on a long press', (tester) async {
    await show(tester);
    await tap(tester, key('circle-role-everyone'), hold: true);
    expect(find.textContaining('What everyone in the circle may do'), findsOneWidget);
    expect(key('role-delete'), findsNothing);
  });
  Finder toggle(String name) => find.descendant(of: key(name), matching: find.byType(GlacierSwitch));

  Future<void> denied(WidgetTester tester, String message) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await settle(tester);
    expect(find.textContaining(message), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  }

  group('space settings actions', () {
    RecordSaveTo destination() => RecordCallPlugin.saveToIn(getCircle())!;
    Future<void> plugins(WidgetTester tester) async {
      final old = PluginRegistry.instance;
      final registry = PluginRegistry([const RecordCallPlugin(), const SoundboardPlugin()]);
      PluginRegistry.instance = registry;
      addTearDown(() {
        PluginRegistry.instance = old;
        registry.dispose();
      });
      await show(tester, section: CircleSettingsSection.plugins);
    }

    testWidgets('a pending folder edit must not undo a second editor’s recording destination or enablement', (tester) async {
      await plugins(tester);
      expect(destination().space.name, 'Library');
      await tap(tester, key('recordings-folder'));
      await tester.enterText(find.byType(EditableText).last, ' Calls / 2027 ');
      final archive = circle.spaces.firstWhere((s) => s.name == 'Archive');
      expect(await cs.setPlugin(circle, 'recordcall', on: true, choices: {'space': archive.seed}), isTrue);
      await settle(tester);
      await tap(tester, key('file-words-save'));
      await changed(tester, (m) => destination().folder == 'Calls/2027');
      expect(destination().space.seed, archive.seed);
      expect(getCircle().manifest.pluginOn('recordcall'), isTrue);
    });

    testWidgets('an invalid folder cannot replace a valid destination, even after the plugin is toggled', (tester) async {
      await plugins(tester);
      await tap(tester, toggle('circle-plugin-recordcall'));
      await changed(tester, (m) => m.pluginOn('recordcall') == true);
      await tap(tester, key('recordings-space'));
      await tap(tester, find.text('Archive').last);
      await changed(tester, (m) => destination().space.name == 'Archive');
      await tap(tester, key('recordings-folder'));
      await tester.enterText(find.byType(EditableText).last, ' ../.. ');
      await tap(tester, key('file-words-save'));
      expect(find.textContaining("can't be a folder's name"), findsOneWidget);
      expect(destination().folder, RecordCallPlugin.defaultFolder);
      await tap(tester, toggle('circle-plugin-recordcall'));
      await changed(tester, (m) => m.pluginOn('recordcall') == false);
      expect(destination().space.name, 'Archive');
      await tap(tester, key('circle-soundboard'));
      expect(tester.widget<SoundboardScreen>(find.byType(SoundboardScreen)).circle?.seed, circle.seed);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a recording switch from before revocation cannot enable a plugin', (tester) async {
      await plugins(tester);
      final switcher = tester.widget<GlacierSwitch>(toggle('circle-plugin-recordcall'));
      cs.signerOverride = KeysSigner(NetKeys.generate());
      switcher.onCheckedChange!(true);
      await denied(tester, "Couldn't change Record call for the circle");
      expect(getCircle().manifest.pluginOn('recordcall'), isNot(true));
    });

    testWidgets('a member can inspect the order of spaces but cannot rearrange or add them', (tester) async {
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await cs.settled;
      await pumpScreen(tester, await loadSheet(tester), ArrangeCircleSpacesScreen(seed: circle.seed), AppState());
      expect(find.textContaining('can arrange its spaces'), findsOneWidget);
      expect(key('arrange-new-space'), findsNothing);
      expect(find.byType(ReorderableDragStartListener), findsNothing);
    });

    testWidgets('the circle cannot be deleted after losing owner rights during confirmation', (tester) async {
      await show(tester, section: CircleSettingsSection.members);
      await tap(tester, key('circle-delete'));
      expect(find.textContaining('Delete Orbit?'), findsOneWidget);
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, find.text('Delete circle').last);
      await denied(tester, "Couldn't change the circle");
      expect(getCircle().manifest.version, circle.manifest.version);
    });

    testWidgets('a member who loses permission cannot change a plugin or its folder', (tester) async {
      await plugins(tester);
      await tap(tester, key('recordings-folder'));
      await tester.enterText(find.byType(EditableText).last, 'Projects');
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, key('file-words-save'));
      expect(find.textContaining("Couldn't change where recordings are saved"), findsOneWidget);
      expect(destination().folder, RecordCallPlugin.defaultFolder);
      await tester.pump(const Duration(seconds: 7));
      expect(toggle('circle-plugin-recordcall'), findsNothing);
      expect(getCircle().manifest.pluginOn('recordcall'), isNot(true));
    });

    testWidgets('cancelled picture and banner changes preserve the overview and pricing remains reachable', (tester) async {
      await show(tester, section: CircleSettingsSection.overview);
      expect(tester.widget<CircleSettingsPage>(find.byType(CircleSettingsPage)).usagePage, 'circle/settings/overview');
      final messenger = tester.binding.defaultBinaryMessenger;
      const sms = MethodChannel('ghost_messaging/sms');
      var picks = 0;
      messenger.setMockMethodCallHandler(sms, (call) async {
        if (call.method != 'pickImages') return null;
        picks++;
        return <String>[];
      });
      final before = getCircle().manifest.version;
      await tap(tester, key('circle-picture'));
      await tap(tester, key('circle-banner'));
      expect(picks, 2);
      expect(getCircle().manifest.version, before);
      await tap(tester, key('circle-view-paid'));
      expect(key('circle-view-body-paid'), findsOneWidget);
    });

    testWidgets('a deep link to the space list respects role restrictions', (tester) async {
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await show(tester, section: CircleSettingsSection.spaces);
      expect(circleSettingsShown(circle), isNot(contains(CircleSettingsSection.spaces)));
      expect(key('circle-settings-space-${general.seed}'), findsNothing);
      expect(key('circle-settings-new-space'), findsNothing);
    });

    testWidgets('a retained spaces pane rechecks permissions before exposing edit controls', (tester) async {
      await show(tester, section: CircleSettingsSection.spaces);
      final pane = tester.widget<Visibility>(key('circle-view-body-spaces'));
      final row = key('circle-settings-space-${general.seed}');
      expect(tester.widget<SettingRow>(row).onPress, isNotNull);
      expect(key('circle-settings-new-space'), findsOneWidget);

      // A pane already selected by the parent can outlive the original signer.
      // Rebuild that pane independently from the settings navigation filter.
      cs.signerOverride = KeysSigner(NetKeys.generate());
      final h = await SpaceHarness.load(tester);
      await pumpScreen(tester, h.sheet, pane, AppState(), size: const Size(720, 1200));
      expect(find.textContaining("Your roles in ${circle.name} don't let you change its spaces"), findsOneWidget);
      expect(tester.widget<SettingRow>(row).onPress, isNull);
      expect(key('circle-settings-new-space'), findsNothing);
      expect(key('circle-arrange'), findsNothing);
      expect(getCircle().manifest.version, circle.manifest.version);
    });

    testWidgets('a web link remains private when authority changes during confirmation', (tester) async {
      await show(tester, section: CircleSettingsSection.spaces);
      await tap(tester, key('circle-settings-space-${general.seed}'));
      await tap(tester, toggle('space-web'));
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, find.text('Open to websites').last);
      await denied(tester, "Couldn't change General");
      expect(getCircle().space(general.seed)!.webOpen, isFalse);
    });

    for (final enabled in [true, false]) {
      testWidgets('changing a blend rechecks management rights, initially enabled=$enabled', (tester) async {
        if (enabled) expect(await tester.runAsync(() => cs.blends.enable(circle, general.seed)), isTrue);
        final now = getCircle();
        final page = BlendSection(circle: now, space: now.space(general.seed)!);
        final h = await SpaceHarness.load(tester);
        await pumpScreen(tester, h.sheet, SingleChildScrollView(child: page), AppState(), size: const Size(630, 1140));
        if (enabled) await tap(tester, toggle('blend-on'));
        cs.signerOverride = KeysSigner(NetKeys.generate());
        await tap(tester, enabled ? find.text('End the blend') : toggle('blend-on'));
        await denied(tester, enabled ? "Couldn't change the blend" : "Couldn't open General to blend");
        expect(getCircle().space(general.seed)!.blendHost != null, enabled);
      });
    }

    testWidgets('a blend invitation does not bypass the current permissions of the receiving circle', (tester) async {
      final host = (await tester.runAsync(() => cs.make(name: 'Night Owls', spaces: [CircleSpace.make('Lounge')])))!;
      final seed = host.spaces.first.seed;
      expect(await tester.runAsync(() => cs.blends.enable(host, seed)), isTrue);
      final inv = (await tester.runAsync(() => cs.blends.invite(host, seed)))!;
      final h = await SpaceHarness.load(tester);
      final page = JoinBlendSection(circle: circle);
      await pumpScreen(tester, h.sheet, SingleChildScrollView(child: page), AppState(), size: const Size(660, 1190));
      await tester.enterText(find.byType(EditableText), inv.link);
      await settle(tester);
      expect(find.text('Lounge'), findsOneWidget);
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, key('join-blend-add'));
      await denied(tester, "Couldn't add the blend");
      expect(getCircle().space(seed), isNull);
    });

    testWidgets('a public website link can be copied before the user closes access', (tester) async {
      final web = circle.spaces.firstWhere((s) => s.webOpen);
      final h = await SpaceHarness.load(tester);
      final page = SpaceSettingsPage(seed: circle.seed, spaceSeed: web.seed);
      await pumpScreen(tester, h.sheet, page, AppState(), size: const Size(650, 1320));
      expect(page.usagePage, 'circle/space-settings');
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
        return null;
      });
      await tap(tester, key('space-web-link'));
      expect(copied, circle.channelOf(web).link);
      expect(find.text('Link copied.'), findsOneWidget);
      await tap(tester, toggle('space-web'));
      await changed(tester, (m) => getCircle().space(web.seed)?.web == 0);
      expect(key('space-web-link'), findsNothing);
      await cs.clear();
      await settle(tester);
      expect(find.text('This space is gone.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a phone deep link and its parent both recover if the circle disappears', (tester) async {
      final h = await SpaceHarness.load(tester);
      final page = CircleSettingsPage(seed: circle.seed, section: CircleSettingsSection.spaces);
      await pumpScreen(tester, h.sheet, page, AppState(), size: const Size(430, 900));
      final pages = tester.widgetList<Widget>(find.byWidgetPredicate((w) => w is UsagePage)).whereType<UsagePage>();
      expect(pages.map((w) => w.usagePage), contains('circle/settings/spaces'));
      await tap(tester, key('circle-settings-space-${general.seed}'));
      expect(key('space-read-only'), findsOneWidget);
      await cs.clear();
      await settle(tester);
      expect(find.text('This is gone.'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('You left this circle.'), findsOneWidget);
    });

    testWidgets('a Files space removed while the picker is open cannot become the recording destination', (tester) async {
      await plugins(tester);
      final archive = circle.spaces.firstWhere((s) => s.name == 'Archive');
      await tap(tester, key('recordings-space'));
      expect(await cs.removeSpace(circle, archive.seed), isTrue);
      await settle(tester);
      await tap(tester, find.text('Archive').last);
      expect(getCircle().manifest.plugins['recordcall']?['space'], isNull);
      expect(find.textContaining("Couldn't change where recordings are saved"), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('invite words are normalized, claimed only once, and retained on relay refusal', (tester) async {
      await show(tester, section: CircleSettingsSection.invite);
      final actions = <String>[];
      final words = InviteWords(
        ask: (m) async {
          actions.add(m['dir'] as String);
          if (actions.length == 2) throw const InviteRelayError('Already claimed');
          return {};
        },
      );
      Future<void> choose(String? raw) async {
        await chooseCircleInviteWord(host.currentContext!, circle, raw, words: words);
        await settle(tester);
      }

      await choose('Orbit Members');
      expect(getCircle().inviteWord, 'orbit-members');
      expect(key('circle-word-remove'), findsOneWidget);
      await choose('orbit_members');
      expect(actions, ['word-set']);
      await choose('Orbit Readers');
      expect(find.textContaining('Already claimed'), findsOneWidget);
      expect(getCircle().inviteWord, 'orbit-members');
      await choose(null);
      expect(actions, ['word-set', 'word-set', 'word-drop']);
      expect(getCircle().inviteWord, isNull);
      expect(key('circle-word-remove'), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('the word a circle has, chosen back while another is still being claimed, stays', (tester) async {
      await show(tester, section: CircleSettingsSection.invite);
      final actions = <String>[], answered = Completer<void>();
      final words = InviteWords(
        ask: (m) async {
          actions.add(m['dir'] as String);
          if (actions.length == 2) await answered.future;
          return {};
        },
      );
      Future<void> choose(String raw) => chooseCircleInviteWord(host.currentContext!, circle, raw, words: words);
      await choose('orbit-members');
      final other = choose('orbit-readers');
      await settle(tester);
      expect(actions, ['word-set', 'word-set']);
      final back = choose('orbit-members');
      answered.complete();
      await Future.wait([other, back]);
      await settle(tester);
      expect(getCircle().inviteWord, 'orbit-members');
      expect(actions, ['word-set', 'word-set', 'word-drop', 'word-set', 'word-drop']);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('removing an invite word after permission was revoked leaves the word in place', (tester) async {
      await cs.setInviteWord(circle, 'orbit-members', words: InviteWords(ask: (_) async => {}));
      await show(tester, section: CircleSettingsSection.invite);
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, key('circle-word-remove'));
      expect(getCircle().inviteWord, 'orbit-members');
      expect(find.textContaining("Your role in Orbit can't change it"), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('moderation opens with the selected circle and no unrelated rooms', (tester) async {
      await show(tester, section: CircleSettingsSection.automod);
      expect(tester.widget<CircleAutomodSection>(find.byType(CircleAutomodSection)).circle.seed, circle.seed);
    });
  });

  group('permission changes with the editor open', () {
    Future<void> openRole(WidgetTester tester, CircleRole role, String tab) async {
      await show(tester);
      await tap(tester, key('circle-role-${role.id}'));
      await tap(tester, find.descendant(of: key('role-tabs'), matching: find.text(tab)));
    }

    testWidgets('a pending rename preserves color and permissions changed on another device', (tester) async {
      await openRole(tester, members, 'Display');
      await tap(tester, key('role-rename'));
      await tester.enterText(find.byType(EditableText).last, 'Authors');
      final updated = members.copyWith(hue: 'purple', perms: {CirclePerm.files});
      expect(await cs.saveRole(getCircle(), updated), isTrue);
      await settle(tester);
      await tap(tester, key('words-save'));
      await changed(tester, (m) => m.roles[1].name == 'Authors');
      final renamed = getCircle().manifest.roles[1];
      expect(renamed.perms, {CirclePerm.files});
      expect(renamed.hue, 'purple');
    });

    testWidgets('an unfinished rename cannot resurrect a deleted role', (tester) async {
      await openRole(tester, members, 'Display');
      await tap(tester, key('role-rename'));
      await tester.enterText(find.byType(EditableText).last, 'Authors');
      expect(await cs.deleteRole(getCircle(), members.id), isTrue);
      await settle(tester);
      await tap(tester, key('words-save'));
      expect(getCircle().manifest.roles.map((r) => r.id), isNot(contains(members.id)));
    });

    testWidgets('a pending role deletion is refused when management rights are lost', (tester) async {
      await openRole(tester, members, 'Display');
      await tap(tester, key('role-delete'));
      expect(find.textContaining('Delete Writers?'), findsOneWidget);
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, find.text('Delete role').last);
      await denied(tester, "Couldn't delete Writers");
      expect(getCircle().manifest.roles.map((role) => role.id), contains(members.id));
    });

    testWidgets('a renamed or deleted role needs current management rights', (tester) async {
      await openRole(tester, members, 'Display');
      await tap(tester, key('role-rename'));
      await tester.enterText(find.byType(EditableText).last, 'Publishers');
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, key('words-save'));
      await denied(tester, "Couldn't change the role");
      expect(getCircle().manifest.roles[1].name, members.name);
      expect(key('role-delete'), findsNothing);
      expect(getCircle().manifest.roles[1].id, members.id);
    });

    testWidgets('editing permission switches requires current rights', (tester) async {
      await openRole(tester, members, 'Permissions');
      cs.signerOverride = KeysSigner(NetKeys.generate());
      await tap(tester, toggle('role-perm-f'));
      await denied(tester, "Couldn't change what it lets people do");
      expect(getCircle().manifest.roles[1].perms, members.perms);
    });

    testWidgets('assigning a signing role requires an explicit review', (tester) async {
      await openRole(tester, leaders, 'Members');
      await tap(tester, toggle('role-holder-${sam.id}'));
      expect(find.textContaining('New roles · '), findsOneWidget);
      expect(find.text('Apply changes'), findsOneWidget);
      await tap(tester, find.text('Cancel').last);
      expect(getCircle().manifest.rolesOf(sam.id).map((r) => r.id), [guests.id]);
    });

    for (final byPerson in [true, false]) {
      testWidgets('changing the person’s roles checks authority again, byPerson=$byPerson', (tester) async {
        if (byPerson) {
          await show(tester, section: CircleSettingsSection.members);
          await tap(tester, key('circle-person-${sam.id}'));
        } else {
          await openRole(tester, members, 'Members');
        }
        cs.signerOverride = KeysSigner(NetKeys.generate());
        await tap(tester, toggle(byPerson ? 'person-role-${members.id}' : 'role-holder-${sam.id}'));
        await denied(tester, "Couldn't change Sam's roles");
        expect(getCircle().manifest.rolesOf(sam.id).map((r) => r.id), [guests.id]);
      });
    }

    for (final voice in [true, false]) {
      testWidgets('revoked access prevents changing the space policy, voice=$voice', (tester) async {
        await show(tester, section: CircleSettingsSection.spaces);
        final space = voice ? circle.spaces[1] : general;
        await tap(tester, key('circle-settings-space-${space.seed}'));
        cs.signerOverride = KeysSigner(NetKeys.generate());
        await tap(tester, toggle(voice ? 'space-admins-only' : 'space-read-only'));
        await denied(tester, "Couldn't change ${space.name}");
        expect(getCircle().manifest.version, circle.manifest.version);
      });
    }

    testWidgets('a space-specific override cannot be signed after losing management rights', (tester) async {
      await show(tester, section: CircleSettingsSection.spaces);
      await tap(tester, key('circle-settings-space-${general.seed}'));
      final deny = find.descendant(of: key('space-perm-toggle-w'), matching: key('perm-deny'));
      expect(deny, findsOneWidget);
      final change = tester.widget<PermTriToggle>(key('space-perm-toggle-w')).onChanged!;
      cs.signerOverride = KeysSigner(NetKeys.generate());
      change(PermOverride.deny);
      await denied(tester, "Couldn't change write here");
      await cs.settled;
      await settle(tester);
      expect(deny, findsNothing);
      expect(getCircle().manifest.version, circle.manifest.version);
      expect(key('space-perm-role-${guests.id}'), findsNothing);
    });
  });
}
