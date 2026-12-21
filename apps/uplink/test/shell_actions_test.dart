import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/pending_link.dart';
import 'package:ghost_messaging/desktop/mini_window.dart';
import 'package:ghost_messaging/desktop/ui/desk_title_bar.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/keys.dart';
import 'package:ghost_messaging/net/name_watch.dart';
import 'package:ghost_messaging/net/packet.dart' show Envelope;
import 'package:ghost_messaging/plugins/pack/pack.dart' show InstalledPlugins, PackNotice;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/call_mini.dart' show MiniWords;
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/name_watch_words.dart';
import 'package:ghost_messaging/ui/nav_bar.dart';
import 'package:ghost_messaging/ui/nav_style.dart';
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import 'inbox_account_helper_test.dart' as bridge show FakeHelper, settle;
import 'support/call_crowd.dart';
import 'support/list_harness.dart';

final _team = Circle(
  seed: '4' * 64,
  owner: '',
  manifest: CircleManifest(
    owner: '',
    version: 1,
    name: 'Team',
    hue: 'indigo',
    icon: 'sparkles',
    spaces: [
      CircleSpace(seed: '4a' * 32, name: 'General', kind: SpaceKind.text),
      CircleSpace(seed: '4b' * 32, name: 'Planning', kind: SpaceKind.text),
    ],
  ),
);

Finder _key(String k) => find.byKey(ValueKey(k));

class _Plugins extends InstalledPlugins {
  _Plugins() : super(storeAllowed: false, devAllowed: false);

  final feed = StreamController<PackNotice>.broadcast();
  @override
  Stream<PackNotice> get notices => feed.stream;
}

