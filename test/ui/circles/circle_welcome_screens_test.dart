import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/ui/circles/circle_settings.dart';
import 'package:ghost_messaging/ui/circles/circle_welcome.dart';
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/common/common.dart' show GhostPage;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/people/invite_people.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/voice/space_facts.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart' show settle;
import '../../support/space_call_harness.dart';
import '../../support/space_store.dart';

/// Welcome messages, the welcome space and read-only spaces on the screen: the welcome card atop the welcome space, a
/// member's read-only space (no box), an admin's
/// (the box, and a line saying everyone else reads), the system space's lines, and Circle settings › Welcome and a
/// space's Read-only switch. Pictures on a phone and a computer, light and dark: run with --update-goldens and they are
/// written to build/shots/circle-welcome-*.png.

Future<CircleManifest> _sign(CircleManifest m, NetKeys k) => m.signedBy(k.id, k.public, (b) async => NetCrypto.sign(k, b));

class _Route implements VoiceRoute {
  _Route(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

void main() {
  late NetKeys owner, admin, member;
  final news = CircleSpace(seed: 'a1' * 32, name: 'announcements', kind: SpaceKind.text, section: 'Info', extra: const {'rdo': true});
  final log = CircleSpace(seed: 'a2' * 32, name: 'system', kind: SpaceKind.text, order: 1, section: 'Info', extra: const {'rdo': true});
  final welcome = CircleSpace(seed: 'a3' * 32, name: 'welcome', kind: SpaceKind.text, order: 2, section: 'Info');
  final general = CircleSpace(seed: 'b2' * 32, name: 'general', kind: SpaceKind.text, order: 3, section: 'Chat');
  const words = 'Welcome, {name}! Say hello in # general, read # announcements for news, and be kind.';

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });
  tearDown(() async {
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
  });

  /// The circle, joined here as [as]: its owner, Maya an admin, and Sam (a member).
  Future<Circle> join(WidgetTester tester, NetKeys as) async {
    final ownerKey = NetCrypto.hex(owner.public);
    final grants = {admin.id: NetCrypto.hex(NetCrypto.sign(owner, grantMessage(ownerKey, admin.id)))};
    final gs = NetCrypto.hex(NetCrypto.sign(owner, grantsMessage(ownerKey, 1, grants)));
    final base = CircleManifest(owner: ownerKey, version: 1, name: 'Night Owls', hue: 'indigo', spaces: [news, log, welcome, general], adminGrants: grants, grantsVersion: 1, grantsSig: gs);
    final m = (await tester.runAsync(() => _sign(base.next(extra: base.withWelcome(text: words, space: welcome.seed)..addAll(base.next().withSystemSpace(log.seed))), owner)))!;
    final c = Circle(seed: 'c3' * 32, owner: ownerKey, manifest: m);
    Circles.instance.signerOverride = KeysSigner(as);
    await Circles.instance.join(c);
    Circles.instance.noteSeen(c, {admin.id: 'Maya Chen', member.id: 'Sam Rivera'});
    return Circles.instance.bySeed(c.seed)!;
  }

  /// [space]'s chat as [me] sees it, with [said] in it.
  Future<HangoutRoom> roomOf(Circle c, CircleSpace space, NetKeys me, String name, List<HangoutMessage> said) async {
    final channel = c.channelOf(space);
    final store = MemoryHangoutStore()
      ..keepRoster(channel.chatRoom, Roster.first(channel.owner))
      ..keepMessages(channel.chatRoom, said);
    final room = HangoutRoom(channel: channel, route: _Route(me.id), name: name, signer: KeysSigner(me), store: store)..facts = () => factsFrom(Circles.instance, channel);
    await room.setReadOnly(Circles.instance.readOnlyRoomFor(channel));
    await room.open();
    return room;
  }

  final at = DateTime(2026, 11, 20, 9, 30).millisecondsSinceEpoch;
  HangoutMessage said(String id, NetKeys from, String name, String text, int minutes) => HangoutMessage(id: id, from: from.id, name: name, text: text, at: at + minutes * 60000);

