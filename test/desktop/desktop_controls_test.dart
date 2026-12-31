// A computer's own pages (lib/desktop/ui/desk_settings.dart): the welcome, pairing with a phone and unpairing, the
// storage it uses, and what it says of updates. The pairing runs for real, but no phone is ever dialled.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/desktop/cache.dart';
import 'package:ghost_messaging/desktop/desk.dart';
import 'package:ghost_messaging/desktop/desk_texts.dart';
import 'package:ghost_messaging/desktop/gm_web.dart';
import 'package:ghost_messaging/gm/google_signin_flow.dart';
import 'package:ghost_messaging/platform_info.dart';
import 'package:ghost_messaging/desktop/link/link.dart';
import 'package:ghost_messaging/desktop/main.dart' show DeskHome;
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/ui/desk_settings.dart';
import 'package:ghost_messaging/desktop/ui/desk_title_bar.dart';
import 'package:ghost_messaging/desktop/ui/link_offer.dart';
import 'package:ghost_messaging/desktop/ui/qr.dart';
import 'package:ghost_messaging/desktop/ui/shell.dart' show DeskShell;
import 'package:ghost_messaging/desktop/ui/update_bar.dart';
import 'package:ghost_messaging/desktop/ui/wizard.dart';
import 'package:ghost_messaging/desktop/updates.dart';
import 'package:ghost_messaging/inbox/account_helper.dart' show AccountHelper;
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/kit/settings_kit.dart' show Pick;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../support/list_harness.dart';

class _Store extends DeskStore {
  _Store() : super(Directory('unused'), keychain: false);

  Map<String, String> values = {'relay': 'local-only', 'mode': 'both', 'keep': 'yes'};
  int reads = 0;
  Completer<void>? loading;
  Completer<void>? saving;

  @override
  Future<Map<String, String>> prefs() async {
    reads++;
    await loading?.future;
    return values;
  }

  @override
  Future<void> savePrefs(Map<String, String> prefs, {String? changedKey}) async {
    await saving?.future;
    values = prefs;
  }
}

/// Exercise the real pairing state machine without discovering or dialing a peer.
class _Link extends PhoneLink {
  _Link(_Store store) : super(store: store, name: 'Office', app: '1.2.3');
  int searches = 0;
  bool failUnpair = false;
  Completer<void>? showing;

  @override
  Future<PairingAttempt?> beginPairing({required String mode, required String relay}) async {
    final attempt = await super.beginPairing(mode: mode, relay: relay);
    if (showing case final wait?) await wait.future;
    return attempt;
  }

  @override
  Future<void> look() async => searches++;

  @override
  Future<void> unpair() async {
    if (failUnpair) throw StateError('key unavailable');
    phone = null;
    notifyListeners();
  }

  void changePhase(String phase) {
    attempt!
      ..phase = phase
      ..phoneName = 'Test phone'
      ..code = '123456'
      ..error = 'Phone declined';
    notifyListeners();
  }

  void pair() {
    phone = PairedPhone(
      id: 'phone',
      name: 'Test phone',
      key: Uint8List(32),
      mode: 'both',
      relay: 'wss://relay.invalid',
      since: DateTime(2026),
    );
  }
}

class _Cache extends Fake implements DeskCache {
  var usage = (conversations: 2, bytes: 1572864);
  @override
  Future<({int conversations, int bytes})> size() async => usage;
}

class _Calls extends LinkCalls implements OwnNetworkCalls {
  _Calls(super.link, super.store);
  bool forgotten = false;
  final _cache = _Cache();
  @override
  _Cache get cache => _cache;
  @override
  Future<void> clearKept() async => cache.usage = (conversations: 0, bytes: 0);
  @override
  void forget() => forgotten = true;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'rcs') return {'webPaired': true, 'webConnected': true, 'rcsOn': true, 'phone': 'Phone'} as T;
    return null;
  }
}

class _ManualInstall extends Fake implements LinuxUpdateHost {
  @override
  String get command => 'install example.deb';
}

MacUpdates _update(MacUpdatePhase phase) => MacUpdates.standing(
  installed: const InstalledMac(version: '1.2.3', build: 1, dir: 'unused'),
  phase: phase,
  release: MacRelease(version: '1.2.4', build: 2, sha256: 'ab' * 32, bytes: 120, url: Uri.parse('https://updates.invalid/update')),
  problem: phase == MacUpdatePhase.failed ? 'Offline' : null,
  host: phase == MacUpdatePhase.manual ? _ManualInstall() : null,
);