void main() {
  late AppState state;
  late ListPhone phone;
  late GlobalKey<NavigatorState> root;
  late int reviews;

  setUp(() {
    phone = ListPhone([
      ListPhone.conversation(1, '+15550100', 'Call me when you land', name: 'Maya'),
      ListPhone.conversation(2, '+15550101', 'See you at eight', name: 'Jules', minutes: 8),
    ])..install();
    state = AppState()
      ..set('look', 'ghost')
      ..setTheme('light')
      ..setFlag('notif_joins', true);
    root = GlobalKey<NavigatorState>();
    reviews = 0;
  });

  tearDown(() async {
    Voice.instance.ringing = null;
    Voice.instance.session = null;
    FriendCalls.instance.ended.value = null;
    Circles.instance.removedFrom.value = null;
    await Circles.instance.clear();
    openCircleSpaceSeed.value = null;
  });

  Future<AppShellState> open(WidgetTester tester, {bool phoneSize = false, bool title = false, bool bevel = false}) async {
    final sheet = await loadSheet(tester);
    final shell = title
        ? Navigator(
            key: root,
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (context, _, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DeskTitleBar(navigator: root, onReviewSync: () => reviews++),
                  const Expanded(child: AppShell()),
                ],
              ),
            ),
          )
        : const AppShell();
    Keys.instance.start(state);
    await pumpScreen(
      tester,
      bevel ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]) : sheet,
      shell,
      state,
      size: phoneSize ? const Size(510, 900) : const Size(1220, 860),
      platform: phoneSize ? 'mobile' : 'desktop',
    );
    await settle(tester);
    return AppShellState.live!;
  }

  testWidgets('next, previous, sidebar and search commands operate on the visible list', (tester) async {
    final shell = await open(tester);
    expect(shell.runCommand(KeyCommand.toggleSidebar), isFalse);
    shell.openThread(1, const []);
    await settle(tester);
    expect(shell.runCommand(KeyCommand.nextChat), isTrue);
    await settle(tester);
    expect(shell.thread, 2);
    expect(shell.runCommand(KeyCommand.toggleSidebar), isTrue);
    await settle(tester);
    expect(shell.runCommand(KeyCommand.toggleSidebar), isTrue);
    await settle(tester);
    expect(shell.runCommand(KeyCommand.previousChat), isTrue);
    await settle(tester);
    expect(shell.thread, 1);
    expect(shell.runCommand(KeyCommand.closePage), isTrue);
    await settle(tester);
    expect(shell.pageOpen, isFalse);
    expect(shell.runCommand(KeyCommand.search), isTrue);
    await settle(tester);
    expect(Keys.searchFocus.hasFocus, isTrue);
  });

  testWidgets('settings and voice commands close the right pane, with unavailable actions left alone', (tester) async {
    final shell = await open(tester);
    expect(shell.runCommand(KeyCommand.settings), isTrue);
    await settle(tester);
    expect(shell.settingsOpen, isTrue);
    shell.settingsGone();
    await settle(tester);
    // In a wide window the list opens the first available section again.
    expect(shell.paneShowing, 'settings');
    shell.closeSettings();
    await settle(tester);
    expect(shell.runCommand(KeyCommand.voice), isTrue);
    await settle(tester);
    expect(shell.paneShowing, 'voice');
    expect(shell.runCommand(KeyCommand.closePage), isTrue);
    await settle(tester);
    for (final command in [
      KeyCommand.receiveDrop,
      KeyCommand.toggleMute,
      KeyCommand.toggleDeafen,
      KeyCommand.leaveCall,
      KeyCommand.miniWindow,
      KeyCommand.bold,
      KeyCommand.italic,
      KeyCommand.code,
      KeyCommand.strike,
      KeyCommand.spoiler,
      KeyCommand.quote,
    ]) {
      expect(shell.runCommand(command), isFalse, reason: command.name);
    }
  });

  testWidgets('push-to-talk releases the microphone on key up, and call commands reach the session', (tester) async {
    state.setFlag('push_to_talk', true);
    final shell = await open(tester);
    final session = crowdSession(2);
    Voice.instance.session = session;
    session.setMuted(true, quiet: true);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.backquote);
    expect(session.muted, isFalse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.backquote);
    expect(session.muted, isTrue);
    expect(shell.runCommand(KeyCommand.toggleMute), isTrue);
    expect(session.muted, isFalse);
    expect(shell.runCommand(KeyCommand.toggleDeafen), isTrue);
    expect(session.deafened, isTrue);
    expect(shell.runCommand(KeyCommand.toggleDeafen), isTrue);
    expect(session.deafened, isFalse);
    expect(shell.runCommand(KeyCommand.leaveCall), isTrue);
    await settle(tester);
    expect(Voice.instance.session, isNull);
  });

  testWidgets('declining a ringing call clears it and a call end is surfaced once', (tester) async {
    await open(tester);
    Voice.instance.ringing = VoiceRing(VoiceChannel.make('Call'), 'Maya', DateTime.now(), call: 'test-call');
    Sms.instance.ringAction.add('decline');
    await settle(tester);
    expect(Voice.instance.ringing, isNull);
    FriendCalls.instance.ended.value = 'Nobody answered';
    await settle(tester);
    expect(FriendCalls.instance.ended.value, isNull);
    expect(find.text('Nobody answered'), findsOneWidget);
  });

  testWidgets('circle notices can navigate to the destination, then report removal', (tester) async {
    final group = Circles.instance.join(_team);
    final shell = await open(tester);
    final now = DateTime.now().millisecondsSinceEpoch;
    Circles.instance.heardJoined(group, 'maya', 'Maya', now + 1);
    await settle(tester);
    expect(find.text('Maya joined Team'), findsOneWidget);
    await tester.tap(find.text('Open').last);
    await settle(tester);
    expect(shell.openCircleSeed, group.seed);
    Circles.instance.heardJoined(group, 'jules', 'Jules', now + 2);
    await settle(tester);
    expect(find.text('Jules joined Team'), findsOneWidget);
    Circles.instance.blends.onCame!(group.seed, 'Owls', 'Friday');
    await settle(tester);
    expect(find.text('Owls joined Friday'), findsOneWidget);
    Circles.instance.removedFrom.value = 'Team';
    await settle(tester);
    expect(Circles.instance.removedFrom.value, isNull);
    expect(find.text('You were removed from Team'), findsOneWidget);
  });

  testWidgets('a held invite is taken just once and opens its circle', (tester) async {
    expect(await PendingCircleLink.hold(_team.link), isTrue);
    final shell = await open(tester);
    expect(shell.openCircleSeed, _team.seed);
    expect(phone.prefs['pending_circle_link'], '');
    expect(find.text('You joined Team'), findsOneWidget);
  });

  Future<AppShellState> invite(WidgetTester tester, String link, {required bool held}) async {
    if (held) expect(await PendingCircleLink.hold(link), isTrue);
    final shell = await open(tester);
    if (held) {
      expect(phone.prefs['pending_circle_link'], '');
    } else {
      expect(shell.runCommand(KeyCommand.newChat), isTrue);
      await settle(tester);
      await tester.tap(find.text('Join a circle by link'));
      await settle(tester);
      await tester.enterText(find.byType(EditableText).last, link);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
    }
    return shell;
  }

  for (final held in [true, false]) {
    testWidgets('a circle on a different relay is explained before joining (held: $held)', (tester) async {
      final shell = await invite(tester, '${_team.link}@relay.example.com', held: held);
      expect(find.textContaining('relay.example.com'), findsOneWidget);
      expect(shell.openCircleSeed, isNull);
      expect(Circles.instance.bySeed(_team.seed), isNull);
    });

    testWidgets('a blend invite asks which circle to bring in (held: $held)', (tester) async {
      final blend = BlendInvite(
        seed: 'cd' * 32,
        secret: 'ab' * 32,
        hostOwner: '02${'ca' * 32}',
        hostName: 'Road crew',
        hostHue: 'indigo',
        name: 'Meetup',
        kind: SpaceKind.text,
      );
      final shell = await invite(tester, blend.words, held: held);
      expect(find.text('Bring a circle in'), findsOneWidget);
      expect(find.byKey(const ValueKey('words-save'), skipOffstage: false), findsNothing);
      expect(Circles.instance.blends.offerOf(blend.id)?.invite.name, 'Meetup');
      expect(shell.openCircleSeed, isNull);
    });
  }

  testWidgets('starting a chat from a malformed invite gives feedback without joining', (tester) async {
    final shell = await invite(tester, 'https://example.invalid/broken', held: false);
    expect(find.textContaining("isn't a circle's invite link"), findsOneWidget);
    expect(shell.openCircleSeed, isNull);
  });

  testWidgets('pasting a circle link from a message joins the linked circle', (tester) async {
    final shell = await invite(tester, 'Join us here: ${_team.link}', held: false);
    expect(shell.openCircleSeed, _team.seed);
    expect(Circles.instance.bySeed(_team.seed)?.name, 'Team');
  });

  for (final small in [false, true]) {
    testWidgets('Spaces restores the correct place on each circle dock (compact: $small)', (tester) async {
      state.set(NavStyle.pref, NavStyle.classic.name);
      final group = Circles.instance.join(_team);
      final shell = await open(tester, phoneSize: small);
      shell.openCircle(group);
      await settle(tester);
      if (small) {
        await tester.tap(_key('nav-circle-members'));
        await settle(tester);
        expect(shell.circleMembersOpen, group.seed);
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(shell.circleMembersOpen, isNull);
      } else {
        shell.show(const Text('About the team'), showing: 'circle-settings');
        await settle(tester);
        expect(find.text('About the team'), findsOneWidget);
      }
      await tester.tap(_key('nav-circle-spaces'));
      await settle(tester);
      expect(find.text('About the team'), findsNothing);
      expect(shell.openCircleSeed, group.seed);
      expect(shell.paneShowing, small ? isNull : 'circle');
      if (!small) {
        expect(openCircleSpaceSeed.value, group.channels.first.seed);
        await tester.tap(_key('nav-circle-spaces'));
        await settle(tester);
        expect(openCircleSpaceSeed.value, group.channels.first.seed);
      }
    });
  }

  testWidgets('switching workspaces on one service replaces the previous workspace chat', (tester) async {
    final folder = Directory.systemTemp.createTempSync('uplink-shell-workspaces-');
    final helper = bridge.FakeHelper()..linked = true;
    helper.answer = (r) => switch (r['op']) {
      'workspaces' => [
        for (final id in ['T1', 'T2', 'T3']) {'id': id, 'name': 'Team $id', 'me': 'me-1', 'connected': true},
      ],
      'chats' => [
        for (final (id, team, name, unread) in [('C1', 'T1', 'general', 2), ('C2', 'T2', 'travel', 0), ('C3', 'T2', 'animals', 0)])
          {
            'id': '$team-$id',
            'title': '#$name',
            'group': true,
            'kind': 'channel',
            'team': team,
            'name': name,
            'member': true,
            'unread': unread,
          },
      ],
      'history' => [],
      _ => null,
    };
    final slack = AccountHelper(slackService, link: () async => helper, folder: folder.path);
    final previous = Inbox.instance;
    addTearDown(() {
      Inbox.instance = previous;
      slack.dispose();
      folder.deleteSync(recursive: true);
    });
    await tester.runAsync(() async {
      await slack.start(state);
      await bridge.settle();
    });
    Inbox.instance = Inbox.of([slack]);
    final shell = await open(tester);
    Future<void> selectTeam(String id) async {
      final team = slack.workspaces.singleWhere((w) => w.id == id);
      await tester.tap(_key('rail-workspace-${team.key}'));
      await settle(tester);
      expect(shell.openWorkspaceKey, team.key);
    }

    await selectTeam('T1');
    expect(shell.paneShowing, 'inbox:slack:T1-C1');
    await selectTeam('T2');
    expect(shell.paneShowing, 'inbox:slack:T2-C3', reason: 'no unread chats, so the alphabetically first channel opens');
    await tester.tap(_key('workspace-chat-T2-C2'));
    await settle(tester);
    expect(shell.paneShowing, 'inbox:slack:T2-C2');
    await selectTeam('T2');
    expect(shell.paneShowing, 'inbox:slack:T2-C2', reason: 'reselecting the same workspace preserves the current chat');
    await selectTeam('T3');
    expect(shell.paneShowing, isNull, reason: 'an empty workspace must never show another workspace’s conversation');
    expect(shell.back(), isTrue);
    await settle(tester);
    expect(shell.openWorkspaceKey, 'slack:T2');
    expect(shell.paneShowing, 'inbox:slack:T2-C2', reason: 'Back must restore the selected channel, even if it is not the default');
    expect(shell.forward(), isTrue);
    await settle(tester);
    expect(shell.openWorkspaceKey, 'slack:T3');
    expect(shell.paneShowing, isNull);
    await tester.runAsync(() async {
      helper.event({'ev': 'unlinked', 'team': 'T2', 'error': 'Signed out by an admin'});
      await bridge.settle();
    });
    await settle(tester);
    expect(slack.workspaces.map((w) => w.id), isNot(contains('T2')));
    expect(shell.back(), isTrue);
    await settle(tester);
    expect(shell.openWorkspaceKey, 'slack:T1', reason: 'Back skips every page of a signed-out workspace');
    expect(shell.paneShowing, 'inbox:slack:T1-C1');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  });

  testWidgets('system back from a selected settings category closes both panes on desktop', (tester) async {
    final shell = await open(tester);
    shell.settings('appearance');
    await settle(tester);
    expect(shell.paneShowing, 'settings');
    expect(shell.settingsOpen, isTrue);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(shell.settingsOpen, isFalse);
    expect(shell.paneShowing, isNull);
  });

  testWidgets('a temporary detail route closes before history steps away from the pane', (tester) async {
    final shell = await open(tester);
    shell.show(const Text('Selected item'), showing: 'item');
    await settle(tester);
    final pane = Navigator.of(tester.element(find.text('Selected item')));
    unawaited(pane.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('More details'))));
    await settle(tester);
    expect(find.text('More details'), findsOneWidget);
    unawaited(pane.pushReplacement(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Text('Replacement details'))));
    await settle(tester);
    expect(find.text('Replacement details'), findsOneWidget);
    expect(shell.forward(), isFalse);
    expect(shell.back(), isTrue);
    await settle(tester);
    expect(find.text('Selected item'), findsOneWidget);
    expect(find.text('Replacement details'), findsNothing);
    expect(shell.paneShowing, 'item');
  });

  testWidgets('mini-window shortcut reports an unsupported window mode without leaving the call', (tester) async {
    await open(tester);
    CallMini.offeredForTest = true;
    addTearDown(() => CallMini.offeredForTest = null);
    final messenger = tester.binding.defaultBinaryMessenger;
    final requests = <bool>[];
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_desktop/window'), (call) async {
      if (call.method != 'mini') return null;
      requests.add((call.arguments as Map)['on'] as bool);
      return false;
    });
    final session = Voice.instance.session = crowdSession(2);
    expect(AppShellState.live!.runCommand(KeyCommand.miniWindow), isTrue);
    await settle(tester);
    expect(requests, [true]);
    expect(CallMini.instance.on, isFalse);
    expect(Voice.instance.session, same(session));
    expect(find.text(MiniWords.cant), findsOneWidget);
  });

  testWidgets('a sealed warning from a friend is shown to the active account', (tester) async {
    final previous = NameWatch.instance;
    final watch = NameWatch.instance = NameWatch(
      me: () => 'a' * 32,
      username: () => 'sam',
      friends: () => const [WatchedName('maya', 'maya-id', 'key')],
      whois: (_) async => null,
      tell: (_, _) async {},
      read: (_) => '',
      write: (_, _) {},
    );
    addTearDown(() {
      NameWatch.instance = previous;
      watch.dispose();
    });
    await open(tester);
    final notice = Envelope(kind: NameWatch.kind, body: {'u': 'sam', 'i': 'b' * 32});
    watch.heard('unknown', notice);
    expect(watch.notice.value, isNull);
    watch.heard('maya-id', notice);
    await settle(tester);
    expect(find.text(nameNoticeWords(watch.notice.value!, who: 'A friend')), findsOneWidget);
  });

  testWidgets('a withdrawn plugin has a review action, a pause is informational', (tester) async {
    final previous = InstalledPlugins.instance;
    final plugins = InstalledPlugins.instance = _Plugins();
    addTearDown(() async {
      InstalledPlugins.instance = previous;
      await plugins.feed.close();
      plugins.dispose();
    });
    final shell = await open(tester);
    plugins.feed.add(const PackNotice('paused', 'org.example.news', 'News was paused'));
    await settle(tester);
    expect(find.text('News was paused'), findsOneWidget);
    expect(find.text('See it'), findsNothing);
    plugins.feed.add(const PackNotice('withdrawn', 'org.example.news', 'News was withdrawn'));
    await settle(tester);
    expect(find.text('News was withdrawn'), findsOneWidget);
    await tester.tap(find.text('See it'));
    await settle(tester);
    expect(shell.paneShowing, 'settings');
    expect(shell.settingsOpen, isTrue);
  });

  testWidgets('wallet takes over the pane and leaves the circle, with no duplicate history', (tester) async {
    final circle = Circles.instance.join(_team);
    final shell = await open(tester);
    shell.openCircle(circle);
    await settle(tester);
    expect(shell.openCircleSeed, circle.seed);
    shell.go('wallet');
    await settle(tester);
    expect(shell.openCircleSeed, isNull);
    expect(shell.paneShowing, 'wallet');
    final count = shell.history.places.length;
    shell.openWallet();
    await settle(tester);
    expect(shell.history.places, hasLength(count));
    expect(shell.canToggleSide, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 46));
  });

  testWidgets('history restores Archive from a circle and back again', (tester) async {
    final circle = Circles.instance.join(_team);
    final shell = await open(tester);
    shell.go('archive');
    await settle(tester);
    expect(shell.history.now!.side, 'archive');
    shell.openCircle(circle);
    await settle(tester);
    expect(shell.openCircleSeed, circle.seed);
    expect(shell.back(), isTrue);
    await settle(tester);
    expect(shell.history.now!.side, 'archive');
    shell.goHome();
    await settle(tester);
    expect(shell.back(), isTrue);
    await settle(tester);
    expect(shell.history.now!.side, 'archive');
  });

  testWidgets('the title bar history menu goes directly to a selected place', (tester) async {
    final shell = await open(tester, title: true);
    shell.openThread(1, const []);
    await settle(tester);
    shell.openThread(2, const []);
    await settle(tester);
    shell.contacts();
    await settle(tester);
    final firstChat = shell.history.places.firstWhere((p) => p.thread == 1);
    await tester.tap(_key('desk-back'), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await settle(tester);
    expect(find.text('Back'), findsWidgets);
    await tester.tap(find.text(firstChat.title ?? firstChat.side).last);
    await settle(tester);
    expect(shell.thread, 1);
    expect(shell.history.canForward, isTrue);
  });

  testWidgets('a compact title bar exposes the review action through More', (tester) async {
    await open(tester, phoneSize: true, title: true);
    await tester.tap(_key('desk-more'));
    await settle(tester);
    await tester.tap(find.text('Clear cache and resync'));
    await settle(tester);
    expect(reviews, 1);
  });

  testWidgets('the bevel dock stays present in the list and a settings pane returns to the list', (tester) async {
    state.set(NavStyle.pref, NavStyle.dock.name);
    final shell = await open(tester, phoneSize: true, bevel: true);
    expect(find.byType(NavPill), findsOneWidget);
    // The bevel taskbar sits under the content, outside the floating dock.
    expect(AppShell.dockedOf(tester.element(find.byType(NavPill))), isFalse);
    shell.settings('appearance');
    await settle(tester);
    shell.settings();
    await settle(tester);
    expect(shell.paneShowing, isNull);
  });
}
