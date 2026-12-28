// The phone app from the outside: opened from a notification, a home screen widget, a link or shared text, and through
// its first setup. A slow answer about an earlier tap must not replace the newest one.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/appearance/backgrounds.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/app/first_start.dart';
import 'package:ghost_messaging/main.dart' show GhostMessagingApp;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/overlay.dart';
import 'package:ghost_messaging/standalone/welcome.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart';
import 'package:ghost_messaging/ui/common/page.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/account/computers.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';

class _TestAccount extends Account {
  _TestAccount(Account original) : super(relay: original.relay, port: original.port, store: original.store, profiles: original.profiles);

  void signedOut() {
    ended = true;
    notifyListeners();
  }
}

class _Phone {
  List<String> widgets = const [];
  final snapshots = <Map<String, dynamic>?>[];
  bool isDefault = true;
  bool permitted = true;
  int permissionRequests = 0;
  int initialReads = 0;
  Map<String, int>? palette;
  Map<String, Object>? initial;
  final services = <AppState>[];
  final calls = <MethodCall>[];
  final waiting = <String, Completer<void>>{};

  Future<Object?> answer(MethodCall call) async {
    calls.add(call);
    final defaultAtCall = isDefault;
    final hold = waiting[call.method];
    if (hold != null) await hold.future;
    if (call.method == 'homeWidgetKinds') return widgets;
    if (call.method == 'homeWidgetData') {
      snapshots.add(call.arguments == null ? null : jsonDecode(call.arguments as String) as Map<String, dynamic>);
      return null;
    }
    final args = (call.arguments as Map?) ?? const {};
    switch (call.method) {
      case 'status':
      case 'requestPermissions':
        if (call.method == 'requestPermissions') permissionRequests++;
        return {'isDefault': defaultAtCall, 'contacts': permitted, 'notifications': permitted, 'phone': true};
      case 'systemPalette':
        return palette;
      case 'deskPeek':
        return {'name': 'Office'};
      case 'deskState':
        return <String, Object?>{};
      case 'openRequest':
        initialReads++;
        return initial;
      case 'people':
        return [ListPhone.person('+1555123000${args['thread']}', 'Friend ${args['thread']}')];
      case 'threadFor':
        return 9;
      case 'contact':
        return ListPhone.person(args['address'] as String, 'Recipient');
      default:
        return null;
    }
  }

  Future<void> mount(WidgetTester tester, AppState state) async {
    tester.view
      ..physicalSize = const Size(1100, 780)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), answer);
    await tester.pumpWidget(GhostMessagingApp(sheet: await loadSheet(tester), state: state, startServices: services.add));
    await settle(tester);
  }
}

