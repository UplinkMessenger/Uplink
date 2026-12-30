// The app's shell (lib/ui/shell/shell.dart) as one piece: keyboard commands, Back and history, incoming calls, circle invites
// and links, notices, and which pane opens or closes on a phone and on a computer.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/circles/pending_link.dart';
import 'package:ghost_messaging/desktop/mini_window.dart';
import 'package:ghost_messaging/desktop/ui/desk_title_bar.dart';
import 'package:ghost_messaging/drop/host.dart' show Transfers;
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/workspaces.dart' show InboxWorkspace;
import 'package:ghost_messaging/invites/invite_relay.dart';
import 'package:ghost_messaging/app/keys.dart';
import 'package:uplink_core/uplink_core.dart' show NameKind;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/plugins/pack/pack.dart' show InstalledPlugins, PackNotice;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/me/me.dart' show MemoryMeStore;
import 'package:ghost_messaging/stardust/stardust_v2.dart';
import '../../support/stardust_relay.dart';
import 'package:ghost_messaging/ui/calls/call_mini.dart' show MiniWords;
import 'package:ghost_messaging/ui/circles/circle_screen.dart';
import 'package:ghost_messaging/ui/circles/new_circle.dart' show NewCircleSpaceScreen;
import 'package:ghost_messaging/ui/chat/conversations.dart' show ConversationsScreen;
import 'package:ghost_messaging/ui/people/name_watch_words.dart';
import 'package:ghost_messaging/ui/shell/nav_bar.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/vpn/vpn.dart' show Vpn;
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/friend_calls.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../inbox/inbox_account_helper_test.dart' as bridge show FakeHelper, settle;
import '../../support/call_crowd.dart';
import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/relay_words.dart';
import '../../support/vouch_world.dart';
import '../../inbox/map_helper.dart';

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

/// Deliver a startup navigation request before either nested navigator is
/// attached. The shell still owns the pages and schedules its own first frame.
class _OpeningShell extends AppShell {
  const _OpeningShell(this.perform);
  final void Function(AppShellState) perform;
  @override
  State<AppShell> createState() => _OpeningState();
}

class _OpeningState extends AppShellState {
  @override
  void initState() {
    super.initState();
    (widget as _OpeningShell).perform(this);
  }
}

class _Plugins extends InstalledPlugins {
  _Plugins() : super(storeAllowed: false, devAllowed: false);

  final feed = StreamController<PackNotice>.broadcast();
  @override
  Stream<PackNotice> get notices => feed.stream;
}

class _LaunchOffer extends StardustV2 {
  _LaunchOffer() : super(api: StardustRelay().api());
  final requests = <bool>[];
  @override
  Future<Map<String, dynamic>> launchBonus(bool claim) async {
    requests.add(claim);
    return {'ok': true, 'amount': 5000, 'days': 90, 'state': 'eligible'};
  }
}

