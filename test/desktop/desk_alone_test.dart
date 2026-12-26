import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/main.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/review_sync.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart' show MacChrome;
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/ui/desk_title_bar.dart';
import 'package:ghost_messaging/desktop/ui/link_offer.dart';
import 'package:ghost_messaging/desktop/ui/shell.dart';
import 'package:ghost_messaging/desktop/ui/wizard.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/voice.dart' show SpaceKind;
import 'package:glacier/glacier.dart';

import '../support/call_crowd.dart';

/// A computer with no phone linked: a username, then linking offered and passed by, then the app; linking from
/// Settings opens the app again on the phone.
class _Store implements LinkStore {
  PairedPhone? kept;
  @override
  Future<PairedPhone?> load() async => kept;
  @override
  Future<void> save(PairedPhone phone) async => kept = phone;
  @override
  Future<void> clear() async => kept = null;
}

class _Link extends PhoneLink {
  _Link() : super(store: _Store(), name: 'Test Mac', app: '0.9.3');
  void linked(PairedPhone? p) {
    phone = p;
    notifyListeners();
  }
}

/// Simulate the Review reset boundary without starting another app instance.
class _Review extends ReviewSync {
  _Review(super.profile);

  final restarts = <bool>[];
  List<Object?> saved = const [];

  @override
  Future<List<Object?>> savedMemberships(String account, String device) async {
    return account == 'account' ? saved : [];
  }

  @override
  Future<void> request(Future<bool> Function() restart, {bool roomsOnly = false}) async {
    restarts.add(roomsOnly);
    throw StateError('Cannot restart during a widget test');
  }
}

