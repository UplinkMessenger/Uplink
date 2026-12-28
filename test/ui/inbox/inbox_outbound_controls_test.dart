// Sending from the composer of another network's chat (lib/ui/inbox/inbox_ui.dart): threads, stickers, pastes and retries.
// Whatever was begun on one account or chat never goes out through another.

import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/sms.dart' show Conversation;
import 'package:ghost_messaging/chat/stickers.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/chat/paste_images.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/chat_saves.dart';
import '../../support/chat_vault.dart';
import '../../support/list_harness.dart';

class _Network extends FakeNetwork {
  _Network()
    : super('telegram', 'Telegram', [
        InboxChat(network: 'telegram', id: 'chat', title: 'Workshop', date: DateTime(2026, 12, 10)),
      ], {});
  String identity = 'first';
  @override
  String get account => identity;
  @override
  bool get canReply => true;
  @override
  bool get canSendFilesInThreads => true;
  bool busy = false;
  int checks = 0;
  @override
  ({String words, bool live})? busyIn(String chatId, {String? thread}) {
    if (!busy) return null;
    return (words: 'Working ${++checks}', live: true);
  }

  final stopped = <(String, String?)>[];
  @override
  bool canStopIn(String chatId, {String? thread}) => busy;

  @override
  void stopIn(String chatId, {String? thread}) {
    stopped.add((chatId, thread));
    busy = false;
    notifyChat(chatId);
  }

  late final pending = Completer<void>();
  @override
  Future<void> send(String chatId, String text) async {
    sent.add((chatId, text));
    await pending.future;
    throw StateError('Refused');
  }

  final responses = <(String, String, String)>[];
  @override
  Future<void> replyInThread(String chatId, String rootId, String text) async {
    responses.add((chatId, rootId, text));
  }

  final threadUploads = <(String, String, String, String)>[];
  @override
  Future<void> sendFilesInThread(String chatId, String rootId, List<String> paths, {String caption = ''}) async {
    threadUploads.add((chatId, rootId, paths.single, caption));
    if (threadUploads.length == 1) throw StateError('Thread upload refused');
  }

  final uploads = <(String, String)>[];
  @override
  Future<void> sendFiles(
    String chatId,
    List<String> paths, {
    String caption = '',
    bool voice = false,
    bool sticker = false,
  }) async {
    uploads.add((identity, chatId));
    throw StateError('Attachment refused');
  }
}

