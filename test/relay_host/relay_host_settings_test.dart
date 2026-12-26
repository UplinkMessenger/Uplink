import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides;
import 'package:uplink_routes/carrier.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/relay_host/hosting.dart';
import 'package:ghost_messaging/relay_host/relay_host_io.dart';
import 'package:ghost_messaging/relay_host/relay_host_web.dart' as web;
import 'package:ghost_messaging/relay_host/words.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart' show askSignOut;
import 'package:ghost_messaging/ui/network/network.dart';
import 'package:ghost_messaging/ui/network/relay_host_section.dart' show relayHostMoreSections;
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsModel;
import 'package:glacier/glacier.dart';

import '../support/host_support.dart';

/// The relay on this device's own sections (lib/ui/network/relay_host_section.dart; lib/relay_host; Settings › Host Relay draws
/// them under its dashboard): off unless switched on; while it runs, its link, its addresses and its pass phrase, and
/// this app on it; and on the other side, the relay picker asking for a hosted relay's pass phrase and saying who sees
/// what.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NetKeys keys;
  setUp(() {
    HttpOverrides.global = null;
    keys = NetKeys.generate();
    final secrets = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      switch (call.method) {
        case 'secretKeep':
          final args = call.arguments as Map;
          final name = args['name'] as String;
          final value = args['value'] as String;
          if (value.isEmpty) {
            secrets.remove(name);
          } else {
            secrets[name] = value;
          }
          return null;
        case 'secretRead':
          return secrets[(call.arguments as Map)['name']];
        case 'netIdentity':
          return {'id': keys.id, 'key': base64Encode(keys.public)};
        case 'netSign':
          return NetCrypto.sign(keys, ((call.arguments as Map)['message'] as List).cast<int>());
        case 'netPeers':
          return const <Object>[];
        case 'netSmsDrain':
          return const <Object>[];
      }
      return null;
    });
  });
  tearDown(() => Net.instance.shutdown());

  Future<void> open(WidgetTester tester, AppState state) async {
    tester.view.physicalSize = const Size(412, 1600) * 2.0;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => Net.instance.start(state));
    final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
    installSettingsStyles(sheet);
    final model = SettingsModel(state);
    addTearDown(model.dispose);
    await tester.pumpWidget(AppScope(
      state: state,
      child: WidgetsApp(
        color: const Color(0xFF000000),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
        builder: (context, child) => GlacierTheme(sheet: sheet, attrs: ghostAttrs(state, 'mobile'), child: InkOverrides(child: GlacierToastProvider(child: child!))),
        // Every row built, as a column that scrolls: what a test taps is brought into view first ([tap]).
        home: ListenableBuilder(listenable: Net.instance, builder: (context, _) => SingleChildScrollView(key: const ValueKey('screen'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...relayHostMoreSections(context, Net.instance), ...routesRelayPage(context, model)]))),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Lets real work (sockets, the hub, keys made aside) go on, and draws, until [ok] or twenty seconds have gone.
  Future<void> until(WidgetTester tester, bool Function() ok, String what) async {
    for (var i = 0; i < 400 && !ok(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ok(), isTrue, reason: what);
  }

  /// Taps what [finder] finds, brought into view first.
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    // (A field just typed into brings itself into view, scrolling a while; nothing is pressed while a list scrolls.)
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(finder);
  }

  /// Types [text] into what [finder] finds, brought into view first.
  Future<void> type(WidgetTester tester, Finder finder, String text) async {
    await tester.ensureVisible(finder);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(finder, text);
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The words of the Text with [key], or of the first Text inside what has it.
  String textOf(WidgetTester tester, Key key) {
    final w = tester.widget(find.byKey(key));
    return w is Text ? w.data! : (tester.widget(find.descendant(of: find.byKey(key), matching: find.byType(Text)).first) as Text).data!;
  }

  /// Everything stopped and the screen gone; and the clock of what was dialled from the screen moved past a
  /// WebSocket's own ping and the wait for its answer (25 seconds each), which a socket closed under the test's clock
  /// leaves behind.
  Future<void> done(WidgetTester tester) async {
    await tester.runAsync(() => Net.instance.shutdown());
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 30));
    }
  }

  testWidgets('off by default: nothing listening, and no way to it shown; a browser\'s build has none to show', (tester) async {
    final state = AppState();
    await open(tester, state);
    expect(Net.instance.relayHost, isA<RelayHost>(), reason: 'a computer (this one, running the test) can host');
    expect(web.makeRelayHost(), isNull);
    for (final key in ['host-via', 'host-lan', 'host-direct', 'host-pass-set']) {
      expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
    }
    expect([Net.instance.relayHost!.state, state.choice(RelayHost.onKey, 'unset')], [HostState.off, 'unset'], reason: 'nothing is written until someone chooses');
    await done(tester);
  });

  testWidgets('switched on, it runs, and its link, its address on this network and its pass phrase are shown', (tester) async {
    final state = AppState();
    await open(tester, state);
    final host = Net.instance.relayHost!;
    await tester.runAsync(() => host.setOn(true));
    await until(tester, () => host.state == HostState.up, 'it never started');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.choice(RelayHost.onKey, ''), 'on');
    expect(hostStateWords(host), endsWith('connected, of 200'));
    expect(find.byKey(const ValueKey('host-via')), findsOneWidget);
    expect(find.text(lanSeenWords), findsOneWidget, reason: 'what the network sees of it');
    expect(find.text(directNoneWords), findsOneWidget, reason: 'this build has no direct route');
    // Its address on this network (this machine alone, under a test), with its QR code and link.
    expect(host.lanUrls, [matches(RegExp(r'^ws://127\.0\.0\.1:\d+/hub$'))]);
    expect(find.text(host.lanUrls.single), findsOneWidget);
    expect(find.byKey(const ValueKey('host-lan-qr')), findsOneWidget);
    expect(find.text(noPassWords), findsOneWidget);
    await done(tester);
  });

  testWidgets('signing out, while it hosts one, says the relay on this device stops, and what of it stays', (tester) async {
    final state = AppState();
    await open(tester, state);
    final host = Net.instance.relayHost!;
    final words = signOutHostWords(everything: false);
    askSignOut(tester.element(find.byKey(const ValueKey('screen'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining(words), findsNothing, reason: 'not hosting: nothing of it said');
    Navigator.of(tester.element(find.byKey(const ValueKey('screen'))), rootNavigator: true).pop();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => host.setOn(true));
    askSignOut(tester.element(find.byKey(const ValueKey('screen'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining(words), findsOneWidget);
    expect(words, 'It also stops the relay on this device and switches it off, and forgets its pass phrase: everyone on it sees their relay gone. Its folder (its key, where its people said they live) stays.');
    expect(signOutHostWords(everything: true), endsWith('stays, unless you delete everything here.'));
    Navigator.of(tester.element(find.byKey(const ValueKey('screen'))), rootNavigator: true).pop();
    await tester.pump(const Duration(milliseconds: 300));
    await done(tester);
  });

  testWidgets('used for this app: the page says this app is on it, in memory; switched off, this app goes back to its relay before', (tester) async {
    final state = AppState();
    final public = (await tester.runAsync(PublicRelay.start))!;
    Net.relayHostMaker = () => RelayHost(via: public.via, viaPlain: true, viaPorts: {public.port}, viaDial: public.viaDial, phone: false);
    addTearDown(() => Net.relayHostMaker = makeRelayHost);
    await open(tester, state);
    final host = Net.instance.relayHost!;
    await tester.runAsync(() => host.setOn(true));
    await until(tester, () => host.state == HostState.up && host.viaLink.kind == ViaKind.stays, 'its public relay never let it stay (${host.viaLink.kind})');
    expect(await tester.runAsync(host.useHere), isNull);
    await until(tester, () => Net.instance.hubUrl == host.ownUrl, 'this app never moved onto it');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.choice('net_hub', ''), host.ownUrl);
    expect(textOf(tester, const ValueKey('relay-in-use')), 'The relay on this device');
    expect(host.inUse, isTrue);
    await tester.runAsync(() => host.setOn(false));
    await until(tester, () => host.state == HostState.off && Net.instance.hubUrl == Net.defaultHub, 'it never stopped, or this app never went back');
    expect(state.choice(RelayHost.onKey, 'unset'), '');
    await done(tester);
  });

  testWidgets('a pass phrase set here is asked of everyone; and the relay picker asks for a hosted relay\'s, saying who sees what', (tester) async {
    final state = AppState();
    final public = (await tester.runAsync(PublicRelay.start))!;
    await open(tester, state);
    final host = Net.instance.relayHost!;
    await tester.runAsync(() => host.setOn(true));
    await until(tester, () => find.byKey(const ValueKey('host-pass-field')).evaluate().isNotEmpty, 'the pass phrase was never offered');
    await type(tester, find.byKey(const ValueKey('host-pass-field')), 'a long walk to the old mill');
    await tap(tester, find.byKey(const ValueKey('host-pass-set')));
    await until(tester, () => host.state == HostState.up && ((host as RelayHost).hub?.asksPass ?? false) && find.text(passWords).evaluate().isNotEmpty, 'the pass phrase was never set');
    expect(find.text(passWords), findsOneWidget);
    expect(find.byKey(const ValueKey('host-pass-clear')), findsOneWidget);
    // (The toast that said so goes first.)
    await tester.pump(const Duration(seconds: 6));

    // Someone else's relay, hosted from their app, on this network, asking a pass phrase.
    final theirs = makeHost(Kept(), lan: true, via: public.via, viaPlain: true, viaPorts: {public.port}, viaDial: public.viaDial);
    addTearDown(theirs.shutdown);
    await tester.runAsync(() async {
      await theirs.setOn(true);
      await theirs.setPass('their own phrase');
      await waitFor(() => theirs.viaLink.kind == ViaKind.stays, 'their relay was never let stay: ${theirs.viaLink.kind}');
    });
    final url = theirs.lanUrls.single;
    await type(tester, find.byKey(const ValueKey('relay-address')), url);
    await tap(tester, find.byKey(const ValueKey('relay-check-and-use')));
    await until(tester, () => find.byKey(const ValueKey('relay-words')).evaluate().isNotEmpty, '"Use this relay?" was never asked');
    await tester.pump(const Duration(milliseconds: 300));
    expect(textOf(tester, const ValueKey('relay-words')), contains(joinHostedWords));
    expect(find.byKey(const ValueKey('relay-pass')), findsOneWidget, reason: 'it asks for a pass phrase');
    // Without one, nothing changes, and it says why.
    await tap(tester, find.text('Use this relay'));
    await until(tester, () => find.byKey(const ValueKey('relay-problem')).evaluate().isNotEmpty, 'it never said a pass phrase is wanted');
    expect(textOf(tester, const ValueKey('relay-problem')), 'This relay asks for a pass phrase: whoever runs it can give it to you.');
    expect(Net.instance.hubUrl, Net.defaultHub);
    // With the wrong one it moves, the relay refuses it, and the phrase is asked for where the relay in use is shown.
    await tap(tester, find.byKey(const ValueKey('relay-check-and-use')));
    await until(tester, () => find.byKey(const ValueKey('relay-pass')).evaluate().isNotEmpty, '"Use this relay?" was never asked again');
    await tester.pump(const Duration(milliseconds: 300));
    await type(tester, find.byKey(const ValueKey('relay-pass')), 'not their phrase');
    await tap(tester, find.text('Use this relay'));
    await until(tester, () => Net.instance.hubUrl == url && Net.instance.hub?.url == url, 'it never moved');
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(() => Net.instance.want('test', true));
    await until(tester, () => Net.instance.hub!.passRefused == 'wrong' && find.byKey(const ValueKey('relay-pass-field')).evaluate().isNotEmpty, 'the wrong phrase was never said to be wrong');
    expect(textOf(tester, const ValueKey('relay-pass-why')), 'The pass phrase given isn\'t this relay\'s.');
    await type(tester, find.byKey(const ValueKey('relay-pass-field')), 'their own phrase');
    await tap(tester, find.byKey(const ValueKey('relay-pass-try')));
    await until(tester, () => Net.instance.hub!.state.value == CarrierState.up, 'it never signed in with the right phrase');
    await until(tester, () => find.byKey(const ValueKey('relay-pass-field')).evaluate().isEmpty, 'the phrase is still asked for once it is right');
    // On it, what its keeper sees is said for as long as this app is there, and it is nobody's "own relay".
    await until(tester, () => find.byKey(const ValueKey('relay-hosted')).evaluate().isNotEmpty, 'what its keeper sees was never said');
    expect(find.text(joinHostedWords), findsOneWidget);
    expect(textOf(tester, const ValueKey('relay-in-use')), 'A relay in someone\'s app: 127.0.0.1:${Uri.parse(url).port}');
    await tester.runAsync(() => Net.instance.want('test', false));
    await done(tester);
  });

  testWidgets('a joiner isn\'t offered one that its public relay doesn\'t let stay, and is told why (the second review, 2026-11-23)', (tester) async {
    final state = AppState();
    await open(tester, state);
    // Someone else's on this network. Under a test its public relay is never reached: not let stay.
    final theirs = makeHost(Kept(), lan: true);
    addTearDown(theirs.shutdown);
    await tester.runAsync(() => theirs.setOn(true));
    await type(tester, find.byKey(const ValueKey('relay-address')), theirs.lanUrls.single);
    await tap(tester, find.byKey(const ValueKey('relay-check-and-use')));
    await until(tester, () => find.byKey(const ValueKey('relay-words')).evaluate().isNotEmpty, '"Use this relay?" was never asked');
    await tester.pump(const Duration(milliseconds: 300));
    final words = textOf(tester, const ValueKey('relay-words'));
    expect(words, contains(movingWords(Net.defaultHub)));
    expect(words, contains(hostedNotLinkedWords));
    expect(words, contains(lanSeenWords), reason: 'on a network address, what the network sees is said to the joiner too');
    expect(find.text('Use this relay'), findsNothing);
    Navigator.of(tester.element(find.byKey(const ValueKey('relay-words'))), rootNavigator: true).pop();
    await tester.pump(const Duration(milliseconds: 300));
    await done(tester);
  });
}