void main() {
  late Directory dir;
  setUp(() {
    // Made here, for what it writes to be waited for in any test.
    SpaceHistory.instance;
    dir = Directory.systemTemp.createTempSync('ghost-desk-alone');
  });
  tearDown(() {
    Sms.standalone = false;
    Sms.phoneTexts = false;
    DeskTitleBar.setup.value = false;
    dir.deleteSync(recursive: true);
  });

  Future<({_Link link, DeskStore store, int Function() restarts})> open(WidgetTester tester, {String? username, Size size = const Size(1100, 740), PairedPhone? phone, ReviewSync? review, bool signedIn = true}) async {
    tester.view.physicalSize = size * 2.0;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(sheet);
    late final StandaloneCalls own;
    await tester.runAsync(() => (own = StandaloneCalls(Directory('${dir.path}/standalone'), keychain: false)).load());
    Sms.calls = own;
    Sms.standalone = true;
    final meStore = MemoryMeStore();
    if (username != null) meStore.set('me_username', username);
    await tester.runAsync(() => Me.instance.start(meStore, ValueNotifier(0), () => null));
    addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
    final store = DeskStore(dir, keychain: false);
    final link = _Link();
    // A phone linked before the app opens, as lib/desktop/main.dart has it from the pairing kept.
    if (phone != null) link.linked(phone);
    var restarts = 0;
    final state = AppState();
    if (review != null && signedIn) state.set('acct_address', 'account');
    await tester.pumpWidget(DesktopApp(review: review, sheet: sheet, state: state, link: link, calls: LinkCalls(link, store), store: store, relaunch: () async => restarts++));
    await settle(tester);
    return (link: link, store: store, restarts: () => restarts);
  }

  group('Review recovery', () {
    late bool strip;
    late _Review review;
    final button = find.byKey(const ValueKey('review-resync'));
    setUp(() {
      strip = MacChrome.stripEnabled;
      MacChrome.stripEnabled = true;
      review = _Review(dir);
    });

    tearDown(() async {
      MacChrome.stripEnabled = strip;
      Voice.instance.session = null;
      Account.instance.lastListError = null;
      await Circles.instance.clear();
    });

    testWidgets('launch failures and signed-out recovery explain what to do', (tester) async {
      review.error = 'Could not replay rooms';
      await open(tester, username: 'reader', review: review, signedIn: false);
      expect(find.text(review.error!), findsOneWidget);
      await tester.tap(button);
      await settle(tester);
      expect(find.textContaining('Sign in to an Uplink account'), findsOneWidget);
      expect(review.restarts, isEmpty);
    });

    testWidgets('an active call blocks a restart without dismissing the app', (tester) async {
      await open(tester, username: 'reader', review: review);
      Voice.instance.session = crowdSession(2);
      await tester.tap(button);
      await settle(tester);
      expect(find.textContaining('Leave the call'), findsOneWidget);
      expect(review.restarts, isEmpty);
      expect(find.byType(AppShell), findsOneWidget);
    });

    testWidgets('saved memberships can be restored before replaying just rooms', (tester) async {
      Account.instance.lastListError = AccountError('Too many requests');
      await open(tester, username: 'reader', review: review);
      await tester.tap(button);
      await settle(tester);
      expect(find.textContaining('Account request limit reached'), findsOneWidget);
      await tester.tap(find.text('Use saved circle memberships'));
      await settle(tester);
      expect(find.textContaining('No saved circle memberships'), findsOneWidget);
      final circle = Circle(
        seed: '4' * 64, owner: '',
        manifest: CircleManifest(owner: '', version: 1, name: 'Team', hue: 'indigo', icon: 'sparkles', spaces: [
          CircleSpace(seed: '4a' * 32, name: 'General', kind: SpaceKind.text),
        ]),
      );
      review.saved = [circle.toJson()];
      await tester.tap(button);
      await settle(tester);
      await tester.tap(find.text('Use saved circle memberships'));
      await settle(tester);
      expect(Circles.instance.bySeed(circle.seed)?.name, 'Team');
      expect(find.textContaining('Using saved memberships'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Close sync monitor'));
      await settle(tester);
      await tester.tap(button);
      await settle(tester);
      await tester.tap(find.text('Replay circles and spaces only'));
      // The space's history goes to the disk first.
      for (var i = 0; i < 5 && review.restarts.isEmpty; i++) {
        await settle(tester);
      }
      expect(review.restarts, [true]);
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('Could not restart Review. Try again.'), findsOneWidget);
      await tester.tap(button);
      await settle(tester);
      await tester.tap(find.text('Clear cache and restart'));
      await settle(tester);
      expect(review.restarts, [true, false]);
      expect(find.byType(AppShell), findsOneWidget);
    });
  });

  testWidgets('Review confirms a restart and shows the monitor immediately on a cold launch', (tester) async {
    final strip = MacChrome.stripEnabled;
    addTearDown(() => MacChrome.stripEnabled = strip);
    MacChrome.stripEnabled = true;
    final review = ReviewSync(dir)..watching = true;
    await open(tester, username: 'reader', review: review);
    expect(find.byKey(const ValueKey('sync-watch')), findsOneWidget);
    expect(find.textContaining('Discord servers'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Close sync monitor'));
    await settle(tester);
    expect(find.byKey(const ValueKey('sync-watch')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('review-resync')));
    await settle(tester);
    expect(find.text('Clear cache and restart'), findsOneWidget);
    expect(find.text('Use saved circle memberships'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.text('Clear cache and restart'), findsNothing);
    expect(find.byType(AppShell), findsOneWidget);
  });

  testWidgets('the welcome fits the 9:10 desktop sign-in window', (tester) async {
    await open(tester, size: const Size(684, 760));
    expect(find.byType(StandaloneWelcome), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
  });

  testWidgets('first a username, said in a computer\'s words', (tester) async {
    await open(tester);
    expect(find.byType(StandaloneWelcome), findsOneWidget);
    // Only a username.
    expect(find.byKey(const ValueKey('welcome-username')), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-password')), findsNothing);
    // A friend's invite code is optional and opens on request.
    expect(find.byType(GlacierInput), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-add-referral')), findsOneWidget);
    expect(find.byType(PairWizard), findsNothing, reason: 'no phone is asked for before anything else');
    expect(find.text('Choose a username'), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-sign-in')), findsOneWidget);
    expect(find.byType(SignInScreen), findsNothing);
    // The title strip holds none of the app's buttons (Stardust, Share feedback, the pills, Back) over signing up,
    // nor over signing in.
    expect(DeskTitleBar.setup.value, isTrue);
    await tester.ensureVisible(find.byKey(const ValueKey('welcome-sign-in')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('welcome-sign-in')));
    await settle(tester);
    expect(find.byType(SignInScreen), findsOneWidget);
    expect(DeskTitleBar.setup.value, isTrue);
    await tester.tap(find.text('Sign up'));
    await settle(tester);
    expect(find.byType(StandaloneWelcome), findsOneWidget);
  });

  // No offer to link a phone after the username: the
  // app opens, and Settings › Your phone links one whenever it is wanted.
  testWidgets('with a username the app opens at once, no phone offered; Settings › Your phone links one later', (tester) async {
    final o = await open(tester, username: 'matt');
    expect(find.byType(DeskShell), findsOneWidget);
    final shell = tester.element(find.byType(AppShell).hitTestable());
    expect(shell.tokens.attrs['theme-preset'], 'orbit');
    expect(shell.tokens.color('glacier-bg').toARGB32(), 0xff121418);
    expect(find.textContaining('phone isn'), findsNothing, reason: 'nothing says a phone is missing');
    expect(DeskTitleBar.setup.value, isFalse, reason: 'the app\'s buttons are on the title strip over the app');
    tester.state<AppShellState>(find.byType(AppShell)).settings('phone');
    await settle(tester);
    expect(find.text('Link an Android phone'), findsWidgets);
    o.link.linked(PairedPhone(id: 'd387c0690aec58b7', name: 'Galaxy Z Fold8', key: NetCrypto.randomBytes(32), mode: 'both', relay: 'wss://gogho.st/relay', since: DateTime.now()));
    await settle(tester);
    expect(find.byType(LinkRestarting), findsOneWidget);
    expect(DeskTitleBar.setup.value, isTrue, reason: 'and off it while the app opens again on the phone');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1000)));
    await tester.pump(const Duration(seconds: 1));
    expect(o.restarts(), 1);
  });

  // Linked, it stays itself: opened with its phone
  // linked, the app opens at once and never again on its own; unlinked, it opens again, on its own.
  testWidgets('opened with a phone linked for its texts: the app at once, no restart; unlinked, it opens again on its own', (tester) async {
    Sms.phoneTexts = true;
    final o = await open(tester, username: 'matt', phone: PairedPhone(id: 'd387c0690aec58b7', name: 'Galaxy Z Fold8', key: NetCrypto.randomBytes(32), mode: 'both', relay: 'wss://gogho.st/relay', since: DateTime.now()));
    expect(find.byType(DeskShell), findsOneWidget);
    expect(find.byType(LinkRestarting), findsNothing);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1000)));
    await tester.pump(const Duration(seconds: 1));
    expect(o.restarts(), 0, reason: 'a computer already linked opens as itself');
    // Settings › Your phone: the account each is on, said once the phone says.
    tester.state<AppShellState>(find.byType(AppShell)).settings('phone');
    await settle(tester);
    expect(find.text('Your phone\'s account'), findsOneWidget);
    o.link.linked(null);
    await settle(tester);
    expect(find.byType(LinkRestarting), findsOneWidget);
    expect(find.text('Your phone is unlinked'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1000)));
    await tester.pump(const Duration(seconds: 1));
    expect(o.restarts(), 1);
  });
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  // What is written to the folder (the choice to pass linking by) takes real time.
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}
