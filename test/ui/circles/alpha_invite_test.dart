import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/circles/alpha_invite.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/shell/whats_new.dart' show changelogSeenKey;
import 'package:ghost_messaging/voice/voice.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart' show ListPhone, loadSheet, pumpScreen, settle;
import '../../support/space_call_harness.dart';

/// The banner asking someone new into the alpha testers' circle: who is new, which circle it is, and how it goes. Its
/// picture is written to build/shots/alpha-invite-*.png with --update-goldens.
void main() {
  late Circle alpha;

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    final owner = NetKeys.generate();
    final key = NetCrypto.hex(owner.public);
    alpha = Circle(seed: 'a7' * 32, owner: key, manifest: CircleManifest(owner: key, version: 1, name: 'Alpha Testers', hue: 'indigo', spaces: [CircleSpace(seed: 'b2' * 32, name: 'general', kind: SpaceKind.text)]));
  });
  tearDown(() async {
    Circles.instance.signerOverride = null;
    await Circles.instance.clear();
  });

  test('App Store installs skip alpha invitations, including ones pending before restore', () {
    StoreBuild.testAs(true);
    addTearDown(() => StoreBuild.testAs(null));
    final fresh = AppState();
    alphaInviteForNewInstall(fresh);
    expect(alphaInviteIsDue(fresh), isFalse);
    expect(fresh.choice(alphaInviteKey, ''), isEmpty);
    final restored = AppState()..set(alphaInviteKey, alphaInviteDue);
    expect(alphaInviteIsDue(restored), isFalse);
    StoreBuild.testAs(false);
    expect(alphaInviteIsDue(restored), isTrue);
  });

  test('who is new: an install that has never been told what\'s new, or one marked new at its first start; nobody twice', () {
    final fresh = AppState();
    expect(alphaInviteIsDue(fresh), isTrue);
    expect(fresh.choice(alphaInviteKey, ''), alphaInviteDue);
    // An install that ran a build before this one is not new, and stays so.
    final old = AppState()..set(changelogSeenKey, '0.12.60');
    expect(alphaInviteIsDue(old), isFalse);
    expect(old.choice(alphaInviteKey, ''), alphaInviteDone);
    alphaInviteForNewInstall(old);
    expect(alphaInviteIsDue(old), isFalse, reason: 'decided once');
    // The first start's mark (lib/app/first_start.dart) holds though it then says the notes are seen.
    final walked = AppState();
    alphaInviteForNewInstall(walked);
    walked.set(changelogSeenKey, '0.12.68');
    expect(alphaInviteIsDue(walked), isTrue);
  });

  testWidgets('opening an invite on first launch keeps the new card above deferred invites and joined circles', (tester) async {
    final circles = Circles.instance;
    final later = Circle(seed: '4' * 64, owner: '', manifest: CircleManifest(owner: '', name: 'Climbing', hue: 'green'));
    final now = Circle(seed: '5' * 64, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Film Night', hue: 'rose'));
    await circles.join(alpha);
    await circles.offerLink(later.link);
    await circles.laterInvite(later.seed);
    await circles.offer(now, from: 'Maya Chen');

    final state = AppState()..set(NavStyle.pref, NavStyle.classic.name);
    ListPhone(const []).install();
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), state);
    expect(state.choice(alphaInviteKey, ''), alphaInviteDue);
    expect(find.text('Maya Chen invited you to Film Night'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('circle-invite-banner-open')));
    await settle(tester);
    expect(find.byKey(const ValueKey('circle-invite-banner-open')), findsNothing);
    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
    final deferred = top('circle-invite-row-${later.seed}');
    expect(top('circle-invite-card-${now.seed}'), lessThan(deferred));
    expect(top('circle-row-${alpha.seed}'), greaterThan(deferred));
    expect(circles.all.map((c) => c.name), ['Alpha Testers']);
  });

  testWidgets('deciding and dismissing the invite leaves the rest of the app in place', (tester) async {
    final h = await SpaceHarness.load(tester);
    var builds = 0;
    late AppState state;
    final page = Stack(children: [
      Builder(builder: (context) {
        state = AppState.of(context);
        builds++;
        return Text(state.theme);
      }),
      AlphaInviteBanner(resolve: (_) async => alpha.link, named: () => true),
    ]);
    await h.shoot(tester, page, 'alpha-invite-local', dir: '../build/shots');
    expect(state.choice(alphaInviteKey, ''), alphaInviteDue);
    expect(builds, 1);
    await tester.tap(find.byKey(const ValueKey('alpha-invite-close')));
    await tester.pump();
    expect(state.choice(alphaInviteKey, ''), alphaInviteDone);
    expect(find.byKey(const ValueKey('alpha-invite-banner')), findsNothing);
    expect(builds, 1);

    // A display preference is still observed by the sibling.
    state.setTheme('dark');
    await tester.pump();
    expect(find.text('dark'), findsOneWidget);
    expect(builds, 2);
  });

  testWidgets('the banner names the circle the word is, across the whole width; Join joins it, and it is not asked again', (tester) async {
    final h = await SpaceHarness.load(tester);
    final asked = <String>[];
    Future<String?> resolve(String word) async {
      asked.add(word);
      return alpha.link;
    }

    final page = Align(alignment: Alignment.topCenter, child: AlphaInviteBanner(resolve: resolve, named: () => true));
    for (final dark in [true, false]) {
      await h.shoot(tester, page, 'alpha-invite-phone', dark: dark);
    }
    expect(asked, contains(alphaInviteWord));
    expect(find.text('Join Alpha Testers'), findsOneWidget);
    final banner = tester.widget<Container>(find.byKey(const ValueKey('alpha-invite-banner')));
    expect(((banner.decoration as BoxDecoration).border as Border).top, BorderSide.none);
    expect(tester.getSize(find.byKey(const ValueKey('alpha-invite-banner'))).width, SpaceHarness.phone.width);
    await tester.tap(find.byKey(const ValueKey('alpha-invite-join')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(Circles.instance.bySeed(alpha.seed), isNotNull);
    expect(find.byKey(const ValueKey('alpha-invite-banner')), findsNothing);
    // The circle's page is over it now.
    expect(AppState.of(tester.element(find.byType(AlphaInviteBanner, skipOffstage: false))).choice(alphaInviteKey, ''), alphaInviteDone);
  });

  testWidgets('closed, it is gone for good; nobody without a username is asked; no circle with the word, no banner', (tester) async {
    final h = await SpaceHarness.load(tester);
    Widget page({Future<String?> Function(String)? resolve, bool named = true}) =>
        Align(alignment: Alignment.topCenter, child: AlphaInviteBanner(resolve: resolve ?? (_) async => alpha.link, named: () => named));
    await h.shoot(tester, page(named: false), 'alpha-invite-unnamed', dir: '../build/shots');
    expect(find.byKey(const ValueKey('alpha-invite-banner')), findsNothing);
    await h.shoot(tester, page(resolve: (_) async => null), 'alpha-invite-none', dir: '../build/shots');
    expect(find.byKey(const ValueKey('alpha-invite-banner')), findsNothing);
    await h.shoot(tester, page(), 'alpha-invite-close', dir: '../build/shots');
    expect(find.byKey(const ValueKey('alpha-invite-banner')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('alpha-invite-close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('alpha-invite-banner')), findsNothing);
    expect(Circles.instance.bySeed(alpha.seed), isNull);
    expect(AppState.of(tester.element(find.byType(AlphaInviteBanner))).choice(alphaInviteKey, ''), alphaInviteDone);
  });
}
