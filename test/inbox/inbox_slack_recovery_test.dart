import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';

import 'inbox_account_helper_test.dart' as bridge show FakeHelper, msg, settle;
import 'inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';

/// Hold only the outgoing acknowledgements. The real Slack adapter still
/// binds replies, inserts pending bubbles and reports a refusal to the UI.
class _DelayedHelper extends bridge.FakeHelper {
  final sends = <Map<String, Object?>>[];
  final uploads = <Map<String, Object?>>[];

  @override
  void say(Map<String, Object?> line) {
    if (line['op'] != 'send' && line['op'] != 'send_media') {
      super.say(line);
      return;
    }
    asked.add(line);
    (line['op'] == 'send' ? sends : uploads).add(line);
  }

  void answerSend(int index, {required bool accepted}) {
    event({
      'id': sends[index]['id'],
      'ok': accepted,
      if (accepted) 'result': {'id': 'delivered-$index'} else 'error': 'Delivery refused',
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = 'T1-C1', other = 'T1-C2', dm = 'T1-D1';
  final field = find.byType(EditableText);
  final composer = find.byType(InboxComposer);
  final reply = find.byType(InboxReplyBar);
  final copy = find.text('Copy unsent text');
  final send = find.byKey(const ValueKey('composer-send'));
  late _DelayedHelper helper;
  late AccountHelper slack;
  late AppState app;
  late ListPhone phone;
  late ValueNotifier<String> destination;

  setUp(() {
    final folder = Directory.systemTemp.createTempSync('uplink-delayed-reply-');
    addTearDown(() => folder.deleteSync(recursive: true));
    phone = ListPhone([])..install();
    app = AppState();
    helper = _DelayedHelper()..linked = true;
    helper.answer = (request) => switch (request['op']) {
      'workspaces' => [
        {'id': 'T1', 'me': 'me-1', 'name': 'Studio', 'connected': true},
      ],
      'chats' => [
        for (final (id, name) in [(channel, 'events'), (other, 'design')])
          {
            'id': id, 'title': '#$name', 'name': name, 'team': 'T1', 'kind': 'channel',
            'group': true, 'member': true, 'can_send': true,
          },
        {'id': dm, 'title': 'Sam', 'team': 'T1', 'kind': 'dm', 'group': false},
      ],
      _ => null,
    };
    slack = AccountHelper(slackService, link: () async => helper.lines, folder: folder.path);
    destination = ValueNotifier(channel);
    final previous = Inbox.instance;
    Inbox.instance = Inbox.of([slack]);
    addTearDown(() {
      Inbox.instance = previous;
      destination.dispose();
      slack.dispose();
    });
  });

  Future<void> connect(WidgetTester t) async {
    await t.runAsync(() async {
      await slack.start(app);
      await bridge.settle();
      helper.event({'ev': 'linked', 'linked': true, 'me': 'me-1', 'name': 'Matt', 'handle': 'matt', 'connected': true, 'conversation_v2': true});
      await bridge.settle();
      helper.event({...bridge.msg(channel, 'root', 'Original question', from: 'ava', name: 'Ava'), 'group': true});
      helper.event({...bridge.msg(channel, 'second', 'Next question', from: 'joe', name: 'Joe', ts: 1763200001000), 'group': true});
      helper.event(bridge.msg(dm, 'direct', 'Private question', from: 'sam', name: 'Sam'));
      await bridge.settle();
    });
    expect(slack.conversationV2, isTrue);
  }

  Future<void> open(WidgetTester t, {String? thread, InboxNetwork? network}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      ValueListenableBuilder<String>(
        valueListenable: destination,
        builder: (_, chat, _) => Align(
          alignment: Alignment.bottomCenter,
          child: InboxComposer(network: network ?? slack, chatId: chat, title: chat, thread: thread),
        ),
      ),
      app,
      size: const Size(580, 900),
    );
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await settle(t);
  }

  String draft(WidgetTester t) => t.widget<EditableText>(field).controller.text;

  Future<void> submit(WidgetTester t, String text) async {
    await t.enterText(field, text);
    await t.pump();
    await tap(t, send);
    expect(draft(t), isEmpty);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('switching channels while a Slack message is pending cannot restore it into the new channel', (t) async {
    await connect(t);
    await open(t);
    final original = t.state<InboxComposerState>(composer);
    await submit(t, 'For events only');
    expect(helper.sends.single['to'], channel);
    destination.value = other;
    await settle(t);
    expect(t.state<InboxComposerState>(composer), same(original));
    helper.answerSend(0, accepted: false);
    await settle(t);
    expect(draft(t), isEmpty);
    expect(copy, findsNothing);
    expect(find.textContaining('Delivery refused'), findsNothing);
    expect(slack.messagesOf(channel).last.state, 'failed');
    await submit(t, 'For design only');
    helper.answerSend(1, accepted: true);
    await settle(t);
    expect(helper.sends.map((r) => (r['to'], r['text'])), [(channel, 'For events only'), (other, 'For design only')]);
    expect(slack.messagesOf(other).last.state, 'sent');
    await close(t);
  });

  testWidgets('a failed Slack upload cannot attach the previous channel’s file to the next message', (t) async {
    await connect(t);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => switch (call.method) {
        'pickFiles' => ['content:attendees'],
        'cacheCopy' => 'attendees.txt',
        _ => null,
      },
    );
    await open(t);
    final original = t.state<InboxComposerState>(composer);
    await tap(t, find.byKey(const ValueKey('composer-plus')));
    expect(find.textContaining('attendees.txt'), findsWidgets);
    await submit(t, 'For events only');
    final upload = helper.uploads.single;
    expect(upload['to'], channel);
    expect(upload['name'], 'attendees.txt');
    expect(upload['text'], 'For events only');
    destination.value = other;
    await settle(t);
    expect(t.state<InboxComposerState>(composer), same(original));
    expect(find.textContaining('attendees.txt'), findsNothing);
    helper.event({'id': upload['id'], 'ok': false, 'error': 'Upload refused'});
    await settle(t);
    expect(draft(t), isEmpty);
    expect(find.textContaining('attendees.txt'), findsNothing);
    expect(copy, findsNothing);
    expect(t.widget<IconTap>(send).onPressed, isNull);
    await submit(t, 'Design review');
    expect(helper.uploads, hasLength(1));
    expect(helper.sends.single['to'], other);
    expect(helper.sends.single['text'], 'Design review');
    helper.answerSend(0, accepted: true);
    await settle(t);
    await close(t);
  });

  testWidgets('a Slack refusal leaves an explicitly erased replacement draft empty', (t) async {
    await connect(t);
    await open(t);
    await submit(t, 'Do not reinsert');
    await t.enterText(field, 'Do not reinsert');
    await t.pump();
    await t.enterText(field, '');
    await t.pump();
    helper.answerSend(0, accepted: false);
    await settle(t);
    expect(draft(t), isEmpty);
    expect(t.widget<IconTap>(send).onPressed, isNull);
    await tap(t, copy);
    expect(phone.copied, ['Do not reinsert']);
    expect(helper.sends, hasLength(1));
    await close(t);
  });

  testWidgets('a late Slack refusal cannot replace the newly selected reply recipient', (t) async {
    await connect(t);
    await open(t);
    final state = t.state<InboxComposerState>(composer);
    InboxMessage message(String id) => slack.messagesOf(channel).singleWhere((m) => m.id == id);
    state.reply(message('root'));
    await settle(t);
    await submit(t, 'For Ava');
    expect(helper.sends.single['quote'], containsPair('id', 'root'));
    expect(reply, findsNothing);
    state.reply(message('second'));
    await settle(t);
    helper.answerSend(0, accepted: false);
    await settle(t);
    expect(t.widget<InboxReplyBar>(reply).text, 'Next question');
    expect(draft(t), isEmpty);
    await tap(t, copy);
    expect(phone.copied, ['For Ava']);
    await submit(t, 'For Joe');
    expect(helper.sends.last['quote'], containsPair('id', 'second'));
    expect(helper.sends.last['text'], 'For Joe');
    helper.answerSend(1, accepted: true);
    await settle(t);
    expect(reply, findsNothing);
    await close(t);
  });

  testWidgets('a refused Slack thread post restores its broadcast choice only for the retry', (t) async {
    await connect(t);
    await open(t, thread: 'root');
    final broadcast = find.text('Also send to #events');
    final checked = find.text('✓ Also send to #events');
    await tap(t, broadcast);
    expect(checked, findsOneWidget);
    await submit(t, 'Plans changed');
    expect(broadcast, findsOneWidget);
    helper.answerSend(0, accepted: false);
    await settle(t);
    expect(draft(t), 'Plans changed');
    expect(checked, findsOneWidget);
    expect(copy, findsNothing);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, send);
    helper.answerSend(1, accepted: true);
    await settle(t);
    expect(helper.sends, hasLength(2));
    for (final request in helper.sends) {
      expect(request['to'], channel);
      expect(request['quote'], containsPair('id', 'root'));
      expect(request['broadcast'], isTrue);
      expect(request['text'], 'Plans changed');
    }
    await submit(t, 'Thread only');
    expect(helper.sends.last.containsKey('broadcast'), isFalse);
    helper.answerSend(2, accepted: true);
    await settle(t);
    await close(t);
  });

  for (final unlink in [false, true]) {
    testWidgets('a refused linked Slack reply respects the original conversation after ${unlink ? "unlinking" : "changing the default route"}', (t) async {
      await connect(t);
      ChatLinks.reset(app);
      MergedChats.reset();
      final discord = FakeNetwork('discord', 'Discord', [
        InboxChat(network: 'discord', id: 'office', title: 'Sam', date: DateTime(2025, 1, 1)),
      ], {});
      addTearDown(() {
        MergedChats.reset();
        ChatLinks.reset();
        discord.dispose();
      });
      slack.listStore = discord.listStore = app;
      Inbox.instance = Inbox.of([slack, discord]);
      final linked = ChatLinks.instance.link('discord:office', 'slack:$dm');
      final merged = MergedChats.instance;
      destination.value = linked;
      final original = merged.messagesOf(linked).singleWhere((m) => m.text == 'Private question');
      await open(t, network: merged);
      t.state<InboxComposerState>(composer).reply(original);
      await settle(t);
      await submit(t, 'Private response');
      expect(helper.sends.single['to'], dm);
      expect(helper.sends.single['quote'], containsPair('id', 'direct'));
      if (unlink) {
        ChatLinks.instance.unlink('slack:$dm');
      } else {
        merged.choose(linked, 'discord:office');
        expect(merged.target(linked), 'discord:office');
      }
      await settle(t);
      helper.answerSend(0, accepted: false);
      await settle(t);
      if (unlink) {
        expect(reply, findsNothing);
        expect(draft(t), isEmpty);
        await tap(t, copy);
        expect(phone.copied, ['Private response']);
        expect(helper.sends, hasLength(1));
      } else {
        expect(t.widget<InboxReplyBar>(reply).text, 'Private question');
        expect(draft(t), 'Private response');
        expect(copy, findsNothing);
        await t.pump(const Duration(seconds: 6));
        await settle(t);
        await tap(t, send);
        expect(helper.sends, hasLength(2));
        expect(helper.sends.last['to'], dm);
        expect(helper.sends.last['quote'], containsPair('id', 'direct'));
        helper.answerSend(1, accepted: true);
        await settle(t);
      }
      expect(discord.sent, isEmpty);
      await close(t);
    });
  }
}