void _pause(WidgetTester tester) {
  final binding = tester.binding;
  if (binding.lifecycleState == AppLifecycleState.paused) return;
  if (binding.lifecycleState != AppLifecycleState.hidden) {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  }
  binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

Future<void> _resume(WidgetTester tester) async {
  _pause(tester);
  for (final state in const [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await settle(tester);
}

Future<void> _open(WidgetTester tester, OpenRequest req) async {
  Sms.instance.opens.add(req);
  await settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  late _Phone phone;
  late AppState state;
  setUp(() {
    phone = _Phone();
    state = AppState()..setFlag('onboarded', true);
  });
  tearDown(() {
    Sms.noScreen = false;
    Sms.textsOff = false;
  });

  testWidgets('if chat storage cannot open, the phone warns and retries on resume', (tester) async {
    final old = Sms.calls;
    final previous = UsernameChats.app;
    final root = Directory.systemTemp.createTempSync('uplink-chats-busy-');
    final busy = File('${root.path}/busy')..writeAsStringSync('blocked');
    final calls = OverlayCalls(old, File('${busy.path}/username_chats.json'));
    Sms.calls = calls;
    addTearDown(() async {
      Sms.calls = old;
      UsernameChats.app = previous;
      await calls.chats.close();
      await calls.chats.seat.end();
      root.deleteSync(recursive: true);
    });
    await phone.mount(tester, state);
    final reports = phone.calls.where((c) => c.method == 'friendChatsOpen').map((c) => c.arguments);
    expect(reports, [{'open': false}]);
    expect(find.textContaining("Couldn't open your chats with friends"), findsWidgets);
    await _resume(tester);
    expect(reports, [{'open': false}, {'open': false}]);
    await _close(tester);
  });

  testWidgets('a home widget opens TL;DR on a cold start and clears on a privacy change', (tester) async {
    phone.widgets = ['brief'];
    phone.initial = {'homeWidget': 'dashboard'};
    await phone.mount(tester, state);
    await settle(tester);
    expect(find.byKey(const ValueKey('tldr-dashboard')), findsOneWidget);
    expect(phone.snapshots.last, contains('brief'));
    expect(phone.snapshots.last, isNot(contains('chats')));
    state.setFlag('notif_preview', false);
    await settle(tester);
    expect(phone.snapshots.last, isNull);
    state.setFlag('notif_preview', true);
    await _resume(tester);
    expect(phone.snapshots.last, contains('brief'));
    phone.widgets = ['chats'];
    Sms.instance.widgetsChanged.add(null);
    await settle(tester);
    expect(phone.snapshots.last, contains('chats'));
    phone.isDefault = false;
    state.setFlag('rcs_setup', true);
    await _resume(tester);
    expect(find.text('Set up RCS'), findsWidgets);
    Sms.instance.widgetsChanged.add(null);
    await settle(tester);
    expect(phone.snapshots.last, isNull);
    phone.isDefault = true;
    await _resume(tester);
    expect(phone.snapshots.last, contains('chats'));
    expect(phone.services, [state]);
    await _open(tester, const OpenRequest(homeWidget: 'compose'));
    expect(find.byType(ComposeScreen), findsOneWidget);
    phone.widgets = [];
    Sms.instance.widgetsChanged.add(null);
    await settle(tester);
    expect(phone.snapshots.last, isNull);
    await _close(tester);
  });

  testWidgets('restoring default texting in Android during RCS setup starts services once and reads the pending notification', (
    tester,
  ) async {
    phone.isDefault = false;
    state.setFlag('rcs_setup', true);
    await phone.mount(tester, state);
    expect(find.text('Set up RCS'), findsWidgets);
    expect(phone.services, isEmpty);
    expect(phone.initialReads, 0);

    phone.isDefault = true;
    await _resume(tester);
    expect(find.byType(AppShell), findsOneWidget);
    expect(phone.services, [state]);
    expect(phone.initialReads, 1);
    await _resume(tester);
    expect(phone.services, [state]);
    expect(phone.initialReads, 1);
    await _close(tester);
  });

  testWidgets('a slow contact lookup cannot replace the next notification', (tester) async {
    await phone.mount(tester, state);
    final slow = phone.waiting['people'] = Completer<void>();
    await _open(tester, const OpenRequest(thread: 1));
    expect(phone.calls.where((c) => c.method == 'people'), isNotEmpty);
    phone.waiting.clear();
    await _open(tester, const OpenRequest(thread: 2));
    expect(AppShellState.live!.thread, 2);
    slow.complete();
    await settle(tester);
    expect(AppShellState.live!.thread, 2);
    await _close(tester);
  });

  testWidgets('launch permission prompt cannot hide a more recent tap', (tester) async {
    phone.permitted = false;
    phone.initial = {'thread': 1};
    final prompt = phone.waiting['requestPermissions'] = Completer<void>();
    await phone.mount(tester, state);
    expect(phone.initialReads, 0);
    await _open(tester, const OpenRequest(thread: 2));
    prompt.complete();
    await settle(tester);
    expect(phone.initialReads, 1);
    expect(AppShellState.live!.thread, 2);
    await _close(tester);
  });

  for (final (method, request) in [
    ('people', const OpenRequest(inbox: 'snooze:text:1')),
    ('threadFor', const OpenRequest(addresses: ['+15551230009'])),
    ('contact', const OpenRequest(addresses: ['+15551230009'])),
  ]) {
    testWidgets('new notification supersedes a pending $method lookup', (tester) async {
      await phone.mount(tester, state);
      final pending = phone.waiting[method] = Completer<void>();
      await _open(tester, request);
      expect(phone.calls.where((c) => c.method == method), isNotEmpty);
      phone.waiting.clear();
      await _open(tester, const OpenRequest(thread: 6));
      pending.complete();
      await settle(tester);
      expect(AppShellState.live!.thread, 6);
      await _close(tester);
    });
  }

  testWidgets('a notification lookup that outlives the app is ignored', (tester) async {
    await phone.mount(tester, state);
    final slow = phone.waiting['people'] = Completer<void>();
    await _open(tester, const OpenRequest(thread: 1));
    await _close(tester);
    slow.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(AppShellState.live, isNull);
  });

  testWidgets('a changed wallpaper updates the phone palette on resume without restarting services', (tester) async {
    final original = PhonePalette.current;
    addTearDown(() => PhonePalette.current = original);
    await phone.mount(tester, state);
    final refreshed = <Color?>[];
    state.addListener(() => refreshed.add(PhonePalette.current?['accent1_100']));
    phone.palette = {'accent1_100': 0x224466};
    await _resume(tester);
    expect(refreshed, contains(const Color(0xff224466)));
    phone.palette = {'accent1_100': 0x6688aa};
    await _resume(tester);
    expect(refreshed.last, const Color(0xff6688aa));
    expect(phone.services, [state]);
    await _close(tester);
  });

  testWidgets('a late status read cannot put the app back into setup after resume', (tester) async {
    final startup = phone.waiting['status'] = Completer<void>();
    phone.isDefault = false;
    state.setFlag('rcs_setup', true);
    await phone.mount(tester, state);
    expect(phone.services, isEmpty);
    phone.waiting.clear();
    phone.isDefault = true;
    await _resume(tester);
    expect(phone.services, [state]);
    startup.complete();
    await settle(tester);
    expect(phone.services, [state]);
    expect(find.byType(AppShell), findsOneWidget);
    expect(Sms.textsOff, isFalse);
    await _close(tester);
  });

  testWidgets('a screen already present when the engine starts asks for permissions immediately', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Sms.noScreen = true;
    phone.permitted = false;
    await phone.mount(tester, state);
    expect(Sms.noScreen, isFalse);
    expect(phone.permissionRequests, 1);
    await _close(tester);
  });

  testWidgets('passing RCS by opens the app and records the choice', (tester) async {
    phone.isDefault = false;
    state.setFlag('rcs_setup', true);
    await phone.mount(tester, state);
    expect(phone.services, isEmpty);
    tester.widget<GhostPage>(find.byType(GhostPage)).onBack!();
    await settle(tester);
    expect(state.flag(textsSkippedKey), isTrue);
    expect(Sms.textsOff, isTrue);
    expect(phone.services, [state]);
    expect(find.byType(AppShell), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a first launch without texts asks for a username and keeps incoming links off the shell', (tester) async {
    phone.isDefault = false;
    state.setFlag('onboarded', false);
    await phone.mount(tester, state);
    expect(find.byType(StandaloneWelcome), findsOneWidget);
    expect(state.flag(accountDueKey), isTrue);
    await _open(tester, const OpenRequest(add: 'invalid'));
    await _open(tester, const OpenRequest(circle: 'invalid'));
    expect(find.byType(AppShell), findsNothing);
    tester.widget<StandaloneWelcome>(find.byType(StandaloneWelcome)).onDone();
    await settle(tester);
    expect(state.flag(accountDueKey), isFalse);
    expect(find.byType(AppShell), findsOneWidget);
    await _close(tester);
  });

  testWidgets('an account kept from before opens on its chats, though the mark of a new install is still on', (tester) async {
    state.setFlag(accountDueKey, true);
    state.set('acct_address', '0xabc');
    await phone.mount(tester, state);
    expect(find.byType(StandaloneWelcome), findsNothing);
    expect(find.byType(AppShell), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a background launch delays permissions until a screen appears', (tester) async {
    _pause(tester);
    Sms.noScreen = true;
    phone.permitted = false;
    await phone.mount(tester, state);
    expect(phone.permissionRequests, 0);
    expect(phone.services, [state]);
    await _resume(tester);
    expect(Sms.noScreen, isFalse);
    expect(phone.permissionRequests, 1);
    await _resume(tester);
    expect(phone.permissionRequests, 1);
    await _close(tester);
  });

  testWidgets('shared text, a device warning and a pairing offer open the intended destinations', (tester) async {
    await phone.mount(tester, state);
    await _open(tester, const OpenRequest(body: 'Shared note'));
    expect(tester.widget<ComposeScreen>(find.byType(ComposeScreen)).body, 'Shared note');
    await _open(tester, const OpenRequest(inbox: 'account:devices'));
    expect(find.byType(DevicesScreen), findsOneWidget);
    await _open(tester, const OpenRequest(pairing: 'office-qr'));
    expect(tester.widget<PairComputerScreen>(find.byType(PairComputerScreen)).offered, 'office-qr');
    expect(phone.calls.where((c) => c.method == 'deskPair'), isEmpty);
    await _close(tester);
  });

  testWidgets('malformed links and expired notifications do not open the wrong conversation', (tester) async {
    await phone.mount(tester, state);
    for (final (request, kind) in [
      (const OpenRequest(circle: 'invalid'), 'circle'),
      (const OpenRequest(relay: 'invalid'), 'relay'),
      (const OpenRequest(add: 'invalid'), 'add-me'),
    ]) {
      await _open(tester, request);
      expect(find.textContaining('That $kind link'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await settle(tester);
    }
    for (final inbox in ['circle:gone', 'snooze:space:gone', 'snooze:text:bad', 'space:gone', 'not-installed:id']) {
      await _open(tester, OpenRequest(inbox: inbox));
      expect(AppShellState.live!.thread, isNull);
      expect(AppShellState.live!.paneShowing, isNull);
    }
    await _close(tester);
  });

  testWidgets('an existing standalone profile opens the app shell without the welcome or phone permission requests', (tester) async {
    await startProfile(ProfileFriends());
    final previous = Sms.standalone;
    Sms.standalone = true;
    addTearDown(() => Sms.standalone = previous);
    await phone.mount(tester, state);
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(StandaloneWelcome), findsNothing);
    expect(phone.permissionRequests, 0);
    expect(phone.services, [state]);
    await _close(tester);
  });

  testWidgets('standalone sign-out replaces the welcome without opening conversations', (tester) async {
    // A profile is a core snapshot. Changing the previous test's store does not sign it out.
    await startProfile(ProfileFriends(), name: '');
    final original = Account.instance;
    final account = _TestAccount(original);
    Sms.standalone = true;
    Account.instance = account;
    addTearDown(() {
      Sms.standalone = false;
      Account.instance = original;
      account.dispose();
    });
    await phone.mount(tester, state);
    expect(find.byType(StandaloneWelcome), findsOneWidget);
    account.signedOut();
    await settle(tester);
    expect(find.byType(RestartScreen), findsOneWidget);
    expect(find.byType(AppShell), findsNothing);
    await _close(tester);
  });

  testWidgets('a network notification keeps the chat, message and thread root together', (tester) async {
    final chat = InboxChat(network: 'telegram', id: '10', title: 'Jules', date: DateTime(2026), snippet: 'Hello');
    Inbox.instance = Inbox.of([
      FakeNetwork('telegram', 'Telegram', [chat], const {}),
    ]);
    addTearDown(() => Inbox.instance = null);
    await phone.mount(tester, state);
    await _open(tester, const OpenRequest(inbox: 'telegram:10\u001e57\u001f23'));
    final page = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(page.chatId, '10');
    expect(page.showMessage, '57');
    expect(page.showRoot, '23');
    expect(page.fallback, same(chat));
    expect(AppShellState.live!.paneShowing, 'inbox:telegram:10');
    await _close(tester);
  });

  testWidgets('circle joins, space mentions, legacy seeds and snoozes route to the matching room', (tester) async {
    final group = await Circles.instance.join(
      Circle(
        seed: '2' * 64,
        owner: '',
        manifest: CircleManifest(
          owner: '',
          version: 1,
          name: 'Team',
          hue: 'indigo',
          icon: 'sparkles',
          spaces: [CircleSpace(seed: '2a' * 32, name: 'General', kind: SpaceKind.text)],
        ),
      ),
    );
    final room = VoiceChannel.make('After hours');
    final own = Voice.instance.own;
    Voice.instance.own = [room];
    addTearDown(() async {
      Voice.instance.own = own;
      Voice.instance.view(null);
      await Circles.instance.clear();
    });
    await phone.mount(tester, state);
    await _open(tester, OpenRequest(inbox: 'circle:${group.seed}'));
    expect(AppShellState.live!.openCircleSeed, group.seed);
    final shows = Snoozed.instance.showRequests.value;
    for (final key in ['space:${room.seed}', 'space:${room.room}', 'snooze:space:${room.room}', 'snooze:space:${room.room}#42']) {
      AppShellState.live!.goHome();
      Voice.instance.view(null);
      await settle(tester);
      await _open(tester, OpenRequest(inbox: key));
      expect(Voice.instance.viewing, room);
      expect(AppShellState.live!.paneShowing, 'voice');
      expect(Snoozed.instance.showRequests.value, key.endsWith('#42') ? shows + 1 : shows);
    }
    Snoozed.instance.takeShow('space:${room.room}');
    await _close(tester);
  });

  testWidgets('launch, address, snooze and settings requests reach the phone shell', (tester) async {
    phone.initial = {'thread': 4};
    phone.permitted = false;
    await phone.mount(tester, state);
    expect(phone.permissionRequests, 1);
    expect(AppShellState.live!.thread, 4);
    await _open(tester, const OpenRequest(addresses: ['+15551230009'], body: 'Lunch?'));
    expect(AppShellState.live!.thread, 9);
    expect(find.text('Lunch?'), findsWidgets);
    await _open(tester, const OpenRequest(inbox: 'snooze:text:3#17'));
    expect(AppShellState.live!.thread, 3);
    await _open(tester, const OpenRequest(computers: true));
    expect(AppShellState.live!.settingsOpen, isTrue);
    await _close(tester);
  });
}
