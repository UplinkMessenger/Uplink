import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/app/sounds.dart';
import 'package:ghost_messaging/ui/account/app_lock_ui.dart' show PinSetScreen;
import 'package:ghost_messaging/ui/account/desk_setup.dart';
import 'package:ghost_messaging/ui/account/desk_setup_steps.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show addInboxSettings, inboxSettingsSections;
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell;
import 'package:ghost_messaging/ui/shell/window_chrome.dart';
import 'package:glacier/glacier.dart';

import '../../support/direct_world.dart' show PlainCarrier;
import '../../support/list_harness.dart';
import '../../support/space_call_harness.dart' show SpaceHarness;

/// A computer of its own, as far as it is asked (Sms.computer).
class _Computer extends Fake implements SmsCalls {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => null;
}

/// A network that is signed in to when it is told to be.
class _Net extends InboxNetwork {
  _Net(this.id);
  @override
  final String id;
  InboxState _state = InboxState.signedOut;

  @override
  String get name => id;
  @override
  InboxState get state => _state;
  set state(InboxState state) {
    _state = state;
    notifyListeners();
  }

  @override
  String? get error => null;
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
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async => state = InboxState.signedOut;
}

class _Files extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(await File(key).readAsBytes());
}

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _in(String key, Finder what) => find.descendant(of: _key(key), matching: what);

/// The page the window comes up over.
class _Behind extends StatelessWidget {
  const _Behind();
  @override
  Widget build(BuildContext context) => ColoredBox(color: context.tokens.color('app-paper'), child: const SizedBox.expand());
}