  testWidgets('a newcomer: the welcome space starts with the welcome, addressed to them', (tester) async {
    owner = NetKeys.generate();
    admin = NetKeys.generate();
    member = NetKeys.generate();
    final h = await SpaceHarness.load(tester);
    final c = await join(tester, member);
    expect(Circles.instance.landingOf(c)?.seed, welcome.seed);
    final room = await roomOf(c, welcome, member, 'Sam Rivera', [said('w1', admin, 'Maya Chen', 'Hi Sam, glad you made it!', 2)]);
    for (final (size, label) in [(SpaceHarness.phone, 'phone'), (SpaceHarness.computer, 'computer')]) {
      for (final dark in [false, true]) {
        await h.shoot(tester, GhostPage(title: '# welcome', body: HangoutChat(room: room)), 'circle-welcome-space-$label', size: size, dark: dark);
      }
    }
    expect(find.byKey(const ValueKey('circle-welcome-card')), findsOneWidget);
    expect(find.text('Welcome to Night Owls'), findsOneWidget);
    expect(find.text('Welcome, Sam Rivera! Say hello in # general, read # announcements for news, and be kind.'), findsOneWidget);
    expect(find.byKey(const ValueKey('read-only-foot')), findsNothing, reason: 'the welcome space is open to everyone');
    expect(find.byType(EditableText), findsOneWidget);
    await tester.runAsync(room.close);
  });

  testWidgets('a member in a read-only space reads, with no box; an admin writes, told everyone else reads', (tester) async {
    owner = NetKeys.generate();
    admin = NetKeys.generate();
    member = NetKeys.generate();
    final h = await SpaceHarness.load(tester);
    var c = await join(tester, member);
    final posts = [
      said('n1', owner, 'Night Owls', 'Book club moves to Friday at 8.', 0),
      said('n2', admin, 'Maya Chen', 'New rule: spoilers go in # spoilers, behind a tag.', 40),
    ];
    var room = await roomOf(c, news, member, 'Sam Rivera', posts);
    for (final (size, label) in [(SpaceHarness.phone, 'phone'), (SpaceHarness.computer, 'computer')]) {
      for (final dark in [false, true]) {
        await h.shoot(tester, GhostPage(title: '# announcements', body: HangoutChat(room: room)), 'circle-welcome-read-only-member-$label', size: size, dark: dark);
      }
    }
    expect(find.byKey(const ValueKey('read-only-foot')), findsOneWidget);
    expect(find.text('Only admins can post in # announcements.'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing, reason: 'no box');
    await tester.runAsync(room.close);
    await tester.runAsync(Circles.instance.clear);

    c = await join(tester, admin);
    room = await roomOf(c, news, admin, 'Maya Chen', posts);
    for (final (size, label) in [(SpaceHarness.phone, 'phone'), (SpaceHarness.computer, 'computer')]) {
      await h.shoot(tester, GhostPage(title: '# announcements', body: HangoutChat(room: room)), 'circle-welcome-read-only-admin-$label', size: size);
    }
    expect(find.byKey(const ValueKey('read-only-admin')), findsOneWidget);
    expect(find.byType(EditableText), findsOneWidget);
    await tester.runAsync(room.close);
  });

  testWidgets('the system space: joins, removals and admins among the admins\' posts, read-only for everyone else', (tester) async {
    owner = NetKeys.generate();
    admin = NetKeys.generate();
    member = NetKeys.generate();
    final h = await SpaceHarness.load(tester);
    final c = await join(tester, member);
    final sam = NetKeys.generate().id, riley = NetKeys.generate().id;
    final circles = Circles.instance, now = DateTime.now().millisecondsSinceEpoch;
    await circles.heardJoined(c, admin.id, 'Maya Chen', now - 3 * 60000);
    await circles.heardJoined(c, sam, 'Sam Rivera', now - 2 * 60000);
    await circles.heardJoined(c, riley, 'Riley', now - 60000);
    // The owner makes Maya an admin again, and bans Riley.
    Future<void> grants(int number, Map<String, String> all, List<String> banned) async {
      final m = circles.bySeed(c.seed)!.manifest;
      final next = m.next(adminGrants: all, grantsVersion: number, grantsSig: NetCrypto.hex(NetCrypto.sign(owner, grantsMessage(m.owner, number, all))), extra: {...m.extra, 'rm': banned});
      await circles.heard(c, owner.id, {'t': 'circle', 'm': (await _sign(next, owner)).toJson()});
    }

    await grants(2, const {}, const []);
    await grants(3, c.manifest.adminGrants, [riley]);
    final room = await roomOf(c, log, member, 'Jo Park', [said('s1', admin, 'Maya Chen', 'Riley was removed for spam. Report anything odd to an admin.', 52)]);
    for (final (size, label) in [(SpaceHarness.phone, 'phone'), (SpaceHarness.computer, 'computer')]) {
      for (final dark in [false, true]) {
        await h.shoot(tester, GhostPage(title: '# system', body: HangoutChat(room: room)), 'circle-welcome-system-$label', size: size, dark: dark);
      }
    }
    expect(find.text('Sam Rivera joined the circle'), findsOneWidget);
    expect(find.text('Maya Chen is now an admin'), findsOneWidget);
    expect(find.text('Riley was banned from the circle'), findsOneWidget);
    expect(find.text('System messages. Only admins can post in # system.'), findsOneWidget);
    await tester.runAsync(room.close);
  });

  testWidgets('with nothing chosen the general chat says who joined, and no other space does', (tester) async {
    owner = NetKeys.generate();
    admin = NetKeys.generate();
    member = NetKeys.generate();
    final h = await SpaceHarness.load(tester);
    final c = await join(tester, member);
    expect([c.manifest.extra['gr'], c.manifest.greetSpace], [null, general.seed]);
    final riley = NetKeys.generate().id;
    Circles.instance.heardJoined(c, riley, 'Riley', DateTime.now().millisecondsSinceEpoch + 60000);
    final room = await roomOf(c, general, member, 'Sam Rivera', const []);
    await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'circle-welcome-greet-default', dark: false);
    expect(find.text('Riley just joined. Say hello!'), findsOneWidget);
    expect(find.byKey(ValueKey('greet-wave-$riley')), findsOneWidget);
    await tester.runAsync(room.close);
  });