void main() {
  late _Network network;
  late ListPhone phone;
  final field = find.byType(EditableText);
  Finder key(String key) => find.byKey(ValueKey('composer-$key'));
  setUp(() {
    network = _Network();
    Inbox.instance = Inbox.of([network]);
    phone = ListPhone([])..install();
    addTearDown(() {
      Inbox.instance = null;
      network.dispose();
    });
  });
  Future<void> show(WidgetTester t, {AppState? app, String? thread, Future<bool> Function()? validate}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Align(
        alignment: Alignment.bottomCenter,
        child: InboxComposer(
          network: network,
          chatId: 'chat',
          title: 'Workshop',
          thread: thread,
          validateDraft: validate,
        ),
      ),
      app ?? AppState(),
      size: const Size(600, 960),
    );
  }

  Future<void> tap(WidgetTester t, Finder item) async {
    await t.ensureVisible(item);
    await t.pump();
    await t.tap(item);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  }

  for (final accessible in [false, true]) {
    testWidgets('Stop cancels work in the current channel once (screen reader $accessible)', (t) async {
      final semantics = t.ensureSemantics();
      network.busy = true;
      await pumpScreen(
        t,
        await loadSheet(t),
        Center(child: InboxBusyLine(network: network, chatId: 'chat')),
        AppState(),
      );
      final stop = find.byKey(const ValueKey('busy-stop'));
      expect(stop, findsOneWidget);
      if (accessible) {
        final button = find.bySemanticsLabel('Stop');
        expect(button, findsOneWidget);
        final node = t.getSemantics(button);
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        node.owner!.performAction(node.id, SemanticsAction.tap);
      } else {
        await t.tap(stop);
      }
      await settle(t);
      semantics.dispose();
      expect(network.stopped, [('chat', null)]);
      expect(stop, findsNothing);
      expect(find.textContaining('Working'), findsNothing);
      await close(t);
    });
  }

  testWidgets('The busy indicator refreshes while work is active and stops after the last update', (t) async {
    network.busy = true;
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: InboxBusyLine(network: network, chatId: 'chat', thread: 'root'),
      ),
      AppState(),
    );
    final before = network.checks;
    expect(before, greaterThan(0));
    await t.pump(InboxBusyLine.every);
    expect(network.checks, greaterThan(before));
    expect(find.textContaining('Working'), findsWidgets);
    network.busy = false;
    network.notifyChat('chat');
    await settle(t);
    expect(find.textContaining('Working'), findsNothing);
    final stopped = network.checks;
    network.busy = true;
    await t.pump(InboxBusyLine.every * 2);
    expect(network.checks, stopped);
    await close(t);
  });
  testWidgets('The send action posts a thread reply once and keeps the keyboard focused', (t) async {
    await show(t, app: AppState()..setFlag('enter_sends', true), thread: 'root');
    await t.enterText(field, 'Updated agenda');
    await settle(t);
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settle(t);
    expect(network.responses, [('chat', 'root', 'Updated agenda')]);
    expect(network.sent, isEmpty);
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    expect(t.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    await close(t);
  });

  testWidgets('an edited topic draft ignores even a stale validation failure', (t) async {
    final ready = Completer<bool>();
    await show(t, validate: () => ready.future);
    await t.enterText(field, 'First');
    await tap(t, key('send'));
    await t.enterText(field, 'Replacement');
    ready.complete(false);
    await settle(t);
    expect(network.sent, isEmpty);
    expect(find.textContaining('out of date'), findsNothing);
    expect(t.widget<EditableText>(field).controller.text, 'Replacement');
    await close(t);
  });

  testWidgets('A topic draft approved after an account switch stays unsent', (t) async {
    final ready = Completer<bool>();
    await show(t, validate: () => ready.future);
    await t.enterText(field, 'Original account only');
    await tap(t, key('send'));
    expect(network.sent, isEmpty);
    network.identity = 'replacement';
    ready.complete(true);
    await settle(t);
    expect(network.sent, isEmpty);
    expect(find.textContaining('The destination changed'), findsOneWidget);
    expect(t.widget<EditableText>(field).controller.text, 'Original account only');
    await close(t);
  });

  for (final destination in ['account', 'network', 'linked account', 'original']) {
    testWidgets('A refused plain message respects the current $destination destination', (t) async {
      final app = AppState();
      MergedChats? merged;
      String? linkedId;
      if (destination == 'network' || destination == 'linked account') {
        ChatLinks.reset(app);
        MergedChats.reset();
        final other = FakeNetwork('discord', 'Discord', [
          InboxChat(network: 'discord', id: 'office', title: 'Workshop', date: DateTime(2026, 12, 1)),
        ], {});
        addTearDown(() {
          other.dispose();
          ChatLinks.reset();
          MergedChats.reset();
        });
        network.listStore = other.listStore = app;
        Inbox.instance = Inbox.of([network, other]);
        linkedId = ChatLinks.instance.link('telegram:chat', 'discord:office');
        merged = MergedChats.instance;
        await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: merged, chatId: linkedId), app);
        expect(merged.target(linkedId), 'telegram:chat');
      } else {
        await show(t, app: app);
      }
      await t.enterText(field, 'Personal draft');
      await tap(t, key('send'));
      expect(network.sent, [('chat', 'Personal draft')]);
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
      if (destination == 'account' || destination == 'linked account') network.identity = 'replaced';
      if (merged != null && destination == 'network') {
        merged.choose(linkedId!, 'discord:office');
        await settle(t);
        expect(merged.target(linkedId), 'discord:office');
      }
      network.pending.complete();
      await settle(t);
      if (destination == 'original') {
        expect(t.widget<EditableText>(field).controller.text, 'Personal draft');
        expect(find.text('Copy unsent text'), findsNothing);
      } else {
        expect(t.widget<EditableText>(field).controller.text, isEmpty);
        await tap(t, find.text('Copy unsent text'));
        expect(phone.copied, ['Personal draft']);
      }
      await close(t);
    });
  }

  testWidgets('Thread replies do not offer a vault handoff to the parent chat', (t) async {
    await show(t, app: chatWithVault(), thread: 'parent');
    await t.enterText(field, 'Still writing');
    await settle(t);
    expect(key('vault'), findsNothing);
    expect(network.responses, isEmpty);
    expect(network.sent, isEmpty);
    expect(t.widget<EditableText>(field).controller.text, 'Still writing');
    await close(t);
  });
  for (final changed in [false, true]) {
    testWidgets(
      'A bundled sticker handles ${changed ? "a changed account" : "an adapter refusal"} without sending to another conversation',
      (t) async {
        ChatSaves().install();
        final pack = (await t.runAsync(stickerPacks))!.first;
        await show(t);
        await tap(t, key('stickers'));
        await t.runAsync(stickerPacks);
        await settle(t);
        if (changed) network.identity = 'replacement';
        await tap(
          t,
          find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == '${pack.name} sticker 1'),
        );
        await waitForSave(t, find.textContaining(changed ? 'destination changed' : 'Attachment refused'));

        expect(network.uploads, changed ? isEmpty : [('first', 'chat')]);
        await close(t);
      },
    );
  }
  for (final phase in ['permission', 'recording', 'finalizing']) {
    testWidgets('A recording begun on one account cannot follow a switch during $phase', (t) async {
      final permission = Completer<void>();
      final finished = Completer<void>();
      final events = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async {
          events.add(call.method);
          if (call.method == 'voiceStart') {
            if (phase == 'permission') await permission.future;
            return {'ok': true, 'seconds': 60};
          }
          if (call.method == 'voiceLevel') return .1;
          if (call.method == 'voiceFinish') {
            if (phase == 'finalizing') await finished.future;
            return {'path': 'sample.m4a'};
          }
          return null;
        },
      );
      await show(t);
      await tap(t, key('mic'));
      expect(events, contains('voiceStart'));
      if (phase == 'permission') {
        network.identity = 'replacement';
        permission.complete();
        await settle(t);
      } else {
        if (phase == 'recording') network.identity = 'replacement';
        await tap(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Send voice message'));
        if (phase == 'finalizing') {
          expect(events, contains('voiceFinish'));
          network.identity = 'replacement';
          finished.complete();
          await settle(t);
        }
      }
      expect(network.uploads, isEmpty);
      if (phase != 'finalizing') expect(events, contains('voiceCancel'));
      expect(find.textContaining('destination changed'), findsOneWidget);
      await close(t);
    });
  }
  testWidgets('A rejected paste keeps the words and does not queue an empty image', (t) async {
    await show(t);
    await t.enterText(field, 'Draft');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'cacheCopy') throw PlatformException(code: 'Missing');
        return null;
      },
    );
    final paste = t.widget<PasteImages>(find.byType(PasteImages));
    expect(paste.enabled, isTrue);
    paste.onImage('content:sample.png');
    await settle(t);
    expect(find.textContaining("Couldn't add that picture"), findsOneWidget);
    expect(t.widget<EditableText>(field).controller.text, 'Draft');
    expect(network.uploads, isEmpty);
    await close(t);
  });
  testWidgets('Changing the send route of a linked conversation discards a delayed paste', (t) async {
    final app = AppState();
    ChatLinks.reset(app);
    MergedChats.reset();
    final other = FakeNetwork('discord', 'Discord', [
      InboxChat(network: 'discord', id: 'office', title: 'Workshop', date: DateTime(2026, 12, 1)),
    ], {});
    addTearDown(() {
      other.dispose();
      ChatLinks.reset();
      MergedChats.reset();
    });
    network.listStore = app;
    other.listStore = app;
    Inbox.instance = Inbox.of([network, other]);
    final chat = ChatLinks.instance.link('telegram:chat', 'discord:office');
    final merged = MergedChats.instance;
    final pending = Completer<String>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'cacheCopy') return pending.future;
        return null;
      },
    );
    await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: merged, chatId: chat), app);
    expect(merged.target(chat), 'telegram:chat');
    final paste = t.widget<PasteImages>(find.byType(PasteImages));
    expect(paste.enabled, isTrue);
    paste.onImage('content:pending');
    await settle(t);
    merged.choose(chat, 'discord:office');
    await settle(t);
    expect(merged.target(chat), 'discord:office');
    pending.complete('previous.txt');
    await settle(t);
    expect(find.textContaining('destination changed'), findsOneWidget);
    expect(find.textContaining('previous.txt'), findsNothing);
    await close(t);
  });
  for (final source in ['picker', 'paste']) {
    testWidgets('A $source result for the previous account is not added to the replacement account', (t) async {
      await show(t);
      final pending = Completer<String>();
      final started = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async {
          if (call.method == 'pickFiles') return ['content:image.png'];
          if (call.method == 'cacheCopy') {
            started.add(call.method);
            return pending.future;
          }
          return null;
        },
      );
      if (source == 'picker') {
        await tap(t, key('plus'));
      } else {
        t.widget<PasteImages>(find.byType(PasteImages)).onImage('content:image.png');
        await settle(t);
      }
      expect(started, ['cacheCopy']);
      network.identity = 'replacement';
      pending.complete('sample.txt');
      await settle(t);
      expect(find.textContaining('sample.txt'), findsNothing);
      expect(find.textContaining('destination changed'), findsOneWidget);
      expect(network.uploads, isEmpty);
      await close(t);
    });
  }
  for (final outcome in ['caption rejected', 'file rejected', 'friendship ended', 'route changed']) {
    testWidgets('Linked username delivery retries only pending content when $outcome', (t) async {
      final app = AppState();
      ChatLinks.reset(app);
      MergedChats.reset();
      final words = MergedChats.sendWords;
      final files = MergedChats.sendFriendFiles;
      final friend = MergedChats.isFriend;
      addTearDown(() {
        MergedChats.sendWords = words;
        MergedChats.sendFriendFiles = files;
        MergedChats.isFriend = friend;
        ChatLinks.reset();
        MergedChats.reset();
      });
      network.listStore = app;
      const recipient = '@luna';
      final chat = ChatLinks.instance.link('text:$recipient', 'telegram:chat');
      final merged = MergedChats.instance;
      final calls = <String>[];
      var retry = false;
      var connected = true;
      MergedChats.isFriend = (address) => connected && address == recipient;
      MergedChats.sendFriendFiles = (address, paths) async {
        calls.add('file $address ${paths.single}');
        if (!retry && outcome == 'file rejected') throw StateError('Card refused');
        if (outcome == 'friendship ended') connected = false;
      };
      Future<void> sendWords(String address, String text) async {
        calls.add('words $address $text');
        if (outcome == 'route changed') merged.choose(chat, 'telegram:chat');
        if (!retry) throw StateError('Caption refused');
      }

      if (outcome != 'friendship ended') MergedChats.sendWords = sendWords;
      merged.noteTexts([Conversation.from(ListPhone.conversation(7, recipient, 'Hi', name: 'Luna', minutes: 1))]);
      merged.watching = chat;
      merged.choose(chat, 'text:$recipient');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async {
          if (call.method == 'send') {
            calls.add('SMS');
            return 9;
          }
          if (call.method == 'pickFiles') return ['content:sample'];
          if (call.method == 'cacheCopy') return 'agenda.txt';
          return null;
        },
      );
      await pumpScreen(
        t,
        await loadSheet(t),
        Align(
          alignment: Alignment.bottomCenter,
          child: InboxComposer(network: merged, chatId: chat, title: 'Luna'),
        ),
        app,
      );
      expect(merged.target(chat), 'text:$recipient');
      await tap(t, key('plus'));
      await t.enterText(field, 'Plan');
      await tap(t, key('send'));
      const card = 'file @luna agenda.txt';
      const caption = 'words @luna Plan';
      expect(calls, [card, if (outcome == 'caption rejected' || outcome == 'route changed') caption]);
      if (outcome == 'route changed') {
        expect(merged.target(chat), 'telegram:chat');
        expect(t.widget<EditableText>(field).controller.text, isEmpty);
        expect(find.textContaining('agenda.txt'), findsNothing);
        await tap(t, find.text('Copy unsent text'));
        expect(phone.copied, ['Plan']);
        expect(network.uploads, isEmpty);
        await close(t);
        return;
      }
      expect(MergedChats.viaOf('text:$recipient'), 'uplink');
      expect(t.widget<EditableText>(field).controller.text, 'Plan');
      expect(find.textContaining('agenda.txt'), outcome == 'file rejected' ? findsWidgets : findsNothing);
      if (outcome != 'file rejected') expect(find.textContaining('Files sent'), findsOneWidget);
      retry = true;
      connected = true;
      MergedChats.sendWords = sendWords;
      await tap(t, key('send'));
      expect(calls, [card, if (outcome == 'caption rejected') caption, if (outcome == 'file rejected') card, caption]);
      expect(t.widget<EditableText>(field).controller.text, isEmpty);
      expect(network.uploads, isEmpty);
      await close(t);
    });
  }

  testWidgets('Retrying an attachment on a thread-capable adapter stays under its original parent', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => switch (call.method) {
        'pickFiles' => ['content:agenda'],
        'cacheCopy' => 'agenda.txt',
        _ => null,
      },
    );
    await show(t, thread: 'parent');
    await tap(t, key('plus'));
    await t.enterText(field, 'Meeting agenda');
    await tap(t, key('send'));
    const upload = ('chat', 'parent', 'agenda.txt', 'Meeting agenda');
    expect(network.threadUploads, [upload]);
    expect(find.textContaining('Thread upload refused'), findsOneWidget);
    expect(find.textContaining('agenda.txt'), findsWidgets);
    expect(t.widget<EditableText>(field).controller.text, 'Meeting agenda');
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await tap(t, key('send'));
    expect(network.threadUploads, [upload, upload]);
    expect(network.uploads, isEmpty);
    expect(network.sent, isEmpty);
    expect(network.responses, isEmpty);
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    expect(find.textContaining('agenda.txt'), findsNothing);
    await close(t);
  });

  testWidgets('An unsupported file reply keeps the unsent attachment and caption', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => switch (call.method) {
        'pickFiles' => ['content:sample'],
        'cacheCopy' => 'agenda.txt',
        _ => null,
      },
    );
    await show(t);
    await tap(t, key('plus'));
    t
        .state<InboxComposerState>(find.byType(InboxComposer))
        .reply(InboxMessage(id: 'prior', text: 'Previous', date: DateTime(2026, 12, 10), mine: false));
    await settle(t);
    await t.enterText(field, 'Plan');
    await tap(t, key('send'));
    expect(find.textContaining('Files cannot be sent with this reply'), findsOneWidget);
    expect(t.widget<EditableText>(field).controller.text, 'Plan');
    expect(find.textContaining('agenda.txt'), findsWidgets);
    expect(network.uploads, isEmpty);
    await close(t);
  });
}
