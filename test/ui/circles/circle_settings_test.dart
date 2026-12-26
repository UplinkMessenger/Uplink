import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/invites/invite_relay.dart' show InviteRelayError;
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/perm_toggle.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

import '../../../tool/l10n.dart' as l10n;


import '../../support/list_harness.dart' show settle;

/// A circle's settings as Discord's server settings: the tri toggle a space's overrides are set with, the roles'
/// order dragged and moved, and the role editor's permissions a member may not grant. Pictures of each, light and
/// dark, on a phone
/// and a wide window: run with --update-goldens and they are written to build/shots/circle-settings-*.png.

Future<void> _fonts() async {
  Future<void> family(String name, String file) async {
    final loader = FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  }

  await family('Inter Variable', 'assets/fonts/InterVariable-latin.ttf');
  await family('JetBrains Mono Variable', 'assets/fonts/JetBrainsMonoVariable-latin.ttf');
  await family('Arimo', 'assets/fonts/ArimoVariable.ttf');
  await family('Ghost Emoji Noto', 'assets/emoji/NotoColor.ttf');
}

Future<CircleManifest> _sign(CircleManifest m, NetKeys k) => m.signedBy(k.id, k.public, (b) async => NetCrypto.sign(k, b));

/// Who is in the made-up circle: its owner, Maya (who leads, and may manage roles), Theo and Sam.
class _Cast {
  _Cast() : owner = NetKeys.generate(), maya = NetKeys.generate();
  final NetKeys owner, maya;
  final theo = 'f2', sam = 'f3', riley = 'f4';
  final leads = CircleRole.make('Leads', hue: 'rose', perms: {CirclePerm.roles, CirclePerm.invite});
  final mods = CircleRole.make('Moderators', hue: 'green', perms: {CirclePerm.invite, CirclePerm.write, CirclePerm.voice});
  final readers = CircleRole.make('Readers', hue: 'amber', perms: {CirclePerm.write});
  final guests = CircleRole.make('Guests', hue: circleRoleNoHue);
  final general = CircleSpace.make('General', kind: SpaceKind.text);
  final lounge = CircleSpace.make('Lounge', order: 1);
  final shelf = CircleSpace.make('Reading list', kind: SpaceKind.files, order: 2, section: 'Books');

  /// The circle, signed by its owner: four roles in their order, people given them, and General's overrides (readers
  /// may write there, guests may not, everyone may not invite).
  Future<Circle> circle() async {
    final ownerKey = NetCrypto.hex(owner.public);
    final grant = NetCrypto.hex(NetCrypto.sign(owner, CircleManifest.grantMessage(ownerKey, maya.id)));
    final base = CircleManifest(owner: ownerKey, version: 1, name: 'Book Club', hue: 'coral', icon: 'book', spaces: [general, lounge, shelf], adminGrants: {maya.id: grant});
    final roled = base.next(extra: base.withRoles(roles: [leads, mods, readers, guests], assignments: {maya.id: [leads.id], theo: [mods.id, readers.id], sam: [readers.id], riley: [guests.id]}));
    final m = await _sign(roled.next(extra: roled.withOverrides({
      general.seed: {
        CircleManifest.everyoneId: const CircleOverride(deny: {CirclePerm.invite}),
        readers.id: const CircleOverride(allow: {CirclePerm.write, CirclePerm.files}),
        guests.id: const CircleOverride(deny: {CirclePerm.write}),
      },
    })), owner);
    return Circle(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), owner: ownerKey, manifest: m, mine: true);
  }
}

