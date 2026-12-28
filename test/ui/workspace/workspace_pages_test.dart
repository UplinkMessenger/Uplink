// A Slack workspace's pages (lib/ui/workspace/workspace_pages.dart): members, search, pins, emoji, new channels.
// A stand-in helper answers for Slack, and what it refuses must be said and change nothing.
import 'dart:io';
import 'dart:ui' as ui_engine;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/ui/common/boned.dart' show BonedList;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart' show InboxChatScreen;
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell, AppShellState;
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart';
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart' show WorkspaceScreen;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper, settle;
import '../../support/list_harness.dart' as ui;
import '../../support/space_call_harness.dart';
import '../../inbox/map_helper.dart';

class _Waiting extends FakeHelper {
  _Waiting(this.operation);
  final String operation;
  Map<String, Object?>? request;

  @override
  void say(Map<String, Object?> line) {
    if (line['op'] == operation) {
      request = line;
    } else {
      super.say(line);
    }
  }

  void release() => super.say(request!);
}

/// A Slack workspace's own pages (lib/ui/workspace/workspace_pages.dart): searching its messages, a channel's pins
/// (and taking one off), its people (found as a
/// name is typed, and a channel's members page by page), and its custom emoji, found and copied by name. Each is asked
/// of a stand-in for the Slack helper speaking native/bridges/slack/PROTOCOL.md; the channels page, a profile and the list are
/// test/ui/workspace/slack_workspaces_test.dart's.
void main() {
  late Directory dir;
  late FakeHelper helper;
  late AccountHelper n;
  late List<String> copied;
  Object? Function(Map<String, Object?> r) answer = (_) => null;

  const acme = {'id': 'T1', 'name': 'Acme', 'domain': 'acme', 'url': 'https://acme.slack.com/', 'me': 'U1', 'my_name': 'Matt', 'connected': true};

  setUp(() => dir = Directory.systemTemp.createTempSync('workspace-pages-'));
  tearDown(() {
    n.dispose();
    dir.deleteSync(recursive: true);
  });

  /// The app's screens with Slack signed in to Acme, its helper answering [answer] beside what every start asks.
  Future<SpaceHarness> started(WidgetTester tester, {bool archived = false, String topic = '', FakeHelper? link, bool empty = false}) async {
    final h = await SpaceHarness.load(tester);
    copied = [];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add('${(call.arguments as Map)['text']}');
      return null;
    });
    helper = (link ?? FakeHelper())..linked = true;
    helper.answer = (r) => switch (r['op']) {
          'workspaces' => [acme],
          'chats' => empty ? [] : [
              {'id': 'T1-C1', 'title': '#general', 'group': true, 'team': 'T1', 'kind': 'channel', 'name': 'general', 'member': true, 'topic': topic, 'archived': archived},
              {'id': 'T1-C4', 'title': '#design', 'group': true, 'team': 'T1', 'kind': 'channel', 'name': 'design', 'member': true},
            ],
          _ => answer(r),
        };
    n = AccountHelper(slackService, link: () async => helper.lines, folder: dir.path);
    await tester.runAsync(() async {
      await n.start(AppState());
      await settle();
    });
    return h;
  }

  Future<void> heard(WidgetTester tester) async {
    await tester.runAsync(settle);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> choose(WidgetTester tester, String words) async {
    final choice = find.text(words).last;
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await heard(tester);
  }

  Widget chat() => Column(
    children: [
      Builder(builder: (context) => Row(children: workspaceChatActions(context, n, 'T1-C1'))),
      WorkspaceChatBar(network: n, chatId: 'T1-C1'),
      WorkspaceChatBar(network: n, chatId: 'T1-C1', top: false),
    ],
  );

  testWidgets('typing stays in this channel and disappears when membership ends', (t) async {
    await started(t);
    await ui.pumpScreen(t, await ui.loadSheet(t), chat(), AppState());
    // Its room is kept while nobody types.
    final line = find.byKey(const ValueKey('workspace-typing')), room = t.getSize(line);
    expect(find.descendant(of: line, matching: find.textContaining('typing')), findsNothing);
    for (final user in ['U2', 'U3', 'U4']) {
      helper.event({'ev': 'typing', 'chat': 'T1-C1', 'from': user});
      await heard(t);
      final typing = n.typingIn('T1-C1');
      expect(typing, hasLength(int.parse(user.substring(1)) - 1));
      if (user == 'U2') expect(find.text('${typing.first} is typing…'), findsOneWidget);
      if (user == 'U3') expect(find.text('${typing.first} and ${typing.last} are typing…'), findsOneWidget);
      if (user == 'U4') expect(find.text('Several people are typing…'), findsOneWidget);
      expect(t.getSize(line).height, room.height);
    }
    helper.event({'ev': 'left', 'chat': 'T1-C1'});
    await heard(t);
    expect(n.channelOf('T1-C1')!.member, isFalse);
    expect(find.byKey(const ValueKey('workspace-typing')), findsNothing);
    helper.event({'ev': 'typing', 'chat': 'T1-C1', 'from': 'U3'});
    await heard(t);
    expect(n.typingIn('T1-C1'), isEmpty);
    expect(find.byKey(const ValueKey('workspace-join-bar')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  for (final wide in [false, true]) {
    testWidgets('channel members open and filter in the current layout (wide $wide)', (t) async {
      answer = (r) => r['op'] == 'channel_members'
          ? {
              'members': [
                {'id': 'U2', 'name': 'Jo', 'handle': 'jo', 'presence': 'active'},
                {'id': 'U3', 'name': 'Sam', 'handle': 'sam', 'presence': 'away'},
              ],
              'next': '',
            }
          : null;
      await started(t, topic: 'Company news');
      if (wide) {
        ui.ListPhone([]).install();
        await ui.pumpScreen(
          t,
          await ui.loadSheet(t),
          const AppShell(),
          AppState(),
          size: const Size(1280, 800),
          platform: 'desktop',
        );
        await heard(t);
        final panel = find.descendant(of: find.byType(AppShell), matching: find.byType(Navigator)).first;
        openWorkspacePage(t.element(panel), chat(), 'general');
      } else {
        await ui.pumpScreen(t, await ui.loadSheet(t), chat(), AppState());
      }
      await heard(t);
      await t.tap(find.byKey(const ValueKey('workspace-chat-members')));
      await heard(t);
      await heard(t);
      final page = find.byType(WorkspaceMembersPage);
      expect(t.widget<WorkspaceMembersPage>(page).usagePage, 'workspace/channel/members');
      expect(find.text('Members of #general'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('people-search')).last, 'sam');
      await ui.settle(t);
      expect(find.byKey(const ValueKey('people-row-U2')), findsNothing);
      expect(find.byKey(const ValueKey('people-row-U3')), findsOneWidget);
      if (wide) {
        expect(AppShellState.live!.asideOpen, 'members:T1-C1');
        await t.tap(find.byKey(const ValueKey('workspace-aside-close')));
      } else {
        Navigator.of(t.element(page)).pop();
      }
      await ui.settle(t);
      expect(page, findsNothing);
      expect(find.text('Company news'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('an archived channel presents its topic and keeps the composer read-only', (t) async {
    await started(t, archived: true, topic: 'Company news');
    await ui.pumpScreen(t, await ui.loadSheet(t), chat(), AppState());
    expect(find.textContaining('#general is archived'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('workspace-chat-topic')));
    await heard(t);
    expect(find.text('Members'), findsWidgets);
    expect(find.text('Pinned messages'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  for (final private in [true, false]) {
    testWidgets('a new ${private ? "private" : "public"} channel keeps its workspace and normalized name', (
      tester,
    ) async {
      answer = (r) => switch (r['op']) {
        'channels' => [],
        'create_channel' =>
          private
              ? {
                  'id': 'T1-G2',
                  'name': r['name'],
                  'title': '#launch-plan',
                  'team': 'T1',
                  'kind': 'private',
                  'group': true,
                }
              : throw StateError('creation refused'),
        _ => null,
      };
      final h = await started(tester);
      await h.shoot(
        tester,
        WorkspaceChannelsPage(network: n, workspace: 'T1'),
        'workspace-create',
        dir: '../build/test-shots',
      );
      await heard(tester);
      expect(find.text('No channels'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('channels-new')));
      await heard(tester);
      await choose(tester, private ? 'Private channel' : 'Public channel');
      expect(find.text(private ? 'New private channel' : 'New channel'), findsWidgets);
      await tester.enterText(find.byType(EditableText).last, '  #Launch PLAN!  ');
      await tester.tap(find.byKey(const ValueKey('words-save')));
      await heard(tester);
      await heard(tester);
      final op = helper.asked.singleWhere((r) => r['op'] == 'create_channel');
      expect(op, containsPair('name', 'launch-plan'));
      expect(op, containsPair('team', 'T1'));
      expect(op, containsPair('private', private));
      if (private) {
        expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, 'T1-G2');
      } else {
        expect(find.textContaining('creation refused'), findsOneWidget);
        expect(find.byType(InboxChatScreen), findsNothing);
      }
      await n.flush();
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final op in ['profile', 'menu', 'write', 'rejected', 'unknown']) {
    testWidgets('workspace people with a direct message from $op', (tester) async {
      const jo = {'id': 'U2', 'name': 'Jo Bloggs', 'handle': 'jo'};
      answer = (r) => switch (r['op']) {
        'people' => [jo],
        'presence' => {'U2': 'active'},
        'profile' => {...jo, 'title': 'Engineer'},
        'open' => switch (op) {
          'rejected' => throw StateError('direct refused'),
          'unknown' => null,
          _ => {'id': 'T1-D2', 'title': 'Jo Bloggs', 'team': 'T1', 'kind': 'dm'},
        },
        _ => null,
      };
      final h = await started(tester);
      await h.shoot(
        tester,
        WorkspaceMembersPage(network: n, workspace: 'T1', toWrite: op == 'write'),
        'workspace-person',
        dir: '../build/test-shots',
      );
      await heard(tester);
      final person = find.byKey(const ValueKey('people-row-U2'));
      if (op == 'menu' || op == 'unknown') {
        await tester.longPress(person);
        await heard(tester);
        expect(find.text('Copy username'), findsOneWidget);
        expect(find.text('Copy name'), findsOneWidget);
        await choose(tester, op == 'menu' ? 'Message' : 'View profile');
      } else {
        await tester.tap(person);
        await heard(tester);
      }
      if (op != 'write' && op != 'menu') {
        expect(tester.widget<WorkspaceProfilePage>(find.byType(WorkspaceProfilePage)).usagePage, 'workspace/profile');
        expect(find.text('Engineer'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('profile-message')));
      }
      await heard(tester);
      await heard(tester);
      final opened = helper.asked.singleWhere((r) => r['op'] == 'open');
      expect(opened, containsPair('team', 'T1'));
      expect(opened, containsPair('who', 'U2'));
      if (op == 'unknown' || op == 'rejected') {
        expect(find.byType(InboxChatScreen), findsNothing);
        expect(
          find.textContaining(op == 'unknown' ? "Couldn't open a message with Jo Bloggs" : 'direct refused'),
          findsOneWidget,
        );
      } else {
        expect(tester.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, 'T1-D2');
      }
      await n.flush();
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final directory in ['channels', 'people', 'emoji', 'pins']) {
    for (final refused in [true, false]) {
      testWidgets('$directory distinguishes missing results from service failure ($refused)', (tester) async {
        answer = (r) {
          if (r['op'] != directory) return null;
          if (refused) throw StateError('$directory unavailable');
          return directory == 'pins' ? <String, Object?>{'messages': []} : [];
        };
        final h = await started(tester);
        final page = switch (directory) {
          'channels' => WorkspaceChannelsPage(network: n, workspace: 'T1'),
          'people' => WorkspaceMembersPage(network: n, workspace: 'T1'),
          'emoji' => WorkspaceEmojiPage(network: n, workspace: 'T1'),
          _ => WorkspacePinsPage(network: n, chatId: 'T1-C1'),
        };
        await h.shoot(tester, page, 'workspace-directory-$directory', dir: '../build/test-shots');
        await heard(tester);
        expect(helper.ops, contains(directory));
        final empty = switch (directory) {
          'channels' => 'No channels',
          'people' => 'Nobody found',
          'emoji' => 'No custom emoji',
          _ => 'Nothing is pinned here',
        };
        expect(find.textContaining(refused ? '$directory unavailable' : empty), findsOneWidget);
        expect(find.textContaining(refused ? empty : '$directory unavailable'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('refused channel edits and membership do not change the channel', (tester) async {
    var deny = true;
    answer = (r) {
      if (deny && {'leave', 'topic', 'purpose', 'join'}.contains(r['op'])) throw StateError("${r['op']} refused");
      if (r['op'] == 'join') {
        return {'id': 'T1-C1', 'name': 'general', 'title': '#general', 'team': 'T1', 'kind': 'channel', 'group': true};
      }
      return null;
    };
    final h = await started(tester);
    await h.shoot(
      tester,
      Builder(
        builder: (context) =>
            GestureDetector(onTap: () => showWorkspaceChannelMenu(context, n, 'T1-C1'), child: const Text('Options')),
      ),
      'workspace-options',
      dir: '../build/test-shots',
    );
    for (final edit in ['topic', 'purpose']) {
      await choose(tester, 'Options');
      await choose(tester, edit == 'topic' ? 'Change the topic' : "Change what it's for");
      await tester.enterText(find.byType(EditableText).last, 'refused update');
      await tester.tap(find.byKey(const ValueKey('words-save')));
      await heard(tester);
      expect(find.textContaining('$edit refused'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await heard(tester);
    }
    expect(n.channelOf('T1-C1')!.topic, isEmpty);
    expect(n.channelOf('T1-C1')!.purpose, isEmpty);
    for (final action in ['Leave', 'Join']) {
      for (final refuse in [true, false]) {
        deny = refuse;
        await choose(tester, 'Options');
        await choose(tester, '$action #general');
        await heard(tester);
        if (deny) {
          expect(find.textContaining('${action.toLowerCase()} refused'), findsOneWidget);
          await tester.pump(const Duration(seconds: 8));
          await heard(tester);
        }
        expect(n.channelOf('T1-C1')!.member, refuse ? action == 'Leave' : action == 'Join');
      }
    }
    await n.flush();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('search: nothing asked before words, each message found with who, where and when; none found is said', (tester) async {
    final today = DateTime.now();
    answer = (r) => switch (r['op']) {
          'search' => {
              'messages': r['query'] == 'plan'
                  ? [
                      {'chat': 'T1-C1', 'id': '2.0', 'from': 'U2', 'name': 'Jo', 'text': 'the plan for launch', 'ts': DateTime(today.year, today.month, today.day, 9, 5).millisecondsSinceEpoch},
                      {'chat': 'T1-C4', 'id': '3.0', 'from': 'U3', 'name': 'Sam', 'text': 'plan B', 'ts': DateTime(2025, 3, 4).millisecondsSinceEpoch},
                    ]
                  : [],
            },
          _ => null,
        };
    final h = await started(tester);
    await h.shoot(tester, WorkspaceSearchPage(network: n, workspace: 'T1'), 'workspace-search', dir: '../build/test-shots');
    expect(find.textContaining('"in:#channel" and "from:@someone" narrow it'), findsOneWidget);
    expect(tester.widget<WorkspaceSearchPage>(find.byType(WorkspaceSearchPage)).usagePage, 'workspace/search');
    expect(helper.ops, isNot(contains('search')));
    await tester.enterText(find.byKey(const ValueKey('workspace-search-field')).last, ' plan ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await heard(tester);
    expect(helper.asked.lastWhere((r) => r['op'] == 'search')['query'], 'plan');
    expect(find.text('Jo · #general · 09:05'), findsOneWidget);
    expect(find.text('the plan for launch'), findsOneWidget);
    expect(find.text('Sam · #design · 4 Mar 2025'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('workspace-search-field')).last, 'zebra');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await heard(tester);
    expect(find.text('Nothing found'), findsOneWidget);
  });

  testWidgets('a Slack direct message opens its own conversation from the workspace sidebar', (tester) async {
    answer = (r) => r['op'] == 'history' ? {'messages': []} : [];
    await started(tester);
    helper.event({'ev': 'chat', 'id': 'T1-D1', 'title': 'Maya', 'group': false, 'team': 'T1', 'kind': 'dm', 'unread': 1});
    await heard(tester);
    await ui.pumpScreen(tester, await ui.loadSheet(tester), WorkspaceScreen(network: n, workspace: 'T1'), AppState());
    await heard(tester);
    await tester.tap(find.byKey(const ValueKey('workspace-chat-T1-D1')));
    await heard(tester);
    final chat = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(chat.chatId, 'T1-D1');
    expect(chat.fallback?.group, isFalse);
    await n.flush();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a remote custom emoji uses its cached image at the display pixel width and copies its shortcode', (tester) async {
    const url = 'https://emoji.invalid/planet.png';
    answer = (r) => r['op'] == 'emoji' ? [{'name': 'planet', 'url': url}] : null;
    await started(tester);
    // The display in pumpScreen uses two physical pixels per point.
    const image = ResizeImage(NetworkImage(url), width: 72);
    final key = await image.obtainKey(ImageConfiguration.empty);
    final recorder = ui_engine.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFF445566), BlendMode.src);
    final picture = recorder.endRecording();
    final frame = picture.toImageSync(72, 72);
    picture.dispose();
    final cache = PaintingBinding.instance.imageCache;
    cache.putIfAbsent(key, () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: frame))));
    addTearDown(() => cache.evict(key));
    await ui.pumpScreen(tester, await ui.loadSheet(tester), WorkspaceEmojiPage(network: n, workspace: 'T1'), AppState());
    await heard(tester);
    expect(tester.widget<WorkspaceEmojiPage>(find.byType(WorkspaceEmojiPage)).usagePage, 'workspace/emoji');
    final emoji = find.byKey(const ValueKey('emoji-planet'));
    final rendered = tester.widget<RawImage>(find.descendant(of: emoji, matching: find.byType(RawImage)));
    expect(rendered.image?.width, 72);
    await tester.tap(emoji);
    await heard(tester);
    expect(copied, [':planet:']);
    await tester.pumpWidget(const SizedBox());
  });

  for (final fromPin in [false, true]) {
    testWidgets('opening a Slack ${fromPin ? "pin" : "channel"} goes to its source without posting', (tester) async {
      answer = (r) => switch (r['op']) {
        'channels' => [
          {'id': 'T1-C1', 'name': 'general', 'member': true, 'can_send': true},
        ],
        'pins' => {
          'messages': [
            {'id': '1.0', 'from': 'U2', 'name': 'Jo', 'text': 'Keep this', 'ts': 1763200000000},
          ],
        },
        'history' => {'messages': []},
        _ => null,
      };
      await started(tester);
      await ui.pumpScreen(
        tester, await ui.loadSheet(tester),
        fromPin ? WorkspacePinsPage(network: n, chatId: 'T1-C1') : WorkspaceChannelsPage(network: n, workspace: 'T1'),
        AppState(),
      );
      await heard(tester);
      // Usage events should identify the page without including any team or conversation IDs.
      if (fromPin) {
        expect(tester.widget<WorkspacePinsPage>(find.byType(WorkspacePinsPage)).usagePage, 'workspace/pins');
      } else {
        expect(tester.widget<WorkspaceChannelsPage>(find.byType(WorkspaceChannelsPage)).usagePage, 'workspace/channels');
      }
      await tester.tap(find.byKey(ValueKey(fromPin ? 'pin-1.0' : 'channels-row-T1-C1')));
      await heard(tester);
      final chat = tester.widget<InboxChatScreen>(find.byType(InboxChatScreen));
      expect(chat.chatId, 'T1-C1');
      expect(chat.showMessage, fromPin ? '1.0' : isNull);
      expect(helper.ops, isNot(contains('send')));
      await n.flush();
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('search opened with words asks at once; what Slack refuses is said plainly', (tester) async {
    answer = (r) => r['op'] == 'search' ? throw StateError('not_allowed_token_type') : null;
    final h = await started(tester);
    await h.shoot(tester, WorkspaceSearchPage(network: n, workspace: 'T1', initial: 'launch'), 'workspace-search', dir: '../build/test-shots');
    await heard(tester);
    expect(helper.asked.lastWhere((r) => r['op'] == 'search')['query'], 'launch');
    expect(find.text('not_allowed_token_type'), findsOneWidget, reason: 'no "Bad state:" before Slack\'s own words');
  });

  testWidgets('a channel\'s pins: each with its menu to copy or take it off, and the list read again after', (tester) async {
    var pinned = [
      {'id': '1.0', 'from': 'U2', 'name': 'Jo', 'text': 'Read this first', 'ts': 1763200000000},
    ];
    answer = (r) => switch (r['op']) {
          'pins' => {'messages': pinned},
          'pin' => () {
              pinned = [];
              return null;
            }(),
          _ => null,
        };
    final h = await started(tester);
    await h.shoot(tester, WorkspacePinsPage(network: n, chatId: 'T1-C1'), 'workspace-pins', dir: '../build/test-shots');
    await heard(tester);
    expect(find.text('Pinned'), findsOneWidget);
    expect(find.text('Read this first'), findsOneWidget);
    await tester.longPress(find.byKey(const ValueKey('pin-1.0')));
    await heard(tester);
    await tester.tap(find.text('Copy'));
    await heard(tester);
    expect(copied, ['Read this first']);
    await tester.longPress(find.byKey(const ValueKey('pin-1.0')));
    await heard(tester);
    await tester.tap(find.text('Unpin'));
    await heard(tester);
    final unpin = helper.asked.lastWhere((r) => r['op'] == 'pin');
    expect([unpin['to'], unpin['target'], unpin['remove']], ['T1-C1', '1.0', true]);
    expect(find.text('Nothing is pinned here. Pin a message from its menu.'), findsOneWidget);
  });

  testWidgets('a refused presence lookup leaves workspace members visible and searchable', (tester) async {
    answer = (r) => switch (r['op']) {
          'people' => [
              {'id': 'U2', 'name': 'Jo Bloggs', 'handle': 'jo'},
            ],
          'presence' => throw StateError('Presence unavailable'),
          _ => null,
        };
    await started(tester);
    await ui.pumpScreen(tester, await ui.loadSheet(tester), WorkspaceMembersPage(network: n, workspace: 'T1'), AppState());
    await heard(tester);
    expect(helper.ops, contains('presence'));
    expect(find.byKey(const ValueKey('people-row-U2')), findsOneWidget);
    expect(find.byKey(const ValueKey('people-search')), findsWidgets);
    expect(n.memberPresence('U2'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final op in ['pins', 'people']) {
    testWidgets('workspace $op placeholders have no press or long-press targets', (tester) async {
      final waiting = _Waiting(op);
      await started(tester, link: waiting);
      answer = (r) => op == 'pins' ? {'messages': []} : [];
      final page = op == 'pins'
          ? WorkspacePinsPage(network: n, chatId: 'T1-C1')
          : WorkspaceMembersPage(network: n, workspace: 'T1');
      await ui.pumpScreen(tester, await ui.loadSheet(tester), page, AppState());
      await heard(tester);
      expect(waiting.request, isNotNull);
      final placeholders = find.byType(BonedList);
      expect(placeholders, findsOneWidget);
      final rows = tester.widgetList<GlacierPressable>(find.descendant(of: placeholders, matching: find.byType(GlacierPressable)));
      expect(rows.length, greaterThan(1));
      for (final row in rows) {
        expect(row.onPressed, isNull);
        expect(row.onLongPress, isNull);
      }
      waiting.release();
      await heard(tester);
      expect(placeholders, findsNothing);
      expect(find.textContaining(op == 'pins' ? 'Nothing is pinned here' : 'Nobody found'), findsOneWidget);
    });
  }

  testWidgets('a first channel listing leaves both sidebar sections inert until Slack answers', (tester) async {
    final waiting = _Waiting('channels');
    answer = (r) => r['op'] == 'channels' ? [
      {'id': 'T1-C1', 'name': 'general', 'member': true},
    ] : null;
    await started(tester, link: waiting, empty: true);
    await ui.pumpScreen(tester, await ui.loadSheet(tester), WorkspaceScreen(network: n, workspace: 'T1'), AppState(),
        size: const Size(520, 1400));
    await heard(tester);
    expect(waiting.request, isNotNull);
    final waitingLists = find.byType(BonedList);
    expect(tester.widgetList<BonedList>(waitingLists).map((list) => (list.label, list.count)), [
      ('Loading', 8), ('Loading your conversations…', 4),
    ]);
    final rows = tester.widgetList<GlacierPressable>(find.descendant(of: waitingLists, matching: find.byType(GlacierPressable)));
    expect(rows, hasLength(12));
    for (final row in rows) {
      expect(row.onPressed, isNull);
      expect(row.onLongPress, isNull);
    }
    waiting.release();
    await heard(tester);
    expect(waitingLists, findsNothing);
    expect(find.text('general'), findsOneWidget);
  });

  testWidgets('a refused unpin leaves the pin available and explains the refusal', (tester) async {
    answer = (r) => switch (r['op']) {
          'pins' => {
              'messages': [
                {'id': '1.0', 'from': 'U2', 'name': 'Jo', 'text': 'Keep this', 'ts': 1763200000000},
              ],
            },
          'pin' => throw StateError('Permission denied'),
          _ => null,
        };
    await started(tester);
    await ui.pumpScreen(tester, await ui.loadSheet(tester), WorkspacePinsPage(network: n, chatId: 'T1-C1'), AppState());
    await heard(tester);
    await tester.longPress(find.byKey(const ValueKey('pin-1.0')));
    await heard(tester);
    await choose(tester, 'Unpin');
    expect(find.textContaining('Permission denied'), findsOneWidget);
    expect(find.text('Keep this'), findsOneWidget);
    expect(helper.ops.where((op) => op == 'pins'), hasLength(1));
  });

  testWidgets('people are found as a name is typed, once the typing stops, and asked whether they are on', (tester) async {
    answer = (r) => switch (r['op']) {
          'people' => [
              for (final p in [
                {'id': 'U2', 'name': 'Jo Bloggs', 'handle': 'jo'},
                {'id': 'U3', 'name': 'Sam Lee', 'handle': 'sam'},
                {'id': 'B1', 'name': 'Deploy bot', 'handle': 'deploy', 'bot': true},
              ])
                if ('${p['name']}'.toLowerCase().contains('${r['query']}'.toLowerCase())) p,
            ],
          'presence' => {for (final w in r['who'] as List) '$w': w == 'U2' ? 'active' : 'away'},
          _ => null,
        };
    final h = await started(tester);
    await h.shoot(tester, WorkspaceMembersPage(network: n, workspace: 'T1'), 'workspace-people', dir: '../build/test-shots');
    await heard(tester);
    for (final who in ['U2', 'U3', 'B1']) {
      expect(find.byKey(ValueKey('people-row-$who')), findsOneWidget);
    }
    expect(helper.asked.lastWhere((r) => r['op'] == 'presence')['who'], ['U2', 'U3'], reason: 'a bot is never asked about');
    expect(n.memberPresence('U2'), 'active');

    final asked = helper.ops.where((o) => o == 'people').length;
    await tester.enterText(find.byKey(const ValueKey('people-search')).last, 'j');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byKey(const ValueKey('people-search')).last, 'jo');
    await tester.pump(const Duration(milliseconds: 350));
    await heard(tester);
    expect(helper.ops.where((o) => o == 'people').length, asked + 1, reason: 'one ask for what was typed, once it stopped');
    expect(helper.asked.lastWhere((r) => r['op'] == 'people')['query'], 'jo');
    expect(find.byKey(const ValueKey('people-row-U2')), findsOneWidget);
    expect(find.byKey(const ValueKey('people-row-U3')), findsNothing);
  });

  testWidgets('a channel\'s members come a page at a time, filtered here as a name is typed', (tester) async {
    answer = (r) => switch (r['op']) {
          'channel_members' => r['cursor'] == null
              ? {'members': [{'id': 'U2', 'name': 'Jo Bloggs', 'handle': 'jo', 'presence': 'active'}], 'next': 'c2'}
              : {'members': [{'id': 'U3', 'name': 'Sam Lee', 'handle': 'sam', 'presence': 'away'}], 'next': ''},
          _ => null,
        };
    final h = await started(tester);
    await h.shoot(tester, WorkspaceMembersPage(network: n, workspace: 'T1', channel: 'T1-C1'), 'workspace-members', dir: '../build/test-shots');
    await heard(tester);
    expect(find.text('Members of #general'), findsOneWidget);
    expect(find.byKey(const ValueKey('people-row-U2')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('people-more')));
    await heard(tester);
    expect(helper.asked.lastWhere((r) => r['op'] == 'channel_members')['cursor'], 'c2');
    expect(find.byKey(const ValueKey('people-row-U3')), findsOneWidget);
    expect(find.byKey(const ValueKey('people-more')), findsNothing, reason: 'nothing more to show');
    expect(helper.ops, isNot(contains('presence')), reason: 'each said whether they were on with the page');
    final pages = helper.ops.where((o) => o == 'channel_members').length;
    await tester.enterText(find.byKey(const ValueKey('people-search')).last, 'sam');
    await tester.pump(const Duration(milliseconds: 400));
    await heard(tester);
    expect(find.byKey(const ValueKey('people-row-U3')), findsOneWidget);
    expect(find.byKey(const ValueKey('people-row-U2')), findsNothing);
    expect(helper.ops.where((o) => o == 'channel_members').length, pages, reason: 'a channel\'s members are filtered here, not asked again');
  });

  testWidgets('custom emoji: found by name with or without colons, and copied as Slack writes them', (tester) async {
    answer = (r) => switch (r['op']) {
          'emoji' => [
              {'name': 'partyparrot', 'url': ''},
              {'name': 'shipit', 'url': '${dir.path}/missing.png'},
              {'name': 'parrotdad', 'url': '', 'alias': 'partyparrot'},
            ],
          _ => null,
        };
    final h = await started(tester);
    await h.shoot(tester, WorkspaceEmojiPage(network: n, workspace: 'T1'), 'workspace-emoji', dir: '../build/test-shots');
    await heard(tester);
    for (final e in ['partyparrot', 'shipit', 'parrotdad']) {
      expect(find.byKey(ValueKey('emoji-$e')), findsOneWidget);
    }
    final ship = find.byKey(const ValueKey('emoji-shipit'));
    expect(find.descendant(of: ship, matching: find.byType(Image)), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('emoji-search')).last, ':parrot');
    await tester.pump();
    expect(find.byKey(const ValueKey('emoji-partyparrot')), findsOneWidget);
    expect(find.byKey(const ValueKey('emoji-parrotdad')), findsOneWidget);
    expect(find.byKey(const ValueKey('emoji-shipit')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('emoji-partyparrot')));
    await heard(tester);
    expect(copied, [':partyparrot:']);
    await tester.enterText(find.byKey(const ValueKey('emoji-search')).last, 'zzz');
    await tester.pump();
    expect(find.text('No custom emoji'), findsOneWidget);
  });
}
