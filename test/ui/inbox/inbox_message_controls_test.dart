// The messages of other networks' chats and what can be done with each (lib/ui/inbox/inbox_ui.dart): media, stickers, edit
// history, send later and deletion, also in a person's chats merged from several networks.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/inbox/bluesky.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/chat/stickers.dart';
import 'package:ghost_messaging/ui/chat/chat_text_file.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/chat/emoji_picker.dart' show EmojiSheet;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/photo_stack.dart' show PhotoStack;
import 'package:ghost_messaging/ui/chat/picture_overlay.dart' show PictureOverlay;
import 'package:ghost_messaging/ui/chat/sticker_picker.dart' show StickerSheet;
import 'package:ghost_messaging/ui/calls/video_screen.dart' show VideoScreen;
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/people/profile_card.dart' show ProfileFace;
import 'package:ghost_messaging/ui/chat/thread.dart' show LinkedText;
import 'package:ghost_messaging/vault/vault_screen.dart' show VaultScreen;
import 'package:glacier/glacier.dart' show GlacierPressable, GlacierSwitch, TokenSheet;

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';
import '../../support/chat_vault.dart';

class _Paired implements SmsCalls {
  final original = Sms.calls;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => original.invokeMethod<T>(method, arguments);
}

InboxChat _chat(String network) =>
    InboxChat(network: network, id: 'a', title: 'Planning', date: DateTime(2026), group: true);

class _Messages extends FakeNetwork {
  _Messages(List<InboxMessage> items, {String network = 'telegram'})
    : super(network, 'Account', [_chat(network)], {'a': items});
  String filter = 'all';
  bool filters = false;
  @override
  List<InboxFilter> filtersIn(String chatId) =>
      filters ? const [InboxFilter('all', 'All'), InboxFilter('tasks', 'Tasks')] : [];
  @override
  String filterIn(String chatId) => filter;
  @override
  void setFilterIn(String chatId, String id) {
    filter = id;
    notifyChat(chatId);
  }

  @override
  bool get canSendFilesInThreads => true;
  final deleted = <(String, String, bool)>[];
  @override
  Future<void> deleteMessage(String chatId, String messageId, {bool forEveryone = false}) async {
    deleted.add((chatId, messageId, forEveryone));
  }

  String currentAccount = '@matt';
  @override
  String? get account => currentAccount;
  @override
  bool get canReply => true;
  final replies = <(String, String, String)>[];
  @override
  Future<void> reply(String chatId, String messageId, String text) async => replies.add((chatId, messageId, text));
  final uploads = <({String chat, String root, List<String> paths, String caption, bool sticker})>[];
  @override
  Future<void> sendFiles(
    String chatId,
    List<String> paths, {
    String caption = '',
    bool voice = false,
    bool sticker = false,
  }) async {
    uploads.add((chat: chatId, root: '', paths: List.of(paths), caption: caption, sticker: sticker));
  }

  @override
  Future<void> sendFilesInThread(String chatId, String rootId, List<String> paths, {String caption = ''}) async {
    uploads.add((chat: chatId, root: rootId, paths: List.of(paths), caption: caption, sticker: false));
  }

  final awaiting = Completer<String?>();
  final opened = <int>[];
  @override
  Future<String?> fileOf(int fileId) {
    opened.add(fileId);
    return awaiting.future;
  }
}

