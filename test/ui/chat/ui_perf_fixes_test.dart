// Guards on speed fixes in several screens: few rebuilds per message, long lists built as they scroll, no file checks
// while drawing, and no blur in plain mode (GHOST_PLAIN).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:uplink_crypto/crypto.dart' show NetCrypto, NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:uplink_crypto/packet.dart' show Envelope;
import 'package:ghost_messaging/inbox/people.dart' show PhoneContact, gather;
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show SendBubble;
import 'package:ghost_messaging/ui/circles/members_drawer.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/invite_people.dart';
import 'package:ghost_messaging/ui/chat/message_popover.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/calls/video_screen.dart';
import 'package:ghost_messaging/ui/calls/voice_screen.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart' show VoiceSession;

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/open_space_fakes.dart' show FakeHub, FakeMedia, FakeRoute;

const _png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class _MutableNetwork extends FakeNetwork {
  _MutableNetwork(String id, String name, List<InboxChat> chats, this._store) : super(id, name, chats, _store);
  final Map<String, List<InboxMessage>> _store;

  void mutateChat(String chatId, List<InboxMessage> Function(List<InboxMessage> current) update) {
    final current = List<InboxMessage>.from(messagesOf(chatId));
    _store[chatId] = update(current);
    notifyChat(chatId);
  }
}

class _ProfileNetwork extends InboxNetwork {
  _ProfileNetwork(this.loadProfile);
  final Future<InboxProfile?> Function() loadProfile;

