// Sending in a Slack workspace through the real adapter (lib/inbox/account_helper.dart) and a fake helper process:
// mentions, threads, uploads and drafts. What was allowed before a lost connection is not allowed after it.

import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton, PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart';
import '../support/mcp_images.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/mentions.dart' show Mention;
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/workspace_access.dart';
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show LinkedText;
import 'package:ghost_messaging/ui/workspace/workspace_pages.dart' show WorkspaceProfilePage;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';

import 'inbox_account_helper_test.dart' as bridge show FakeHelper, msg, settle;
import '../support/list_harness.dart';

class _QuoteWorkspace extends AccountHelper {
  _QuoteWorkspace(_DeliveryHelper helper, String folder) : super(slackService, link: () async => helper, folder: folder);
  @override
  bool get replyIsThread => false;
}

// Let the test type the next message before the helper answers the first.
class _DeliveryHelper extends bridge.FakeHelper {
  bool hold = false;

  @override
  void say(Map<String, Object?> line) {
    if (hold && (line['op'] == 'send' || line['op'] == 'send_media')) {
      asked.add(line);
    } else {
      super.say(line);
    }
  }

  void finish(Map<String, Object?> request, {bool refused = false}) {
    event({
      'id': request['id'], 'ok': !refused,
      if (refused) 'error': 'Delivery refused' else 'result': {
        if (request['op'] == 'send') 'id': 'sent-${request['id']}',
      },
    });
  }
}