Future<void> _until(WidgetTester tester, bool Function() ok) async {
  for (var i = 0; i < 100 && !ok(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  late TokenSheet sheet;
  setUpAll(_fonts);
  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });

  /// [cast]'s circle joined here, this install signing as [as] (the owner unless said).
  Future<Circle> join(WidgetTester tester, _Cast cast, {NetKeys? as}) async {
    sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(sheet);
    final c = (await tester.runAsync(cast.circle))!;
    Circles.instance.signerOverride = KeysSigner(as ?? cast.owner);
    Circles.instance.join(c);
    Circles.instance.noteSeen(c, {cast.maya.id: 'Maya Chen', cast.theo: 'Theo Park', cast.sam: 'Sam Rivera', cast.riley: 'Riley'});
    addTearDown(() async {
      Circles.instance.signerOverride = null;
      await Circles.instance.clear();
    });
    return c;
  }

  /// Draws [page] at [size], light or [dark], in the app's own type.
  Future<void> pump(WidgetTester tester, Widget page, {Size size = const Size(1180, 820), bool dark = false, String key = ''}) async {
    tester.view.physicalSize = size * 2.0;
    tester.view.devicePixelRatio = 2.0;
    tester.view.padding = size.width < 720 ? const FakeViewPadding(top: 48, bottom: 32) : FakeViewPadding.zero;
    addTearDown(tester.view.reset);
    final state = AppState()..setTheme(dark ? 'dark' : 'light');
    await tester.pumpWidget(AppScope(
      state: state,
      // A new app each time, so pages pushed in the last picture are not left over this one.
      child: WidgetsApp(
        key: ValueKey('app-$key-$dark-${size.width}'),
        color: const Color(0xFF4F5BD5),
        debugShowCheckedModeBanner: false,
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
        builder: (context, child) => GlacierTheme(
          sheet: sheet,
          attrs: ghostAttrs(state, size.width < 720 ? 'mobile' : 'desktop'),
          typography: ghostTypography('noto'),
          child: InkOverrides(child: GlacierToastProvider(child: child!)),
        ),
        home: KeyedSubtree(key: ValueKey('$key-$dark-${size.width}'), child: page),
      ),
    ));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await settle(tester);
  }

  testWidgets('a space\'s tri toggle: Deny, As the circle says and Allow, each setting the override for everyone', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast);
    await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.spaces));
    expect(find.text('2 roles changed', findRichText: true), findsNothing);
    await tap(tester, find.byKey(ValueKey('circle-settings-space-${cast.lounge.seed}')));
    expect(find.byKey(const ValueKey('space-perm-v')), findsOneWidget, reason: 'a voice space: talking');
    expect(find.byKey(const ValueKey('space-perm-f')), findsNothing, reason: 'files are not a voice space\'s');
    final talk = find.byKey(const ValueKey('space-perm-toggle-v'));
    expect(tester.widget<PermTriToggle>(talk).value, PermOverride.inherit);
    Future<void> choose(String seg, PermOverride want) async {
      await tap(tester, find.descendant(of: talk, matching: find.byKey(ValueKey('perm-$seg'))));
      await _until(tester, () => Circles.instance.bySeed(c.seed)!.manifest.overrideOf(cast.lounge.seed, CircleManifest.everyoneId).of(CirclePerm.voice) == want);
      await settle(tester);
      expect(Circles.instance.bySeed(c.seed)!.manifest.overrideOf(cast.lounge.seed, CircleManifest.everyoneId).of(CirclePerm.voice), want);
      expect(tester.widget<PermTriToggle>(talk).value, want);
    }

    await choose('deny', PermOverride.deny);
    await choose('allow', PermOverride.allow);
    await choose('inherit', PermOverride.inherit);
    expect(Circles.instance.bySeed(c.seed)!.manifest.overrides.containsKey(cast.lounge.seed), isFalse, reason: 'nothing left to say: nothing kept');

    // A role chosen: its own override, apart from everyone's.
    await tap(tester, find.byKey(ValueKey('space-perm-role-${cast.mods.id}')));
    await tap(tester, find.descendant(of: talk, matching: find.byKey(const ValueKey('perm-deny'))));
    await _until(tester, () => Circles.instance.bySeed(c.seed)!.manifest.overrideOf(cast.lounge.seed, cast.mods.id).of(CirclePerm.voice) == PermOverride.deny);
    expect(Circles.instance.bySeed(c.seed)!.manifest.overrideOf(cast.lounge.seed, cast.mods.id).of(CirclePerm.voice), PermOverride.deny);
    expect(Circles.instance.bySeed(c.seed)!.manifest.overrideOf(cast.lounge.seed, CircleManifest.everyoneId).isEmpty, isTrue, reason: 'everyone\'s stays as it was');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the tri toggle by itself: read as one choice of three, moved by the arrow keys', (tester) async {
    final cast = _Cast();
    await join(tester, cast);
    var value = PermOverride.inherit;
    await pump(tester, StatefulBuilder(builder: (context, set) => Center(child: PermTriToggle(value: value, label: 'Write for Readers', onChanged: (v) => set(() => value = v)))), size: const Size(412, 300));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Write for Readers'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('Write for Readers')).value, 'As the circle says');
    // Focus the middle segment, then the arrows.
    final middle = find.byKey(const ValueKey('perm-inherit'));
    Focus.of(tester.element(find.descendant(of: middle, matching: find.byType(GlacierFocusRing)))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(value, PermOverride.allow);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(value, PermOverride.deny);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(value, PermOverride.deny, reason: 'it stops at the end');
    semantics.dispose();
  });

  testWidgets('permission matrix reviews and applies a cell, with paged columns on a phone', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast);
    final page = CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.roles);
    await pump(tester, page, size: const Size(390, 850));
    final cell = find.byKey(ValueKey('grant-circle-role-${cast.mods.id}-f'));
    await tester.ensureVisible(cell);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    Focus.of(tester.element(find.descendant(of: cell, matching: find.byType(Container)).first)).requestFocus();
    await tester.pump();
    await tap(tester, cell);
    bool granted() => Circles.instance.bySeed(c.seed)!.manifest.roles.firstWhere((r) => r.id == cast.mods.id).perms.contains(CirclePerm.files);
    expect(granted(), isFalse);
    await tap(tester, find.text('Cancel').first);
    expect(granted(), isFalse);
    await tap(tester, cell);
    await tap(tester, find.text('Apply changes'));
    await _until(tester, granted);
    expect(granted(), isTrue);
    await pump(tester, page, size: const Size(320, 710));
    await tap(tester, find.text('Admin').first);
    expect(find.byKey(ValueKey('grant-circle-role-${cast.mods.id}-r')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('member actions and bulk role changes share the review flow', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast);
    await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.members), size: const Size(1180, 1050));
    expect(find.byKey(ValueKey('member-menu-${cast.sam}')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('circle-person-${cast.sam}')), buttons: kSecondaryButton);
    await settle(tester);
    await tap(tester, find.text('Promote'));
    await tap(tester, find.text('Moderators').last);
    await tap(tester, find.text('Apply changes'));
    await _until(tester, () => Circles.instance.bySeed(c.seed)!.manifest.rolesOf(cast.sam).first.id == cast.mods.id);
    await settle(tester);
    for (final id in [cast.sam, cast.theo]) {
      await tap(tester, find.byKey(ValueKey('select-member-$id')));
    }
    await tap(tester, find.text('Add role'));
    await tap(tester, find.text('Guests').last);
    await tap(tester, find.text('Apply changes'));
    await _until(tester, () => Circles.instance.bySeed(c.seed)!.manifest.holdersOf(cast.guests.id) == 3);
    expect(Circles.instance.bySeed(c.seed)!.manifest.holdersOf(cast.guests.id), 3);
  });

  testWidgets('roles in their order: one dragged by its handle, one moved down from its menu; everyone stays last', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast);
    await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.roles), size: const Size(1180, 1100));
    expect(find.byType(ReorderableDragStartListener), findsNWidgets(4), reason: 'the owner may move every role');
    expect(find.byKey(const ValueKey('circle-role-everyone')), findsOneWidget);
    List<String> names() => Circles.instance.bySeed(c.seed)!.manifest.roles.map((r) => r.name).toList();
    // Leads dragged down past Moderators.
    final handle = find.descendant(of: find.byKey(ValueKey('circle-role-${cast.leads.id}')), matching: find.byType(ReorderableDragStartListener));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 14));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    await _until(tester, () => names().first != 'Leads');
    expect(names(), ['Moderators', 'Leads', 'Readers', 'Guests']);
    await settle(tester);
    // Readers moved down from its menu, for the keyboard and a screen reader.
    await tap(tester, find.byKey(ValueKey('circle-role-menu-${cast.readers.id}')));
    await tap(tester, find.text('Move down').last);
    await _until(tester, () => names().last == 'Readers');
    expect(names(), ['Moderators', 'Leads', 'Guests', 'Readers']);
    await settle(tester);
    // The list follows; everyone is still under the last.
    final ys = [for (final r in Circles.instance.bySeed(c.seed)!.manifest.roles) tester.getTopLeft(find.byKey(ValueKey('circle-role-${r.id}'))).dy];
    expect(ys, orderedEquals([...ys]..sort()));
    expect(tester.getTopLeft(find.byKey(const ValueKey('circle-role-everyone'))).dy, greaterThan(ys.last));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a member who manages roles: Leads above them locked, and in a role under theirs what only the owner gives is off, with why', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast, as: cast.maya);
    await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.roles), size: const Size(1180, 1100));
    expect(find.byType(ReorderableDragStartListener), findsNWidgets(3), reason: 'her own Leads can\'t be moved by her');
    expect(find.byKey(const ValueKey('circle-role-new')), findsOneWidget);
    // Moderators, under her: what changes the circle is the owner's to give.
    await tap(tester, find.byKey(ValueKey('circle-role-${cast.mods.id}')));
    await tap(tester, find.text('Permissions'));
    GlacierSwitch sw(String wire) => tester.widget<GlacierSwitch>(find.descendant(of: find.byKey(ValueKey('role-perm-$wire')), matching: find.byType(GlacierSwitch)));
    expect(sw('c').disabled, isTrue);
    expect(sw('s').disabled, isTrue);
    expect(sw('r').disabled, isTrue);
    expect(sw('w').disabled, isFalse);
    expect(sw('i').disabled, isFalse);
    expect(tester.widget<SettingRow>(find.byKey(const ValueKey('role-perm-c'))).disabledReason, contains('Only the owner'));
    await tap(tester, find.descendant(of: find.byKey(const ValueKey('role-perm-f')), matching: find.byType(GlacierSwitch)));
    await _until(tester, () => Circles.instance.bySeed(c.seed)!.manifest.roles.firstWhere((r) => r.id == cast.mods.id).perms.contains(CirclePerm.files));
    expect(Circles.instance.bySeed(c.seed)!.manifest.roles.firstWhere((r) => r.id == cast.mods.id).perms, contains(CirclePerm.files));
    // Her own Leads: read only, every switch off, saying why.
    await tap(tester, find.byKey(const ValueKey('circle-settings-tab-members')));
    await tap(tester, find.byKey(ValueKey('circle-role-${cast.leads.id}')));
    await tap(tester, find.text('Permissions'));
    expect(find.textContaining('at or above your own highest role'), findsWidgets);
    for (final p in CirclePerm.values) {
      expect(sw(p.wire).disabled, isTrue, reason: p.label);
    }
    expect(find.byKey(const ValueKey('role-clear-perms')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('members: searched, each with their roles as chips; a role given from someone\'s page', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast);
    await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.members), size: const Size(1180, 1000));
    expect(find.byKey(ValueKey('member-role-${cast.theo}-${cast.mods.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('member-role-${cast.theo}-${cast.readers.id}')), findsOneWidget);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('circle-members-search')), matching: find.byType(EditableText)), 'sam');
    await settle(tester);
    expect(find.byKey(ValueKey('circle-person-${cast.sam}')), findsOneWidget);
    expect(find.byKey(ValueKey('circle-person-${cast.theo}')), findsNothing);
    await tap(tester, find.byKey(ValueKey('circle-person-${cast.sam}')));
    await tap(tester, find.descendant(of: find.byKey(ValueKey('person-role-${cast.mods.id}')), matching: find.byType(GlacierSwitch)));
    await _until(tester, () => Circles.instance.bySeed(c.seed)!.manifest.rolesOf(cast.sam).length == 2);
    expect(Circles.instance.bySeed(c.seed)!.manifest.rolesOf(cast.sam).map((r) => r.name), ['Moderators', 'Readers']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an invite word: chosen by whoever may change the circle, shown to everyone, refused where taken', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast);
    await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.invite), size: const Size(1180, 1000));
    expect(find.byKey(const ValueKey('circle-word-choose')), findsOneWidget);
    expect(find.text('Choose an invite word'), findsOneWidget);

    final held = <String, String>{};
    final words = InviteWords(ask: (what) async {
      if (what['dir'] == 'word-set') {
        if (held[what['h']] == 'someone else') throw const InviteRelayError('That word is taken. Try another.');
        held[what['h'] as String] = 'me';
      }
      if (what['dir'] == 'word-drop') held.remove(what['h']);
      return {'dir': what['dir'], 'ok': true};
    });
    await tester.runAsync(() => Circles.instance.setInviteWord(Circles.instance.bySeed(c.seed)!, 'bookclub', words: words));
    await settle(tester);
    expect(Circles.instance.bySeed(c.seed)!.inviteWord, 'bookclub');
    expect(find.text('uplinkmessenger.com/c/bookclub'), findsOneWidget);
    expect(find.byKey(const ValueKey('circle-word-remove')), findsOneWidget);
    expect(held.keys, [inviteWordHash('bookclub')]);

    // Changed: the old word let go. A word someone else holds: refused, and the circle keeps its own.
    await tester.runAsync(() => Circles.instance.setInviteWord(Circles.instance.bySeed(c.seed)!, 'book-club', words: words));
    expect(held.keys, [inviteWordHash('book-club')]);
    held[inviteWordHash('readers')] = 'someone else';
    Object? refused;
    await tester.runAsync(() async {
      try {
        await Circles.instance.setInviteWord(Circles.instance.bySeed(c.seed)!, 'readers', words: words);
      } catch (e) {
        refused = e;
      }
    });
    expect(refused, isA<InviteRelayError>());
    expect(Circles.instance.bySeed(c.seed)!.inviteWord, 'book-club');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a member who may not change the circle sees its word, and no way to change it', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast, as: cast.maya);
    await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.invite), size: const Size(1180, 1000));
    expect(find.byKey(const ValueKey('circle-word-choose')), findsNothing);
    expect(find.text('No invite word yet'), findsOneWidget);
    await expectLater(Circles.instance.setInviteWord(c, 'mine'), throwsStateError);
  });

  // The pictures: light and dark, a phone and a wide window.
  // B6: "Renew this circle's key", on the Overview for the owner and admins only.
  group('renew this circle\'s key', () {
    setUp(() => Circles.instance.keys = CircleKeys.fresh());
    tearDown(() => Circles.instance.keys = null);
    final row = find.byKey(const ValueKey('circle-renew-key'));

    testWidgets('the owner has it; pressed, a new key is made and said', (tester) async {
      final cast = _Cast();
      final c = await join(tester, cast);
      await pump(tester, CircleSettingsPage(seed: c.seed), size: const Size(1180, 1400));
      expect(row, findsOneWidget);
      expect(find.text('Renew this circle\'s key'), findsOneWidget);
      final was = Circles.instance.keys!.newest(c.seed)?.epoch ?? 0;
      await tester.ensureVisible(row);
      await tester.pump();
      await tester.tap(row);
      await _until(tester, () => (Circles.instance.keys!.newest(c.seed)?.epoch ?? 0) > was && !Circles.instance.renewingKey(c));
      await settle(tester);
      expect(Circles.instance.keys!.newest(c.seed)!.epoch, was + 1);
      expect(find.text('Book Club has a new key'), findsOneWidget);
    });

    testWidgets('an admin whose roles don\'t change the circle still sees the Overview, for it; a member neither', (tester) async {
      final cast = _Cast();
      final c = await join(tester, cast, as: cast.maya);
      expect(Circles.instance.can(c, CirclePerm.circle), isFalse, reason: 'her Leads role doesn\'t change the circle');
      expect(circleSettingsShown(c), contains(CircleSettingsSection.overview));
      await pump(tester, CircleSettingsPage(seed: c.seed), size: const Size(1180, 1400));
      expect(row, findsOneWidget);
      Circles.instance.signerOverride = KeysSigner(NetKeys.generate());
      expect(Circles.instance.mayRenewKey(c), isFalse);
      expect(circleSettingsShown(c), isNot(contains(CircleSettingsSection.overview)));
    });

    for (final lang in ['ar', 'fa', 'he', 'ur']) {
      testWidgets('$lang: translated and drawn right to left', (tester) async {
        final cast = _Cast();
        final c = await join(tester, cast);
        final en = l10n.readArb(File('assets/l10n/app_en.arb')), there = l10n.readArb(File('assets/l10n/app_$lang.arb'));
        Words.instance.setForTest(lang, {for (final e in there.entries) if (en[e.key] != null) en[e.key]!: e.value});
        addTearDown(() => Words.instance.setForTest('en', const {}));
        await pump(tester, Directionality(textDirection: TextDirection.rtl, child: CircleSettingsPage(seed: c.seed)), size: const Size(1180, 1400));
        final words = 'Renew this circle\'s key'.t;
        expect(words, isNot('Renew this circle\'s key'));
        expect(find.text(words), findsOneWidget);
        // Its icon on the right of its words, where a line starts in these languages.
        final icon = find.descendant(of: row, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'AppIcon'));
        expect(tester.getCenter(icon.first).dx, greaterThan(tester.getRect(find.text(words)).right - 1));
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('Graphite keeps paired views together and remembers a member search', (tester) async {
    final c = await join(tester, _Cast());
    await pump(tester, CircleSettingsPage(seed: c.seed), dark: true);
    Finder key(String value) => find.byKey(ValueKey(value));
    expect(key('circle-settings-tab-roles'), findsNothing);
    expect(key('circle-settings-tab-paid'), findsNothing);
    expect(key('circle-settings-tab-welcome'), findsNothing);
    expect(key('circle-identity-preview'), findsOneWidget);
    if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/circle-graphite.png'));
    await tap(tester, key('circle-settings-tab-members'));
    final field = find.descendant(of: key('circle-members-search'), matching: find.byType(EditableText));
    await tester.enterText(field, 'sam');
    await settle(tester);
    await tap(tester, key('circle-view-roles'));
    expect(key('circle-role-new'), findsOneWidget);
    await tap(tester, key('circle-view-members'));
    expect(tester.widget<EditableText>(field).controller.text, 'sam');
    await tap(tester, key('circle-settings-tab-invite'));
    await tap(tester, key('circle-view-welcome'));
    expect(key('circle-welcome-space'), findsOneWidget);
    expect(key('circle-copy-link'), findsNothing);
  });

  testWidgets('a phone invite link opens the QR view immediately', (tester) async {
    final c = await join(tester, _Cast());
    await pump(tester, CircleSettingsPage(seed: c.seed, qr: true), size: const Size(390, 844));
    expect(find.text('Hide the QR code'), findsOneWidget);
    expect(find.byKey(const ValueKey('circle-copy-link')), findsOneWidget);
  });

  testWidgets('pictures of the settings', (tester) async {
    final cast = _Cast();
    final c = await join(tester, cast);
    final views = <String, Future<void> Function(bool wide)>{
      'overview': (wide) async {},
      'roles': (wide) async {},
      'role': (wide) async {
        await tap(tester, find.byKey(ValueKey('circle-role-${cast.mods.id}')));
        await tap(tester, find.text('Permissions'));
      },
      'members': (wide) async {},
      'plugins': (wide) async {},
      'space': (wide) async {
        await tap(tester, find.byKey(ValueKey('circle-settings-space-${cast.general.seed}')));
        await tap(tester, find.byKey(ValueKey('space-perm-role-${cast.readers.id}')));
      },
    };
    const sections = {'overview': CircleSettingsSection.overview, 'roles': CircleSettingsSection.roles, 'role': CircleSettingsSection.roles, 'members': CircleSettingsSection.members, 'plugins': CircleSettingsSection.plugins, 'space': CircleSettingsSection.spaces};
    for (final MapEntry(key: name, value: go) in views.entries) {
      for (final wide in [false, true]) {
        for (final dark in [false, true]) {
          await pump(tester, CircleSettingsPage(seed: c.seed, section: sections[name]!), size: wide ? const Size(1180, 820) : const Size(412, 892), dark: dark, key: name);
          await go(wide);
          await tester.pump(const Duration(milliseconds: 400));
          if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/circle-settings-$name-${wide ? 'wide' : 'phone'}-${dark ? 'dark' : 'light'}.png'));
        }
      }
    }
    expect(tester.takeException(), isNull);
  });

  group('circle settings actions', () {
    Finder key(String name) => find.byKey(ValueKey(name));
    Finder toggle(String name) => find.descendant(of: key(name), matching: find.byType(GlacierSwitch));
    Future<void> words(WidgetTester tester, String value) async {
      await tester.enterText(find.byType(EditableText).last, value);
      await tap(tester, key('words-save'));
    }

    Future<void> changed(WidgetTester tester, Circle circle, bool Function(Circle) check) async {
      bool done() => check(Circles.instance.bySeed(circle.seed)!);
      await _until(tester, done);
      await settle(tester);
      expect(done(), isTrue);
    }

    const wide = Size(1320, 1500);

    testWidgets('rename, assign and remove a role without removing a member’s other roles', (tester) async {
      final cast = _Cast();
      final c = await join(tester, cast);
      await pump(
        tester,
        CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.roles),
        size: wide,
      );
      await tap(tester, key('circle-role-${cast.mods.id}'));
      Future<void> tab(String name) => tap(tester, find.descendant(of: key('role-tabs'), matching: find.text(name)));
      await tab('Display');
      await tap(tester, key('role-rename'));
      await words(tester, 'Facilitators');
      await changed(tester, c, (now) => now.manifest.roles.any((r) => r.id == cast.mods.id && r.name == 'Facilitators'));
      await tab('Members');
      final sam = toggle('role-holder-${cast.sam}');
      expect(tester.widget<GlacierSwitch>(sam).checked, isFalse);
      await tap(tester, sam);
      await changed(tester, c, (now) => now.manifest.holdersOf(cast.mods.id) == 2);
      await tap(tester, sam);
      await changed(tester, c, (now) => now.manifest.holdersOf(cast.mods.id) == 1);
      await tab('Display');
      await tap(tester, key('role-delete'));
      expect(find.textContaining('Delete Facilitators?'), findsOneWidget);
      expect(Circles.instance.bySeed(c.seed)!.manifest.roles, hasLength(4));
      await tap(tester, find.text('Delete role').last);
      await changed(tester, c, (now) => now.manifest.roles.length == 3);
      final m = Circles.instance.bySeed(c.seed)!.manifest;
      expect(m.rolesOf(cast.theo).single.id, cast.readers.id);
      expect(m.rolesOf(cast.sam).single.id, cast.readers.id);
    });

    testWidgets('admin filtering and granting access both require the correct person', (tester) async {
      final cast = _Cast();
      final c = await join(tester, cast);
      await pump(
        tester,
        CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.members),
        size: wide,
      );
      expect(find.text('Admins'), findsNothing, reason: 'five people need no filter');
      Circles.instance.noteSeen(c, {for (var i = 10; i < 20; i++) 'a$i': 'Guest $i'});
      await pump(
        tester,
        CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.members),
        size: wide,
        key: 'fifteen',
      );
      await tap(tester, find.text('Admins').last);
      expect(key('circle-person-${cast.sam}'), findsNothing);
      expect(key('circle-person-${cast.maya.id}'), findsOneWidget);
      await tap(tester, find.text('All').last);
      await tap(tester, key('member-menu-${cast.sam}'));
      expect(find.text('Promote'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
      await tap(tester, key('circle-person-${cast.sam}'));
      expect(key('person-admin'), findsNothing);
      await tap(tester, toggle('person-role-${cast.readers.id}'));
      await changed(tester, c, (now) => now.manifest.rolesOf(cast.sam).isEmpty);
      await tap(tester, toggle('person-admin'));
      expect(find.text('Apply changes'), findsOneWidget);
      expect(Circles.instance.bySeed(c.seed)!.manifest.adminGrants, isNot(contains(cast.sam)));
      await tap(tester, find.text('Apply changes'));
      await changed(tester, c, (now) => now.manifest.adminGrants.containsKey(cast.sam));
      expect(Circles.instance.bySeed(c.seed)!.manifest.adminGrants, contains(cast.maya.id));
    });

    testWidgets('assigning another role to an existing admin is reviewed before it changes', (tester) async {
      final cast = _Cast();
      final c = await join(tester, cast);
      await pump(
        tester,
        CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.members),
        size: wide,
      );
      await tap(tester, key('circle-person-${cast.maya.id}'));
      await tap(tester, toggle('person-role-${cast.readers.id}'));
      expect(find.textContaining('New roles'), findsOneWidget);
      expect(Circles.instance.bySeed(c.seed)!.manifest.rolesOf(cast.maya.id), hasLength(1));
      await tap(tester, find.text('Apply changes'));
      await changed(tester, c, (now) => now.manifest.rolesOf(cast.maya.id).length == 2);
    });

    testWidgets('a space keeps its grouping and slow mode when its name and kind change', (tester) async {
      final cast = _Cast();
      final c = await join(tester, cast);
      final seed = cast.lounge.seed;
      CircleSpace space(Circle now) => now.spaces.singleWhere((s) => s.seed == seed);
      await pump(
        tester,
        CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.spaces),
        size: wide,
      );
      await tap(tester, key('circle-settings-space-$seed'));
      await tap(tester, key('space-heading'));
      await words(tester, 'Meetups');
      await changed(tester, c, (now) => space(now).section == 'Meetups');
      await tap(tester, key('space-slow'));
      await tap(tester, find.text('One message every 5 seconds'));
      await changed(tester, c, (now) => slowModeOf(space(now)) == 5);
      await tap(tester, key('space-rename'));
      await words(tester, 'Planning');
      await changed(tester, c, (now) => space(now).name == 'Planning');
      await tap(tester, key('space-kind'));
      await tap(tester, find.text('Make it text'));
      await changed(tester, c, (now) => space(now).kind == SpaceKind.text);
      final kept = space(Circles.instance.bySeed(c.seed)!);
      expect(kept.section, 'Meetups');
      expect(slowModeOf(kept), 5);
    });

    testWidgets('an invite copies the full local link and rejects invalid words before contacting the relay', (tester) async {
      final cast = _Cast();
      final c = await join(tester, cast);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      await pump(
        tester,
        CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.invite),
        size: wide,
      );
      await tap(tester, key('circle-copy-link'));
      expect(copied, c.link);
      expect(find.text('Invite link copied'), findsOneWidget);
      await tap(tester, key('circle-word-choose'));
      await words(tester, 'a');
      expect(find.textContaining('A word is 3 to 32'), findsOneWidget);
      expect(Circles.instance.bySeed(c.seed)!.inviteWord, isNull);
    });

    for (final deleting in [true, false]) {
      final action = deleting ? 'Delete' : 'Leave';
      testWidgets('$action circle requires confirmation and removes the right local circle', (tester) async {
        final cast = _Cast();
        final c = await join(tester, cast, as: deleting ? null : cast.maya);
        final other = (await tester.runAsync(_Cast().circle))!;
        Circles.instance.join(other);
        await pump(
          tester,
          CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.members),
          size: wide,
        );
        await tap(tester, key(deleting ? 'circle-delete' : 'circle-leave'));
        expect(find.textContaining('$action Book Club?'), findsOneWidget);
        expect(Circles.instance.bySeed(c.seed), isNotNull);
        await tap(tester, find.text('$action circle').last);
        await _until(tester, () => Circles.instance.bySeed(c.seed) == null);
        await settle(tester);
        expect(Circles.instance.bySeed(c.seed), isNull);
        expect(Circles.instance.bySeed(other.seed), isNotNull);
        expect(find.text('You left this circle.'), findsOneWidget);
      });
    }
  });
}