BuildContext _page(WidgetTester tester) => tester.element(find.byType(_Behind));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final discord = _Net('discord'), slack = _Net('slack');

  setUp(() {
    ListPhone([]).install();
    discord.state = slack.state = InboxState.signedOut;
    Inbox.instance = Inbox.of([discord, slack]);
    DeskSetup.signIn = null;
    // A new computer has an account of its own, and no phone linked.
    Sms.standalone = true;
  });
  tearDown(() async {
    Sms.standalone = false;
    Inbox.instance = null;
    DeskSetup.signIn = null;
    // A window left open by a test keeps the strip's place; the next begins with none.
    MacChrome.onboarding.value = 0;
    await Words.instance.use('en');
  });

  Future<(AppState, Future<Set<String>>)> open(WidgetTester tester, {SetupStep start = SetupStep.language, Size size = const Size(1280, 800)}) async {
    final app = AppState();
    await pumpScreen(tester, await loadSheet(tester), const _Behind(), app, size: size, platform: 'desktop');
    final done = showDeskSetup(_page(tester), start: start);
    await settle(tester);
    return (app, done);
  }

  testWidgets('goes through its five steps in order, back again, and to any of them from the list', (tester) async {
    final (app, done) = await open(tester);
    expect(MacChrome.onboarding.value, 1, reason: 'the title strip keeps its buttons back');
    for (final step in SetupStep.values) {
      expect(tester.widget<Text>(_key('setup-title')).data, step.title);
      expect(_key('setup-back'), step == SetupStep.language ? findsNothing : findsOneWidget);
      expect(_in('setup-next', find.text(step == SetupStep.values.last ? 'Open Uplink' : 'Continue')), findsOneWidget);
      if (step != SetupStep.values.last) await tester.tap(_key('setup-next'));
      await settle(tester);
    }
    await tester.tap(_key('setup-back'));
    await settle(tester);
    expect(tester.widget<Text>(_key('setup-title')).data, SetupStep.security.title);
    await tester.tap(_key('setup-step-look'));
    await settle(tester);
    expect(tester.widget<Text>(_key('setup-title')).data, SetupStep.look.title);
    expect(app.choice(DeskSetup.pref, ''), '', reason: 'still open');
    await tester.tap(_key('setup-step-notifications'));
    await settle(tester);
    await tester.tap(_key('setup-next'));
    await settle(tester);
    expect(_key('desk-setup'), findsNothing);
    expect(await done, isEmpty);
    expect(app.choice(DeskSetup.pref, ''), 'done');
    expect(MacChrome.onboarding.value, 0);
  });

  testWidgets('every choice is the app\'s own setting, made as it is pressed and said in the list', (tester) async {
    final (app, _) = await open(tester);
    await tester.runAsync(() => Net.instance.start(app, carriers: [PlainCarrier('hub')]));
    addTearDown(() => tester.runAsync(Net.instance.shutdown));
    Future<void> step(SetupStep to) async {
      await tester.tap(_key('setup-step-${to.name}'));
      await settle(tester);
    }

    await tester.tap(_key('setup-language-es'));
    expect(app.choice(Words.key, ''), 'es');

    await step(SetupStep.look);
    expect(_in('setup-step-look', find.text('Orbit')), findsOneWidget, reason: 'what a new install starts in');
    await tester.tap(_key('setup-look-rose'));
    await settle(tester);
    expect(app.look, Look.rose);
    expect(_in('setup-step-look', find.text('Rosé')).evaluate().length + _in('setup-step-look', find.text('Rose')).evaluate().length, 1);
    await tester.tap(_key('setup-look-ghost'));
    await settle(tester);
    expect((app.look, app.theme), (Look.ghost, 'dark'), reason: 'Graphite is the dark half');
    await tester.tap(_key('setup-look-system'));
    await settle(tester);
    expect((app.theme, app.choice(Look.pref, '')), ('system', ''));

    await step(SetupStep.security);
    final net = Net.instance, masked = net.masked;
    await tester.tap(_in('security-ip-mask', find.byType(GlacierSwitch)));
    await settle(tester);
    expect(net.masked, !masked);
    expect(_key('security-hop'), findsNothing, reason: 'its address is typed on a page of its own');

    await step(SetupStep.notifications);
    expect(_in('setup-step-notifications', find.text('On')), findsOneWidget);
    await tester.tap(_in('setup-notif_island', find.byType(GlacierSwitch)));
    await tester.tap(_in('setup-notif_preview', find.byType(GlacierSwitch)));
    await settle(tester);
    expect((app.flag('notif_island'), app.flag('notif_preview')), (false, false));
    expect(_in('setup-step-notifications', find.text('Off')), findsOneWidget);
    Sounds.instance.start(app);
    await tester.tap(_in('setup-sounds', find.byType(GlacierSwitch)));
    expect(app.flag('sounds'), isFalse);
  });

  testWidgets('the app\'s lock is set on its own page, over the window', (tester) async {
    await open(tester, start: SetupStep.security);
    expect(AppLock.instance.isSet, isFalse);
    await tester.tap(_in('security-lock', find.byType(GlacierSwitch)));
    await settle(tester);
    expect(find.byType(PinSetScreen), findsOneWidget);
  });

  testWidgets('with no sign-in yet, apps are picked and handed over at the end, and none says it is connected', (tester) async {
    final (_, done) = await open(tester, start: SetupStep.chats);
    expect(find.byType(SetupApps), findsOneWidget);
    expect(_in('setup-step-chats', find.text('None yet')), findsOneWidget);
    for (final app in ['discord', 'slack', androidTexts, 'slack']) {
      await tester.tap(_key('setup-app-$app'));
      await tester.pump();
    }
    await settle(tester);
    expect(_in('setup-step-chats', find.text('Discord, Android texts')), findsOneWidget, reason: 'Slack was pressed twice');
    expect(find.text('Connected'), findsNothing);
    await tester.tap(_key('setup-step-notifications'));
    await settle(tester);
    await tester.tap(_key('setup-next'));
    await settle(tester);
    expect(await done, {'discord', androidTexts});
  });

  testWidgets('a sign-in handed to it starts only at a press, turns the tile while it runs, and the network says how it went', (tester) async {
    final asked = <String>[];
    var under = Completer<void>();
    DeskSetup.signIn = (context, network) {
      asked.add(network.id);
      return under.future;
    };
    final (_, done) = await open(tester, start: SetupStep.chats);
    expect(asked, isEmpty);
    await tester.tap(_key('setup-app-discord'));
    await tester.tap(_key('setup-app-discord'), warnIfMissed: false);
    await tester.pump();
    expect(asked, ['discord'], reason: 'once, however often it is pressed');
    // Given up: as it was, and to be tried again.
    under.complete();
    await settle(tester);
    expect(find.text('Connected'), findsNothing);
    under = Completer<void>();
    await tester.tap(_key('setup-app-discord'));
    discord.state = InboxState.ready;
    under.complete();
    await settle(tester);
    expect(_in('setup-app-discord', find.text('Connected')), findsOneWidget);
    expect(_in('setup-step-chats', find.text('Discord')), findsOneWidget);
    await tester.tap(_key('setup-app-discord'), warnIfMissed: false);
    expect(asked, ['discord', 'discord'], reason: 'connected already');
    // A phone's texts are no network.
    await tester.tap(_key('setup-app-$androidTexts'));
    expect(asked.length, 2);
    await tester.tap(_key('setup-step-notifications'));
    await settle(tester);
    await tester.tap(_key('setup-next'));
    await settle(tester);
    expect(await done, {androidTexts});
  });

  testWidgets('Escape and Not now pass it by, whatever was picked, and Escape on a window over it closes only that', (tester) async {
    for (final way in ['escape', 'not now']) {
      final (app, done) = await open(tester, start: SetupStep.chats);
      await tester.tap(_key('setup-app-discord'));
      await tester.pump();
      if (way == 'escape') {
        final over = Navigator.of(tester.element(_key('desk-setup')), rootNavigator: true).push(PageRouteBuilder<void>(
          opaque: false,
          barrierDismissible: true,
          pageBuilder: (_, _, _) => const FocusScope(autofocus: true, child: Center(child: SizedBox(key: ValueKey('over'), width: 10, height: 10))),
        ));
        await settle(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        await over;
        expect(_key('over'), findsNothing);
        expect(_key('desk-setup'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await tester.tap(_key('setup-not-now'));
      }
      await settle(tester);
      expect(await done, isEmpty, reason: way);
      expect(app.choice(DeskSetup.pref, ''), 'done', reason: way);
    }
  });

  testWidgets('it fits small windows, large words and a language read from the right', (tester) async {
    for (final size in [const Size(1280, 800), const Size(820, 560), const Size(640, 480)]) {
      final (_, done) = await open(tester, size: size);
      for (final step in SetupStep.values) {
        await tester.tap(_key('setup-step-${step.name}'));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '$size ${step.name}');
      }
      await tester.tap(_key('setup-not-now'));
      await settle(tester);
      await done;
    }
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (app, _) = await open(tester);
    app.set(Words.key, 'ar');
    await tester.runAsync(() => Words.instance.follow(app, bundle: _Files()));
    for (final step in SetupStep.values) {
      await tester.tap(_key('setup-step-${step.name}'));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'large, Arabic, ${step.name}');
    }
    expect(tester.getCenter(_key('setup-step-look')).dx, greaterThan(tester.getCenter(_key('setup-title')).dx), reason: 'the steps are at the right');
  });

  testWidgets('pictures with real fonts, over the app: each step, in the look it starts in, a light one, small and from the right (build/desk-setup/*)', (tester) async {
    final h = await SpaceHarness.load(tester);
    Future<void> shot(String name, {Look? look, String? language, Size size = const Size(1280, 800), List<SetupStep> steps = SetupStep.values}) async {
      final app = AppState();
      Sounds.instance.start(app);
      if (look != null) app.set(Look.pref, look.name);
      if (look == Look.ghost) app.setTheme('light');
      if (language != null) {
        app.set(Words.key, language);
        await tester.runAsync(() => Words.instance.follow(app, bundle: _Files()));
      }
      await pumpScreen(tester, h.sheet, KeyedSubtree(key: ValueKey(name), child: const AppShell()), app, size: size, platform: 'desktop', direction: Words.instance.direction);
      await settle(tester);
      final done = showDeskSetup(tester.element(find.byType(AppShell)));
      await settle(tester);
      discord.state = InboxState.ready;
      for (final step in steps) {
        await tester.tap(_key('setup-step-${step.name}'));
        if (step == SetupStep.chats) {
          await tester.pump();
          await tester.tap(_key('setup-app-slack'));
        }
        await settle(tester);
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull, reason: '$name ${step.name}');
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/desk-setup/$name-${step.index + 1}-${step.name}.png'));
      }
      await tester.tap(_key('setup-not-now'));
      await settle(tester);
      await done;
      if (language != null) await Words.instance.use('en');
    }

    await shot('orbit');
    await shot('light', look: Look.ghost);
    await shot('small', size: const Size(700, 520), steps: const [SetupStep.language, SetupStep.chats, SetupStep.look]);
    await shot('arabic', language: 'ar', steps: const [SetupStep.language, SetupStep.chats, SetupStep.security]);
  });

  group('when it comes up', () {
    tearDown(DeskSetup.release);

    testWidgets('once, for a computer that began at the welcome', (tester) async {
      final app = AppState();
      await pumpScreen(tester, await loadSheet(tester), const _Behind(), app, size: const Size(1280, 800), platform: 'desktop');
      final before = Sms.calls;
      Sms.calls = _Computer();
      addTearDown(() => Sms.calls = before);
      await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'jordan'), ValueNotifier(0), () => null));
      addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
      // One that was here before: never.
      expect(await DeskSetup.showIfDue(_page(tester)), isEmpty);
      expect(_key('desk-setup'), findsNothing);
      DeskSetup.expect(app);
      expect(DeskSetup.due(app), isTrue);
      // Something else is open: left for the next start.
      final over = Navigator.of(_page(tester)).push(PageRouteBuilder<void>(opaque: false, pageBuilder: (_, _, _) => const SizedBox()));
      await settle(tester);
      expect(await DeskSetup.showIfDue(_page(tester)), isEmpty);
      expect(DeskSetup.due(app), isTrue);
      Navigator.of(_page(tester)).pop();
      await settle(tester);
      await over;
      final done = DeskSetup.showIfDue(_page(tester));
      await settle(tester);
      expect(_key('desk-setup'), findsOneWidget);
      await tester.tap(_key('setup-not-now'));
      await settle(tester);
      await done;
      DeskSetup.expect(app);
      expect(DeskSetup.due(app), isFalse, reason: 'signing out and in again asks nothing');
    });

    testWidgets('by itself, once the app is up, and what was picked is signed in to in Settings › Connections', (tester) async {
      final app = AppState()..keep(DeskSetup.pref, 'due');
      addInboxSettings();
      addTearDown(() => SettingsSources.remove(inboxSettingsSections));
      await tester.runAsync(() => Me.instance.start(MemoryMeStore()..set('me_username', 'jordan'), ValueNotifier(0), () => null));
      addTearDown(() => tester.runAsync(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null)));
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1280, 800), platform: 'desktop');
      await tester.pump(const Duration(milliseconds: 700));
      await settle(tester);
      expect(_key('desk-setup'), findsOneWidget);
      await tester.tap(_key('setup-step-chats'));
      await settle(tester);
      await tester.tap(_key('setup-app-discord'));
      await tester.tap(_key('setup-step-notifications'));
      await settle(tester);
      await tester.tap(_key('setup-next'));
      await settle(tester);
      expect(_key('desk-setup'), findsNothing);
      expect(app.choice(DeskSetup.pref, ''), 'done');
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('Connections'), findsWidgets);
    });

    test('waits for an account being made', () async {
      var clear = false;
      DeskSetup.hold();
      unawaited(DeskSetup.afterWelcome().then((_) => clear = true));
      await Future<void>.delayed(Duration.zero);
      expect(clear, isFalse);
      DeskSetup.release();
      await Future<void>.delayed(Duration.zero);
      expect(clear, isTrue);
    });
  });
}