void main() {
  late _Store store;
  late _Link link;
  late _Calls calls;
  late DeskSettings settings;
  late SettingsModel model;
  late ListPhone phone;
  late SmsCalls previous;
  setUp(() {
    previous = Sms.calls;
    phone = ListPhone([])..install();
    store = _Store();
    link = _Link(store);
    calls = _Calls(link, store);
    settings = DeskSettings(link: link, calls: calls, envPeers: const [Peer('office', 7777)]);
    model = SettingsModel(AppState());
  });
  tearDown(() {
    Sms.calls = previous;
    Sms.phoneTexts = false;
    Sms.standalone = false;
    DeskTitleBar.setup.value = false;
    DeskPhoneAccount.state.value = null;
    GmWeb.instance
      ..standIn = null
      ..carried = false
      ..qr = null
      ..paired = false
      ..connected = false
      ..inactive = false
      ..problem = null;
    model.dispose();
    settings.dispose();
    link.dispose();
  });

  Future<void> mount(WidgetTester tester, Widget screen) async {
    final sheet = await loadSheet(tester);
    installSettingsStyles(sheet);
    await pumpScreen(
      tester,
      sheet,
      DeskScope(
        link: link,
        calls: calls,
        store: store,
        child: Navigator(onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (context, _, _) => screen)),
      ),
      model.app,
      size: const Size(960, 1380),
      platform: 'desktop',
    );
  }

  SettingsSection section(String id) => [...settings.first(), ...settings.after()].singleWhere((s) => s.id == id);

  Future<void> show(WidgetTester tester, String id) => mount(
    tester,
    ListenableBuilder(
      listenable: Listenable.merge(settings.watch),
      builder: (context, _) => SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: section(id).page(context, model)),
      ),
    ),
  );

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await settle(tester);
  }

  testWidgets('an ended standalone session prompts for restart instead of a new account', (tester) async {
    final old = Account.instance.ended;
    addTearDown(() => Account.instance.ended = old);
    Account.instance.ended = true;
    Sms.standalone = true;
    await mount(tester, const DeskHome());
    expect(find.byType(RestartScreen), findsOneWidget);
    expect(find.byType(StandaloneWelcome), findsNothing);
  });

  testWidgets('a standalone sign-in that cannot restart itself prompts for restart instead of opening offline', (tester) async {
    final oldNeeds = Account.instance.needsRestart;
    final oldEnded = Account.instance.ended;
    addTearDown(() {
      Account.instance.needsRestart = oldNeeds;
      Account.instance.ended = oldEnded;
    });
    Account.instance.needsRestart = true;
    Account.instance.ended = false;
    Sms.standalone = true;
    await mount(tester, const DeskHome());
    expect(find.byType(RestartScreen), findsOneWidget);
    expect(find.byType(DeskShell), findsNothing);
    expect(find.textContaining('open it again to finish'), findsOneWidget);
    expect(find.textContaining('deleted'), findsNothing);
  });

  testWidgets('a completed pairing is dismissed once the account offer is ready', (tester) async {
    Sms.calls = calls;
    await link.beginPairing(mode: 'local', relay: '');
    link.pair();
    link.changePhase('done');
    await mount(tester, const DeskHome());
    expect(link.attempt, isNull);
    expect(find.byType(AccountOffer), findsOneWidget);
  });

  testWidgets('a standalone welcome does not read the retired phone offer', (tester) async {
    Sms.standalone = true;
    await mount(tester, const DeskHome());
    expect(find.byType(StandaloneWelcome), findsOneWidget);
    expect(find.byType(PairWizard), findsNothing);
    expect(store.reads, 0);
  });

  testWidgets('an adopted phone never shows conversations while the account choice is being read', (tester) async {
    link.pair();
    Sms.calls = calls;
    store.loading = Completer<void>();
    await mount(tester, const DeskHome());
    expect(find.byType(DeskShell), findsNothing);
    store.loading!.complete();
    await settle(tester);
    expect(find.byType(AccountOffer), findsOneWidget);
  });

  for (final choice in ['sign-in', 'skip']) {
    testWidgets('an adopted phone offers account sign-in once ($choice)', (tester) async {
      link.pair();
      Sms.calls = calls;
      await mount(tester, const DeskHome());
      expect(find.byType(AccountOffer), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('account-offer-$choice')));
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.values['account_offered'], '1');
      expect(store.values['keep'], 'yes');
      expect(find.byType(AccountOffer), findsNothing);
      expect(find.byType(SignInScreen), choice == 'sign-in' ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('link from settings, choose the local network, copy and confirm the code, then retry a refusal', (tester) async {
    await show(tester, 'phone');
    await tap(tester, 'Link an Android phone');
    expect(find.byType(PairWizard), findsOneWidget);
    expect(find.text('local-only'), findsOneWidget);
    final local = find.byWidgetPredicate((w) => w is Pick && w.label == 'Use local network only');
    await tester.ensureVisible(local);
    await tester.tap(local);
    await settle(tester);
    await tester.enterText(find.byType(EditableText), '');
    await settle(tester);
    await tap(tester, 'Show the pairing code');
    expect(store.values, {'relay': '', 'mode': 'local', 'keep': 'yes'});
    expect(link.attempt!.offer.mode, 'local');
    expect(find.text('Scan this with your phone'), findsOneWidget);
    await tap(tester, 'Copy the code, to paste on the phone');
    expect(phone.copied, [link.attempt!.offer.text]);
    expect(find.text('Copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Copied'), findsNothing);
    link.changePhase('code');
    await settle(tester);
    await tap(tester, 'They match');
    expect(link.attempt!.mine, isTrue);
    expect(find.text('Now press "They match" on the phone'), findsOneWidget);
    link.changePhase('failed');
    await settle(tester);
    expect(find.text('Phone declined'), findsOneWidget);
    await tap(tester, 'Try again');
    expect(link.attempt, isNull);
    expect(find.text('Show the pairing code'), findsOneWidget);
  });

  testWidgets('an offer returned after leaving the wizard is cancelled', (tester) async {
    link.showing = Completer<void>();
    await mount(tester, const PairWizard());
    await tap(tester, 'Show the pairing code');
    expect(link.attempt, isNotNull);
    await tester.pumpWidget(const SizedBox());
    link.showing!.complete();
    await settle(tester);
    expect(link.attempt, isNull);
    expect(link.phone, isNull);
  });

  testWidgets('leaving the wizard during a preference write cancels pairing', (tester) async {
    store.saving = Completer<void>();
    await mount(tester, const PairWizard());
    await tap(tester, 'Show the pairing code');
    expect(link.attempt, isNull);
    await tester.pumpWidget(const SizedBox());
    store.saving!.complete();
    await settle(tester);
    expect(link.attempt, isNull);
    expect(link.searches, 0);
  });

  testWidgets('a failed pairing preference write allows retry without opening a connection', (tester) async {
    store.saving = Completer<void>();
    await mount(tester, const PairWizard());
    await tap(tester, 'Show the pairing code');
    store.saving!.completeError(StateError('Disk full'));
    await settle(tester);
    expect(find.textContaining("Couldn't save pairing settings"), findsOneWidget);
    expect(link.searches, 0);
    store.saving = null;
    await tap(tester, 'Show the pairing code');
    expect(link.searches, 1);
    expect(link.attempt!.offer.relay, 'local-only');
  });

  testWidgets('changing relay while preferences are being saved never pairs with the old address', (tester) async {
    store.saving = Completer<void>();
    await mount(tester, const PairWizard());
    await tap(tester, 'Show the pairing code');
    await tester.enterText(find.byType(EditableText), '');
    store.saving!.complete();
    await settle(tester);
    expect(link.searches, 0);
    await tap(tester, 'Show the pairing code');
    expect(link.attempt!.offer.mode, 'local');
    expect(link.attempt!.offer.relay, isEmpty);
  });

  testWidgets('the phone address rejects invalid input, updates discovery once and preserves launch peers', (tester) async {
    link.pair();
    await show(tester, 'phone');
    Future<void> submit(String address) async {
      await tester.enterText(find.byType(EditableText), address);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
    }

    await submit('no-port');
    expect(find.textContaining('an address and a port'), findsOneWidget);
    expect(link.searches, 0);
    await submit(' 192.168.1.20:47811 ');
    expect(link.given.map((p) => p.host), ['office', '192.168.1.20']);
    expect(model.app.choice('peer', ''), '192.168.1.20:47811');
    await submit('192.168.1.20:47811');
    expect(link.searches, 1);
    await submit('');
    expect(link.searches, 2);
    expect(link.given.single.host, 'office');
  });

  testWidgets('account details follow the paired phone and mismatched names open sign in', (tester) async {
    Sms.phoneTexts = true;
    link.pair();
    await show(tester, 'phone');
    DeskPhoneAccount.state.value = (username: 'maya', address: 'one', same: true);
    await settle(tester);
    expect(find.text('@maya on both'), findsOneWidget);
    DeskPhoneAccount.state.value = (username: '', address: '', same: false);
    await settle(tester);
    expect(find.text("Your phone isn't signed in"), findsOneWidget);
    DeskPhoneAccount.state.value = (username: 'alex', address: 'two', same: false);
    await settle(tester);
    await tap(tester, 'Use @alex on this computer too');
    expect(tester.widget<SignInScreen>(find.byType(SignInScreen)).username, 'alex');
  });

  for (final fail in [true, false]) {
    testWidgets('unpairing clears local data only if the key was removed (failure: $fail)', (tester) async {
      link.pair();
      link.failUnpair = fail;
      await show(tester, 'phone');
      await tap(tester, 'Unpair this phone');
      expect(calls.forgotten, isFalse);
      await tap(tester, 'Unpair');
      expect(calls.forgotten, !fail);
      expect(link.phone != null, fail);
      if (fail) expect(find.textContaining("key couldn't be deleted"), findsOneWidget);
    });
  }

  testWidgets('kept conversations show actual usage and require confirmation to clear', (tester) async {
    link.pair();
    await show(tester, 'kept');
    expect(section('kept').summary!(model), '2 conversations · 1.5 MB');
    expect(keptSize(1025), '2 KB');
    await tap(tester, 'Clear what is kept');
    expect(calls.cache.usage.bytes, 1572864);
    await tap(tester, 'Clear what is kept');
    expect(section('kept').summary!(model), 'Nothing yet');
    expect(find.text('Cleared'), findsOneWidget);
  });

  testWidgets('computer settings summaries follow pairing, local storage and helper availability', (tester) async {
    expect(section('phone').summary!(model), 'Optional · not linked');
    expect(section('kept').when!(model), isFalse);
    expect(section('mac-updates').when!(model), isFalse);
    expect(section('mac-about').summary!(model), endsWith(link.app));
    link.pair();
    expect(section('kept').when!(model), isTrue);
    for (final (via, refused, short) in [
      (null, false, 'not connected'),
      ('local', false, 'local network'),
      ('relay', false, 'through the relay'),
      (null, true, 'no longer paired'),
    ]) {
      link.shownVia = via;
      link.refused = refused;
      expect(section('phone').summary!(model), 'Test phone · $short');
    }
    final gm = GmWeb.instance
      ..carried = true
      ..qr = 'offline-qr-code';
    expect(section('gmessages').when!(model), isTrue);
    expect(section('gmessages').summary!(model), 'Not paired');
    await show(tester, 'gmessages');
    expect(tester.widget<QrView>(find.byType(QrView)).data, 'offline-qr-code');
    gm.qr = null;
    gm.paired = true;
    expect(section('gmessages').summary!(model), 'Paired');
    gm.connected = true;
    expect(section('gmessages').summary!(model), 'Connected');
  });

  testWidgets('Connect opens the desktop Google Messages pairing page from the rail', (tester) async {
    Sms.calls = calls;
    Sms.standalone = true;
    GmWeb.instance
      ..carried = true
      ..qr = 'desktop-pairing';
    await mount(tester, const DeskShell());
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('rail-connect')));
    await settle(tester);
    final entry = find.byKey(const ValueKey('setup-app-gmessages'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await settle(tester);
    expect(tester.widget<QrView>(find.byType(QrView)).data, 'desktop-pairing');
  });

  testWidgets('desktops without embedded Google verification offer a phone link', (tester) async {
    await show(tester, 'gmessages');
    final linkPhone = find.byKey(const ValueKey('gm-link-phone'));
    if (PlatformInfo.isWindows || PlatformInfo.isLinux) {
      await tester.ensureVisible(linkPhone);
      await tester.tap(linkPhone);
      await settle(tester);
      expect(find.byType(PairWizard), findsOneWidget);
      expect(link.attempt, isNull);
      Navigator.of(tester.element(find.byType(PairWizard))).pop();
      await settle(tester);
      expect(linkPhone, findsOneWidget);
    } else {
      expect(linkPhone, findsNothing);
    }
  });

  testWidgets('RCS through the phone can be supplemented with local setup', (tester) async {
    Sms.calls = calls;
    await show(tester, 'gmessages');
    expect(find.text('On, through your phone'), findsOneWidget);
    await tap(tester, 'Set up this computer as well');
    final signIn = tester.widget<GoogleSignInFlow>(find.byType(GoogleSignInFlow));
    expect(signIn.onVerifiedPair != null, PlatformInfo.isMacOS);
    // Simulate a sandbox that cannot inspect browser installations. Never launch a real browser.
    final opened = await IOOverrides.runZoned(
      signIn.onOpenPrivate!,
      createDirectory: (_) => throw const FileSystemException('Access denied'),
      createFile: (_) => throw const FileSystemException('Access denied'),
    );
    expect(opened, isFalse);
    final ops = <String>[];
    GmWeb.instance.standIn = (op, _) async {
      ops.add(op);
      throw StateError('Pairing unavailable');
    };
    await tap(tester, 'Pair with a QR code instead');
    expect(ops, ['pair']);
    expect(find.textContaining('Pairing unavailable'), findsOneWidget);
  });

  for (final fail in [true, false]) {
    testWidgets('unpairing Google Messages reports the result of the helper (failure: $fail)', (tester) async {
      final ops = <String>[];
      final unshared = <String>[];
      final old = AccountHelper.onUnshare;
      addTearDown(() => AccountHelper.onUnshare = old);
      AccountHelper.onUnshare = unshared.add;
      final gm = GmWeb.instance
        ..paired = true
        ..connected = true
        ..inactive = true
        ..standIn = (op, _) async {
          ops.add(op);
          if (fail) throw StateError('Helper offline');
          return {};
        };
      await show(tester, 'gmessages');
      expect(find.text('Connected'), findsOneWidget);
      await tap(tester, 'Unpair Google Messages');
      expect(ops, isEmpty);
      await tap(tester, 'Unpair');
      expect(ops, ['unpair']);
      expect(gm.paired, fail);
      // Signing out also removes the shared sign-in, even if the local helper is offline.
      expect(unshared, ['gmessages']);
      if (fail) expect(find.textContaining("Couldn't unpair Google Messages"), findsOneWidget);
    });
  }

  testWidgets('connection labels explain sealed, refused and waiting states', (tester) async {
    for (final (via, refused, description) in [
      ('local', false, 'Connected over the local network'),
      ('relay', false, 'Connected through the relay'),
      (null, true, 'Your phone no longer has this pairing'),
      (null, false, 'Waiting for your phone'),
    ]) {
      link.shownVia = via;
      link.refused = refused;
      await mount(tester, LinkStatus(link: link, waiting: 2));
      expect(find.text('$description · 2 texts waiting'), findsOneWidget);
    }
  });

  testWidgets('desktop update summary and detail agree through every phase', (tester) async {
    for (final (phase, short, detail) in [
      (MacUpdatePhase.checking, 'Looking…', 'Looking for a newer version'),
      (MacUpdatePhase.downloading, 'Getting 1.2.4', 'Getting Uplink 1.2.4'),
      (MacUpdatePhase.ready, '1.2.4 is ready', 'Uplink 1.2.4 is ready'),
      (MacUpdatePhase.restarting, 'Restarting…', 'Restarting as Uplink 1.2.4'),
      (MacUpdatePhase.failed, "Couldn't update", 'Offline'),
      (MacUpdatePhase.manual, '1.2.4 is out', "this copy can't update itself"),
    ]) {
      final update = _update(phase);
      settings.dispose();
      settings = DeskSettings(link: link, calls: calls, updates: update);
      expect(section('mac-updates').when!(model), isTrue);
      expect(section('mac-updates').summary!(model), short);
      expect(updateLine(update), contains(detail));
      if (phase == MacUpdatePhase.ready) {
        await show(tester, 'mac-updates');
        expect(find.text('Restart to update'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
      if (phase == MacUpdatePhase.manual) {
        await show(tester, 'mac-updates');
        await tap(tester, 'Copy the install command');
        expect(phone.copied, ['install example.deb']);
      }
    }
  });

  testWidgets('desktop About shows its own version and explains linked storage', (tester) async {
    link.pair();
    await show(tester, 'mac-about');
    expect(find.text(link.app), findsOneWidget);
    expect(find.text('Help and docs'), findsOneWidget);
    expect(find.textContaining('pairing, your choices'), findsOneWidget);
  });
}