class _History extends Bluesky {
  final items = List.generate(
    42,
    (i) => InboxMessage(id: 'id-$i', text: 'Update $i', mine: false, date: DateTime(2026, 3, 1, 12, i)),
  );
  final requests = <String>[];
  bool more = true;
  @override
  bool hasOlder(String chatId) => more;
  @override
  InboxState get state => InboxState.ready;
  @override
  List<InboxChat> get chats => [_chat(id)];
  @override
  List<InboxMessage> messagesOf(String chatId) => items;
  @override
  set watching(String? chatId) {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  Future<void> load(String chatId, {bool older = false}) async {
    if (!older) return;
    requests.add(chatId);
    if (requests.length == 1) throw StateError('history not available');
    more = false;
    items.insert(0, InboxMessage(id: 'previous', text: 'From yesterday', mine: false, date: DateTime(2026, 2, 28)));
    notifyChat(chatId);
  }
}

class _Connected extends FakeNetwork {
  _Connected(String id, {List<InboxMedia> media = const []})
    : super(
        id,
        id,
        [InboxChat(network: id, id: 'row', title: 'Robin', date: DateTime.now(), snippet: 'Plan')],
        {
          'row': [InboxMessage(id: 'note', text: 'Plan', date: DateTime.now(), mine: false, media: media)],
        },
      );
  InboxState current = InboxState.ready;
  final removed = <String>[];
  final files = <int, String>{};
  final opened = <int>[];
  @override
  Future<String?> fileOf(int fileId) async {
    opened.add(fileId);
    return files[fileId];
  }

  @override
  bool get canBlock => true;
  @override
  InboxState get state => current;
  @override
  Future<void> signOut() async {
    current = InboxState.signedOut;
    notifyListeners();
  }