  @override
  String get id => 'telegram';
  @override
  String get name => 'Telegram';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@me';
  @override
  List<InboxChat> get chats => [InboxChat(network: id, id: '7', title: 'Theo Park', date: DateTime(2026, 12, 1))];
  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  bool get hasProfiles => true;
  @override
  Future<InboxProfile?> profileOf({String user = '', String username = ''}) => loadProfile();
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

class _NoBuddies implements BuddiesPort {
  @override
  Future<({String id, String key})> me() async => (id: 'me', key: '');
  @override
  String? get username => 'me';
  @override
  String get displayName => 'Me';
  @override
  String get bio => '';
  @override
  Future<({String id, String key})?> whois(String username) async => null;
  @override
  Future<void> keep(String json) async {}
  @override
  Future<String> kept() async => '[]';
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async => false;
  @override
  Stream<({String from, Envelope envelope})> get received => const Stream.empty();
  @override
  Stream<({String from, Envelope envelope})> get greetings => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ListPhone(const []).install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ghost/voicefx'), (call) async => null);
  });

  tearDown(() {
    debugVoicePlainBackdrop = null;
    debugCommandPlainBackdrop = null;
    Inbox.instance = null;
    Buddies.instance = null;
    Voice.instance.session = null;
  });

  group('InboxChatScreen row stability and reactivity', () {
    testWidgets('incoming messages stay under 200 rebuilt widgets/event while edits and reactions update only their row', (tester) async {
      final at = DateTime(2026, 12, 16, 10);
      final network = _MutableNetwork(
        'telegram',
        'Telegram',
        [InboxChat(network: 'telegram', id: 'a', title: 'Chat a', date: at, snippet: '')],
        {
          'a': [
            for (var i = 0; i < 60; i++)
              InboxMessage(
                id: 'a-$i',
                text: 'Message $i in a, long enough for a line or two',
                date: at.add(Duration(minutes: i)),
                mine: i.isOdd,
              ),
          ],
        },
      );
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: network, chatId: 'a'), AppState());
      await settle(tester);

      Future<({int total, int lines, int bubbles})> measure(Future<void> Function() action) async {
        var total = 0, lines = 0, bubbles = 0;
        final before = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (element, first) {
          total++;
          if (element.widget is InboxLine) lines++;
          if (element.widget is SendBubble) bubbles++;
        };
        try {
          await action();
          await settle(tester);
        } finally {
          debugOnRebuildDirtyWidget = before;
        }
        return (total: total, lines: lines, bubbles: bubbles);
      }

      // 1. New messages rebuild only the new row (and flip newest on the previous head).
      final incoming = await measure(() async {
        for (var i = 0; i < 10; i++) {
          await network.send('a', 'Event $i in a');
          await settle(tester);
        }
      });
      expect(incoming.total / 10, lessThan(200), reason: 'open-chat rebuilds/event must stay < 200');
      expect(incoming.lines, 10, reason: 'only the 1 newly arrived InboxLine builds per event');
      expect(incoming.bubbles, lessThanOrEqualTo(20), reason: 'at most the new row + previous newest SendBubble rebuild');

      // 2. Editing an existing visible message updates only that row.
      final edit = await measure(() async {
        network.mutateChat('a', (list) => [
          for (final m in list)
            if (m.id == 'a-58')
              InboxMessage(id: m.id, text: 'Edited body for 58', date: m.date, mine: m.mine, edited: true, versions: [m.text])
            else
              m,
        ]);
      });
      expect(find.textContaining('Edited body for 58', findRichText: true), findsWidgets);
      expect(find.textContaining('(edited)', findRichText: true), findsWidgets);
      expect(edit.lines, 1, reason: 'only the edited row should rebuild');
      expect(edit.bubbles, 1);

      // 3. Adding a reaction updates only that row.
      final react = await measure(() async {
        network.mutateChat('a', (list) => [
          for (final m in list)
            if (m.id == 'a-57')
              InboxMessage(id: m.id, text: m.text, date: m.date, mine: m.mine, reactions: const [InboxReaction(emoji: '🔥', count: 1, mine: true)])
            else
              m,
        ]);
      });
      expect(find.text('🔥'), findsWidgets);
      expect(react.lines, 1, reason: 'only the reacted row should rebuild');
      expect(react.bubbles, 1);

      // 4. Shrinking the timeline prunes stale entries from _rowCache once excess exceeds 16.
      for (var i = 10; i < 28; i++) {
        await network.send('a', 'Event $i in a');
        await settle(tester);
      }
      network.mutateChat('a', (list) => [list.last]);
      await settle(tester);
      expect(find.textContaining('Event 27 in a', findRichText: true), findsWidgets);
      expect(find.textContaining('Event 0 in a', findRichText: true), findsNothing);
    });
  });

  group('ProfileCard async avatar probe', () {
    test('profile_card.dart does not call existsSync in build', () {
      final src = File('lib/ui/people/profile_card.dart').readAsStringSync();
      expect(src.contains('existsSync'), isFalse);
    });

    testWidgets('enables tap-to-enlarge when avatar file exists and skips when missing', (tester) async {
      final dir = Directory.systemTemp.createTempSync('profile-probe-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final existing = File('${dir.path}/avatar.png')..writeAsBytesSync(base64Decode(_png1x1));
      final missing = '${dir.path}/missing.png';
      final sheet = await loadSheet(tester);

      for (final (path, shouldOpen) in [(existing.path, true), (missing, false)]) {
        final net = _ProfileNetwork(() async => InboxProfile(network: 'telegram', id: '7', name: 'Theo Park', bio: 'Bio', avatar: path));
        Inbox.instance = Inbox.of([net]);
        await pumpScreen(
          tester,
          sheet,
          Builder(builder: (context) => GestureDetector(onTap: () => showProfile(context, ProfileSubject.on(net, id: '7', name: 'Theo Park')), child: const Text('open'))),
          AppState(),
        );
        await tester.tap(find.text('open'));
        await settle(tester);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await settle(tester);
        expect(find.text('Bio'), findsOneWidget);
        expect(find.byKey(const ValueKey('profile-face-open')), shouldOpen ? findsOneWidget : findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await settle(tester);
      }
    });

    testWidgets('disposing card while profileOf is pending does not throw', (tester) async {
      final gate = Completer<InboxProfile?>();
      final net = _ProfileNetwork(() => gate.future);
      Inbox.instance = Inbox.of([net]);
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Builder(builder: (context) => GestureDetector(onTap: () => showProfile(context, ProfileSubject.on(net, id: '7', name: 'Theo Park')), child: const Text('open'))),
        AppState(),
      );
      await tester.tap(find.text('open'));
      await settle(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
      gate.complete(const InboxProfile(network: 'telegram', id: '7', name: 'Theo Park', avatar: '/tmp/nonexistent.png'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      expect(tester.takeException(), isNull);
    });
  });

  group('BackdropFilter honors glacierPlain (GHOST_PLAIN)', () {
    testWidgets('SpaceLiveBar and CallBanner disable BackdropFilter when plain mode is active', (tester) async {
      final sheet = await loadSheet(tester);
      final channel = Circle(
        seed: '9' * 64,
        owner: '',
        manifest: CircleManifest(owner: '', version: 1, name: 'Plain Test', spaces: [CircleSpace(seed: '9a' * 32, name: 'Lounge')]),
      ).channels.first;
      Voice.instance.putLook(channel.room, const ['alice']);
      addTearDown(() => Voice.instance.putLook(channel.room, const []));

      for (final plain in [false, true]) {
        debugVoicePlainBackdrop = plain;
        await pumpScreen(tester, sheet, SpaceLiveBar(channel: channel, onJoin: () {}), AppState());
        final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
        expect(filter.enabled, !plain, reason: 'SpaceLiveBar BackdropFilter.enabled should be ${!plain}');
      }

      final route = FakeRoute(FakeHub(), 'me');
      Voice.instance.session = VoiceSession(channel: channel, route: route, media: FakeMedia(), name: 'Me');
      for (final plain in [false, true]) {
        debugVoicePlainBackdrop = plain;
        await pumpScreen(tester, sheet, CallBanner(onOpen: () {}), AppState());
        final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
        expect(filter.enabled, !plain, reason: 'CallBanner BackdropFilter.enabled should be ${!plain}');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('CommandPalette Graphite preview scrim disables BackdropFilter when plain mode is active', (tester) async {
      final sheet = await loadSheet(tester);
      final app = AppState()..set('theme', 'dark');
      for (final plain in [false, true]) {
        debugCommandPlainBackdrop = plain;
        final shellKey = GlobalKey<AppShellState>();
        await pumpScreen(
          tester,
          sheet,
          AppShell(
            key: shellKey,
            nothing: (_) => const SizedBox.expand(),
          ),
          app,
          platform: 'desktop',
          size: const Size(1100, 760),
          theme: 'dark',
        );
        shellKey.currentState!.quickSwitch();
        await settle(tester);
        final filters = tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).toList();
        expect(filters, isNotEmpty);
        expect(filters.every((f) => f.enabled == !plain), isTrue, reason: 'Command preview BackdropFilter.enabled should be ${!plain}');
        await tester.pumpWidget(const SizedBox.shrink());
        await settle(tester);
      }
    });
  });

  group('Route transitions without CurvedAnimation leaks', () {
    testWidgets('videoRoute and showMessagePopover push and pop cleanly', (tester) async {
      final sheet = await loadSheet(tester);
      await pumpScreen(
        tester,
        sheet,
        Builder(
          builder: (context) => Column(children: [
            GestureDetector(
              key: const ValueKey('open-video'),
              onTap: () => Navigator.of(context).push(videoRoute(const SizedBox(key: ValueKey('video-body')))),
              child: const Text('video'),
            ),
            GestureDetector(
              key: const ValueKey('open-popover'),
              onTap: () => showMessagePopover(
                context,
                bubble: const Rect.fromLTWH(20, 100, 180, 44),
                outgoing: false,
                reactions: const ['👍'],
                onReact: (_) {},
                choices: const [],
              ),
              child: const Text('popover'),
            ),
          ]),
        ),
        AppState(),
      );

      await tester.tap(find.byKey(const ValueKey('open-video')));
      await tester.pump(const Duration(milliseconds: 80));
      await settle(tester);
      expect(find.byKey(const ValueKey('video-body')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const ValueKey('video-body')))).pop();
      await tester.pump(const Duration(milliseconds: 80));
      await settle(tester);
      expect(find.byKey(const ValueKey('video-body')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('open-popover')));
      await tester.pump(const Duration(milliseconds: 80));
      await settle(tester);
      expect(find.text('👍'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 60));
      await settle(tester);
      expect(find.text('👍'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Virtualized lists', () {
    testWidgets('CircleMembersList, InvitePeopleSheet, and ComposeScreen virtualize large lists with ListView.builder', (tester) async {
      final sheet = await loadSheet(tester);

      // 1. CircleMembersList with 150 members only mounts visible subset.
      final owner = NetKeys.generate(), me = NetKeys.generate();
      final key = NetCrypto.hex(owner.public);
      final circles = Circles.instance..signerOverride = KeysSigner(me);
      addTearDown(() async {
        circles.signerOverride = null;
        await circles.clear();
      });
      final circle = await circles.join(Circle(
        seed: 'cc' * 32,
        owner: key,
        manifest: CircleManifest(owner: key, name: 'Big Circle', spaces: [CircleSpace.make('General')]),
      ));
      circles.noteSeen(circle, {for (var i = 0; i < 150; i++) 'member-$i': 'Member ${'$i'.padLeft(3, '0')}'});
      await pumpScreen(tester, sheet, CircleMembersAside(seed: circle.seed, onClose: () {}), AppState(), size: const Size(280, 500), platform: 'desktop');
      final memberList = tester.widget<ListView>(find.byType(ListView).first);
      expect(memberList.childrenDelegate, isA<SliverChildBuilderDelegate>());
      expect(find.byType(CircleMemberRow).evaluate().length, lessThan(40), reason: '150-member roster must be virtualized');
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);

      // 2. InvitePeopleSheet with 150 contacts only mounts visible subset.
      final buddies = Buddies(_NoBuddies())..all = const [];
      Buddies.instance = buddies;
      final contacts = gather([for (var i = 0; i < 150; i++) PhoneContact(address: '+1555000${'$i'.padLeft(4, '0')}', name: 'Contact ${'$i'.padLeft(3, '0')}')], const []);
      final target = InviteTarget(kind: 'space', name: 'Lounge', link: 'https://example.com/i', words: 'Join Lounge', sendToFriends: (_) async => const []);
      await pumpScreen(
        tester,
        sheet,
        InvitePeopleSheet(target: target, buddies: buddies, contacts: () async => contacts, compose: (_) {}, me: 'Me', canText: true, buddyOf: (_) => null),
        AppState(),
        size: const Size(412, 700),
      );
      final inviteList = tester.widget<ListView>(find.byKey(const ValueKey('invite-list')));
      expect(inviteList.childrenDelegate, isA<SliverChildBuilderDelegate>());
      expect(find.textContaining('Contact ').evaluate().length, lessThan(40), reason: '150 contacts must be virtualized');
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);

      // 3. ComposeScreen with 150 matching contacts only mounts visible subset.
      final phone = ListPhone(const [])
        ..contacts.addAll([for (var i = 0; i < 150; i++) {'address': '+1555111${'$i'.padLeft(4, '0')}', 'name': 'Person ${'$i'.padLeft(3, '0')}', 'label': 'Mobile'}])
        ..install();
      expect(phone.contacts, hasLength(150));
      await pumpScreen(tester, sheet, const ComposeScreen(), AppState(), size: const Size(412, 700));
      final composeList = tester.widget<ListView>(find.byType(ListView).first);
      expect(composeList.childrenDelegate, isA<SliverChildBuilderDelegate>());
      expect(find.textContaining('Person ').evaluate().length, lessThan(40), reason: '150 contacts in compose must be virtualized');
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    });
  });
}