  testWidgets('the greeting space: a line for each newcomer asks for a welcome, and Wave sends one, once', (tester) async {
    owner = NetKeys.generate();
    admin = NetKeys.generate();
    member = NetKeys.generate();
    final h = await SpaceHarness.load(tester);
    var c = await join(tester, member);
    final m = (await tester.runAsync(() => _sign(c.manifest.next(extra: c.manifest.withGreetSpace(general.seed)), owner)))!;
    await Circles.instance.join(Circle(seed: c.seed, owner: c.owner, manifest: m));
    c = Circles.instance.bySeed(c.seed)!;
    expect(c.manifest.greetSpace, general.seed);
    final riley = NetKeys.generate().id;
    final soon = DateTime.now().millisecondsSinceEpoch + 60000;
    Circles.instance.heardJoined(c, riley, 'Riley', soon);
    final room = await roomOf(c, general, member, 'Sam Rivera', [HangoutMessage(id: 'g1', from: admin.id, name: 'Maya Chen', text: 'Morning, owls', at: soon - 30000)]);
    for (final dark in [true, false]) {
      await h.shoot(tester, GhostPage(title: '# general', body: HangoutChat(room: room)), 'circle-welcome-greet-phone', dark: dark);
    }
    expect(find.text('Riley just joined. Say hello!'), findsOneWidget);
    expect(find.text('Riley joined the circle'), findsNothing, reason: 'the system space\'s own line is not this one');
    await tester.tap(find.byKey(ValueKey('greet-wave-$riley')));
    await settle(tester);
    expect(room.timeline.map((x) => x.text), contains('Welcome, Riley! 👋'));
    expect(find.byKey(ValueKey('greet-wave-$riley')), findsNothing, reason: 'waved once');
    await tester.runAsync(room.close);
  });

