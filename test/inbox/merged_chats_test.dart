import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton, kSecondaryMouseButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/link_suggestions.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/sms.dart' show Conversation, Sms;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show ChatSelection;
import 'package:ghost_messaging/ui/assistant/mcp_image_panel.dart' show McpImageKind, McpImagePanel;
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/chat/merged_chat_ui.dart';
import 'package:ghost_messaging/ui/chat/paste_images.dart';
import 'package:ghost_messaging/ui/chat/thread.dart' show ThreadScreen;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap, RightClick;
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell;
import 'package:ghost_messaging/vault/vault_screen.dart' show VaultScreen;

import '../support/chat_vault.dart';
import '../support/list_harness.dart';
import '../support/mcp_images.dart';
import '../support/space_call_harness.dart' show SpaceHarness;

/// Readable selections with a rejected write, as when the local account closes.
class _ReadOnlyLinks extends Fake implements ChatLinks {
  @override
  bool get keeps => true;
  @override
  String get kept => '{}';
  @override
  String? personOf(String address) => null;
  @override
  String? linkSelected(String address, List<String> others) => null;
}

/// Only the rows a linked helper handed us. No sign-in, storage or transport.
class _SignalRows extends Signal {
  _SignalRows(this.history);
  final List<InboxMessage> history;

  @override
  InboxState get state => InboxState.ready;
  @override
  List<InboxChat> get chats => [InboxChat(network: id, id: 's-kev', title: 'Kevin', date: history.last.date, unread: 1)];
  @override
  bool holds(String chatId) => true;
  @override
  List<InboxMessage> messagesOf(String chatId) => history;
}

/// A network signed in, held in memory, keeping what was asked of it.
class _Net extends InboxNetwork {
  _Net(this.id, this.name, this._chats, this._messages);
  @override
  final String id;
  @override
  final String name;
  final List<InboxChat> _chats;
  final Map<String, List<InboxMessage>> _messages;
  final sent = <(String, String)>[];
  final read = <String>[];
  final reacted = <(String, String, String)>[];
  final replied = <(String, String, String)>[];
  final edited = <(String, String, String)>[];
  final uploads = <(String, List<String>, String)>[];
  final opened = <int>[];
  String identity = '@matt';
  final handles = <String, String>{};
  @override
  InboxContact? directContact(InboxChat chat) => InboxContact(network: id, id: chat.id, name: chat.title, handle: handles[chat.id]);

  void changeHandle(String id, String handle) {
    handles[id] = handle;
    notifyListeners();
  }
  bool online = true, nativeReplies = true, uploadsAllowed = false, editsAllowed = false;
  int reconnects = 0;
  Future<bool> Function()? tryReconnect;
  Future<void> Function()? loadHistory;
  final voiceClips = <String>[];
  final archivedHere = <(String, bool)>[];
  String? watched;

  @override
  InboxState get state => online ? InboxState.ready : InboxState.unavailable;
  @override
  Future<bool> reconnect() async {
    reconnects++;
    if (tryReconnect case final retry?) return retry();
    online = true;
    notifyListeners();
    return true;
  }
  @override
  String? get error => null;
  @override
  String? get account => identity;
  @override
  List<InboxChat> get chats => _chats;
  @override
  bool get canReact => true;
  @override
  bool get canReply => nativeReplies;
  @override
  bool get canSendFiles => uploadsAllowed;
  @override
  Future<void> sendFiles(String chatId, List<String> paths, {String caption = '', bool voice = false, bool sticker = false}) async {
    uploads.add((chatId, [...paths], caption));
    if (voice) voiceClips.addAll(paths);
  }
  @override
  bool canEdit(String chatId, InboxMessage m) => editsAllowed && m.mine;
  @override
  Future<void> editMessage(String chatId, String messageId, String text) async => edited.add((chatId, messageId, text));
  @override
  Future<String?> fileOf(int fileId) async {
    opened.add(fileId);
    return '$identity/$fileId';
  }
  @override
  List<InboxMessage> messagesOf(String chatId) => _messages[chatId] ?? const [];
  @override
  bool holds(String chatId) => loadHistory == null;
  @override
  Future<void> load(String chatId, {bool older = false}) async => loadHistory?.call();
  @override
  Future<void> send(String chatId, String text) async {
    sent.add((chatId, text));
    final now = DateTime.now();
    _messages[chatId] = [...messagesOf(chatId), InboxMessage(id: 'n${sent.length}', text: text, date: now, mine: true)];
    final i = _chats.indexWhere((c) => c.id == chatId);
    if (i >= 0) _chats[i] = _chats[i].copyWith(date: now, snippet: text, lastFromMe: true);
    notifyListeners();
  }

  /// [chatId] hears [text] now.
  void hear(String chatId, String text, {DateTime? at}) {
    final when = at ?? DateTime.now();
    _messages[chatId] = [...messagesOf(chatId), InboxMessage(id: 'h${when.microsecondsSinceEpoch}', text: text, date: when, mine: false)];
    final i = _chats.indexWhere((c) => c.id == chatId);
    _chats[i] = _chats[i].copyWith(date: when, snippet: text, lastFromMe: false, unread: _chats[i].unread + 1);
    notifyListeners();
  }

  @override
  Future<void> react(String chatId, String messageId, String emoji, {bool remove = false}) async => reacted.add((chatId, messageId, emoji));
  @override
  Future<void> reply(String chatId, String messageId, String text) async => replied.add((chatId, messageId, text));
  @override
  Future<void> archive(String chatId, bool archived) async {
    archivedHere.add((chatId, archived));
    await super.archive(chatId, archived);
  }