/// Keep the real workspace adapter and its message destination checks. The
/// fixture answers its platform calls locally, including partial upload errors.
void main() {
  const team = 'T1', channel = 'T1-C';
  final send = find.byKey(const ValueKey('composer-send'));
  final add = find.byKey(const ValueKey('composer-plus'));
  final field = find.byType(EditableText);
  late AppState state;
  late AccountHelper network;
  late _DeliveryHelper helper;
  late Directory folder;
  late WorkspaceRef source;
  bool refuse = false;
  List<Map<String, Object?>> requests(String op) => helper.asked.where((r) => r['op'] == op).toList();

  setUp(() {
    refuse = false;
    folder = Directory.systemTemp.createTempSync('uplink-workspace-chat-');
    addTearDown(() => folder.deleteSync(recursive: true));
    state = AppState();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => switch (call.method) {
        'pickFiles' => ['content:agenda.pdf', 'content:venue.pdf'],
        'cacheCopy' => (call.arguments['uri'] as String).substring(8),
        _ => null,
      },
    );
    helper = _DeliveryHelper()..linked = true;
    helper.answer = (r) => switch (r['op']) {
      'workspaces' => [
        {'id': team, 'me': 'me-1', 'name': 'Project', 'connected': true},
      ],
      'chats' => [
        {
          'id': channel,
          'title': '#logistics',
          'team': team,
          'kind': 'channel',
          'group': true,
          'name': 'logistics',
          'member': true,
          'can_send': true,
        },
      ],
      'send_media' when refuse && r['name'] == 'venue.pdf' => throw StateError('Upload refused'),
      // Slack may report a successful upload before the message is echoed.
      'send_media' => <String, dynamic>{},
      'send' => {'id': 'sent-1'},
      _ => null,
    };
    network = AccountHelper(slackService, link: () async => helper, folder: folder.path);
    Inbox.instance = Inbox.of([network]);
    addTearDown(() => Inbox.instance = null);
    addTearDown(network.dispose);
  });
  Future<void> connect(WidgetTester t) async {
    await t.runAsync(() async {
      await network.start(state);
      await bridge.settle();
      helper.event({...bridge.msg(channel, 'r', 'Meet here', mine: true, from: 'me-1'), 'group': true});
      helper.event({
        ...bridge.msg(channel, 'reply', 'At noon', ts: 1763200001000),
        'group': true,
        'quote': {'id': 'r'},
      });
      await bridge.settle();
    });
    source = WorkspaceRef.capture(network, channel, message: network.messagesOf(channel).last)!;
    expect(source.root, 'r');
  }

  Future<void> open(WidgetTester t, {bool jump = false, double width = 520}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      InboxChatScreen(network: network, chatId: channel, source: jump ? source : null),
      state,
      size: Size(width, 1020),
    );
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> directory(WidgetTester t, {bool interrupted = false, bool error = false, String? avatar}) async {
    if (!interrupted) {
      await connect(t);
      final previous = helper.answer;
      helper.answer = (r) => switch (r['op']) {
        'people' => [
          {'id': 'U1', 'name': 'Robin', 'avatar': ?avatar},
          {'id': 'U2', 'name': 'Rose'},
        ],
        'channels' => [
          {'id': 'T1-F', 'name': 'finance', 'member': true},
          {'id': 'T1-A', 'name': 'files', 'member': true, 'archived': true},
          {'id': 'T1-H', 'name': 'firm', 'member': false},
        ],
        'mention_roles' when error => throw StateError('Unavailable'),
        'mention_roles' => {'G2': 'oncall'},
        _ => previous(r),
      };
    }
    // A status update can report a gap just before the refreshed workspace list
    // reconnects. The chat survives it, but any previous permissions may not.
    final before = network.accessEpoch;
    helper.event({
      'ev': 'linked',
      'linked': true,
      'me': 'me-1',
      'name': 'Matt',
      'handle': 'matt',
      'connected': true,
      'conversation_v2': true,
      if (interrupted)
        'workspaces': [
          {'id': team, 'name': 'Project', 'connected': false, 'me': 'me-1'},
        ],
    });
    await settle(t);
    await t.runAsync(bridge.settle);
    await settle(t);
    expect(network.conversationV2, isTrue);
    expect(network.workspaceOf(channel)?.connected, isTrue);
    if (interrupted) expect(network.accessEpoch, greaterThan(before));
  }

  for (final thread in [false, true]) {
    testWidgets('a pending send clears immediately and never clears the next draft (thread $thread)', (t) async {
      await connect(t);
      await open(t, jump: thread);
      helper.hold = true;
      String draft() => t.widget<EditableText>(field).controller.text;
      await t.enterText(field, 'First');
      await t.pump();
      await t.tap(send);
      await t.pump();
      expect(draft(), isEmpty);
      final first = requests('send').single;
      expect((first['quote'] as Map?)?['id'], thread ? 'r' : null);
      expect(network.messagesOf(channel).last.state, 'sending');
      expect(find.text('First'), findsOneWidget);
      await t.enterText(field, 'Second');
      await t.pump();
      await tap(t, send);
      expect(draft(), isEmpty);
      expect(requests('send').map((r) => r['text']), ['First', 'Second']);
      // Typing the same text again cannot make it part of the earlier send.
      await t.enterText(field, 'First');
      helper.finish(first);
      await settle(t);
      expect(draft(), 'First');
      helper.finish(requests('send').last, refused: true);
      await settle(t);
      expect(draft(), 'First');
      expect(find.text("Couldn't send: Delivery refused"), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('an upload clears its caption immediately and leaves the next draft alone', (t) async {
    await connect(t);
    await open(t);
    await tap(t, add);
    helper.hold = true;
    await t.enterText(field, 'Original caption');
    await t.pump();
    await tap(t, send);
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    await t.enterText(field, 'Next message');
    helper.hold = false;
    helper.finish(requests('send_media').single);
    await settle(t);
    expect(requests('send_media').map((r) => r['text']), ['', 'Original caption']);
    expect(t.widget<EditableText>(field).controller.text, 'Next message');
    await close(t);
  });

  testWidgets('an untouched failed send restores its selected mentions for retry', (t) async {
    await directory(t);
    await open(t);
    helper.hold = true;
    await t.enterText(field, 'Hi @Ro');
    await settle(t);
    await tap(t, find.byKey(const ValueKey('mention-U1')));
    final original = t.widget<EditableText>(field).controller.text;
    await tap(t, send);
    final first = requests('send').single;
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    helper.finish(first, refused: true);
    await settle(t);
    expect(t.widget<EditableText>(field).controller.text, original);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    helper.hold = false;
    await tap(t, send);
    expect(requests('send'), hasLength(2));
    expect(requests('send').last['entities'], first['entities']);
    await close(t);
  });

  testWidgets('Channel suggestions omit inaccessible destinations and send the selected entity', (t) async {
    await directory(t);
    await open(t);
    await t.enterText(field, 'See #fi');
    await settle(t);
    expect(find.byKey(const ValueKey('mention-channel:A')), findsNothing);
    expect(find.byKey(const ValueKey('mention-channel:H')), findsNothing);
    await tap(t, find.byKey(const ValueKey('mention-channel:F')));
    await tap(t, send);
    final message = requests('send').single;
    expect(message['text'], 'See #finance');
    expect(message['entities'], [
      {'start': 4, 'length': 8, 'user': 'channel:F'},
    ]);
    await close(t);
  });

  testWidgets('A member suggestion uses the cached workspace picture only for that member', (t) async {
    final image = File('assets/stickers/mischief/01.png').copySync('${folder.path}/robin.png');
    await directory(t, avatar: image.path);
    await open(t);
    await t.enterText(field, '@Ro');
    await settle(t);
    final robin = find.byKey(const ValueKey('mention-U1'));
    final rose = find.byKey(const ValueKey('mention-U2'));
    final face = t.widget<InboxFace>(find.descendant(of: robin, matching: find.byType(InboxFace)));
    expect((face.id, face.chat, face.name), ('U1', channel, 'Robin'));
    expect(find.descendant(of: rose, matching: find.byType(InboxFace)), findsNothing);
    expect(network.faceOf('U1'), image.path);
    expect(requests('send'), isEmpty);
    await close(t);
  });

  testWidgets('Arrows and Enter choose a workspace member, Escape dismisses without sending', (t) async {
    await directory(t);
    await open(t);
    await t.enterText(field, '@Ro');
    await settle(t);
    expect(find.byKey(const ValueKey('mention-U1')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(find.byKey(const ValueKey('mention-U1')), findsNothing);
    await t.enterText(field, 'Hi @Ro');
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(t);
    expect(requests('send'), isEmpty);
    await tap(t, send);
    expect(requests('send').single['entities'], [
      {'start': 3, 'length': 5, 'user': 'U2'},
    ]);
    await close(t);
  });

  for (final error in [false, true]) {
    testWidgets('Groups distinguish an empty result from a directory error (error $error)', (t) async {
      await directory(t, error: error);
      await open(t);
      await t.enterText(field, 'See @Rob');
      await settle(t);
      await tap(t, find.text('Find user groups'));
      expect(
        find.text(error ? 'The group directory is unavailable.' : 'No matching groups are available.'),
        findsOneWidget,
      );
      expect(find.text('See @Rob'), findsOneWidget);
      expect(requests('send'), isEmpty);
      await close(t);
    });
  }

  testWidgets('A workspace access change invalidates previous mentions before adding one or sending', (t) async {
    await directory(t);
    await open(t);
    await t.enterText(field, 'Hi @Ro');
    await settle(t);
    await tap(t, find.byKey(const ValueKey('mention-U1')));
    await directory(t, interrupted: true);
    final draft = t.widget<EditableText>(field).controller.text;
    await t.enterText(field, '$draft @Ro');
    await settle(t);
    await tap(t, find.byKey(const ValueKey('mention-U2')));
    expect(find.text('Account changed. Remove the previous mentions first.'), findsOneWidget);
    await tap(t, send);
    expect(find.text('Account changed. Select the mentions again.'), findsOneWidget);
    expect(requests('send'), isEmpty);
    await close(t);
  });

  testWidgets('An edit started before a workspace gap cannot overwrite the reconnected account', (t) async {
    await directory(t);
    await open(t);
    await t.longPress(find.text('Meet here'));
    await settle(t);
    await tap(t, find.text('Edit').last);
    await t.enterText(field, 'Meet next week');
    await directory(t, interrupted: true);
    await tap(t, send);
    expect(requests('edit'), isEmpty);
    expect(find.text('Account changed. Open the message again to edit it.'), findsOneWidget);
    await close(t);
  });

  for (final user in ['U1', 'channel:F', 'channel:other', 'role:G2']) {
    testWidgets('Typed workspace mention $user resolves only within its own workspace', (t) async {
      await directory(t);
      helper.event({
        'ev': 'chat',
        'id': 'T1-F',
        'team': team,
        'title': '#finance',
        'name': 'finance',
        'member': true,
        'group': true,
        'kind': 'channel',
      });
      final text = user.startsWith('channel:')
          ? '#finance'
          : user.startsWith('role:')
          ? '@oncall'
          : '@Robin';
      helper.event({
        ...bridge.msg(channel, 'mention', text, ts: 1763200003000),
        'group': true,
        'entities': [
          {'start': 0, 'length': text.length, 'user': user},
        ],
      });
      await settle(t);
      await open(t);
      await settle(t);
      final body = find.byWidgetPredicate((w) => w is LinkedText && w.text == text);
      final linked = t.widget<LinkedText>(body);
      expect(linked.mentions.single.id, 'n:$user');
      await t.tapAt(t.getTopLeft(body) + const Offset(15, 8));
      await settle(t);
      switch (user) {
        case 'U1':
          final page = t.widget<WorkspaceProfilePage>(find.byType(WorkspaceProfilePage));
          expect(page.member.id, 'U1');
          expect(page.workspace, team);
        case 'channel:F':
          expect(t.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, 'T1-F');
        case 'channel:other':
          expect(find.text('Channel unavailable'), findsOneWidget);
        default:
          expect(find.byType(WorkspaceProfilePage), findsNothing);
          expect(t.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, channel);
      }
      await close(t);
    });
  }

  testWidgets('The secondary button on the channel title offers workspace actions', (t) async {
    await directory(t);
    await open(t);
    await t.tap(find.text('#logistics').first, buttons: kSecondaryButton);
    await settle(t);
    expect(find.text('Change the topic'), findsOneWidget);
    expect(find.text('Leave #logistics'), findsOneWidget);
    await close(t);
  });

  testWidgets('image plugin creates a reaction draft from a workspace message', (t) async {
    final dir = pictureDirectory();
    state = chatWithImagePlugin();
    network = _QuoteWorkspace(helper, folder.path);
    Inbox.instance = Inbox.of([network]);
    addTearDown(network.dispose);
    await connect(t);
    await open(t);
    await t.longPress(find.text('Meet here').first);
    await settle(t);
    await tap(t, find.bySemanticsLabel('More reactions').first);
    await tap(t, find.text('Create a reaction image'));
    await finishImage(t, McpImageKind.reaction);
    expect(requests('send_media'), isEmpty);
    expect(dir.listSync(), hasLength(1));
    await tap(t, find.bySemanticsLabel(RegExp('Take off .*png')).first);
    expect(find.bySemanticsLabel(RegExp('Take off .*png')), findsNothing);
    await close(t);
  });

  for (final action in ['hover', 'Reply in thread', 'Jump to parent']) {
    testWidgets('A thread shortcut stays with its parent ($action)', (t) async {
      await connect(t);
      await open(t);
      expect(find.byKey(const ValueKey('thread-line-r')), findsOneWidget);
      if (action == 'hover') {
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: t.getCenter(find.text('Meet here').first));
        await settle(t);
        await t.pump(const Duration(milliseconds: 200));
        await t.tap(find.byKey(const ValueKey('hover-thread')), kind: PointerDeviceKind.mouse);
        await settle(t);
        await mouse.removePointer();
      } else {
        await t.longPress(find.byKey(const ValueKey('thread-line-r')));
        await settle(t);
        await tap(t, find.text(action));
      }
      if (action == 'Jump to parent') {
        expect(find.byType(InboxThreadScreen), findsNothing);
        expect(find.text('Meet here').hitTestable(), findsOneWidget);
      } else {
        final thread = t.widget<InboxThreadScreen>(find.byType(InboxThreadScreen));
        expect(thread.root.id, 'r');
        expect(thread.write, isTrue);
        expect(find.text('At noon'), findsOneWidget);
      }
      expect(requests('send'), isEmpty);
      await close(t);
    });
  }

  testWidgets('Missing workspace messages first load their thread at the requested id', (t) async {
    await directory(t);
    final previous = helper.answer;
    helper.answer = (r) => r['op'] == 'thread' ? {'messages': []} : previous(r);
    await pumpScreen(
      t,
      await loadSheet(t),
      InboxChatScreen(network: network, chatId: channel, showMessage: 'deleted', showRoot: 'r'),
      state,
    );
    await settle(t);
    final around = requests('thread').singleWhere((r) => r['around'] == 'deleted');
    expect(around['target'], 'r');
    expect(around['to'], channel);
    expect(find.text('This message is unavailable.'), findsOneWidget);
    await close(t);
  });

  testWidgets('Pressing the channel name opens that channel’s workspace menu', (t) async {
    await directory(t);
    await open(t);
    await tap(t, find.text('#logistics').first);
    expect(find.text('Change the topic'), findsOneWidget);
    expect(find.text('Leave #logistics'), findsOneWidget);
    await close(t);
  });

  test('Channel labels are links only for known channel entities in the rendered message', () {
    const channel = Mention(0, 8, 'n:channel:F');
    expect(Mention.checked([channel], '#finance', channelLinks: true), [channel]);
    expect(Mention.listFromJson([channel.toJson()], '#finance'), isEmpty);
    expect(Mention.checked(const [Mention(0, 8, 'n:U1')], '#finance', channelLinks: true), isEmpty);
    expect(Mention.checked(const [Mention(0, 8, 'n:channel:')], '#finance', channelLinks: true), isEmpty);
  });

  testWidgets('a dated reply and workspace buttons stay readable at the narrowest two-pane width', (t) async {
    await connect(t);
    await open(t, jump: true, width: 640);
    expect(t.takeException(), isNull);
    expect(find.byType(InboxThreadPanel), findsOneWidget);
    expect(find.byKey(const ValueKey('thread-count')), findsOneWidget);
    expect(find.text('At noon'), findsWidgets);
    await close(t);
  });

  testWidgets('a saved workspace reply reopens its own thread and keeps a new answer in that thread', (t) async {
    await connect(t);
    await open(t, jump: true);
    expect(find.byType(InboxThreadScreen), findsOneWidget);
    expect(find.text('At noon'), findsOneWidget);
    await t.enterText(field, '  See you there  ');
    await settle(t);
    await tap(t, send);
    final request = requests('send').single;
    expect(request['to'], channel);
    expect(request['text'], 'See you there');
    expect((request['quote'] as Map)['id'], 'r');
    await close(t);
  });
  testWidgets('a saved source deleted while the workspace was closed cannot open a different reply', (t) async {
    await connect(t);
    await t.runAsync(() async {
      helper.event({'ev': 'deleted', 'chat': channel, 'target': 'reply'});
      await bridge.settle();
    });
    await open(t, jump: true);
    expect(find.text('This saved message is unavailable.'), findsOneWidget);
    expect(find.byType(InboxThreadScreen), findsNothing);
    expect(find.text('Meet here'), findsOneWidget);
    expect(requests('send'), isEmpty);
    await close(t);
  });
  testWidgets('editing in a workspace addresses the original message and preserves the channel draft', (t) async {
    await connect(t);
    await open(t);
    await t.enterText(field, 'Channel draft');
    await t.longPress(find.text('Meet here'));
    await settle(t);
    await tap(t, find.text('Edit').last);
    await t.enterText(field, '  Meet at the door  ');
    await settle(t);
    await tap(t, send);
    final change = requests('edit').single;
    expect(change['to'], channel);
    expect(change['target'], 'r');
    expect(change['text'], 'Meet at the door');
    expect(find.text('Channel draft'), findsOneWidget);
    expect(requests('send'), isEmpty);
    await close(t);
  });
  for (final thread in [false, true]) {
    testWidgets('a partial workspace upload retries only the failed file with its caption (thread $thread)', (t) async {
      await connect(t);
      await open(t, jump: thread);
      await tap(t, add);
      await t.enterText(field, '  Friday plans  ');
      await settle(t);
      refuse = true;
      await tap(t, send);
      expect(find.text("Couldn't send: Upload refused"), findsOneWidget);
      expect(find.text('agenda.pdf'), findsNothing);
      expect(find.text('venue.pdf'), findsOneWidget);
      expect(t.widget<EditableText>(field).controller.text.trim(), 'Friday plans');
      refuse = false;
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await tap(t, send);
      final files = requests('send_media');
      expect(files.map((r) => r['name']), ['agenda.pdf', 'venue.pdf', 'venue.pdf']);
      expect(files.map((r) => r['text']), ['', 'Friday plans', 'Friday plans']);
      for (final file in files) {
        expect(file['to'], channel);
        expect((file['quote'] as Map?)?['id'], thread ? 'r' : null);
      }
      expect(find.text('venue.pdf'), findsNothing);
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
      await close(t);
    });
  }
}