  group('settings', () {
    late TokenSheet sheet;

    Future<void> pump(WidgetTester tester, Widget page, {required Size size, bool dark = false, String key = ''}) async {
      tester.view.physicalSize = size * 2.0;
      tester.view.devicePixelRatio = 2.0;
      tester.view.padding = size.width < 720 ? const FakeViewPadding(top: 48, bottom: 32) : FakeViewPadding.zero;
      addTearDown(tester.view.reset);
      final state = AppState()..setTheme(dark ? 'dark' : 'light');
      await tester.pumpWidget(AppScope(
        state: state,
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

    Future<void> until(WidgetTester tester, bool Function() ok) async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    group('welcome and membership actions', () {
      const wide = Size(1230, 1190);
      final cs = Circles.instance;
      Finder key(String name) => find.byKey(ValueKey(name));
      Future<Circle> start(WidgetTester tester, {bool bevel = false, bool edit = true}) async {
        owner = NetKeys.generate();
        admin = NetKeys.generate();
        member = NetKeys.generate();
        final h = await SpaceHarness.load(tester);
        sheet = bevel ? TokenSheet.kept([...h.sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : h.sheet;
        return join(tester, edit ? owner : member);
      }

      testWidgets('saving a landing space preserves newer welcome text from a second editor', (tester) async {
        final c = await start(tester);
        await pump(
          tester,
          CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.welcome),
          size: wide,
        );
        await tap(tester, key('circle-welcome-space'));
        const revised = 'Meet us in the reading room';
        expect(await cs.setWelcome(c, text: revised, space: welcome.seed), isTrue);
        await settle(tester);
        await tap(tester, find.text('# general').last);
        await until(tester, () => cs.bySeed(c.seed)!.manifest.welcomeSpace == general.seed);
        final published = cs.bySeed(c.seed)!.manifest;
        expect(published.welcomeSpace, general.seed);
        expect(published.welcomeText, revised);
      });

      testWidgets('welcome text, landing space, greeting and system notices are independently editable', (tester) async {
        final c = await start(tester);
        CircleManifest current() => cs.bySeed(c.seed)!.manifest;
        await pump(
          tester,
          CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.welcome),
          size: wide,
        );
        await tap(tester, key('circle-welcome-text'));
        expect(tester.widget<CircleWelcomeWords>(find.byType(CircleWelcomeWords)).usagePage, 'circle/welcome');
        final field = key('circle-welcome-field');
        await tester.enterText(field, '');
        await settle(tester);
        expect(find.textContaining('Say hello in # general'), findsOneWidget);
        await tester.enterText(field, '  Hello {name}!  ');
        await tap(tester, key('circle-welcome-save'));
        await until(tester, () => current().welcomeText == 'Hello {name}!');
        expect(current().welcomeText, 'Hello {name}!');
        Future<void> setSpace(String row, String name, String? Function() read, String? seed) async {
          await tap(tester, key(row));
          await tap(tester, find.text(name).last);
          await until(tester, () => read() == seed);
          expect(read(), seed, reason: row);
        }

        await setSpace('circle-welcome-space', 'None', () => current().welcomeSpace, null);
        await setSpace('circle-greet-space', '# welcome', () => current().greetSpace, welcome.seed);
        await setSpace('circle-greet-space', 'None', () => current().greetSpace, null);
        await setSpace('circle-system-space', '# general', () => current().systemSpace, general.seed);
        expect(cs.bySeed(c.seed)!.space(general.seed)!.readOnly, isTrue);
        await setSpace('circle-system-space', 'None', () => current().systemSpace, null);
        await tap(tester, key('circle-readonly-${news.seed}'));
        expect(key('space-read-only'), findsOneWidget);
        final back = find.bySemanticsLabel('Back');
        await tap(tester, back.last);
        expect(key('circle-welcome-text'), findsOneWidget);
      });

      testWidgets('the welcome editor reports permission changes before a save', (tester) async {
        final c = await start(tester);
        await pump(
          tester,
          CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.welcome),
          size: wide,
        );
        final previous = c.manifest.welcomeText;
        await tap(tester, key('circle-welcome-text'));
        await tester.enterText(find.byType(EditableText).last, 'A pending change');
        cs.signerOverride = KeysSigner(member);
        await tap(tester, key('circle-welcome-save'));
        expect(cs.bySeed(c.seed)!.manifest.welcomeText, previous);
        expect(find.textContaining("Couldn't change the circle"), findsOneWidget);
        await tester.pump(const Duration(seconds: 7));
      });

      testWidgets('a read-only member can inspect the welcome and relay history without editing', (tester) async {
        final c = await start(tester, edit: false);
        final notes = [
          for (final kind in [
            SystemNoteKind.blendLeft,
            SystemNoteKind.relayAccepted,
            SystemNoteKind.relayOffered,
            SystemNoteKind.relayWithdrawn,
            SystemNoteKind.relayDeclined,
          ])
            CircleSystemNote(kind: kind, id: 'relay', name: 'Maya', more: 'Books', at: at),
        ];
        final opened = <String>[];
        await pump(
          tester,
          SettingsPaneScope(
            finder: SettingsFinder(),
            child: Builder(
              builder: (context) {
                return SingleChildScrollView(
                  child: Column(
                    children: [
                      ...circleWelcomeSection(context, c, onOpenSpace: opened.add),
                      for (final note in notes) CircleSystemLine(note: note),
                    ],
                  ),
                );
              },
            ),
          ),
          size: wide,
        );
        expect(find.textContaining('Whoever has Change the circle'), findsOneWidget);
        for (final note in notes) {
          expect(key('system-note-${note.kind.wire}-relay-$at'), findsOneWidget);
          expect(find.text(note.line), findsWidgets);
        }
        await tap(tester, key('circle-welcome-text'));
        expect(find.byType(CircleWelcomeWords), findsNothing);
        expect(opened, isEmpty);
      });

      testWidgets('member actions appear on hover and the add button replaces the drawer with an invite', (tester) async {
        final c = await start(tester, bevel: true);
        await pump(
          tester,
          Center(
            child: Builder(
              builder: (context) => GestureDetector(onTap: () => showCircleMembers(context, c), child: const Text('View member list')),
            ),
          ),
          size: wide,
        );
        await tap(tester, find.text('View member list'));
        expect(find.byType(CircleMembersList), findsOneWidget);
        final row = key('circle-member-${member.id}');
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(row));
        await settle(tester);
        await tap(tester, find.bySemanticsLabel('Actions for Sam Rivera'));
        expect(find.text('Check access'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await settle(tester);
        await tap(tester, key('members-add-people'));
        await settle(tester);
        expect(find.byType(CircleMembersList), findsNothing);
        expect(find.byType(InvitePeopleSheet), findsOneWidget);
      });

      testWidgets('a stale members aside can be closed after the circle was removed', (tester) async {
        await start(tester, bevel: true);
        var closed = false;
        await pump(
          tester,
          CircleMembersAside(seed: 'missing', onClose: () => closed = true),
          size: wide,
        );
        expect(find.text('You left this circle.'), findsOneWidget);
        await tap(tester, key('members-close'));
        expect(closed, isTrue);
      });
    });

    testWidgets('Circle settings › Welcome, and a space made read-only from its settings', (tester) async {
      owner = NetKeys.generate();
      admin = NetKeys.generate();
      member = NetKeys.generate();
      await SpaceHarness.load(tester);
      sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      installSettingsStyles(sheet);
      final c = await join(tester, owner);
      for (final wide in [false, true]) {
        for (final dark in [false, true]) {
          await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.welcome), size: wide ? const Size(1180, 900) : const Size(412, 892), dark: dark, key: 'welcome');
          expect(find.byKey(const ValueKey('circle-view-welcome')), findsOneWidget);
          if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/circle-welcome-settings-${wide ? 'wide' : 'phone'}-${dark ? 'dark' : 'light'}.png'));
        }
      }
      expect(find.text('Welcome space'), findsOneWidget);
      expect(find.text('# welcome'), findsWidgets);
      expect(find.text('# system'), findsWidgets);
      expect(find.byKey(ValueKey('circle-readonly-${news.seed}')), findsOneWidget);

      // # general made read-only from its own settings, on a wide window.
      await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.spaces), size: const Size(1180, 900), key: 'spaces');
      await tap(tester, find.byKey(ValueKey('circle-settings-space-${general.seed}')));
      expect(find.byKey(const ValueKey('space-read-only')), findsOneWidget);
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/circle-welcome-space-read-only-wide-light.png'));
      await tap(tester, find.descendant(of: find.byKey(const ValueKey('space-read-only')), matching: find.byType(GlacierSwitch)));
      await until(tester, () => Circles.instance.bySeed(c.seed)!.space(general.seed)!.readOnly);
      expect(Circles.instance.bySeed(c.seed)!.space(general.seed)!.readOnly, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a member sees the welcome settings without a way to change them', (tester) async {
      owner = NetKeys.generate();
      admin = NetKeys.generate();
      member = NetKeys.generate();
      await SpaceHarness.load(tester);
      sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      installSettingsStyles(sheet);
      final c = await join(tester, member);
      await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.welcome), size: const Size(412, 892), key: 'member');
      // GMFB-120: a member is shown only what their roles let them change: Invites (everyone may invite), and Leave.
      for (final hidden in ['overview', 'roles', 'plugins', 'members', 'welcome', 'spaces']) {
        expect(find.byKey(ValueKey('circle-settings-tab-$hidden')), findsNothing, reason: '$hidden is not a member\'s to change');
      }
      expect(find.byKey(const ValueKey('circle-settings-tab-invite')), findsOneWidget);
      expect(find.byKey(const ValueKey('circle-leave')), findsOneWidget);
      // Wide, asked for Welcome: the first section shown instead.
      await pump(tester, CircleSettingsPage(seed: c.seed, section: CircleSettingsSection.welcome), size: const Size(1180, 900), key: 'member-wide');
      expect(find.byKey(const ValueKey('circle-settings-invite')), findsOneWidget);
      expect(find.byKey(const ValueKey('circle-settings-welcome')), findsNothing);
    });
  });
}