  @override
  Future<void> deleteChat(String chatId) async => removed.add(chatId);
}

void main() {
  late AppState app;
  late ListPhone phone;
  late _Messages net;
  setUp(() {
    app = AppState();
    phone = ListPhone([])..install();
    net = _Messages([]);
  });
  tearDown(() {
    Inbox.instance = null;
    Scheduled.instance.reset();
  });
  Finder key(String id) => find.byKey(ValueKey('composer-$id'));
  final field = find.byType(EditableText);
  Finder press(String name) => find.byWidgetPredicate((w) => w is GlacierPressable && w.semanticLabel == name);
  Future<void> show(WidgetTester t, {InboxNetwork? network, Widget? child}) async {
    final n = network ?? net;
    Inbox.instance = Inbox.of([n]);
    await pumpScreen(
      t,
      await loadSheet(t),
      child ?? InboxChatScreen(network: n, chatId: 'a'),
      app,
      size: const Size(560, 920),
    );
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 9));
  }

  testWidgets('An older history failure can be retried by scrolling back to the same boundary', (t) async {
    final history = _History();
    addTearDown(history.dispose);
    await show(t, network: history);
    final scrolling = t
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.axisDirection == AxisDirection.up)
        .position;
    scrolling.jumpTo(scrolling.maxScrollExtent);
    await settle(t);
    expect(history.requests, ['a']);
    expect(find.textContaining('history not available'), findsOneWidget);
    scrolling.jumpTo(0);
    await settle(t);
    scrolling.jumpTo(scrolling.maxScrollExtent);
    await settle(t);
    expect(history.requests, ['a', 'a']);
    expect(find.text('From yesterday'), findsOneWidget);
    await close(t);
  });

  testWidgets('A non-workspace inbox filter updates the empty state and task chips', (t) async {
    net.filters = true;
    await show(t);
    expect(find.text('No messages yet'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('filter-tasks')));
    expect(net.filter, 'tasks');
    expect(find.text('Nothing here'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('filter-all')));
    expect(find.text('No messages yet'), findsOneWidget);
    await close(t);
  });

  testWidgets('The assistant account mark uses the assistant identity instead of an inbox badge', (t) async {
    await show(t, child: Center(child: inboxMark(ClaudeNetwork.instance)));
    expect(find.byKey(const ValueKey('claude-face')), findsOneWidget);
    await close(t);
  });

  testWidgets('Card-only and sticker-only bubbles keep edited history accessible and request their file', (t) async {
    final now = DateTime.now();
    net = _Messages([
      InboxMessage(
        id: 'card',
        text: '',
        date: now,
        mine: false,
        cards: const [InboxCard(title: 'Build notification', text: 'Ready for review')],
      ),
      InboxMessage(
        id: 'sticker',
        text: '',
        date: now,
        mine: false,
        media: const [InboxMedia(kind: 'sticker', fileId: 801, width: 120, height: 160)],
      ),
      InboxMessage(
        id: 'updated',
        text: 'New time',
        date: now,
        mine: false,
        edited: true,
        versions: const ['Earlier time'],
      ),
    ], network: 'sms');
    await show(t);
    expect(find.text('Build notification'), findsOneWidget);
    expect(find.byType(InboxSticker), findsOneWidget);
    expect(net.wanted, contains(801));
    await tap(t, find.byKey(const ValueKey('edited-updated')));
    await tap(t, find.text('Copy original'));
    expect(phone.copied, ['Earlier time']);
    await close(t);
  });

  testWidgets('An edited empty attachment in a thread still shows its edit indicator', (t) async {
    var seen = false;
    final message = InboxMessage(
      id: 'item',
      text: '',
      date: DateTime.now(),
      mine: false,
      edited: true,
      versions: const ['Photo'],
      media: const [InboxMedia(kind: 'sticker', fileId: 99)],
    );
    await show(
      t,
      child: Center(
        child: InboxLine(
          network: net,
          chatId: 'a',
          message: message,
          first: true,
          myId: 'me',
          onMenu: () {},
          onReact: (_) {},
          onEditedTap: () => seen = true,
        ),
      ),
    );
    await tap(t, find.byKey(const ValueKey('edited-item')));
    expect(seen, isTrue);
    expect(net.wanted, contains(99));
    await close(t);
  });

  testWidgets('Photos share a stack while an unnamed Markdown file keeps its own attachment actions', (t) async {
    final item = InboxMessage(
      id: 'album',
      localId: 'outgoing-album',
      text: 'Location options',
      date: DateTime.now(),
      mine: true,
      media: const [
        InboxMedia(kind: 'photo', fileId: 201, name: 'west.png', width: 480, height: 240),
        InboxMedia(kind: 'file', fileId: 202, mime: 'text/markdown'),
        InboxMedia(kind: 'photo', fileId: 203, name: 'east.png', width: 480, height: 240),
      ],
    );
    net = _Messages([item]);
    await show(t);
    final stack = t.widget<PhotoStack>(find.byType(PhotoStack));
    expect(stack.key, const ValueKey('outgoing-album'));
    expect(stack.photos.map((photo) => photo.name), ['west.png', 'east.png']);
    expect(net.wanted, contains(201));
    expect(net.wanted, isNot(contains(203)));
    await tap(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Next image'));
    expect(net.wanted, contains(203));
    expect(net.wanted, isNot(contains(202)));
    final text = t.widget<ChatTextFile>(find.byType(ChatTextFile));
    expect(text.kind, ChatTextKind.markdown);
    expect(text.name, 'File');
    expect(text.received, isFalse);
    expect(net.opened, isEmpty);

    await t.tap(press('Open File'), buttons: kSecondaryButton);
    await settle(t);
    expect(net.opened, isEmpty);
    await tap(t, find.text('Save file'));
    expect(net.opened, [202]);
    net.awaiting.complete(null);
    await settle(t);
    expect(find.text('File unavailable'), findsOneWidget);
    expect(find.text('east.png'), findsOneWidget);
    await close(t);
  });

  testWidgets('A video context menu opens the player while waiting for the correct remote file', (t) async {
    const video = InboxMedia(kind: 'video', fileId: 555, name: 'stage.mp4');
    await show(
      t,
      child: Center(
        child: InboxMediaView(network: net, media: video, ink: const Color(0xff222222)),
      ),
    );
    await t.tap(press('Open stage.mp4'), buttons: kSecondaryButton);
    await settle(t);
    expect(net.opened, isEmpty);
    await tap(t, find.text('Play'));
    final player = t.widget<VideoScreen>(find.byType(VideoScreen));
    expect(player.title, 'stage.mp4');
    expect(player.received, isTrue);
    expect(net.opened, [555]);
    await close(t);
    net.awaiting.complete(null);
    await t.pump();
  });

  testWidgets('A local photo opens its picture overlay without requesting a second download', (t) async {
    final dir = Directory.systemTemp.createTempSync('inbox-picture-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/photo.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
        ),
      );
    final photo = InboxMedia(kind: 'photo', fileId: 811, name: 'photo.png', path: file.path);
    await show(
      t,
      child: Center(
        child: InboxMediaView(network: net, media: photo, ink: const Color(0xff222222)),
      ),
    );
    await tap(t, press('Open photo.png'));
    expect(find.byType(PictureOverlay), findsOneWidget);
    expect(net.opened, isEmpty);
    await close(t);
  });

  testWidgets('Keyboard emoji insertion replaces the selected text and restores focus on a paired computer', (t) async {
    final paired = _Paired();
    Sms.calls = paired;
    addTearDown(() => Sms.calls = paired.original);
    await show(t);
    await t.enterText(field, 'Hi there');
    await settle(t);
    final box = t.widget<EditableText>(field);
    box.controller.selection = const TextSelection(baseOffset: 3, extentOffset: 8);
    await tap(t, key('emoji'));
    final picker = find.byType(EmojiSheet);
    t.widget<EmojiSheet>(picker).onPick('🌻');
    Navigator.of(t.element(picker)).pop();
    await settle(t);
    expect(box.controller.text, 'Hi 🌻');
    expect(box.focusNode.hasFocus, isTrue);
    expect(net.sent, isEmpty);
    await close(t);
  });

  testWidgets('Send later records the account and chat without a premature send', (t) async {
    Scheduled.instance.start(app);
    await show(t);
    await t.enterText(field, '  Call after lunch  ');
    await settle(t);
    await t.longPress(key('send'));
    await settle(t);
    await tap(t, find.text('In 1 hour'));
    final scheduled = Scheduled.instance.all.single;
    expect(scheduled.kind, 'inbox');
    expect(scheduled.target, 'telegram:a');
    expect(scheduled.text, 'Call after lunch');
    Scheduled.instance.reset();
    expect(net.sent, isEmpty);
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    await close(t);
  });

  testWidgets('A sticker from the bundled grid reaches the right inbox as a standalone upload', (t) async {
    final pack = (await t.runAsync(stickerPacks))!.first;
    final asset = pack.stickers.first;
    final bytes = (await t.runAsync(() => rootBundle.load(asset)))!;
    await show(t);
    await tap(t, key('stickers'));
    expect(find.byType(StickerSheet), findsOneWidget);
    await t.runAsync(stickerPacks);
    await settle(t);
    await tap(t, press('${pack.name} sticker 1'));
    final watch = Stopwatch()..start();
    while (net.uploads.isEmpty && watch.elapsed < const Duration(seconds: 8)) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump();
    }
    await settle(t);
    final upload = net.uploads.single;
    final copy = File(upload.paths.single);
    expect(copy.parent.path, contains('ghost-sticker'));
    addTearDown(() => copy.parent.deleteSync(recursive: true));
    expect(copy.readAsBytesSync(), bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    expect(upload.sticker, isTrue);
    expect(upload.chat, 'a');
    expect(net.sent, isEmpty);
    await close(t);
  });

  testWidgets('A missing network is labelled unavailable in the settings directory', (t) async {
    final account = _Connected('telegram')..current = InboxState.unavailable;
    Inbox.instance = Inbox.of([account]);
    final model = SettingsModel(app);
    addTearDown(model.dispose);
    final section = inboxSettingsSections().firstWhere((s) => s.id == 'inbox-telegram');
    expect(section.summary!(model), 'Not in this build');
    expect(SignalLinkScreen(network: Signal()).usagePage, 'network/signal-link');
    expect(TelegramSignInScreen(network: Telegram()).usagePage, 'network/telegram-sign-in');
  });

  for (final disconnect in [false, true]) {
    testWidgets('Disconnect and sign out require explicit approval (disconnect $disconnect)', (t) async {
      final account = _Connected('telegram')..listStore = app;
      Inbox.instance = Inbox.of([account]);
      addInboxSettings();
      addTearDown(() => SettingsSources.remove(inboxSettingsSections));
      await pumpScreen(
        t,
        await loadSheet(t),
        const SettingsSectionScreen('inbox-telegram'),
        app,
        size: const Size(700, 1300),
      );
      expect(find.text('@matt'), findsOneWidget);
      if (disconnect) {
        await tap(
          t,
          find.descendant(of: find.byKey(const ValueKey('plugin-switch')), matching: find.byType(GlacierSwitch)),
        );
      } else {
        await tap(t, find.text('Sign out'));
      }
      expect(account.current, InboxState.ready);
      await tap(t, find.text(disconnect ? 'Turn off and sign out' : 'Sign out').last);
      expect(account.current, InboxState.signedOut);
      expect(find.text('@matt'), findsNothing);
      await close(t);
    });
  }

  testWidgets('A long press on a direct chat title opens the network block confirmation', (t) async {
    final account = _Connected('telegram')..listStore = app;
    await show(
      t,
      network: account,
      child: InboxChatScreen(network: account, chatId: 'row'),
    );
    await t.longPress(find.text('Robin').first);
    await settle(t);
    await tap(t, find.text('Block'));
    expect(find.textContaining('Block Robin?'), findsOneWidget);
    expect(account.removed, isEmpty);
    await close(t);
  });

  Future<({MergedChats merged, String id, _Connected left, _Connected right})> link(
    WidgetTester t, {
    List<InboxMedia> leftMedia = const [],
    List<InboxMedia> rightMedia = const [],
  }) async {
    ChatLinks.reset(app);
    MergedChats.reset();
    addTearDown(() {
      ChatLinks.reset();
      MergedChats.reset();
    });
    final left = _Connected('telegram', media: leftMedia)..listStore = app;
    final right = _Connected('discord', media: rightMedia)..listStore = app;
    Inbox.instance = Inbox.of([left, right]);
    ChatLinks.instance.link('telegram:row', 'discord:row');
    final merged = MergedChats.instance;
    final chat = merged.chats.single;
    await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: merged, chatId: chat.id), app);
    return (merged: merged, id: chat.id, left: left, right: right);
  }

  testWidgets('Linked chats resolve matching document IDs on their original networks after changing the reply destination', (t) async {
    final dir = Directory.systemTemp.createTempSync('linked-documents-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const west = 'Meet at the west plaza', east = 'Meet at the east gate';
    final first = File('${dir.path}/west.txt')..writeAsStringSync(west);
    final second = File('${dir.path}/east.txt')..writeAsStringSync(east);
    // Unknown lengths must wait for an explicit press, even on a linked timeline.
    final chats = await link(
      t,
      leftMedia: const [InboxMedia(kind: 'file', fileId: 7, name: 'west.txt', mime: 'text/plain')],
      rightMedia: const [InboxMedia(kind: 'file', fileId: 7, name: 'east.txt', mime: 'text/plain')],
    );
    chats.left.files[7] = first.path;
    chats.right.files[7] = second.path;
    final cards = t.widgetList<ChatTextFile>(find.byType(ChatTextFile));
    expect(cards.map((c) => c.name), unorderedEquals(['west.txt', 'east.txt']));
    expect(cards.every((c) => c.received && c.kind == ChatTextKind.text), isTrue);
    expect(chats.left.opened, isEmpty);
    expect(chats.right.opened, isEmpty);

    Future<void> read(String destination, String name, String words, String other) async {
      chats.merged.choose(chats.id, destination);
      await settle(t);
      expect(chats.merged.target(chats.id), destination);
      await tap(t, find.text(name));
      final content = find.text(words);
      for (var i = 0; i < 100 && content.evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(content, findsOneWidget);
      expect(find.text(other), findsNothing);
      Navigator.of(t.element(content)).pop();
      await settle(t);
    }

    await read('discord:row', 'west.txt', west, east);
    expect(chats.left.opened, [7]);
    expect(chats.right.opened, isEmpty);
    await read('telegram:row', 'east.txt', east, west);
    expect(chats.left.opened, [7]);
    expect(chats.right.opened, [7]);
    expect([...chats.left.sent, ...chats.right.sent], isEmpty);
    await close(t);
  });

  for (final secondary in [false, true]) {
    testWidgets('Linked chat controls on the title expose only the selected person’s accounts ($secondary)', (t) async {
      final chats = await link(t);
      if (secondary) {
        await t.tap(find.text('Robin').first, buttons: kSecondaryButton);
        await settle(t);
        await tap(t, find.text('Linked chats…'));
      } else {
        await t.longPress(find.text('Robin').first);
        await settle(t);
      }
      expect(find.text('Separate all'), findsOneWidget);
      expect(find.textContaining('Open on '), findsNWidgets(2));
      expect(chats.merged.membersOf(chats.id), hasLength(2));
      await close(t);
    });
  }

  testWidgets('A merged chat cannot redirect a Vault share after the destination changes', (t) async {
    app = chatWithVault();
    final chats = await link(t);
    final merged = chats.merged;
    final original = merged.target(chats.id)!;
    await tap(t, key('vault'));
    final chat = t.widget<VaultScreen>(find.byType(VaultScreen)).chat!;
    merged.choose(chats.id, original == 'telegram:row' ? 'discord:row' : 'telegram:row');
    await settle(t);
    expect(merged.target(chats.id), isNot(original));
    await expectLater(chat.send('Sample card'), throwsStateError);
    expect(chats.left.sent, isEmpty);
    expect(chats.right.sent, isEmpty);
    await close(t);
  });

  testWidgets('Replying after an account change keeps the draft and never sends it through another login', (t) async {
    net = _Messages([InboxMessage(id: 'greeting', text: 'Are we meeting?', date: DateTime.now(), mine: false)]);
    await show(t);
    await t.longPress(find.text('Are we meeting?'));
    await settle(t);
    await tap(t, find.text('Reply'));
    await t.enterText(field, 'Yes, at noon');
    await settle(t);
    net.currentAccount = '@blair';
    await tap(t, key('send'));
    expect(find.textContaining('The original conversation changed'), findsOneWidget);
    expect(t.widget<EditableText>(field).controller.text, 'Yes, at noon');
    expect(net.replies, isEmpty);
    expect(net.sent, isEmpty);
    await close(t);
  });

  testWidgets('A secondary click on an SMS bubble copies only the message under the pointer', (t) async {
    net = _Messages([InboxMessage(id: 'note', text: 'Workshop', date: DateTime.now(), mine: false)], network: 'sms');
    await show(t);
    await t.tap(find.text('Workshop'), buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text('Copy'));
    expect(phone.copied, ['Workshop']);
    await close(t);
  });

  Future<void> transcript(WidgetTester t) async {
    net = _Messages([
      InboxMessage(
        id: 'edit',
        text: '@Robin',
        date: DateTime.now(),
        mine: false,
        sender: 'Jamie',
        senderId: 'u1',
        edited: true,
        versions: const ['Call'],
      ),
    ]);
    net.listStore = app;
    Inbox.instance = Inbox.of([net]);
    final sheet = await loadSheet(t);
    final tokens = TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
    await pumpScreen(t, tokens, InboxChatScreen(network: net, chatId: 'a'), app);
    expect(find.byType(MessageLine), findsOneWidget);
  }

  for (final words in ['@Robin', 'edited']) {
    testWidgets('Transcript $words opens its own action without selecting the author', (t) async {
      await transcript(t);
      final body = find.byWidgetPredicate((w) => w is LinkedText && w.text == '@Robin');
      final paragraph = t.renderObject<RenderParagraph>(
        find.descendant(of: body, matching: find.byType(RichText)).first,
      );
      final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
      final start = text.indexOf(words);
      expect(start, greaterThanOrEqualTo(0));
      final rect = paragraph
          .getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: start + words.length))
          .first
          .toRect();
      await t.tapAt(paragraph.localToGlobal(rect.center));
      await settle(t);
      if (words == 'edited') {
        await tap(t, find.text('Copy original'));
        expect(phone.copied, ['Call']);
      } else {
        expect(find.byType(ProfileFace), findsWidgets);
        expect(find.textContaining('Robin'), findsWidgets);
      }
      await close(t);
    });
  }

  testWidgets('The transcript delete action retires the selected message after its animation', (t) async {
    await transcript(t);
    await t.longPress(find.byType(MessageLine));
    await settle(t);
    await tap(t, find.text('Delete'));
    await settle(t);
    await settle(t);
    expect(net.deleted, [('a', 'edit', false)]);
    await close(t);
  });

  for (final slid in [false, true]) {
    testWidgets('Deleting a merged chat confirms the scope before deleting each linked chat (slide $slid)', (t) async {
      ChatLinks.reset(app);
      MergedChats.reset();
      addTearDown(() {
        ChatLinks.reset();
        MergedChats.reset();
      });
      final left = _Connected('telegram')..listStore = app;
      final right = _Connected('discord')..listStore = app;
      Inbox.instance = Inbox.of([left, right]);
      ChatLinks.instance.link('telegram:row', 'discord:row');
      final merged = MergedChats.instance;
      final chat = merged.chats.single;
      await pumpScreen(t, await loadSheet(t), const Text('Messages'), app);
      confirmInboxDelete(t.element(find.text('Messages')), merged, chat, slid: slid);
      await settle(t);
      expect(left.removed, isEmpty);
      expect(right.removed, isEmpty);
      expect(find.textContaining('Delete every chat with Robin'), findsOneWidget);
      expect(find.text("Delete, and don't ask again"), slid ? findsOneWidget : findsNothing);
      await tap(t, find.text(slid ? "Delete, and don't ask again" : 'Delete all'));
      expect(left.removed, ['row']);
      expect(right.removed, ['row']);
      expect(deleteAskOff(app), slid);
      expect(merged.chats, isEmpty);
      await close(t);
    });
  }

  testWidgets('A selected picture has a local preview and removing it leaves only the typed words', (t) async {
    const asset = 'assets/stickers/mischief/01.png';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => switch (call.method) {
        'pickFiles' => ['content:demo'],
        'cacheCopy' => File(asset).absolute.path,
        _ => null,
      },
    );
    await show(t);
    await t.enterText(field, 'Map');
    await tap(t, key('plus'));
    final image = find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage);
    expect(image, findsWidgets);
    expect(net.uploads, isEmpty);
    await tap(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Take off 01.png'));
    expect(t.widget<EditableText>(field).controller.text, 'Map');
    await tap(t, key('send'));
    expect(net.sent, [('a', 'Map')]);
    expect(net.uploads, isEmpty);
    await close(t);
  });

  testWidgets('A thread attachment stays with its parent and carries the current caption', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => switch (call.method) {
        'pickFiles' => ['content:plan'],
        'cacheCopy' => 'plan.txt',
        _ => null,
      },
    );
    await show(
      t,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: InboxComposer(network: net, chatId: 'a', title: 'Planning', thread: 'parent'),
      ),
    );
    await tap(t, key('plus'));
    await t.enterText(field, 'Files for opening day');
    await settle(t);
    await tap(t, key('send'));
    final upload = net.uploads.single;
    expect(upload.paths, ['plan.txt']);
    expect(upload.root, 'parent');
    expect(upload.caption, 'Files for opening day');
    expect(net.sent, isEmpty);
    await close(t);
  });
}