  @override
  Future<void> markRead(String chatId) async => read.add(chatId);
  @override
  set watching(String? chatId) => watched = chatId;
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

void main() {
  late _Net telegram, discord;
  late AppState app;
  final now = DateTime.now();
  DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));

  setUp(() {
    app = AppState();
    ChatLinks.reset(app);
    MergedChats.reset();
    MergedChats.isFriend = (address) => address == 'kevin';
    MergedChats.readPart = (id) async => null;
    telegram = _Net('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: 't-kev', title: 'Kevin Ortiz', date: ago(30), snippet: 'see you there', unread: 1),
      InboxChat(network: 'telegram', id: 't-jo', title: 'Jo Park', date: ago(50), snippet: 'ok'),
      InboxChat(network: 'telegram', id: 't-crew', title: 'Weekend crew', date: ago(60), snippet: 'tent', group: true),
    ], {
      't-kev': [
        InboxMessage(id: '1', text: 'on telegram now', date: ago(40), mine: false),
        InboxMessage(id: '2', text: 'see you there', date: ago(30), mine: false),
      ],
    })
      ..listStore = app;
    discord = _Net('discord', 'Discord', [
      InboxChat(network: 'discord', id: 'd-kev', title: 'kevo', date: ago(10), snippet: 'gg', unread: 2),
    ], {
      'd-kev': [
        InboxMessage(id: '1', text: 'that game though', date: ago(35), mine: false),
        InboxMessage(id: '2', text: 'gg', date: ago(10), mine: false),
      ],
    })
      ..listStore = app;
    Inbox.instance = Inbox.of([telegram, discord]);
  });

  tearDown(() {
    Inbox.instance = null;
    ChatLinks.reset();
    MergedChats.reset();
  });

  group('link suggestions', () {
    const first = 'telegram:t-kev', second = 'discord:d-kev';
    final banner = find.byKey(const ValueKey('link-banner'));
    final button = find.byKey(const ValueKey('link-matches'));
    final picker = find.byKey(const ValueKey('link-picker'));

    setUp(() {
      telegram.handles['t-kev'] = 'Kevin';
      discord.handles['d-kev'] = '@kevin';
      MergedChats.isFriend = (address) => address == '@kevin';
    });

    void native() {
      MergedChats.instance.noteTexts([_conversation(ListPhone.conversation(7, '@kevin', 'Uplink hello', name: 'Kevin'))]);
    }

    Future<void> open(WidgetTester t, {bool desktop = false}) async {
      ListPhone([]).install();
      await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: telegram, chatId: 't-kev'), app,
          size: desktop ? const Size(1056, 690) : const Size(360, 730), platform: desktop ? 'desktop' : 'mobile', theme: 'dark');
      await settle(t);
    }

    test('only matches handles on visible DMs from other services', () async {
      ListPhone([]).install();
      telegram.handles['t-jo'] = '@kevin';
      telegram.handles['t-crew'] = '@kevin';
      expect(LinkSuggestions.find(first)!.others.single.address, second);
      expect(LinkSuggestions.find('telegram:t-crew'), isNull);
      discord.handles.clear();
      telegram.handles['t-kev'] = '@kevo'; // Discord title, no known username.
      expect(LinkSuggestions.find(first), isNull);
      discord.handles['d-kev'] = '@kevo';
      await discord.archive('d-kev', true);
      expect(LinkSuggestions.find(first), isNull);
    });

    testWidgets('one match in the DM, dismiss either way and undo on a phone', (t) async {
      await open(t);
      expect(banner, findsOneWidget);
      expect(button, findsNothing);
      expect(find.text('You also chat with @kevin on Discord.'), findsOneWidget);
      await t.tap(find.text('Dismiss'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(banner, findsNothing);
      expect(LinkSuggestions.find(second), isNull);
      await t.tap(find.text('Undo'));
      await settle(t);
      expect(banner, findsOneWidget);
      expect(ChatLinks.instance.people, isEmpty);
    });

    testWidgets('banner links once and opens both histories with the original destination', (t) async {
      await open(t, desktop: true);
      await t.tap(find.text('Link chats'));
      await settle(t);
      final person = ChatLinks.instance.personOf(first)!;
      expect(ChatLinks.instance.membersOf(person), [first, second]);
      expect(MergedChats.instance.target(person), first);
      expect(banner, findsNothing);
      expect(find.text('gg'), findsWidgets);
      expect(telegram.sent, isEmpty);
      expect(discord.sent, isEmpty);
      await t.tap(find.text('Undo'));
      await settle(t);
      expect(ChatLinks.instance.people, isEmpty);
      expect(banner, findsOneWidget);
    });

    testWidgets('a changed handle between rendering and tapping cannot link a stale match', (t) async {
      await open(t);
      discord.handles['d-kev'] = 'someone_else';
      await t.tap(find.text('Link chats'));
      await settle(t);
      expect(find.text('These chats have changed. Check the accounts again.'), findsOneWidget);
      expect(ChatLinks.instance.people, isEmpty);
    });

    testWidgets('a refused write leaves the DM open and reports that the link failed', (t) async {
      await open(t);
      final original = ChatLinks.instance;
      ChatLinks.instance = _ReadOnlyLinks();
      try {
        await t.tap(find.text('Link chats'));
      } finally {
        ChatLinks.instance = original;
      }
      await settle(t);
      expect(find.text("Couldn't link these chats on this device"), findsOneWidget);
      expect(banner, findsOneWidget);
      expect(original.people, isEmpty);
    });

    testWidgets('undo in the desktop shell returns to the source chat without an inbox selector', (t) async {
      ListPhone([]).install();
      await pumpScreen(t, await loadSheet(t), const AppShell(), app, size: const Size(1200, 800), platform: 'desktop');
      await settle(t);
      expect(banner, findsNothing);
      expect(button, findsNothing);
      await t.tap(find.text('Kevin Ortiz').first);
      await settle(t);
      await t.tap(find.text('Link chats'));
      await settle(t);
      expect(ChatLinks.instance.personOf(first), isNotNull);
      await t.tap(find.text('Undo'));
      await settle(t);
      expect(ChatLinks.instance.people, isEmpty);
      expect(banner, findsOneWidget);
      expect(find.text('on telegram now'), findsWidgets);
    });

    testWidgets('all four services can be selected together without linking on open', (t) async {
      final signal = _Net('signal', 'Signal', [
        InboxChat(network: 'signal', id: 's', title: 'Kev', date: ago(1), snippet: 'late arrival'),
      ], {})..listStore = app;
      signal.handles['s'] = 'kevin';
      Inbox.instance = Inbox.of([telegram, discord, signal]);
      native();
      await open(t);
      await t.tap(button);
      await settle(t);
      expect(ChatLinks.instance.people, isEmpty);
      for (final id in [second, 'signal:s', 'text:@kevin']) {
        await t.tap(find.byKey(ValueKey('link-peer-$id')));
        await t.pump();
      }
      await t.tap(find.text('Link 4 chats'));
      await settle(t);
      expect(ChatLinks.instance.people.values.single, unorderedEquals([first, second, 'signal:s', 'text:@kevin']));
      expect(MergedChats.instance.target(ChatLinks.instance.personOf(first)!), first);
    });

    testWidgets('closing the popover preserves the match, dismissing removes it', (t) async {
      native();
      await open(t);
      await t.tap(button);
      await settle(t);
      await t.tapAt(const Offset(10, 660));
      await settle(t);
      expect(picker, findsNothing);
      await t.tap(button);
      await settle(t);
      await t.tap(find.text('Dismiss'));
      await settle(t);
      expect(button, findsNothing);
      expect(banner, findsNothing);
      expect(LinkSuggestions.find(first), isNull);
      expect(ChatLinks.instance.people, isEmpty);
    });

    testWidgets('a late Uplink match replaces the banner with an opt-in picker', (t) async {
      await open(t);
      native();
      await settle(t);
      expect(banner, findsNothing);
      await t.tap(button);
      await settle(t);
      expect(picker, findsOneWidget);
      expect(t.getTopLeft(picker).dy, greaterThanOrEqualTo(t.getBottomLeft(button).dy));
      expect(find.text('Uplink hello'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('link-peer-discord:d-kev')));
      await t.pump();
      await t.tap(find.text('Link 2 chats'));
      await settle(t);
      expect(ChatLinks.instance.people.values.single, [first, second]);
      expect(ChatLinks.instance.personOf('text:@kevin'), isNull);
    });

    testWidgets('an account changing while choosing invalidates the visible picker', (t) async {
      native();
      await open(t, desktop: true);
      await t.tap(button);
      await settle(t);
      discord.changeHandle('d-kev', 'different');
      await settle(t);
      expect(find.text('These chats have changed. Check the accounts again.'), findsOneWidget);
      expect(find.text('Uplink hello'), findsNothing);
      expect(ChatLinks.instance.people, isEmpty);
    });

    testWidgets('the same banner is available from the Uplink side', (t) async {
      final row = ListPhone.conversation(7, '@kevin', 'hello');
      ListPhone([row]).install();
      discord.handles.clear();
      final text = _conversation(row);
      MergedChats.instance.noteTexts([text]);
      await pumpScreen(t, await loadSheet(t), ThreadScreen(thread: text.id, people: text.people), app);
      await settle(t);
      expect(banner, findsOneWidget);
      expect(find.text('You also chat with @Kevin on Telegram.'), findsOneWidget);
    });
  });

  group('links', () {
    test('linked chats are one person; another link joins them; unlinking the last but one lets the person go', () {
      final links = ChatLinks.instance;
      final p = links.link('telegram:t-kev', 'discord:d-kev');
      expect(links.personOf('telegram:t-kev'), p);
      expect(links.membersOf(p), ['telegram:t-kev', 'discord:d-kev']);
      // A third, linked to one already linked, is the same person.
      expect(links.link('text:kevin', 'discord:d-kev'), p);
      expect(links.membersOf(p), hasLength(3));
      links.unlink('text:kevin');
      expect(links.personOf('text:kevin'), isNull);
      expect(links.membersOf(p), hasLength(2));
      links.unlink('discord:d-kev');
      expect(links.people, isEmpty, reason: 'a person with one chat left has no one else to be');
    });

    test('kept in one choice under inbox_ (the account keeps those), and a list joined from two devices settles on the newest of each', () async {
      final links = ChatLinks.instance;
      final p = links.link('telegram:t-kev', 'discord:d-kev');
      final first = app.choice(ChatLinks.key, '');
      expect(ChatLinks.key, startsWith('inbox_'));
      // Later, on this device, Discord's is let go.
      await Future<void>.delayed(const Duration(milliseconds: 2));
      links.unlink('discord:d-kev');
      final later = app.choice(ChatLinks.key, '');
      // Another device still holds the first list. Joined as lib/chat/kept_lists.dart joins them, both ways: by adding what
      // one side lacks. Either way the unlink, being newer, stands.
      Set<String> items(String s) => s.split('\u001f').where((x) => x.isNotEmpty).toSet();
      final joined = items(first).union(items(later)).join('\u001f');
      for (final kept in [joined]) {
        final other = AppState()..set(ChatLinks.key, kept);
        ChatLinks.reset(other);
        expect(ChatLinks.instance.personOf('discord:d-kev'), isNull);
        expect(ChatLinks.instance.personOf('telegram:t-kev'), isNull);
        expect(ChatLinks.instance.people, isEmpty);
      }
      expect(p, isNotEmpty);
    });

    test('a chat chosen to write on is kept with when it was chosen', () {
      final links = ChatLinks.instance;
      final p = links.link('telegram:t-kev', 'discord:d-kev');
      expect(links.chosen(p), isNull);
      links.choose(p, 'telegram:t-kev');
      expect(links.chosen(p)!.address, 'telegram:t-kev');
    });
  });

  group('the merged chat', () {
    test('an open combined timeline picks up a returning service and releases a removed one', () async {
      final merged = MergedChats.instance;
      final person = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      discord.online = false;
      var loads = 0;
      discord.loadHistory = () async { loads++; };
      void listen() {}
      merged.addListener(listen);
      addTearDown(() {
        merged.watching = null;
        merged.removeListener(listen);
      });
      merged.watching = person;
      await merged.load(person);
      expect(discord.watched, isNull);
      await discord.reconnect();
      expect(discord.watched, 'd-kev');
      discord.hear('d-kev', 'back online');
      expect(merged.messagesOf(person).last.text, 'back online');
      expect(loads, 1);
      ChatLinks.instance.unlink('discord:d-kev');
      expect(discord.watched, isNull);
      expect(telegram.watched, isNull);
    });

    testWidgets('a linked Uplink history arriving after open follows full device refreshes', (t) async {
      final merged = MergedChats.instance;
      final person = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      ChatLinks.instance.link('telegram:t-kev', 'text:kevin');
      final row = ListPhone.conversation(7, 'kevin', 'first');
      final phone = ListPhone([row])..install();
      void receive(int id, String body) {
        phone.messages[7] = [
          {'id': id, 'kind': 'net', 'address': 'kevin', 'body': body, 'date': now.millisecondsSinceEpoch + id, 'outgoing': false},
        ];
      }
      merged.watching = person;
      addTearDown(() => merged.watching = null);
      await merged.load(person);
      receive(1, 'first');
      merged.noteTexts([_conversation(row)]);
      await t.pump();
      expect(merged.messagesOf(person).last.text, 'first');
      receive(2, 'synced');
      Sms.instance.changes.add(-1);
      await t.pump();
      expect(merged.messagesOf(person).last.text, 'synced');
      receive(3, 'live');
      Sms.instance.changes.add(7);
      await t.pump();
      expect(merged.messagesOf(person).last.text, 'live');
    });

    test('one chat for the person: the first linked one\'s name, the newest words, the unread summed; the rest stand alone', () {
      ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      final merged = MergedChats.instance;
      final chats = merged.chats;
      expect(chats, hasLength(1));
      expect(chats.single.title, 'Kevin Ortiz');
      expect(chats.single.snippet, 'gg');
      expect(chats.single.unread, 3);
      expect(merged.folds(telegram.chats.first), isTrue);
      expect(merged.folds(telegram.chats[1]), isFalse);
      expect(Inbox.instance.named('linked'), same(merged), reason: 'found by its id, as every chat\'s network is');
      expect(Inbox.instance.networks, isNot(contains(merged)), reason: 'never listed with the networks (Settings)');
    });

    test('found by the name they have on any of their chats', () {
      final p = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      expect(MergedChats.instance.answers(p, 'kevo'), isTrue);
      expect(MergedChats.instance.answers(p, 'ortiz'), isTrue);
      expect(MergedChats.instance.answers(p, 'jo park'), isFalse);
    });

    test('a person with only one chat signed in here is not merged: that chat stands as itself', () {
      ChatLinks.instance.link('telegram:t-kev', 'instagram:i-kev');
      expect(MergedChats.instance.chats, isEmpty);
      expect(MergedChats.instance.folds(telegram.chats.first), isFalse);
    });

    test('its history is every chat\'s, oldest first by time, each message marked with where it was', () {
      final p = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      final list = MergedChats.instance.messagesOf(p);
      expect([for (final m in list) (m.text, m.via)], [
        ('on telegram now', 'telegram'),
        ('that game though', 'discord'),
        ('see you there', 'telegram'),
        ('gg', 'discord'),
      ]);
    });

    test('merged replies follow a newer message within the same millisecond', () async {
      const person = 'jo';
      app.set(ChatLinks.key, [
        '998\u001em:telegram:t-kev\u001ejo',
        '999\u001em:discord:d-kev\u001ejo',
        '1001\u001ev:jo\u001etelegram:t-kev',
      ].join('\u001f'));
      final merged = MergedChats.instance;
      telegram.hear('t-kev', 'first', at: DateTime.fromMicrosecondsSinceEpoch(1001));
      discord.hear('d-kev', 'second', at: DateTime.fromMicrosecondsSinceEpoch(1002));
      expect(merged.target(person), 'discord:d-kev');
      expect(merged.chatOf(person)!.snippet, 'second');
      expect(merged.chatOf(person)!.date.microsecondsSinceEpoch, 1002);
      merged.choose(person, 'discord:d-kev');
      expect(ChatLinks.instance.chosen(person)!.address, 'telegram:t-kev', reason: 'the effective destination was already selected');
      await merged.send(person, 'here');
      expect(discord.sent.single, ('d-kev', 'here'));
      expect(telegram.sent, isEmpty);
    });

    test('the next message goes where the conversation last was, unless another was chosen since; it follows a newer message elsewhere', () async {
      final p = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      final merged = MergedChats.instance;
      expect(merged.target(p), 'discord:d-kev', reason: 'Discord had the newest message');
      await merged.send(p, 'yo');
      expect(discord.sent.last, ('d-kev', 'yo'));

      merged.choose(p, 'telegram:t-kev');
      expect(merged.target(p), 'telegram:t-kev');
      await merged.send(p, 'switching to telegram');
      expect(telegram.sent.last, ('t-kev', 'switching to telegram'));

      // Kevin answers on Discord afterwards: the conversation is there now.
      await Future<void>.delayed(const Duration(milliseconds: 2));
      discord.hear('d-kev', 'nah, here');
      expect(merged.target(p), 'discord:d-kev');
    });

    test('a reaction and a reply go to the network of the message they are on', () async {
      final p = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      final merged = MergedChats.instance;
      final onTelegram = merged.messagesOf(p).firstWhere((m) => m.via == 'telegram');
      final onDiscord = merged.messagesOf(p).firstWhere((m) => m.via == 'discord');
      await merged.react(p, onTelegram.id, '👍');
      expect(telegram.reacted.single, ('t-kev', '1', '👍'));
      await merged.reply(p, onDiscord.id, 'lol');
      expect(discord.replied.single, ('d-kev', '1', 'lol'));
      expect(telegram.replied, isEmpty);
    });

    test('read, archived and pinned together; archived whole, it is in the Archive', () async {
      final p = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      final merged = MergedChats.instance;
      await merged.markRead(p);
      expect(telegram.read, ['t-kev']);
      expect(discord.read, ['d-kev']);
      await merged.archive(p, true);
      expect(telegram.archivedHere, [('t-kev', true)]);
      expect(discord.archivedHere, [('d-kev', true)]);
      expect(merged.chats, isEmpty);
      expect(merged.archivedChats.single.id, p);
      await merged.archive(p, false);
      expect(merged.chats.single.id, p);
    });

    testWidgets('linked chats keep only carrier texts in bubbles even for an Uplink friend', (tester) async {
      final conv = ListPhone.conversation(7, 'kevin', 'later', name: 'Kevin', minutes: 1);
      final phone = ListPhone([conv])..install();
      phone.messages[7] = [
        for (final id in [2, 1])
          {'id': id, 'kind': 'sms', 'address': 'kevin', 'body': 'Route $id', 'date': ago(id).millisecondsSinceEpoch,
           'outgoing': true, 'state': 'sent', if (id == 2) 'via': 'net'},
      ];
      final p = ChatLinks.instance.link('text:kevin', 'telegram:t-kev');
      final merged = MergedChats.instance;
      merged.noteTexts([_conversation(conv)]);
      await merged.load(p);
      await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: merged, chatId: p), app);
      await settle(tester);
      expect(find.text('Route 1'), findsOneWidget);
      expect(find.ancestor(of: find.text('Route 1'), matching: find.byType(FlatLine)), findsNothing);
      expect(find.ancestor(of: find.text('Route 2'), matching: find.byType(FlatLine)), findsOneWidget);
      expect(tester.getRect(find.text('Route 1')).left, greaterThan(tester.getRect(find.text('Route 2')).left));
    });

    test('a Google group with one writer stays out of that writer’s linked private chats', () {
      final merged = MergedChats.instance;
      ChatLinks.instance.link('text:kevin', 'telegram:t-kev');
      final dm = _conversation(ListPhone.conversation(7, 'kevin', 'direct', minutes: 2));
      final group = _conversation({
        ...ListPhone.conversation(-99, 'kevin', 'group', minutes: 1),
        'people': [{'address': 'kevin', 'gmGroup': 'gm:shortcut:group'}],
      });
      merged.noteTexts([dm, group]);
      expect(merged.textOf('kevin'), same(dm));
      expect(merged.foldsText(group), isFalse);
      expect(merged.foldsText(dm), isTrue);
    });

    test('a conversation kept with the phone\'s messages (an Uplink friend\'s) is one of the person\'s chats; words go to it over Uplink', () async {
      final phone = ListPhone([ListPhone.conversation(7, 'kevin', 'You: later', name: 'Kevin', minutes: 1)])..install();
      phone.messages[7] = [
        {'id': 2, 'kind': 'net', 'address': 'kevin', 'body': 'later', 'date': ago(1).millisecondsSinceEpoch, 'outgoing': true, 'state': 'delivered'},
        {'id': 1, 'kind': 'net', 'address': 'kevin', 'body': 'hi on uplink', 'date': ago(45).millisecondsSinceEpoch, 'outgoing': false},
      ];
      final sentWords = <(String, String)>[];
      MergedChats.sendWords = (a, w) async => sentWords.add((a, w));
      addTearDown(() => MergedChats.sendWords = (a, w) async {});
      final p = ChatLinks.instance.link('text:kevin', 'telegram:t-kev');
      final merged = MergedChats.instance;
      expect(merged.chats, isEmpty, reason: 'the conversation is not known until the list tells of it');
      final convs = [ListPhone.conversation(7, 'kevin', 'You: later', name: 'Kevin', minutes: 1)];
      merged.noteTexts([for (final c in convs) _conversation(c)]);
      expect(merged.chats.single.title, 'Kevin', reason: 'named as the first linked');
      expect(merged.chats.single.snippet, 'later');
      expect(merged.foldsText(_conversation(convs.first)), isTrue);
      await merged.load(p);
      final list = merged.messagesOf(p);
      expect([for (final m in list) (m.text, m.via)], [('hi on uplink', 'uplink'), ('on telegram now', 'telegram'), ('see you there', 'telegram'), ('later', 'uplink')]);
      expect(merged.target(p), 'text:kevin');
      await merged.send(p, 'sup');
      expect(sentWords, [('kevin', 'sup')]);
    });

    // A ticket: "Can't switch to 'message on uplink' ... I have to click something else then click uplink again for it
    // to work." Uplink had been chosen once; a newer message elsewhere took the next one there; choosing Uplink again
    // was the same choice as kept, so it was let go and the newer message still won.
    test('a chat chosen again after a newer message elsewhere is chosen at once, Uplink too', () async {
      ListPhone(const []).install();
      final sentWords = <(String, String)>[];
      MergedChats.sendWords = (a, w) async => sentWords.add((a, w));
      addTearDown(() => MergedChats.sendWords = (a, w) async {});
      final p = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      ChatLinks.instance.link('text:kevin', 'telegram:t-kev');
      final merged = MergedChats.instance;
      merged.noteTexts([_conversation(ListPhone.conversation(7, 'kevin', 'hi on uplink', name: 'Kevin', minutes: 45))]);
      expect(merged.target(p), 'discord:d-kev', reason: 'Discord had the newest message');

      merged.choose(p, 'text:kevin');
      expect(merged.target(p), 'text:kevin');

      await Future<void>.delayed(const Duration(milliseconds: 2));
      discord.hear('d-kev', 'over here now');
      expect(merged.target(p), 'discord:d-kev');

      // Uplink, chosen straight away again: no other first.
      await Future<void>.delayed(const Duration(milliseconds: 2));
      merged.choose(p, 'text:kevin');
      expect(merged.target(p), 'text:kevin');
      await merged.send(p, 'on uplink');
      expect(sentWords, [('kevin', 'on uplink')]);
      expect(discord.sent, isEmpty);
    });
  });

  test('linked Uplink reactions stay with the original message, including a quoted reply', () async {
    final phone = ListPhone(const [])..install();
    Map<String, Object> line(int id, String body, {bool mine = false}) => {
      'id': id, 'kind': 'net', 'address': 'kevin', 'body': body, 'date': ago(47 - id * 4).millisecondsSinceEpoch,
      'outgoing': mine, 'state': mine ? 'sent' : 'received',
    };
    const reply = '> Who neon? 😂\nyes, my friend neon';
    phone.messages[7] = [
      line(6, 'Liked “see you there”'), // Only Telegram has that message.
      line(5, 'Laughed at “$reply”', mine: true),
      line(4, reply),
      line(3, 'Laughed at “on telegram now”', mine: true),
      line(2, 'Liked “on telegram now”'),
      line(1, 'on telegram now'), // A newer Telegram message repeats these words.
    ];
    final person = ChatLinks.instance.link('text:kevin', 'telegram:t-kev');
    final merged = MergedChats.instance;
    merged.noteTexts([_conversation(ListPhone.conversation(7, 'kevin', 'later', name: 'Kevin'))]);
    await merged.load(person);
    final rows = merged.shownMessages(person);
    final native = rows.where((m) => m.via == 'uplink').toList();
    expect(native.map((m) => m.text), ['on telegram now', reply, 'Liked “see you there”']);
    expect(native.first.reactions.map((r) => (r.emoji, r.mine)), [('👍', false), ('😂', true)]);
    expect(native[1].reactions.single.emoji, '😂');
    expect(rows.where((m) => m.via == 'telegram').expand((m) => m.reactions), isEmpty);
    expect(merged.originalText('text:kevin', 'net5')?.body, 'Laughed at “$reply”');
    expect(merged.shownMessages(person), same(rows));
    app.setFlag('fold_reactions', false);
    expect(merged.shownMessages(person).where((m) => m.via == 'uplink'), hasLength(6));
    app.setFlag('fold_reactions', true);
    expect(merged.shownMessages(person).where((m) => m.via == 'uplink'), hasLength(3));
  });

  group('files', () {
    setUp(() {
      MergedChats.isFriend = (address) => address == '@kevin';
    });

    test('with Uplink chosen, files go to the friend as a card, then the words; to a number, as a picture message', () async {
      ListPhone(const []).install();
      final friendFiles = <(String, List<String>)>[];
      final words = <(String, String)>[];
      final texted = <(String, String, List<String>)>[];
      MergedChats.sendFriendFiles = (a, paths) async => friendFiles.add((a, paths));
      MergedChats.sendWords = (a, w) async => words.add((a, w));
      MergedChats.sendTextFiles = (a, caption, paths) async => texted.add((a, caption, paths));
      final merged = MergedChats.instance;
      final p = ChatLinks.instance.link('text:@kevin', 'telegram:t-kev');
      merged.noteTexts([_conversation(ListPhone.conversation(7, '@kevin', 'later', name: 'Kevin', minutes: 1))]);
      merged.watching = p;
      expect(merged.target(p), 'text:@kevin');
      expect(merged.canSendFiles, isTrue, reason: 'the + is offered with Uplink chosen');
      await merged.sendFiles(p, ['/tmp/a.jpg'], caption: 'look');
      expect(friendFiles.single.$1, '@kevin');
      expect(friendFiles.single.$2, ['/tmp/a.jpg']);
      expect(words, [('@kevin', 'look')]);

      final q = ChatLinks.instance.link('text:+15550001', 'discord:d-kev');
      merged.noteTexts([_conversation(ListPhone.conversation(8, '+15550001', 'hey', name: 'Kev', minutes: 0))]);
      merged.choose(q, 'text:+15550001');
      await merged.sendFiles(q, ['/tmp/b.png'], caption: 'pic');
      expect(texted.single.$1, '+15550001');
      expect(texted.single.$2, 'pic');
      expect(texted.single.$3, ['/tmp/b.png']);
      merged.watching = null;
    });

    test('a text\'s picture is drawn as a picture, read from the phone when wanted; a friend\'s card of files as its files', () async {
      final phone = ListPhone(const [])..install();
      final cardWords = '📎 tickets.pdf (240 KB)\nGhost file: {"s":"${'a' * 64}","a":[{"id":"${'b' * 32}","k":"${base64.encode(List.filled(32, 1))}","p":"${base64.encode(List.filled(8, 2))}","n":"tickets.pdf","z":245760,"c":262144,"m":"application/pdf"}]}';
      phone.messages[7] = [
        {'id': 3, 'kind': 'net', 'address': '@kevin', 'body': cardWords, 'date': ago(2).millisecondsSinceEpoch, 'outgoing': false},
        {'id': 2, 'kind': 'mms', 'address': '@kevin', 'body': '', 'date': ago(5).millisecondsSinceEpoch, 'outgoing': false, 'parts': [{'id': 987650055, 'type': 'image/jpeg', 'name': 'beach.jpg'}]},
      ];
      // Brought fresh from the phone, whatever an earlier run left.
      final kept = Directory('${Directory.systemTemp.path}/ghost-text-files/987650055');
      if (kept.existsSync()) kept.deleteSync(recursive: true);
      final read = <int>[];
      MergedChats.readPart = (id) async {
        read.add(id);
        return Uint8List.fromList([1, 2, 3]);
      };
      final merged = MergedChats.instance;
      final p = ChatLinks.instance.link('text:@kevin', 'telegram:t-kev');
      merged.noteTexts([_conversation(ListPhone.conversation(7, '@kevin', 'later', name: 'Kevin', minutes: 1))]);
      await merged.load(p);
      final texts = merged.messagesOf(p).where((m) => m.via == 'uplink').toList();
      final picture = texts.firstWhere((m) => m.media.isNotEmpty && m.media.first.kind == 'photo');
      expect(picture.media.single.name, 'beach.jpg');
      expect(picture.media.single.path, isNull);
      final files = texts.firstWhere((m) => m.media.isNotEmpty && m.media.first.kind == 'file');
      expect(files.text, isEmpty, reason: 'the card\'s words are not shown: its files are');
      expect(files.media.single.name, 'tickets.pdf');

      merged.wantFile(picture.media.single.fileId);
      // Until it is written, however long the machine's disk takes: 50 ms was too short on a busy Linux runner in CI
      // (2026-12-11).
      String? path() => merged.messagesOf(p).firstWhere((m) => m.id == picture.id).media.single.path;
      for (var i = 0; i < 800 && path() == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(path(), isNotNull, reason: 'drawn once it is on this device');
      expect(read, [987650055]);
    });
  });

  group('destination-bound drafts', () {
    const first = 'telegram:t-kev', second = 'discord:d-kev';
    final pill = find.byKey(const ValueKey('send-on'));
    final field = find.byType(EditableText);
    final send = find.byKey(const ValueKey('composer-send'));
    late String person;
    late MergedChats merged;

    setUp(() {
      person = ChatLinks.instance.link(first, second);
      merged = MergedChats.instance;
    });

    Future<void> open(WidgetTester t, {bool wide = false}) async {
      ListPhone([]).install();
      if (wide) {
        app.set('look', 'orbit');
        app.set('theme', 'dark');
        t.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: merged, chatId: person), app,
          size: wide ? const Size(1120, 920) : const Size(412, 892), theme: wide ? 'dark' : 'light',
          direction: wide ? TextDirection.rtl : TextDirection.ltr);
      await settle(t);
    }

    Future<void> press(WidgetTester t, Finder finder) async {
      await t.tap(finder);
      await settle(t);
    }

    String words(WidgetTester t) => t.widget<EditableText>(field).controller.text;

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    }

    test('a private row counts for unread but cannot expose a prior question, and a lasting file alone does not allow its caption', () {
      final signal = _SignalRows([
        InboxMessage(id: '1', text: 'Old question?', date: ago(20), mine: false, stays: true),
        InboxMessage(id: '2', text: 'Unconfirmed caption?', date: ago(10), mine: false, durableMedia: true,
            media: const [InboxMedia(kind: 'file', fileId: 1, name: 'stage.pdf')]),
        InboxMessage(id: '3', text: 'View once?', date: ago(5), mine: false,
            media: const [InboxMedia(kind: 'photo', fileId: 2, name: 'temporary.jpg')]),
      ])..listStore = app;
      Inbox.instance = Inbox.of([telegram, discord, signal]);
      ChatLinks.instance.link(first, 'signal:s-kev');
      final reading = merged.reading(person);
      final rows = merged.sharedRows(person, reading.accounts).where((m) => m.via == 'signal').toList();
      expect(rows, hasLength(2));
      expect(rows.where(reading.includes), isEmpty);
      expect(merged.sharedWords(rows.first), 'Old question?');
      expect(rows.last.media.single.name, 'stage.pdf');
      expect(merged.sharedWords(rows.last), isEmpty);
      expect(merged.canQuote(person, rows.last), isFalse);
      final temporary = merged.messagesOf(person).singleWhere((m) => m.text == 'View once?');
      expect(reading.includes(temporary), isTrue);
      expect(merged.canQuote(person, temporary), isFalse);
    });

    test('a file handle and the shared view do not follow a replacement account', () async {
      telegram._messages['t-kev'] = [
        InboxMessage(id: '1', text: 'Plan', date: ago(40), mine: false,
            media: const [InboxMedia(kind: 'file', fileId: 5, name: 'stage.pdf')]),
      ];
      final account = merged.destination(person, address: first)!;
      final old = merged.sharedRows(person, {account}).single.media.single.fileId;
      expect(await merged.fileOf(old), '@matt/5');
      telegram.identity = 'work';
      expect(await merged.fileOf(old), isNull);
      expect(merged.sharedRows(person, {account}), isEmpty);
      expect(telegram.opened, [5]);
      final current = merged.destination(person, address: first)!;
      final fresh = merged.sharedRows(person, {current}).single.media.single.fileId;
      expect(fresh, isNot(old));
      expect(await merged.fileOf(fresh), 'work/5');
    });

    test('a removed source cannot be quoted from a stale menu', () {
      final message = merged.messagesOf(person).first;
      final source = merged.destination(person, source: message)!;
      telegram._messages['t-kev'] = [];
      telegram.notifyChat('t-kev');
      expect(() => merged.check(source, source: message), throwsStateError);
      expect(telegram.replied, isEmpty);
    });

    test('a scheduled message keeps the exact chat and account until it goes', () async {
      final to = merged.destination(person)!;
      final target = merged.scheduledChat(to);
      telegram.hear('t-kev', 'a newer message');
      expect(merged.target(person), first);
      await merged.send(target, 'for Discord');
      expect(discord.sent, [('d-kev', 'for Discord')]);
      discord.identity = 'another account';
      await expectLater(merged.send(target, 'private'), throwsStateError);
      discord.identity = '@matt';
      ChatLinks.instance.unlink(second);
      await expectLater(merged.send(target, 'private'), throwsStateError);
      expect(discord.sent, hasLength(1));
      expect(telegram.sent, isEmpty);
    });

    testWidgets('an arrival changes the next suggestion but never a draft in progress', (t) async {
      await open(t);
      await t.enterText(field, 'for Discord');
      telegram.hear('t-kev', 'newer');
      await settle(t);
      expect(merged.target(person), first);
      expect(find.descendant(of: pill, matching: find.text('Discord')), findsOneWidget);
      await press(t, send);
      expect(discord.sent, [('d-kev', 'for Discord')]);
      expect(telegram.sent, isEmpty);
    });

    testWidgets('a reaction image cannot land in the draft of a different app or outlive its source', (t) async {
      app = chatWithImagePlugin();
      final directory = pictureDirectory();
      telegram.uploadsAllowed = discord.uploadsAllowed = true;
      await open(t);
      await t.enterText(field, 'for Discord');
      Future<void> reaction(String text) async {
        await t.longPress(find.text(text).first);
        await settle(t);
        final more = find.bySemanticsLabel('More reactions').first;
        await t.ensureVisible(more);
        await settle(t);
        await press(t, more);
        await press(t, find.text('Create a reaction image'));
      }
      await reaction('on telegram now');
      expect(find.byType(McpImagePanel), findsNothing);
      expect(find.text('Choose where to send this draft.'), findsOneWidget);
      expect(words(t), 'for Discord');
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await reaction('that game though');
      discord._messages['d-kev'] = [discord._messages['d-kev']!.last];
      discord.notifyChat('d-kev');
      await finishImage(t, McpImageKind.reaction);
      expect(find.text('The destination or draft changed. Try again.'), findsOneWidget);
      expect(directory.listSync(), isEmpty);
      expect(words(t), 'for Discord');
      expect(telegram.uploads, isEmpty);
      expect(discord.uploads, isEmpty);
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await reaction('gg');
      await finishImage(t, McpImageKind.reaction);
      final file = directory.listSync().single;
      expect(find.byKey(ValueKey(file.path)), findsOneWidget);
      expect(discord.uploads, isEmpty);
      telegram.hear('t-kev', 'newer again');
      await settle(t);
      await press(t, send);
      expect(discord.uploads.single.$1, 'd-kev');
      expect(discord.uploads.single.$2, [file.path]);
      expect(discord.uploads.single.$3, 'for Discord');
      expect(telegram.uploads, isEmpty);
      await close(t);
    });

    testWidgets('a voice recording is uploaded once to its starting destination after another app becomes newer', (t) async {
      discord.uploadsAllowed = true;
      await open(t);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async => switch (call.method) {
          'voiceStart' => {'ok': true, 'seconds': 15},
          'voiceLevel' => .1,
          'voiceFinish' => {'path': 'clip.m4a'},
          _ => null,
        },
      );
      await press(t, find.byKey(const ValueKey('composer-mic')));
      telegram.hear('t-kev', 'new while recording');
      await settle(t);
      await press(t, find.byWidgetPredicate((w) => w is IconTap && w.label == 'Send voice message'));
      expect(discord.uploads.single.$1, 'd-kev');
      expect(discord.voiceClips, ['clip.m4a']);
      expect(telegram.uploads, isEmpty);
      await close(t);
    });

    testWidgets('the Vault preview and successful handoff both use the shown linked destination', (t) async {
      app = chatWithVault();
      await open(t);
      await press(t, find.byKey(const ValueKey('composer-vault')));
      final chat = t.widget<VaultScreen>(find.byType(VaultScreen)).chat!;
      expect(chat.destination, contains('Discord · @matt'));
      await chat.send('Shared card');
      expect(discord.sent, [('d-kev', 'Shared card')]);
      expect(telegram.sent, isEmpty);
      await close(t);
    });

    testWidgets('a refused and a failed reconnect both keep the original draft for a deliberate retry', (t) async {
      await open(t);
      await t.enterText(field, 'continue later');
      discord.online = false;
      discord.notifyChat('d-kev');
      await settle(t);
      for (final error in [false, true]) {
        discord.tryReconnect = () async {
          if (error) throw StateError('No network');
          return false;
        };
        await press(t, find.text('Retry on Discord'));
        expect(find.text('Still offline. Your draft stays here.'), findsOneWidget);
        expect(words(t), 'continue later');
        await t.pump(const Duration(seconds: 6));
        await settle(t);
      }
      expect(discord.reconnects, 2);
      expect(discord.sent, isEmpty);
      expect(telegram.sent, isEmpty);
      await close(t);
    });

    testWidgets('a draft started without service cannot overwrite a parked reply on reconnection', (t) async {
      await open(t);
      final box = t.state<InboxComposerState>(find.byType(InboxComposer));
      final question = merged.messagesOf(person).firstWhere((m) => m.via == 'discord');
      box.reply(question);
      await settle(t);
      await t.enterText(field, 'saved reply');
      await press(t, pill);
      await press(t, find.text('Telegram').last);
      await t.enterText(field, 'typing');
      await t.enterText(field, '');
      telegram.online = discord.online = false;
      discord.notifyChat('d-kev');
      await settle(t);
      expect(find.text('Choose an app'), findsOneWidget);
      await t.enterText(field, 'not addressed yet');
      discord.online = true;
      discord.notifyChat('d-kev');
      await settle(t);
      box.reply(question);
      await settle(t);
      expect(find.text('Choose where to send this draft.'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await press(t, pill);
      expect(find.text('Choose where to send this draft.'), findsOneWidget);
      await press(t, find.text('Discord').last);
      expect(find.textContaining('already a draft there'), findsOneWidget);
      expect(words(t), 'not addressed yet');
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await t.enterText(field, '');
      await settle(t);
      await press(t, pill);
      await press(t, find.text('Discord').last);
      expect(words(t), 'saved reply');
      expect(find.byType(InboxReplyBar), findsOneWidget);
      expect(discord.sent, isEmpty);
      expect(discord.replied, isEmpty);
      await close(t);
    });

    testWidgets('an open destination menu is stale after account replacement', (t) async {
      await open(t);
      await t.enterText(field, 'still for Discord');
      await press(t, pill);
      telegram.identity = 'changed';
      await press(t, find.text('Telegram').last);
      expect(find.text('The destination changed. Please try again.'), findsOneWidget);
      expect(words(t), 'still for Discord');
      expect(find.descendant(of: pill, matching: find.text('Discord')), findsOneWidget);
      expect(telegram.sent, isEmpty);
      await close(t);
    });

    testWidgets('a composer reused in a new conversation releases both the reply and the draft parked elsewhere', (t) async {
      ListPhone([]).install();
      final sheet = await loadSheet(t);
      Future<void> show(InboxNetwork network, String id) => pumpScreen(t, sheet, Align(
        alignment: Alignment.bottomCenter, child: InboxComposer(network: network, chatId: id, title: 'Kevin'),
      ), app);
      await show(merged, person);
      final box = t.state<InboxComposerState>(find.byType(InboxComposer));
      await t.enterText(field, 'draft for Discord');
      box.reply(merged.messagesOf(person).first);
      await settle(t);
      await t.enterText(field, 'reply for Telegram');
      expect(find.byType(InboxReplyBar), findsOneWidget);
      await show(telegram, 't-jo');
      expect(t.state<InboxComposerState>(find.byType(InboxComposer)), same(box));
      expect(words(t), isEmpty);
      expect(find.byType(InboxReplyBar), findsNothing);
      await show(merged, person);
      await press(t, pill);
      await press(t, find.text('Discord').last);
      expect(words(t), isEmpty);
      expect(discord.sent, isEmpty);
      expect(telegram.sent, isEmpty);
      await close(t);
    });

    testWidgets('a disconnected writer keeps the file and text through reconnect without an automatic send', (t) async {
      discord.uploadsAllowed = true;
      await open(t);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async => call.method == 'cacheCopy' ? 'plan.pdf' : null,
      );
      t.widget<PasteImages>(find.byType(PasteImages)).onImage('content:plan');
      await settle(t);
      await t.enterText(field, 'floor plan');
      discord.online = false;
      discord.notifyChat('d-kev');
      await settle(t);
      await press(t, send);
      expect(find.text('Offline. Your draft stays here.'), findsOneWidget);
      expect(find.text('plan.pdf'), findsOneWidget);
      expect(words(t), 'floor plan');
      expect(telegram.sent, isEmpty);
      await press(t, find.text('Retry on Discord'));
      expect(discord.reconnects, 1);
      expect(discord.uploads, isEmpty);
      expect(find.text('Offline. Your draft stays here.'), findsNothing);
      expect(send.hitTestable(), findsOneWidget);
      await press(t, send);
      expect(discord.uploads.single.$1, 'd-kev');
      expect(discord.uploads.single.$2, ['plan.pdf']);
      expect(discord.uploads.single.$3, 'floor plan');
      expect(telegram.uploads, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('switching apps parks a reply separately from text and queued files', (t) async {
      discord.uploadsAllowed = true;
      await open(t, wide: true);
      expect(t.getCenter(pill).dx, lessThan(t.getCenter(find.text('Send on')).dx));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('ghost_messaging/sms'),
        (call) async => call.method == 'cacheCopy' ? 'private.pdf' : null,
      );
      await t.enterText(field, 'Discord caption');
      t.widget<PasteImages>(find.byType(PasteImages)).onImage('content:plan');
      await settle(t);
      final state = t.state<InboxComposerState>(find.byType(InboxComposer));
      state.reply(merged.messagesOf(person).first);
      await settle(t);
      expect(words(t), isEmpty);
      expect(find.text('private.pdf'), findsNothing);
      await t.enterText(field, 'Telegram reply');
      await press(t, pill);
      expect(find.textContaining('Nothing is copied.'), findsOneWidget);
      await press(t, find.text('Discord').last);
      expect(words(t), 'Discord caption');
      expect(find.text('private.pdf'), findsOneWidget);
      expect(find.byType(InboxReplyBar), findsNothing);
      await press(t, send);
      expect(discord.uploads.single.$2, ['private.pdf']);
      expect(discord.uploads.single.$3, 'Discord caption');
      await press(t, pill);
      await press(t, find.text('Telegram').last);
      expect(find.byType(InboxReplyBar), findsOneWidget);
      expect(words(t), 'Telegram reply');
      discord.hear('d-kev', 'new arrival');
      await settle(t);
      await press(t, send);
      expect(telegram.replied, [('t-kev', '1', 'Telegram reply')]);
      expect(discord.replied, isEmpty);
    });

    for (final edit in [false, true]) {
      testWidgets('a changed account cannot receive a ${edit ? 'message edit' : 'reply'} even with matching IDs', (t) async {
        telegram.editsAllowed = true;
        telegram._messages['t-kev'] = [InboxMessage(id: '1', text: 'original', date: ago(30), mine: edit)];
        await open(t);
        final state = t.state<InboxComposerState>(find.byType(InboxComposer));
        final source = merged.messagesOf(person).firstWhere((m) => m.via == 'telegram');
        if (edit) {
          state.edit(source);
        } else {
          state.reply(source);
        }
        await settle(t);
        await t.enterText(field, 'private');
        telegram.identity = 'different';
        telegram.notifyChat('t-kev');
        await settle(t);
        expect(merged.destination(person, source: source), isNull);
        await press(t, send);
        expect(find.text('Account changed. Your draft stays with the original account.'), findsOneWidget);
        expect(words(t), 'private');
        expect(telegram.edited, isEmpty);
        expect(telegram.replied, isEmpty);
        expect(discord.sent, isEmpty);
        telegram.identity = '@matt';
        telegram.notifyChat('t-kev');
        await settle(t);
        expect(find.text('Account changed. Your draft stays with the original account.'), findsNothing);
        expect(send.hitTestable(), findsOneWidget);
        await press(t, send);
        expect(edit ? telegram.edited : telegram.replied, [('t-kev', '1', 'private')]);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
      });
    }

    testWidgets('a service without native replies previews the exact plain-text quote and lets it be edited', (t) async {
      telegram.nativeReplies = false;
      await open(t);
      await t.longPress(find.text('on telegram now'));
      await settle(t);
      await press(t, find.text('Reply'));
      expect(find.text('> on telegram now'), findsOneWidget);
      await t.enterText(field, 'Yes');
      await press(t, find.text('Edit plain-text quote'));
      expect(words(t), '> on telegram now\nYes');
      await t.enterText(field, '> telegram now\nYes');
      await press(t, send);
      expect(telegram.sent, [('t-kev', '> telegram now\nYes')]);
      expect(telegram.replied, isEmpty);
      expect(discord.sent, isEmpty);
    });

    testWidgets('reading one source neither retargets a draft nor acknowledges arrivals elsewhere', (t) async {
      await open(t);
      await t.enterText(field, 'Discord draft');
      await press(t, find.byKey(const ValueKey('linked-source')));
      await press(t, find.text('Telegram').last);
      expect(find.text('on telegram now'), findsOneWidget);
      expect(find.text('that game though'), findsNothing);
      expect(telegram.watched, 't-kev');
      expect(discord.watched, isNull);
      final receipts = discord.read.length;
      discord.hear('d-kev', 'new and hidden');
      await settle(t);
      expect(find.text('new and hidden'), findsNothing);
      expect(discord.read, hasLength(receipts));
      telegram.identity = 'another';
      telegram.hear('t-kev', 'replacement account');
      await settle(t);
      expect(find.text('replacement account'), findsNothing);
      expect(telegram.watched, isNull);
      expect(words(t), 'Discord draft');
      expect(find.descendant(of: pill, matching: find.text('Discord')), findsOneWidget);
      telegram.identity = '@matt';
      await press(t, find.byKey(const ValueKey('clear-linked-source')));
      expect(discord.watched, 'd-kev');
      expect(discord.read.length, greaterThan(receipts));
      expect(find.text('new and hidden'), findsOneWidget);
      await press(t, send);
      expect(discord.sent, [('d-kev', 'Discord draft')]);
      expect(telegram.sent, isEmpty);
    });

    testWidgets('a desktop drag quotes the exact highlighted word directly from the secondary menu', (t) async {
      RightClick.watch();
      ChatSelection.selectable = true;
      addTearDown(() => ChatSelection.selectable = null);
      ListPhone([]).install();
      await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: merged, chatId: person), app,
          platform: 'desktop', size: const Size(1000, 800));
      final line = t.renderObject<RenderParagraph>(
          find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == 'on telegram now'));
      final rect = line.getBoxesForSelection(const TextSelection(baseOffset: 3, extentOffset: 11)).first.toRect();
      final drag = await t.startGesture(line.localToGlobal(rect.centerLeft + const Offset(1, 0)), kind: PointerDeviceKind.mouse);
      await t.pump();
      await drag.moveTo(line.localToGlobal(rect.centerRight - const Offset(1, 0)));
      await t.pump();
      await drag.up();
      await t.pump();
      await t.tapAt(line.localToGlobal(rect.center), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await settle(t);
      expect(find.byKey(const ValueKey('choice-Copy selection')), findsOneWidget);
      await press(t, find.byKey(const ValueKey('choice-Reply to selection')));
      expect(find.byType(LinkedExcerptPage), findsNothing);
      expect(find.text('> telegram'), findsOneWidget);
      expect(find.descendant(of: pill, matching: find.text('Telegram')), findsOneWidget);
      await close(t);
    });

    testWidgets('a stale reply action cannot adopt the replacement account', (t) async {
      await open(t);
      await t.longPress(find.text('on telegram now'));
      await settle(t);
      telegram.identity = 'another';
      await press(t, find.text('Reply'));
      expect(find.text('The original conversation changed. Select the message again.'), findsOneWidget);
      expect(find.byType(InboxReplyBar), findsNothing);
      await close(t);
    });

    testWidgets('a proposed answer from a deep link follows the specified message rather than the newest account', (t) async {
      ListPhone([]).install();
      final target = merged.messagesOf(person).firstWhere((m) => m.via == 'telegram');
      await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: merged, chatId: person,
          showMessage: target.id, response: 'Suggested reply'), app);
      await settle(t);
      expect(words(t), 'Suggested reply');
      expect(find.byType(InboxReplyBar), findsOneWidget);
      expect(find.descendant(of: pill, matching: find.text('Telegram')), findsOneWidget);
      await press(t, send);
      expect(telegram.replied, [('t-kev', '1', 'Suggested reply')]);
      expect(discord.replied, isEmpty);
      await close(t);
    });

    Future<void> selectExcerpt(WidgetTester t) async {
      await t.longPress(find.text('on telegram now'));
      await settle(t);
      await press(t, find.text('Reply to selection'));
      expect(find.byType(LinkedExcerptPage), findsOneWidget);
      final editor = t.widget<EditableText>(field);
      expect(editor.readOnly, isTrue);
      editor.controller.selection = const TextSelection(baseOffset: 3, extentOffset: 11);
      await settle(t);
    }

    testWidgets('editing the selected excerpt keeps the native reply anchored to its original message', (t) async {
      await open(t);
      await selectExcerpt(t);
      await press(t, find.byKey(const ValueKey('linked-quote-selection')));
      await t.enterText(field, 'Yes');
      await press(t, find.text('Edit plain-text quote'));
      expect(words(t), '> telegram\nYes');
      expect(find.byType(InboxReplyBar), findsOneWidget);
      await t.enterText(field, '> gram\nYes');
      await press(t, send);
      expect(telegram.replied, [('t-kev', '1', '> gram\nYes')]);
      expect(telegram.sent, isEmpty);
      expect(discord.sent, isEmpty);
      await close(t);
    });

    for (final after in [false, true]) {
      testWidgets('removing a selected message ${after ? 'after' : 'before'} accepting it blocks the quote', (t) async {
        await open(t);
        await selectExcerpt(t);
        if (after) {
          await press(t, find.byKey(const ValueKey('linked-quote-selection')));
          await t.enterText(field, 'not sent');
        }
        telegram._messages['t-kev'] = [];
        if (after) {
          telegram.notifyChat('t-kev');
          await settle(t);
          await press(t, send);
          expect(words(t), 'not sent');
        } else {
          await press(t, find.byKey(const ValueKey('linked-quote-selection')));
          expect(find.byType(InboxReplyBar), findsNothing);
        }
        expect(find.text('This message is unavailable.'), findsOneWidget);
        expect(telegram.replied, isEmpty);
        expect(discord.sent, isEmpty);
        await close(t);
      });
    }

    for (final native in [true, false]) {
      testWidgets('only the selected words go to the original app (native replies: $native)', (t) async {
        telegram.nativeReplies = native;
        await open(t);
        await selectExcerpt(t);
        await press(t, find.byKey(const ValueKey('linked-quote-selection')));
        expect(find.text('> telegram'), findsOneWidget);
        await t.enterText(field, 'Yes');
        discord.hear('d-kev', 'Newer');
        await settle(t);
        await press(t, send);
        if (native) {
          expect(telegram.replied, [('t-kev', '1', '> telegram\nYes')]);
          expect(telegram.sent, isEmpty);
        } else {
          expect(telegram.sent, [('t-kev', '> telegram\nYes')]);
          expect(telegram.replied, isEmpty);
        }
        expect(discord.replied, isEmpty);
        expect(discord.sent, isEmpty);
      });
    }

    testWidgets('the selection sheet drops its text when the original message disappears', (t) async {
      await open(t);
      await t.longPress(find.text('on telegram now'));
      await settle(t);
      await press(t, find.text('Reply to selection'));
      expect(words(t), 'on telegram now');
      telegram._messages['t-kev'] = [];
      telegram.notifyChat('t-kev');
      await settle(t);
      expect(find.text('This message is unavailable.'), findsOneWidget);
      expect(field, findsNothing);
      expect(find.byKey(const ValueKey('linked-quote-selection')), findsNothing);
    });

    testWidgets('catch-up keeps the opening unread window per app and can dismiss, undo and jump privately', (t) async {
      telegram._messages['t-kev'] = [
        InboxMessage(id: 'old', text: 'Stale question?', date: ago(40), mine: false),
        InboxMessage(id: '1', text: 'Meet at 8?', date: ago(30), mine: false),
      ];
      discord._messages['d-kev'] = [
        InboxMessage(id: '1', text: 'Agreed on Friday.', date: ago(20), mine: false),
        InboxMessage(id: '2', text: '', date: ago(10), mine: false,
            media: const [InboxMedia(kind: 'file', fileId: 5, name: 'stage.pdf')]),
      ];
      await open(t, wide: true);
      final question = merged.messagesOf(person).firstWhere((m) => m.text == 'Meet at 8?');
      expect(telegram.read, contains('t-kev'));
      expect(discord.read, contains('d-kev'));
      telegram._chats[0] = telegram._chats.first.copyWith(unread: 0);
      discord._chats[0] = discord._chats.first.copyWith(unread: 0);
      discord.hear('d-kev', 'New question?');
      await t.enterText(field, 'kept draft');
      await press(t, find.byKey(const ValueKey('merged-menu')));
      await press(t, find.text('Since you last read'));
      expect(find.text('Stale question?'), findsNothing);
      expect(find.text('New question?'), findsNothing);
      expect(find.text('Question'), findsOneWidget);
      expect(find.text('Decision'), findsOneWidget);
      expect(find.text('stage.pdf'), findsOneWidget);
      await press(t, find.byKey(const ValueKey('linked-shared-filter')));
      await press(t, find.text('Telegram').last);
      expect(find.text('Meet at 8?'), findsOneWidget);
      expect(find.text('Agreed on Friday.'), findsNothing);
      expect(find.text('stage.pdf'), findsNothing);
      await press(t, find.byKey(ValueKey('dismiss-${question.id}')));
      expect(find.text('No unread questions, decisions or files here'), findsOneWidget);
      await press(t, find.text('Undo'));
      await press(t, find.byKey(ValueKey('highlight-${question.id}')));
      expect(find.byType(LinkedSharedPage), findsNothing);
      expect(words(t), 'kept draft');
      expect(telegram.sent, isEmpty);
      expect(discord.sent, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('an unavailable shared history can be retried and searched without opening any attachments', (t) async {
      final pending = Completer<void>();
      var attempts = 0;
      telegram.loadHistory = () async {
        if (++attempts == 1) throw StateError('Disconnected');
        await pending.future;
        telegram._messages['t-kev'] = [
          InboxMessage(id: 'today', text: '', date: DateTime.now(), mine: true, media: const [
            InboxMedia(kind: 'photo', fileId: 1),
            InboxMedia(kind: 'video', fileId: 2),
            InboxMedia(kind: 'audio', fileId: 3),
            InboxMedia(kind: 'file', fileId: 4),
          ]),
          InboxMessage(id: 'earlier', text: 'https://example.org/earlier', date: ago(60 * 48), mine: false),
        ];
        telegram.notifyChat('t-kev');
      };
      ListPhone([]).install();
      await pumpScreen(t, await loadSheet(t), LinkedSharedPage(person: person), app, size: const Size(900, 850));
      await settle(t);
      expect(find.text('No shared files or links here'), findsOneWidget);
      await press(t, find.text('Couldn’t load some chats. Retry'));
      expect(attempts, 2);
      expect(find.text('No shared files or links here'), findsNothing);
      pending.complete();
      await settle(t);
      for (final label in ['Photo', 'Video', 'Audio', 'File', 'https://example.org/earlier']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.textContaining(' · You · '), findsNWidgets(4));
      await press(t, find.byKey(const ValueKey('linked-shared-date')));
      await press(t, find.text('Today').last);
      expect(find.text('https://example.org/earlier'), findsNothing);
      expect(find.text('Photo'), findsOneWidget);
      await t.enterText(field, 'missing');
      await settle(t);
      expect(find.text('No matches'), findsOneWidget);
      expect(telegram.opened, isEmpty);
      await close(t);
    });

    testWidgets('catch-up from the list captures unread items without marking any conversation read', (t) async {
      ListPhone([]).install();
      telegram.hear('t-kev', 'Shall we meet now?');
      await pumpScreen(t, await loadSheet(t), const Text('Inbox'), app);
      showMergedMenu(t.element(find.text('Inbox')), person);
      await settle(t);
      await press(t, find.text('Since you last read'));
      expect(find.text('Shall we meet now?'), findsOneWidget);
      expect(telegram.read, isEmpty);
      expect(discord.read, isEmpty);
      await close(t);
    });

    testWidgets('linked phone replies render a large emoji and a single attached reaction', (t) async {
      final harness = await SpaceHarness.load(t);
      addTearDown(t.view.reset);
      const reply = '> How did it go?\n🎉';
      const reacted = 'Laughed at “$reply”';
      final conversation = ListPhone.conversation(8, 'kevin', reacted, name: 'Kevin');
      ListPhone([conversation])
        ..messages[8] = [
          {'id': 2, 'kind': 'net', 'address': '', 'body': reacted, 'date': ago(1).millisecondsSinceEpoch, 'outgoing': true},
          {'id': 1, 'kind': 'net', 'address': 'kevin', 'body': reply, 'date': ago(2).millisecondsSinceEpoch, 'outgoing': false},
        ]
        ..install();
      ChatLinks.instance.link(first, 'text:kevin');
      merged.noteTexts([_conversation(conversation)]);
      merged.choose(person, first);
      await harness.shoot(t, InboxChatScreen(network: merged, chatId: person), 'linked',
          size: const Size(498, 740), dark: true, dir: '../build/emoji');
      expect(find.text(reacted), findsNothing);
      expect(find.text('How did it go?'), findsOneWidget);
      expect(t.widget<Text>(find.text('🎉')).style!.fontSize, greaterThan(40));
      final line = t.widget<FlatLine>(find.ancestor(of: find.text('🎉'), matching: find.byType(FlatLine)));
      expect(line.reactions, [(emoji: '😂', count: 1, mine: true)]);
      expect(line.onReact, isNull, reason: 'the selected Telegram account cannot toggle an Uplink reaction');
      await close(t);
    });

    testWidgets('a shared phone link names its sender and jumps into the linked conversation from the list', (t) async {
      const number = '+15551238888';
      const link = 'https://example.org/invite';
      final conversation = ListPhone.conversation(8, number, link, name: 'Kev Mobile', minutes: 2);
      ListPhone([conversation])
        ..messages[8] = [
          {'id': 42, 'kind': 'sms', 'address': number, 'body': link, 'date': ago(2).millisecondsSinceEpoch, 'outgoing': false},
        ]
        ..install();
      ChatLinks.instance.link(first, 'text:$number');
      merged.noteTexts([_conversation(conversation)]);
      await pumpScreen(t, await loadSheet(t), const Text('Inbox'), app, size: const Size(620, 1000));
      showMergedMenu(t.element(find.text('Inbox')), person);
      await settle(t);
      await press(t, find.text('Shared files and links'));
      expect(find.textContaining('Kev Mobile'), findsOneWidget);
      await press(t, find.text(link));
      final screen = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
      expect(screen.chatId, person);
      expect(screen.showMessage, merged.messagesOf(person).singleWhere((m) => m.text == link).id);
      await close(t);
    });

    testWidgets('an item removed after search cannot open a replacement chat', (t) async {
      const link = 'https://example.org/older';
      discord.hear('d-kev', link);
      ListPhone([]).install();
      await pumpScreen(t, await loadSheet(t), const Text('Inbox'), app);
      showMergedMenu(t.element(find.text('Inbox')), person);
      await settle(t);
      await press(t, find.text('Shared files and links'));
      // The old result is still on screen. Before the next frame the
      // account has been replaced, including a message with the same id.
      discord.identity = 'work';
      await press(t, find.text(link));
      expect(find.text('This message is unavailable.'), findsOneWidget);
      expect(find.byType(InboxChatScreen), findsNothing);
      await close(t);
    });

    testWidgets('a shared item in a different source reveals its context and keeps the current reply', (t) async {
      const link = 'https://example.org/discord';
      discord.hear('d-kev', link);
      await open(t);
      final state = t.state<InboxComposerState>(find.byType(InboxComposer));
      state.reply(merged.messagesOf(person).firstWhere((m) => m.via == 'telegram'));
      await settle(t);
      await t.enterText(field, 'for Telegram');
      await press(t, find.byKey(const ValueKey('linked-source')));
      await press(t, find.text('Telegram').last);
      expect(find.text('that game though'), findsNothing);
      await press(t, find.byKey(const ValueKey('merged-menu')));
      await press(t, find.text('Shared files and links'));
      await press(t, find.text(link));
      expect(find.byKey(const ValueKey('clear-linked-source')), findsNothing);
      expect(find.text('that game though'), findsOneWidget);
      expect(words(t), 'for Telegram');
      await press(t, send);
      expect(telegram.replied, [('t-kev', '1', 'for Telegram')]);
      expect(discord.sent, isEmpty);
      await close(t);
    });

    testWidgets('a shared search combines sender, file type and local calendar dates across apps', (t) async {
      telegram._messages['t-kev'] = [
        InboxMessage(id: '1', text: '', date: DateTime(2026, 1, 2, 23), mine: false, sender: 'Maya',
            media: const [InboxMedia(kind: 'file', fileId: 5, name: 'floor.pdf')]),
        InboxMessage(id: '2', text: '', date: DateTime(2026, 1, 3), mine: false, sender: 'Maya',
            media: const [InboxMedia(kind: 'file', fileId: 6, name: 'next.pdf')]),
      ];
      discord._messages['d-kev'] = [
        InboxMessage(id: '1', text: 'https://example.org/schedule', date: DateTime(2026, 1, 2), mine: false, sender: 'Maya'),
        InboxMessage(id: '2', text: '', date: DateTime(2026, 1, 2), mine: false, sender: 'Jo',
            media: const [InboxMedia(kind: 'file', fileId: 5, name: 'notes.pdf')]),
      ];
      await open(t, wide: true);
      await press(t, find.byKey(const ValueKey('merged-menu')));
      await press(t, find.text('Shared files and links'));
      await press(t, find.byKey(const ValueKey('linked-shared-type')));
      await press(t, find.text('PDF').last);
      expect(find.text('https://example.org/schedule'), findsNothing);
      expect(find.text('notes.pdf'), findsOneWidget);
      await press(t, find.byKey(const ValueKey('linked-shared-sender')));
      await press(t, find.text('Maya').last);
      expect(find.text('notes.pdf'), findsNothing);
      expect(find.text('next.pdf'), findsOneWidget);
      await t.enterText(field, 'before:2026-01-03');
      await settle(t);
      expect(find.text('floor.pdf'), findsOneWidget);
      expect(find.text('next.pdf'), findsNothing);
      await t.enterText(field, 'on:2026-01-03');
      await settle(t);
      expect(find.text('floor.pdf'), findsNothing);
      expect(find.text('next.pdf'), findsOneWidget);
    });

    testWidgets('shared files and links filter by source and jump to a row without changing an active draft', (t) async {
      telegram._messages['t-kev'] = [
        InboxMessage(id: '1', text: 'Plan', date: ago(40), mine: false, sender: 'Kevin',
            media: const [InboxMedia(kind: 'file', fileId: 5, name: 'stage.pdf')]),
      ];
      discord.hear('d-kev', 'Take a look https://example.org/kit');
      await open(t);
      await t.enterText(field, 'kept draft');
      await press(t, find.byKey(const ValueKey('merged-menu')));
      await press(t, find.text('Shared files and links'));
      expect(find.byType(LinkedSharedPage), findsOneWidget);
      expect(find.text('stage.pdf'), findsOneWidget);
      expect(find.text('https://example.org/kit'), findsOneWidget);
      await t.enterText(field, 'STAGE');
      await settle(t);
      expect(find.text('https://example.org/kit'), findsNothing);
      await t.enterText(field, '');
      await press(t, find.byKey(const ValueKey('linked-shared-filter')));
      await press(t, find.text('Telegram').last);
      expect(find.text('https://example.org/kit'), findsNothing);
      await press(t, find.text('stage.pdf'));
      expect(find.byType(LinkedSharedPage), findsNothing);
      expect(words(t), 'kept draft');
      expect(telegram.sent, isEmpty);
      expect(discord.sent, isEmpty);
    });
  });

  group('screens', () {
    testWidgets('one Messages row rises and changes its preview as each linked service speaks', (t) async {
      final signal = _Net('signal', 'Signal', [
        InboxChat(network: 'signal', id: 's-kev', title: 'Kevin S', date: ago(28), snippet: 'original'),
      ], {})..listStore = app;
      Inbox.instance = Inbox.of([telegram, discord, signal]);
      final links = ChatLinks.instance;
      links.link('telegram:t-kev', 'discord:d-kev');
      links.link('telegram:t-kev', 'signal:s-kev');
      links.link('telegram:t-kev', 'text:kevin');
      final phone = ListPhone([ListPhone.conversation(7, 'kevin', 'before', minutes: 40)])..install();
      telegram.hear('t-jo', 'other unread', at: ago(3));
      await pumpScreen(t, await loadSheet(t), const ConversationsScreen(), app);
      double y(String name) => t.getTopLeft(find.text(name)).dy;
      expect(y('Kevin Ortiz'), greaterThan(y('Jo Park')));
      for (final (service, chat) in [(signal, 's-kev'), (discord, 'd-kev'), (telegram, 't-kev')]) {
        final words = 'update via ${service.name}';
        service.hear(chat, words, at: now.add(Duration(seconds: service == signal ? 1 : service == discord ? 2 : 3)));
        await settle(t);
        expect(y('Kevin Ortiz'), lessThan(y('Jo Park')));
        expect(find.text(words), findsOneWidget);
      }
      phone.conversations.single
        ..['date'] = now.add(const Duration(seconds: 4)).millisecondsSinceEpoch
        ..['snippet'] = 'native update'
        ..['unread'] = true;
      Sms.instance.changes.add(7);
      await t.pump(const Duration(milliseconds: 500));
      await settle(t);
      expect(find.text('native update'), findsOneWidget);
      expect(y('Kevin Ortiz'), lessThan(y('Jo Park')));
      expect(find.text('Kevin S'), findsNothing);
      expect(find.text('kevo'), findsNothing);
    });

    Future<void> showList(WidgetTester tester, {TextDirection? direction}) async {
      ListPhone([ListPhone.conversation(1, '+15551230001', 'Sounds good', name: 'Maya Chen', minutes: 4)]).install();
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ConversationsScreen(), app, direction: direction);
    }

    for (final direction in TextDirection.values) {
      testWidgets('one row for the person in Messages; opened, every message marked with where, and a dropdown that chooses where the next goes (${direction.name})', (tester) async {
        final p = ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
        await showList(tester, direction: direction);
        expect(find.text('Kevin Ortiz'), findsOneWidget);
        expect(find.text('kevo'), findsNothing, reason: 'Discord\'s chat is in Kevin\'s row');
        expect(find.text('Jo Park'), findsOneWidget);
        // The row wears the mark of where the next message goes: Discord, with the newest.
        void expectService(String service, Finder scope) {
          final name = find.descendant(of: scope, matching: find.text('Kevin Ortiz'));
          final row = find.ancestor(of: name, matching: find.byType(Row)).first;
          final mark = find.descendant(of: row, matching: find.byType(NetworkMark));
          final glyph = tester.widget<NetworkMark>(mark);
          expect(glyph.network.id, service);
          expect(glyph.size, lessThan(12));
          final bounds = tester.getRect(name), icon = tester.getRect(mark);
          final gap = direction == TextDirection.rtl ? bounds.left - icon.right : icon.left - bounds.right;
          expect(gap, inInclusiveRange(6, 10));
        }
        expectService('discord', find.byType(InboxChatRow));

        await tester.tap(find.text('Kevin Ortiz'));
        await settle(tester);
        expect(find.text('on telegram now'), findsOneWidget);
        expect(find.text('that game though'), findsOneWidget);
        expect(telegram.watched, 't-kev');
        expect(discord.watched, 'd-kev');
        expect(telegram.read, contains('t-kev'));
        expect(discord.read, contains('d-kev'));
        expect(find.text('Telegram · Discord'), findsOneWidget, reason: 'the header says where the chat is');
        final header = find.ancestor(of: find.text('Telegram · Discord'), matching: find.byType(Column)).first;
        expectService('discord', header);
        // Each run retains its original service.
        for (final (id, hue) in [
          ('discord:d-kev', const Color(0xff5865f2)),
          ('telegram:t-kev', const Color(0xff26a5e4)),
        ]) {
          final badge = find.byKey(ValueKey('via-$id\u001e2'));
          final disc = find.descendant(of: badge, matching: find.byType(Container));
          final decoration = tester.widget<Container>(disc).decoration! as BoxDecoration;
          expect(decoration.shape, BoxShape.circle);
          expect(decoration.color, hue.withValues(alpha: .5));
          expect(tester.getSize(disc), const Size.square(16));
          expect(tester.getSize(badge).width, 24);
          final mark = find.descendant(of: badge, matching: find.byType(NetworkMark));
          expect(tester.widget<NetworkMark>(mark).size, lessThan(12));
          expect(tester.getCenter(mark), tester.getCenter(disc));
        }

        // Where the next goes: Discord, with the newest message; the same box as every chat's.
        final sendOn = find.byKey(const ValueKey('send-on'));
        expect(find.descendant(of: sendOn, matching: find.text('Discord')), findsOneWidget);
        expect(find.byType(InboxComposer), findsOneWidget);
        expect(find.text('Message on Discord'), findsOneWidget);
        // Laid along the line as it reads: "Send on" before the pill, on the right in a mirrored language.
        final label = tester.getCenter(find.text('Send on')).dx, pill = tester.getCenter(sendOn).dx;
        expect(direction == TextDirection.rtl ? label > pill : label < pill, isTrue);

        await tester.tap(sendOn);
        await settle(tester);
        await tester.tap(find.text('Telegram').last);
        await settle(tester);
        expect(ChatLinks.instance.chosen(p)!.address, 'telegram:t-kev');
        expectService('telegram', header);
        expect(find.text('Message on Telegram'), findsOneWidget);
        await tester.enterText(find.byType(EditableText).last, 'over here');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await settle(tester);
        expect(telegram.sent.last, ('t-kev', 'over here'));
        expect(discord.sent, isEmpty);
      });
    }

    testWidgets('a chat\'s menu links it to another of the same person\'s, and the merged chat\'s menu separates them', (tester) async {
      tester.view.physicalSize = const Size(412, 892) * 2.0;
      await showList(tester);
      expect(find.text('kevo'), findsOneWidget);
      // The menu of Kevin's Telegram chat, from a mouse's other button.
      await tester.tap(find.text('Kevin Ortiz'), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text('Same person as…'));
      await settle(tester);
      // The picker: chats with one person, the group not among them, the chat itself not either.
      expect(find.text('Weekend crew'), findsNothing);
      expect(find.byKey(const ValueKey('combine-telegram:t-kev')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('combine-discord:d-kev')));
      await settle(tester);
      final p = ChatLinks.instance.personOf('telegram:t-kev');
      expect(p, isNotNull);
      expect(ChatLinks.instance.personOf('discord:d-kev'), p);
      expect(find.text('kevo'), findsNothing, reason: 'one row now');
      // The toast that said so goes before the menu is opened over where it was.
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);

      await tester.tap(find.text('Kevin Ortiz'), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text('Linked chats…'));
      await settle(tester);
      await tester.tap(find.text('Separate all'));
      await settle(tester);
      expect(ChatLinks.instance.people, isEmpty);
      expect(find.text('kevo'), findsOneWidget);
    });

    testWidgets('where there is nowhere to keep a link, the picker says so and the chats stay apart (GMFB-176)', (tester) async {
      // A computer's start gave ChatLinks no choices before GMFB-176 (lib/desktop/main.dart): a link was written nowhere,
      // and the picker said the chats were one all the same.
      ChatLinks.reset();
      expect(ChatLinks.instance.keeps, isFalse);
      tester.view.physicalSize = const Size(412, 892) * 2.0;
      await showList(tester);
      await tester.tap(find.text('Kevin Ortiz'), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text('Same person as…'));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('combine-discord:d-kev')));
      await settle(tester);
      expect(find.text('Couldn\'t link these chats on this device'), findsOneWidget);
      expect(find.text('Their chats are one conversation now'), findsNothing);
      expect(ChatLinks.instance.people, isEmpty);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);

      // Given the computer's choices, as its start now does: kept, and one row.
      ChatLinks.instance.app = app;
      expect(ChatLinks.instance.keeps, isTrue);
      await tester.tap(find.byKey(const ValueKey('combine-discord:d-kev')));
      await settle(tester);
      expect(ChatLinks.instance.personOf('discord:d-kev'), isNotNull);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(find.text('kevo'), findsNothing, reason: 'one row now');
    });

    testWidgets('the person is counted once among what is unread', (tester) async {
      ChatLinks.instance.link('telegram:t-kev', 'discord:d-kev');
      await showList(tester);
      expect(MergedChats.instance.unreadChats, 1);
      expect(find.byType(InboxChatRow), findsNWidgets(3), reason: 'Kevin, Jo and the crew: Kevin once');
    });
  });
}

Conversation _conversation(Map<String, Object?> m) => Conversation.from(m);
