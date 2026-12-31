import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/art/app_icon.dart' show AppIcon;
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/gm/connection.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/inbox/connect_apps.dart';
import 'package:ghost_messaging/ui/inbox/connect_logos.dart';
import 'package:ghost_messaging/ui/look/logo_pieces.dart' show LogoChangePainter;
import 'package:ghost_messaging/ui/motion/motion.dart' show ApartPaint;
import 'package:ghost_messaging/ui/people/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/account/desk_setup.dart';
import 'package:ghost_messaging/ui/account/desk_setup_steps.dart';
import 'package:ghost_messaging/ui/inbox/inbox_signin_helper.dart' show HelperSignInScreen;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show addInboxSettings, inboxSettingsSections;
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell, AppShellState;
import 'package:glacier/glacier.dart';

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;
import '../../inbox/map_helper.dart';

/// A network as far as the window sees it: [onStart] is what switching it on comes to.
class _Net extends InboxNetwork {
  _Net(this.id, {String? name, this.here = true, this.helper}) : name = name ?? id;
  @override
  final String id;
  @override
  final String name;

  /// Whether this build has it at all.
  final bool here;
  final String? helper;
  Future<InboxState> Function()? onStart;
  var starts = 0;
  late InboxState _state = here && helper == null ? InboxState.signedOut : InboxState.unavailable;

  @override
  String? get helperName => helper;
  @override
  InboxState get state => _state;
  set state(InboxState state) {
    _state = state;
    notifyListeners();
  }

  @override
  String? error;
  @override
  String? get account => null;
  @override
  List<InboxChat> get chats => const [];
  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {
    starts++;
    if (onStart != null) state = await onStart!();
  }

  @override
  Future<void> signOut() async => state = InboxState.signedOut;
}

/// Discord's helper, not signed in to unless [linked].
class _Helper with MapHelper {
  _Helper({this.linked = false});
  final bool linked;

  /// What it says by itself.
  void event(Map<String, Object?> line) => _out.add(line);
  final _out = StreamController<Map<String, Object?>>.broadcast();
  @override
  Stream<Map<String, Object?>> get heard => _out.stream;
  @override
  void say(Map<String, Object?> line) => scheduleMicrotask(() => _out.add({'id': line['id'], 'ok': true, 'result': line['op'] == 'status' ? {'linked': linked, 'connected': linked, if (linked) 'self': 'u1'} : null}));
  @override
  Future<void> close() async {}
}

/// A computer of its own, as far as it is asked (Sms.computer).
class _Computer extends Fake implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

class _Messages extends ChangeNotifier implements GoogleMessagesConnection {
  @override
  bool available = false;
  @override
  bool paired = false;
  @override
  bool connected = false;