void main() {
  late AppState state;
  late ListPhone phone;
  late GlobalKey<NavigatorState> root;
  late int reviews;

  // An invite word's slow key made in place: a widget test's clock is its own, and another isolate's answer would wait on it.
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

  Future<AppShellState> open(WidgetTester tester, {bool phoneSize = false, bool title = false, bool bevel = false,
      InviteWords? words, void Function(AppShellState)? onMount}) async {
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
        : onMount != null ? _OpeningShell(onMount) : AppShell(inviteWords: words);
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

  testWidgets('a launch reminder waits for three foreground minutes and never claims automatically', (tester) async {
    final account = Account.instance;
    final previous = StardustV2.instance;
    final offer = _LaunchOffer();
    addTearDown(() {
      Account.instance = account;
      StardustV2.instance = previous;
      offer.dispose();
    });
    Account.instance = Account(
      relay: HubAccountRelay(), port: SmsAccountPort(), profiles: AppAccountProfiles(),
      store: MemoryMeStore()..set('acct_address', '0x52908400098527886E0F7030069857D2E4169EE7'),
    );
    StardustV2.instance = offer;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await open(tester);
    for (var i = 0; i < 11; i++) {
      await tester.pump(const Duration(seconds: 15));
    }
    expect(offer.requests, isEmpty);
    await tester.pump(const Duration(seconds: 15));
    await settle(tester);
    expect(offer.requests, isNotEmpty);
    expect(offer.requests, everyElement(isFalse));
    expect(find.text('5,000 Stardust launch bonus'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('transfer notifications belong to the active shell and go away on dismissal', (tester) async {
    await open(tester);
    final transfers = Transfers.live!;
    expect(transfers.app, same(state));
    transfers.alert('Maya sent a local test file');
    await settle(tester);
    expect(find.text('Maya sent a local test file'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await settle(tester);
    expect(find.text('Maya sent a local test file'), findsNothing);
  });

  testWidgets('reduced motion snaps the mobile dock to its scrolled size immediately', (tester) async {
    state.setMotion('off');
    state.set(NavStyle.pref, NavStyle.classic.name);
    for (var i = 3; i < 40; i++) {
      phone.conversations.add(ListPhone.conversation(i, '+155500$i', 'A message', name: 'Friend $i', minutes: i + 10));
    }
    await open(tester, phoneSize: true);
    double scale() {
      final pill = _key('pill-scale');
      final widget = tester.widget(pill);
      if (widget is ScaleTransition) return widget.scale.value;
      return tester.widget<Transform>(find.descendant(of: pill, matching: find.byType(Transform)).first).transform.storage[0];
    }

    expect(scale(), 1);
    await tester.drag(find.text('Maya').first, const Offset(0, -360));
    await tester.pump();
    await tester.pump();
    expect(scale(), closeTo(pillScrolledScale, 0.001));
  });

  testWidgets('the classic circle dock opens the new space form for the current owner', (tester) async {
    state.set(NavStyle.pref, NavStyle.classic.name);
    final owner = NetKeys.generate();
    final pub = NetCrypto.hex(owner.public);
    final manifest = CircleManifest(owner: pub, version: 1, name: 'Reading group');
    final signed = await manifest.signedBy(owner.id, owner.public, (bytes) async => NetCrypto.sign(owner, bytes));
    Circles.instance.signerOverride = KeysSigner(owner);
    addTearDown(() => Circles.instance.signerOverride = null);
    final group = await Circles.instance.join(Circle(seed: '4d' * 32, owner: pub, manifest: signed, mine: true));
    final shell = await open(tester);
    shell.openCircle(group);
    await settle(tester);
    await tester.tap(_key('nav-circle-new'));
    await settle(tester);
    expect(shell.paneShowing, 'circle-new');
    expect(tester.widget<NewCircleSpaceScreen>(find.byType(NewCircleSpaceScreen)).circle.seed, group.seed);
    shell.leaveCircle();
    await settle(tester);
    expect(find.byType(NewCircleSpaceScreen), findsNothing);
  });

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

  testWidgets('an Answer action with no route explains the refusal and leaves Messages open', (tester) async {
    final shell = await open(tester);
    Voice.instance.ringing = VoiceRing(VoiceChannel.make('Call'), 'Maya', DateTime.now(), call: 'test-call');
    Sms.instance.ringAction.add('answer');
    await settle(tester);
    expect(find.textContaining("Couldn't answer:"), findsOneWidget);
    expect(shell.paneShowing, isNot('voice'));
    expect(Voice.instance.session, isNull);
  });

  testWidgets('a late Answer for a call already joined brings its voice page forward without reconnecting', (tester) async {
    final shell = await open(tester);
    final session = crowdSession(2);
    Voice.instance.session = session;
    Voice.instance.ringing = VoiceRing(session.channel, 'Maya', DateTime.now(), call: 'test-call');
    Sms.instance.ringAction.add('answer');
    await settle(tester);
    expect(shell.paneShowing, 'voice');
    expect(Voice.instance.session, same(session));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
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
    final group = await Circles.instance.join(_team);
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

  Future<AppShellState> invite(WidgetTester tester, String link, {required bool held, InviteWords? words}) async {
    if (held) expect(await PendingCircleLink.hold(link), isTrue);
    final shell = await open(tester, words: words);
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

  testWidgets('a held invite word offers the resolved circle for approval without auto-joining', (tester) async {
    final words = InviteWords(ask: (what) async {
      expect(what['dir'], 'word');
      return {'b': await sealInviteWord('film-club', _team.link)};
    });
    final shell = await invite(tester, inviteWordLink('film-club'), held: true, words: words);
    expect(shell.openCircleSeed, isNull);
    expect(Circles.instance.bySeed(_team.seed), isNull);
    final offer = Circles.instance.invites.single;
    expect((offer.seed, offer.circle.name, offer.link), (_team.seed, 'Team', true));
  });

  for (final answer in ['absent', 'offline', 'found']) {
    testWidgets('joining a circle by its invite word handles the $answer result without changing other memberships', (tester) async {
      final requests = <Map>[];
      final words = InviteWords(ask: (what) async {
        requests.add(what);
        if (answer == 'offline') throw const InviteRelayError('No relay');
        return {if (answer == 'found') 'b': await sealInviteWord('film-club', _team.link)};
      });
      final shell = await invite(tester, 'film-club', held: false, words: words);
      expect(requests.single['dir'], 'word');
      if (answer == 'found') {
        expect(shell.openCircleSeed, _team.seed);
        expect(Circles.instance.bySeed(_team.seed)?.name, 'Team');
      } else {
        expect(shell.openCircleSeed, isNull);
        expect(Circles.instance.bySeed(_team.seed), isNull);
        expect(find.textContaining(answer == 'absent' ? 'No circle has the invite word' : 'No relay'), findsOneWidget);
      }
    });
  }

  testWidgets('pasting a circle link from a message joins the linked circle', (tester) async {
    final shell = await invite(tester, 'Join us here: ${_team.link}', held: false);
    expect(shell.openCircleSeed, _team.seed);
    expect(Circles.instance.bySeed(_team.seed)?.name, 'Team');
  });

  for (final small in [false, true]) {
    testWidgets('Spaces restores the correct place on each circle dock (compact: $small)', (tester) async {
      state.set(NavStyle.pref, NavStyle.classic.name);
      final group = await Circles.instance.join(_team);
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
    final slack = AccountHelper(slackService, link: () async => helper.lines, folder: folder.path);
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
    final InboxWorkspace first = slack.workspaces.first;
    final shell = await open(tester, onMount: (s) => s.openWorkspace(slack, first));
    expect(shell.openWorkspaceKey, first.key);
    shell.goHome();
    await settle(tester);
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
    await tester.tap(_key('workspace-title'));
    await settle(tester);
    final signOut = find.text('Sign out of Team T1').last;
    await tester.ensureVisible(signOut);
    await tester.tap(signOut);
    // The helper checks disk for a remaining session before closing the page.
    for (var i = 0; i < 100 && shell.openWorkspaceKey != null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await settle(tester);
    expect(helper.asked.singleWhere((r) => r['op'] == 'unlink')['team'], 'T1');
    expect(slack.workspaces.map((w) => w.id), ['T3']);
    expect(shell.openWorkspaceKey, isNull);
    expect(shell.paneShowing, isNull);
    await slack.flush();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
  });

  testWidgets('the VPN popover opens settings in the existing desktop pane', (tester) async {
    final previous = Vpn.instance;
    final vpn = Vpn(offered: false);
    Vpn.instance = vpn;
    addTearDown(() {
      Vpn.instance = previous;
      vpn.dispose();
    });
    final shell = await open(tester, title: true);
    await tester.tap(find.byKey(const ValueKey('vpn-pill')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('vpn-card-settings')));
    await settle(tester);
    expect(find.byKey(const ValueKey('vpn-card')), findsNothing);
    expect(shell.settingsOpen, isTrue);
    expect(shell.paneShowing, 'settings');
    expect(shell.history.now!.section, 'vpn');
    shell.closeSettings();
    await settle(tester);
    expect(shell.settingsOpen, isFalse);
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
    final world = VouchWorld(), sam = VouchPort(world, 'sam'), maya = VouchPort(world, 'maya');
    final books = (await tester.runAsync(() => makeFriends([(sam, maya)])))!;
    Buddies.instance = books[sam];
    addTearDown(() {
      Buddies.instance = null;
      for (final b in books.values) {
        b.dispose();
      }
    });
    await open(tester);
    final notice = Envelope(kind: 'name', body: {'u': 'sam', 'i': 'b' * 32});
    Future<void> say(VouchPort from) async {
      await tester.runAsync(() async {
        from.deliver(sam, notice);
        await pumpEventQueue();
      });
      await settle(tester);
    }

    final said = find.text(nameNoticeWords((username: 'sam', other: 'b' * 32, at: 0, kind: NameKind.told, by: maya.keys.id), who: 'maya'));
    await say(VouchPort(world, 'stranger'));
    expect(said, findsNothing);
    await say(maya);
    expect(said, findsOneWidget);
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
    final circle = await Circles.instance.join(_team);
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

  testWidgets('a pending detail page opens once the pane mounts and its aside can close during layout', (tester) async {
    final shell = await open(tester, onMount: (s) => s.show(const Text('First page'), showing: 'startup'));
    expect(shell.paneShowing, 'startup');
    expect(find.text('First page'), findsOneWidget);
    var builds = 0;
    expect(shell.openAside(ShellAside(id: 'brief', builder: (context, close) {
      builds++;
      close();
      return const Text('A finished task');
    })), isTrue);
    await settle(tester);
    expect(builds, greaterThan(0));
    expect(shell.asideOpen, isNull);
    expect(find.text('First page'), findsOneWidget);
  });

  testWidgets('a circle request arriving as the app starts uses the mounted sidebar', (tester) async {
    final circle = await Circles.instance.join(_team);
    final shell = await open(tester, onMount: (s) => s.openCircle(circle, bare: true));
    expect(shell.openCircleSeed, circle.seed);
    expect(find.byType(CircleScreen), findsOneWidget);
  });

  testWidgets('an early developer feature link falls back to app settings when it has no separate page', (tester) async {
    final shell = await open(tester, onMount: (s) => s.plugins(plugin: 'performance'));
    expect(shell.settingsOpen, isTrue);
    expect(shell.settingsSection.value, 'about-app');
  });

  testWidgets('an empty circle can put a detail page away and return to Spaces', (tester) async {
    state.set(NavStyle.pref, NavStyle.classic.name);
    final circle = await Circles.instance.join(Circle(
      seed: '5' * 64, owner: '', manifest: CircleManifest(owner: '', version: 1, name: 'Empty'),
    ));
    final shell = await open(tester);
    shell.openCircle(circle);
    await settle(tester);
    shell.show(const Text('Details'), showing: 'circle-settings');
    await settle(tester);
    await tester.tap(_key('nav-circle-spaces'));
    await settle(tester);
    expect(shell.paneShowing, isNull);
    expect(shell.openCircleSeed, circle.seed);
  });

  testWidgets('immediate Back after switching from Archive to a circle restores the archived list', (tester) async {
    final circle = await Circles.instance.join(_team);
    final shell = await open(tester);
    shell.go('archive');
    await settle(tester);
    final conversations = find.byType(ConversationsScreen);
    expect(tester.widget<ConversationsScreen>(conversations).archived, isTrue);
    shell.openCircle(circle, bare: true);
    expect(shell.back(), isTrue);
    await settle(tester);
    expect(shell.circleOpen, isFalse);
    expect(shell.history.now!.side, 'archive');
    expect(tester.widget<ConversationsScreen>(conversations).archived, isTrue);
  });

  testWidgets('history restores Archive from a circle and back again', (tester) async {
    final circle = await Circles.instance.join(_team);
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

  testWidgets('a desktop with bevel chrome keeps its empty conversation prompt after closing a detail page', (tester) async {
    state.setFlag('tldr_dashboard', false);
    final shell = await open(tester, bevel: true);
    final prompt = find.text('Choose a conversation');
    expect(prompt, findsOneWidget);
    final ink = tester.widget<Text>(prompt).style!.color;
    expect(ink, isNotNull);
    shell.show(const Text('A detail'), showing: 'details');
    await settle(tester);
    expect(find.text('A detail'), findsOneWidget);
    shell.close();
    await settle(tester);
    expect(tester.widget<Text>(prompt).style!.color, ink);
  });

  testWidgets('a circle dock press arriving while membership is removed safely closes the old sidebar', (tester) async {
    state.set(NavStyle.pref, NavStyle.classic.name);
    final circle = await Circles.instance.join(_team);
    final shell = await open(tester);
    shell.openCircle(circle, bare: true);
    await settle(tester);
    final spaces = _key('nav-circle-spaces');
    expect(spaces, findsOneWidget);
    // A remote change can arrive between pointer down and up.
    final press = await tester.startGesture(tester.getCenter(spaces));
    await Circles.instance.leave(circle);
    await press.up();
    await settle(tester);
    expect(shell.openCircleSeed, isNull);
    expect(openCircleSpaceSeed.value, isNull);
  });

  testWidgets('a pending circle invitation that was left cannot open its welcome space', (tester) async {
    state.set(NavStyle.pref, NavStyle.classic.name);
    final shell = await open(tester);
    // A desktop can receive a link to a circle the phone has since left.
    shell.openCircle(_team, land: true);
    await settle(tester);
    expect(find.text('You left this circle.'), findsOneWidget);
    expect(openCircleSpaceSeed.value, isNull);
    shell.leaveCircle();
    await settle(tester);
    expect(shell.openCircleSeed, isNull);
    expect(find.text('You left this circle.'), findsNothing);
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