  void refresh() => notifyListeners();
}

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _in(String key, Finder what) => find.descendant(of: _key(key), matching: what);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SmsCalls before;
  setUp(() {
    ListPhone([]).install();
    before = Sms.calls;
    Sms.calls = _Computer();
    Sms.standalone = true;
  });
  tearDown(() {
    Sms.calls = before;
    Sms.standalone = Sms.phoneTexts = false;
    Inbox.instance = null;
    DeskSetup.signIn = null;
  });

  Future<AppState> shell(WidgetTester tester, List<InboxNetwork> networks, {TokenSheet? sheet, Size size = const Size(1280, 800), bool light = false}) async {
    Inbox.instance = Inbox.of(networks);
    final app = AppState();
    if (light) app.setTheme('light');
    for (final n in networks) {
      n.listStore = app;
    }
    await pumpScreen(tester, sheet ?? await loadSheet(tester), const AppShell(), app, size: size, platform: 'desktop');
    await settle(tester);
    return app;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(_key('rail-connect'));
    await settle(tester);
  }

  /// Lets what is really waited on (files, the helper) come, until [seen] is drawn.
  Future<void> real(WidgetTester tester, Finder seen) async {
    for (var i = 0; i < 60 && seen.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await settle(tester);
  }

  testWidgets('Wallet, Connect, Contacts and New follow the circles and Connect still opens the apps alone', (tester) async {
    final circle = Circle(seed: '7' * 64, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: []));
    addTearDown(() => Circles.instance.clear());
    await Circles.instance.join(circle);
    final app = await shell(tester, [_Net('discord'), _Net('slack'), _Net('matrix', name: 'Matrix'), _Net('teams', name: 'Teams', here: false)]);
    double y(String key) => tester.getCenter(_key(key)).dy;
    final connect = y('rail-connect'), contacts = y('rail-contacts'), create = y('rail-new');
    expect(_key('rail-contacts').hitTestable(), findsOneWidget);
    expect(connect, lessThan(contacts));
    expect(contacts, lessThan(create));
    expect(contacts - connect, closeTo(create - contacts, 1), reason: 'the three shortcuts are consecutive');
    expect(_key('rail-wallet').hitTestable(), findsOneWidget);
    expect(y('rail-circle-${circle.seed}'), lessThan(y('rail-wallet')));
    expect(connect - y('rail-wallet'), closeTo(contacts - connect, 1));
    expect(_key('rail-more'), findsNothing);
    await open(tester);
    expect(_key('connect-window'), findsOneWidget);
    expect(_key('desk-setup'), findsNothing);
    for (final step in SetupStep.values) {
      expect(_key('setup-step-${step.name}'), findsNothing);
    }
    expect([_key('setup-next'), _key('setup-not-now')], everyElement(findsNothing));
    expect([for (final a in connectApps()) a.id], ['discord', 'slack', androidTexts, 'matrix'], reason: 'the known ones first, and nothing this build has no way in to');
    expect(_in('setup-app-matrix', find.text('Matrix')), findsOneWidget);
    expect(find.text('Connect'), findsNWidgets(4));

    // Asked for again while it is open: still the one.
    unawaited(showConnect(tester.element(find.byType(AppShell))));
    await settle(tester);
    expect(_key('connect-window'), findsOneWidget);
    await tester.tap(_key('connect-close'));
    await settle(tester);
    expect(_key('connect-window'), findsNothing);
    // A press outside, and Escape.
    await open(tester);
    await tester.tapAt(const Offset(1270, 790));
    await settle(tester);
    expect(_key('connect-window'), findsNothing);
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(_key('connect-window'), findsNothing);
    expect(app.choice(DeskSetup.pref, ''), '', reason: 'the set-up is not touched');
  });

  group('the ring shows the apps\' own logos', () {
    ConnectLogosState logos(WidgetTester tester) => tester.state(find.byType(ConnectLogos));
    LogoChangePainter painter(WidgetTester tester) => tester.widget<ApartPaint>(_in('rail-connect', find.byType(ApartPaint))).painter! as LogoChangePainter;
    /// Waits for the next change to set out: how long that took.
    Future<int> next(WidgetTester tester) async {
      final was = logos(tester).app;
      var ms = 0;
      for (; logos(tester).app == was && ms < 5000; ms += 50) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return ms;
    }

    /// Lets it get there.
    Future<void> landed(WidgetTester tester) async {
      await tester.pump(const Duration(milliseconds: ConnectLogos.change + 50));
      await tester.pump();
    }

    final nets = [_Net('discord'), _Net('slack'), _Net('telegram'), _Net('teams', here: false)];
    tearDown(() => AppSeen.front.value = true);

    testWidgets('one after the other, in their colours, with no link', (tester) async {
      await shell(tester, nets);
      expect(_in('rail-connect', find.byType(AppIcon)), findsNothing, reason: 'no icon but the logos');
      final seen = <String>[logos(tester).app];
      for (var i = 0; i < 4; i++) {
        await next(tester);
        seen.add(logos(tester).app);
        await tester.pump(const Duration(milliseconds: 300));
        expect(painter(tester).clock.value, inExclusiveRange(0, 1), reason: 'on its way');
        await landed(tester);
        expect(painter(tester).clock.value, 1);
      }
      expect([for (final (i, app) in seen.indexed) if (i == 0 || app != seen[i - 1]) app], hasLength(5), reason: 'each time another one: $seen');
      final from = ['discord', 'slack', 'telegram'].indexOf(seen.first);
      expect(seen, [for (var i = 0; i < 5; i++) ['discord', 'slack', 'telegram'][(from + i) % 3]], reason: 'in the window\'s order, and round again');
      while (logos(tester).app != 'telegram') {
        await next(tester);
      }
      await landed(tester);
      expect([painter(tester).before, painter(tester).after], [
        tester.element(find.byType(ConnectLogos)).tokens.color('app-ink'), // Slack's aubergine can't be seen on the dark
        NetworkMark.brandColor('telegram'),
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('nothing is drawn between two changes, and none comes while the app is not the one being used', (tester) async {
      await shell(tester, nets);
      await next(tester);
      await landed(tester);
      expect(await next(tester), closeTo(ConnectLogos.every.inMilliseconds - ConnectLogos.change, 150));
      await landed(tester);
      expect(tester.binding.hasScheduledFrame, isFalse);
      final at = logos(tester).app;
      AppSeen.front.value = false;
      await tester.pump(const Duration(minutes: 1));
      expect(logos(tester).app, at);
      expect(tester.binding.hasScheduledFrame, isFalse);
      AppSeen.front.value = true;
      await tester.pump(ConnectLogos.every);
      expect(logos(tester).app, isNot(at));
      await settle(tester);
    });

    testWidgets('with motion off the next logo is simply there', (tester) async {
      final app = await shell(tester, nets);
      app.set('interface_motion', 'off');
      await settle(tester);
      final at = logos(tester).app;
      await tester.pump(ConnectLogos.every);
      await tester.pump();
      expect(logos(tester).app, isNot(at));
      expect(painter(tester).clock.value, 1);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('before the networks say what they can do, every known app', (tester) async {
      await shell(tester, [_Net('discord', here: false)]);
      expect(ConnectLogos.apps, ['discord', 'slack', 'telegram', 'whatsapp', 'signal', 'messenger', 'instagram', 'twitter']);
    });
  });

  testWidgets('no Connect on a phone', (tester) async {
    Sms.calls = before;
    await shell(tester, [_Net('discord')]);
    expect(_key('rail-contacts'), findsOneWidget);
    expect(_key('rail-connect'), findsNothing);
  });

  testWidgets('a press on an app switches its plugin on, then opens its sign-in over the window, with the way back', (tester) async {
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('connect-discord')))!;
    addTearDown(() => folder.deleteSync(recursive: true));
    final discord = AccountHelper(discordService, link: () async => _Helper().lines, folder: folder.path);
    final app = await shell(tester, [discord]);
    expect(app.choice('inbox_on_discord', ''), isEmpty);
    await open(tester);
    expect(app.choice('inbox_on_discord', ''), isEmpty, reason: 'nothing is installed until it is pressed');
    await tester.tap(_key('setup-app-discord'));
    await real(tester, find.byType(HelperSignInScreen));
    expect(app.choice('inbox_on_discord', ''), 'on');
    expect(_key('connect-window'), findsOneWidget);
    expect(_in('setup-app-discord', find.text('Connecting…')), findsOneWidget, reason: 'until its window is closed');
    // Escape is back to the apps, and only then closes the window.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(HelperSignInScreen), findsNothing);
    expect(_in('setup-app-discord', find.text('Connect')), findsOneWidget);
    // Installed by now: straight to the sign-in.
    await tester.tap(_key('setup-app-discord'));
    await settle(tester);
    expect(find.byType(HelperSignInScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a download is counted on the tile; one that fails is said and opens nothing; a session kept is connected', (tester) async {
    final signal = _Net('signal', name: 'Signal', helper: 'signal');
    final root = (await tester.runAsync(() => Directory.systemTemp.createTemp('connect-helper')))!;
    addTearDown(() => root.deleteSync(recursive: true));
    final gate = Completer<void>();
    HelperStore.instance = HelperStore(
      // The store validates the pin before starting a download. Pin 400 zero bytes.
      pins: const {
        'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: 'v', sha256: '7a12e561363385e9dfeeab326368731c030ed4b374e7f5897ac819159d2884c5', bytes: 400),
      },
      root: root,
      platform: 'mac-arm64',
      fetch: (url, path, {most, required got, required stop}) async {
        got(100, 400);
        await gate.future;
        throw const SocketException('no route');
      },
    );
    addTearDown(() => HelperStore.instance = HelperStore());
    signal.onStart = () async {
      final found = await HelperStore.instance.ensure('signal');
      signal.error = HelperStore.instance.error('signal');
      return found == null ? InboxState.unavailable : InboxState.signedOut;
    };
    final slack = _Net('slack')..onStart = () async => InboxState.ready;
    await shell(tester, [signal, slack]);
    await open(tester);
    await tester.tap(_key('setup-app-signal'));
    await tester.tap(_key('setup-app-signal'), warnIfMissed: false);
    await real(tester, find.text('25%'));
    expect(_in('setup-app-signal', find.text('25%')), findsOneWidget);
    expect(signal.starts, 1);
    gate.complete();
    await real(tester, find.textContaining('Couldn\'t download it.'));
    expect(_in('setup-app-signal', find.text('Connect')), findsOneWidget, reason: 'to be tried again');
    expect(find.textContaining('Couldn\'t download it.'), findsOneWidget);

    await tester.tap(_key('setup-app-slack'));
    await tester.pump();
    await settle(tester);
    expect(_in('setup-app-slack', find.text('Connected')), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a sign-in handed to setting up is what Connect opens too, and one is said to be under way meanwhile', (tester) async {
    final discord = _Net('discord');
    final asked = <String>[], under = Completer<void>();
    DeskSetup.signIn = (context, network) {
      asked.add(network.id);
      return under.future;
    };
    await shell(tester, [discord]);
    await open(tester);
    await tester.tap(_key('setup-app-discord'));
    await tester.pump();
    expect(asked, ['discord']);
    expect(discord.starts, 0, reason: 'nothing else is started by the window');
    expect(_in('setup-app-discord', find.text('Connecting…')), findsOneWidget);
    // Closed while it goes on: nothing is drawn, or thrown, after it.
    await tester.tap(_key('connect-close'));
    await settle(tester);
    under.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('setting up signs in by the same window, over its own, and is there again once that is closed', (tester) async {
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('connect-setup')))!;
    addTearDown(() => folder.deleteSync(recursive: true));
    DeskSetup.signIn = connectNetwork; // as the computer's app sets it (lib/desktop/main.dart)
    await shell(tester, [AccountHelper(discordService, link: () async => _Helper().lines, folder: folder.path)]);
    unawaited(showDeskSetup(tester.element(find.byType(AppShell)), start: SetupStep.chats));
    await settle(tester);
    await tester.tap(_key('setup-app-discord'));
    await real(tester, find.byType(HelperSignInScreen));
    await settle(tester);
    expect(_key('sign-in-window'), findsOneWidget);
    expect(_key('desk-setup'), findsOneWidget, reason: 'as it is, under it');
    await tester.tap(_key('sign-in-close'));
    await settle(tester);
    expect(_key('sign-in-window'), findsNothing);
    expect(_key('desk-setup'), findsOneWidget);
    // To be tried again.
    await tester.tap(_key('setup-app-discord'));
    await settle(tester);
    expect(_key('sign-in-window'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a network that ends the session by itself is said over the app, with the way to why', (tester) async {
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('connect-ended')))!;
    addTearDown(() => folder.deleteSync(recursive: true));
    addInboxSettings();
    final link = _Helper(linked: true);
    final discord = AccountHelper(discordService, link: () async => link.lines, folder: folder.path);
    await shell(tester, [discord]);
    await tester.runAsync(() async {
      await Inbox.instance.enable(discord);
      for (var i = 0; discord.state != InboxState.ready && i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(discord.state, InboxState.ready);
    Future<void> ends() async {
      await tester.runAsync(() async {
        link.event({'ev': 'unlinked', 'error': 'Discord ended the new sign-in soon after it was made.'});
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await settle(tester);
    }

    await ends();
    expect(find.text('Discord signed Uplink out'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('Discord signed Uplink out'), findsOneWidget, reason: 'until it is seen');
    await tester.tap(find.text('See why'));
    await settle(tester);
    expect(AppShellState.live!.settingsSection.value, 'inbox-discord');
    expect(find.text('Discord ended the new sign-in soon after it was made.'), findsOneWidget);
    expect(find.text('Discord signed Uplink out'), findsNothing);
    // One that was signed out already is no news.
    await ends();
    expect(find.text('Discord signed Uplink out'), findsNothing);
  });

  testWidgets('Android texts are linked in Settings, at the phone\'s own page', (tester) async {
    // The desktop app's own section (lib/desktop/ui/desk_settings.dart), which a test has to add.
    List<SettingsSection> phone() => [SettingsSection(id: 'phone', label: 'Your phone', icon: const SizedBox(), hue: 'blue', group: 'computer', page: (_, _) => const [])];
    SettingsSources.add(phone);
    addTearDown(() => SettingsSources.remove(phone));
    await shell(tester, [_Net('discord')]);
    await open(tester);
    await tester.tap(_key('setup-app-$androidTexts'));
    await settle(tester);
    expect(_key('connect-window'), findsNothing);
    expect(AppShellState.live!.settingsOpen, isTrue);
    expect(AppShellState.live!.settingsSection.value, 'phone');
  });

  testWidgets('Connect separates Google Messages pairing from linked Android texts', (tester) async {
    final gm = _Messages();
    GoogleMessagesConnection.desktop = gm;
    List<SettingsSection> section() => [
      SettingsSection(id: 'gmessages', label: 'Google Messages', icon: const SizedBox(), hue: 'blue', group: 'computer', page: (_, _) => const [Text('Pair here')]),
    ];
    SettingsSources.add(section);
    addInboxSettings();
    addTearDown(() {
      SettingsSources.remove(inboxSettingsSections);
      SettingsSources.remove(section);
      GoogleMessagesConnection.desktop = null;
      gm.dispose();
    });
    Sms.phoneTexts = true;
    await shell(tester, [_Net('discord')]);
    await open(tester);
    const tile = 'setup-app-gmessages';
    expect(_key(tile), findsNothing);
    gm
      ..available = true
      ..refresh();
    await settle(tester);
    expect(_in('setup-app-$androidTexts', find.text('Connected')), findsOneWidget);
    expect(_in(tile, find.text('Google Messages')), findsOneWidget);
    expect(_in(tile, find.text('Connect')), findsOneWidget);
    await tester.tap(_key(tile));
    await settle(tester);
    expect(_key('connect-window'), findsNothing);
    expect(AppShellState.live!.settingsSection.value, 'gmessages');
    expect(find.text('Pair here'), findsOneWidget);
    await open(tester);
    gm
      ..paired = true
      ..refresh();
    await settle(tester);
    expect(_in(tile, find.text('Paired')), findsOneWidget);
    gm
      ..connected = true
      ..refresh();
    await settle(tester);
    expect(_in(tile, find.text('Connected')), findsOneWidget);
    await tester.tap(_key(tile));
    await settle(tester);
    expect(_key('connect-window'), findsNothing);

    AppShellState.live!.settings('connections');
    await settle(tester);
    expect(_in('connection-gmessages', find.text('Connected')), findsOneWidget);
    await tester.tap(_key('connection-gmessages'));
    await settle(tester);
    expect(find.text('Pair here'), findsOneWidget);
  });

  // Linked before a computer kept an account of its own, it is the phone's (lib/desktop/main.dart), with no texts laid
  // beside its own: linked all the same.
  for (final (how, own) in [('beside its own account', true), ('the old way, as the phone\'s', false)]) {
    testWidgets('Android texts are connected on a computer linked $how', (tester) async {
      Sms.standalone = Sms.phoneTexts = own;
      await shell(tester, [_Net('discord')]);
      await open(tester);
      final texts = 'setup-app-$androidTexts';
      expect(_in(texts, find.text('Connected')), findsOneWidget);
      expect(_in('setup-app-discord', find.text('Connect')), findsOneWidget);
      await tester.tap(_key(texts));
      await settle(tester);
      expect(_key('connect-window'), findsOneWidget, reason: 'nothing left to link');
    });
  }

  testWidgets('pictures with real fonts: the apps, one coming, the sign-in, light and small (build/desk-setup/connect-*)', (tester) async {
    final h = await SpaceHarness.load(tester);
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('connect-shots')))!;
    addTearDown(() => folder.deleteSync(recursive: true));
    Future<void> keep(String name) async {
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: name);
      if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/desk-setup/connect-$name.png'));
    }

    for (final (name, size, light) in [('dark', const Size(1280, 800), false), ('light', const Size(1280, 800), true), ('small', const Size(700, 520), false)]) {
      final discord = AccountHelper(discordService, link: () async => _Helper().lines, folder: folder.path);
      final slack = _Net('slack')..onStart = () => Completer<InboxState>().future;
      await shell(tester, [
        discord,
        slack,
        for (final (id, label) in [('telegram', 'Telegram'), ('whatsapp', 'WhatsApp'), ('signal', 'Signal'), ('messenger', 'Messenger'), ('instagram', 'Instagram'), ('twitter', 'X'), ('linkedin', 'LinkedIn'), ('bluesky', 'Bluesky'), ('mastodon', 'Mastodon'), ('matrix', 'Matrix')]) _Net(id, name: label),
      ], sheet: h.sheet, size: size, light: light);
      (Inbox.instance.named('telegram')! as _Net).state = InboxState.ready;
      await open(tester);
      await tester.tap(_key('setup-app-slack'));
      await settle(tester);
      await keep(name);
      if (name == 'dark') {
        await tester.tap(_key('setup-app-discord'));
        await real(tester, find.byType(HelperSignInScreen));
        await keep('sign-in');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
