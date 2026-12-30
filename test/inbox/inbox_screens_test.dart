import 'dart:io';

import 'package:flutter/gestures.dart' show TapGestureRecognizer, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/app/native_client.dart';
import 'package:ghost_messaging/chat/typing.dart' show TypingQuill;
import 'package:ghost_messaging/inbox/bluesky.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/kit/graphite.dart' show GraphiteTokens;
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/plugins/embeds.dart' show EmbedCard;
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show ChatListView;
import 'package:ghost_messaging/ui/chat/thread.dart' show LinkedText;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap, clock;
import 'package:ghost_messaging/ui/common/boned.dart';
import 'package:ghost_messaging/ui/chat/composer_box.dart';
import 'package:ghost_messaging/ui/people/contacts.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/me.dart' show NetworkMark;
import 'package:ghost_messaging/ui/settings/settings.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/appearance/looks.dart';
import 'package:glacier/glacier.dart';

import '../support/list_harness.dart';

/// A network signed in, held in memory: what the screens of the inbox (lib/ui/inbox/inbox_ui.dart) draw from.
class FakeNetwork extends InboxNetwork {
  FakeNetwork(this.id, this.name, this._chats, this._messages, {this.official = false});
  @override
  final bool official;
  @override
  final String id;
  @override
  final String name;
  final List<InboxChat> _chats;
  final Map<String, List<InboxMessage>> _messages;
  final sent = <(String, String)>[];
  final read = <String>[];
  final typed = <String>[];
  final _typing = <String, List<String>>{};
  String? watched;

  void setTyping(String chatId, List<String> names) {
    _typing[chatId] = names;
    tellAside(() => notifyChat(chatId));
  }

  @override
  Future<void> typing(String chatId) async => typed.add(chatId);
  @override
  List<String> typingIn(String chatId) => _typing[chatId] ?? const [];

  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => '@matt';
  @override
  List<InboxChat> get chats => _chats;
  @override
  bool get canSendFiles => true;
  final wanted = <int>[];
  @override
  void wantFile(int fileId) => wanted.add(fileId);
  @override
  List<InboxMessage> messagesOf(String chatId) => _messages[chatId] ?? const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {
    sent.add((chatId, text));
    _messages[chatId] = [...messagesOf(chatId), InboxMessage(id: 'n${sent.length}', text: text, date: DateTime.now(), mine: true)];
    notifyChat(chatId);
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

/// A network with contacts of its own (Telegram's, Signal's), and the chats asked for with them.
class ContactsNetwork extends FakeNetwork {
  ContactsNetwork(String id, String name, this.people) : super(id, name, const [], {});
  final List<InboxContact> people;
  final chatsWith = <String>[];
  @override
  List<InboxContact> get contacts => people;
  @override
  Future<String?> chatWith(InboxContact contact) async {
    chatsWith.add(contact.id);
    return 'chat-${contact.id}';
  }
}

Future<void> _shoot(WidgetTester tester, TokenSheet sheet, Widget screen, String name, {required bool dark}) async {
  final state = AppState()..setTheme(dark ? 'dark' : 'light');
  tester.view.physicalSize = const Size(412, 892) * 2.0;
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(AppScope(
    state: state,
    child: WidgetsApp(
      color: const Color(0xFF4F5BD5),
      debugShowCheckedModeBanner: false,
      pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder b) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => b(c)),
      builder: (context, child) => GlacierTheme(
        sheet: sheet,
        attrs: ghostAttrs(state, 'mobile'),
        typography: ghostTypography('noto'),
        child: InkOverrides(child: GlacierToastProvider(child: child!)),
      ),
      home: KeyedSubtree(key: ValueKey('$name-$dark'), child: screen),
    ),
  ));
  await settle(tester);
  await _again(tester, name, dark: dark);
}

Future<void> _again(WidgetTester tester, String name, {required bool dark}) async {
  await settle(tester);
  // Written with --update-goldens, as screens_test.dart's are; a plain run builds every screen and fails on an exception.
  if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('shots/$name-${dark ? 'dark' : 'light'}.png'));
}

Future<void> _fonts() async {
  for (final (name, file) in [('Inter Variable', 'assets/fonts/InterVariable-latin.ttf'), ('Arimo', 'assets/fonts/ArimoVariable.ttf'), ('Ghost Emoji Noto', 'assets/emoji/NotoColor.ttf')]) {
    await (FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)))).load();
  }
}

class _StartingTelegram extends Telegram {
  @override
  bool get official => true;
  @override
  InboxStep get step => InboxStep.none;
  @override
  Future<void> begin() async {
    state = InboxState.signingIn;
  }
}

void main() {
  setUpAll(_fonts);
  late FakeNetwork telegram;
  final now = DateTime.now();

  setUp(() {
    ListPhone([
      ListPhone.conversation(1, '+15551230001', 'Sounds good, see you at 7!', name: 'Maya Chen', minutes: 4),
      ListPhone.conversation(2, '+15551230005', 'Call me when you land', name: 'Dad', minutes: 300),
    ]).install();
    telegram = FakeNetwork('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: '10', title: 'Jo Park', date: now.subtract(const Duration(minutes: 2)), snippet: 'are you coming tonight?', unread: 2),
      InboxChat(network: 'telegram', id: '20', title: 'Weekend crew', date: now.subtract(const Duration(hours: 3)), snippet: 'tent is packed', group: true),
      InboxChat(network: 'telegram', id: '30', title: 'Sam Rivera', date: now.subtract(const Duration(days: 2)), snippet: 'thanks!', lastFromMe: true),
    ], {
      '10': [
        InboxMessage(id: '1', text: 'hey! long time', date: now.subtract(const Duration(minutes: 30)), mine: false),
        InboxMessage(id: '2', text: 'I know, how have you been?', date: now.subtract(const Duration(minutes: 28)), mine: true),
        InboxMessage(id: '3', text: 'good! there\'s a thing at the park later', date: now.subtract(const Duration(minutes: 3)), mine: false),
        InboxMessage(id: '4', text: 'are you coming tonight?', date: now.subtract(const Duration(minutes: 2)), mine: false),
        InboxMessage(id: '5', text: 'the park', date: now.subtract(const Duration(minutes: 1)), mine: false, media: const [InboxMedia(kind: 'photo', fileId: 42, width: 800, height: 600)]),
        InboxMessage(id: '6', text: '', date: now.subtract(const Duration(seconds: 30)), mine: false, media: const [InboxMedia(kind: 'file', fileId: 43, name: 'tickets.pdf', size: 245760)]),
      ],
    }, official: true);
    Inbox.instance = Inbox.of([telegram, FakeNetwork('bluesky', 'Bluesky', const [], const {})]);
  });

  tearDown(() => Inbox.instance = null);

  testWidgets('Send stays circular as the draft becomes ready', (tester) async {
    await pumpScreen(tester, await loadSheet(tester), InboxChatScreen(network: telegram, chatId: '10'), AppState(),
        size: const Size(1200, 820), platform: 'desktop', theme: 'dark');
    final send = find.byKey(const ValueKey('composer-send'));
    final size = tester.getSize(send);
    expect(size.width, size.height);
    for (final draft in ['', 'Hello']) {
      await tester.enterText(find.byType(EditableText).last, draft);
      await settle(tester);
      final disc = find.descendant(of: send, matching: find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle));
      expect(tester.getSize(disc), size);
    }
  });

  testWidgets('Graphite DMs use channel lines and match the draft to the posted text', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, InboxChatScreen(network: telegram, chatId: '10'), AppState(),
        size: const Size(1200, 820), platform: 'desktop', theme: 'dark');
    final draft = tester.widget<EditableText>(find.byType(EditableText).last);
    // The large photo near the bottom can put the opening exchange above the viewport.
    final scroll = tester.widget<ChatListView>(find.byType(ChatListView)).controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await settle(tester);
    for (final words in ['hey! long time', 'I know, how have you been?']) {
      final body = find.byWidgetPredicate((w) => w is LinkedText && w.text == words);
      final size = tester.element(body).tokens.lenOf('0.875rem');
      expect(tester.widget<LinkedText>(body).style.fontSize, size);
      expect(draft.style.fontSize, size);
      expect(find.ancestor(of: body, matching: find.byType(FlatLine)), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a signed-in network\'s chats are among the texts, newest first, marked with its logo; one opens, is read, and is answered', (tester) async {
    final sheet = await loadSheet(tester);
    for (final dark in [false, true]) {
      // Telegram stays mixed into Messages even when Graphite offers a network filter.
      await _shoot(tester, sheet, const ConversationsScreen(), '16-inbox-list', dark: dark);
      if (tester.element(find.byType(ConversationsScreen)).tokens.graphite) {
        final filter = find.byKey(const ValueKey('selector-split-Telegram'));
        expect(tester.widget<GlacierPressable>(filter).selected, isFalse);
        expect(tester.widget<GlacierPressable>(find.byKey(const ValueKey('selector-split-Messages'))).selected, isTrue);
      } else {
        expect(find.bySemanticsLabel(RegExp('^Telegram')), findsNothing);
      }
      expect(find.text('Jo Park'), findsOneWidget);
      expect(find.text('Maya Chen'), findsWidgets);
      final rows = find.byType(InboxChatRow);
      expect(rows, findsWidgets);
      final badges = find.descendant(of: rows.first, matching: find.byType(NetworkMark));
      expect(badges, findsOneWidget, reason: 'Telegram\'s logo on the corner of the face');
      // The newest first: Jo Park (two minutes ago) above Weekend crew (three hours).
      expect(tester.getTopLeft(find.text('Jo Park')).dy, lessThan(tester.getTopLeft(find.text('Weekend crew')).dy));

      await tester.tap(find.text('Jo Park'));
      await settle(tester);
      expect(telegram.watched, '10');
      expect(telegram.read, contains('10'));
      expect(find.text('are you coming tonight?'), findsOneWidget);
      await _again(tester, '16-inbox-chat', dark: dark);

      await tester.enterText(find.byType(EditableText).last, 'on my way');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(telegram.sent.last, ('10', 'on my way'));
      expect(find.text('on my way'), findsWidgets);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle(tester);
    }
  });

  testWidgets('a chat slid is archived and pinned (in Uplink\'s own lists where the network keeps none); its page has the same composer, and a message is deleted', (tester) async {
    final sheet = await loadSheet(tester);
    telegram.listStore = AppState();
    await _shoot(tester, sheet, const ConversationsScreen(), '16-inbox-list-archive', dark: false);
    // Slid left to Archive and let go, as a conversation of texts is.
    final left = await tester.startGesture(tester.getCenter(find.text('Weekend crew')));
    await left.moveBy(const Offset(-30, 0));
    await left.moveBy(const Offset(-80, 0));
    await tester.pump(const Duration(milliseconds: 200));
    await left.up();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Weekend crew'), findsNothing);
    expect(telegram.archivedChats.map((c) => c.title), ['Weekend crew']);
    // Slid right, pinned: at the top, above the newest text.
    final right = await tester.startGesture(tester.getCenter(find.text('Sam Rivera')));
    await right.moveBy(const Offset(30, 0));
    await right.moveBy(const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 200));
    await right.up();
    await settle(tester);
    expect(telegram.localList('pinned'), {'30'});
    expect(tester.getTopLeft(find.text('Sam Rivera')).dy, lessThan(tester.getTopLeft(find.text('Jo Park')).dy));

    await tester.tap(find.text('Jo Park'));
    await settle(tester);
    expect(find.byType(ComposerBox), findsOneWidget);
    // Laid out as a conversation of texts is: + at its start, the microphone at its end while it is empty.
    expect(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Add an attachment'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Record a voice message'), findsOneWidget);
    // A picture is asked for as it is drawn; a file is its name and size.
    expect(telegram.wanted, contains(42));
    expect(find.text('tickets.pdf'), findsOneWidget);
    expect(find.text('240 KB'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'hi');
    await settle(tester);
    expect(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Send' && w.onPressed != null), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, '');
    await settle(tester);
    await tester.longPress(find.text('hey! long time'));
    await settle(tester);
    expect(find.text('Delete for everyone'), findsNothing, reason: 'this network says nothing can be');
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(find.text('hey! long time'), findsNothing);
    expect(find.text('I know, how have you been?'), findsOneWidget);
  });

  test('a sign-in code from Telegram\'s own account or a bot is a code; a friend\'s is not', () {
    final now = DateTime.now();
    InboxChat chat(String text, {bool service = true, bool mine = false}) => InboxChat(network: 'telegram', id: '1', title: 'Telegram', date: now, snippet: text, service: service, lastFromMe: mine);
    expect(inboxCode(chat('Login code: 48213. Do not give this code to anyone')), '48213');
    expect(inboxCode(chat('Login code: 48213', service: false)), isNull, reason: 'a person\'s chat');
    expect(inboxCode(chat('Login code: 48213', mine: true)), isNull);
    expect(inboxCode(chat('Welcome to Telegram')), isNull);
  });

  // A mouse can't slide a row: its other button has what the slides do.
  // A finger held on the row still opens the chat, as he asked on 2026-11-15.
  testWidgets('a chat pressed with the mouse\'s other button has a menu that pins and archives it; held, it opens', (tester) async {
    final sheet = await loadSheet(tester);
    telegram.listStore = AppState();
    await pumpScreen(tester, sheet, const ConversationsScreen(), AppState());
    await settle(tester);
    await tester.tap(find.text('Sam Rivera'), buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text('Pin'), findsOneWidget);
    expect(find.text('Archive'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    await tester.tap(find.text('Pin'));
    await settle(tester);
    expect(telegram.localList('pinned'), {'30'});
    await tester.tap(find.text('Sam Rivera'), buttons: kSecondaryButton);
    await settle(tester);
    expect(find.text('Unpin'), findsOneWidget);
    await tester.tap(find.text('Archive'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(telegram.archivedChats.map((c) => c.title), ['Sam Rivera']);
    // Held: no menu, the chat itself.
    await tester.longPress(find.text('Weekend crew'));
    await settle(tester);
    expect(find.text('Archive'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the filters sort Telegram\'s and Signal\'s chats as they sort texts: a kind hidden from Messages hides a chat of it too', (tester) async {
    final sheet = await loadSheet(tester);
    final net = FakeNetwork('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: '10', title: 'Jo Park', date: now.subtract(const Duration(minutes: 2)), snippet: 'are you coming tonight?'),
      InboxChat(network: 'telegram', id: '40', title: 'Pat for Senate', date: now.subtract(const Duration(minutes: 1)), snippet: 'Chip in \$5 to keep us in this race! Paid for by Friends of Pat Rivera', unread: 1, stranger: true),
    ], {});
    Inbox.instance = Inbox.of([net]);
    await _shoot(tester, sheet, const ConversationsScreen(), 'x-inbox-filtered', dark: false);
    expect(find.text('Jo Park'), findsOneWidget);
    expect(find.text('Pat for Senate'), findsNothing, reason: 'political, which Messages hides as it ships');
  });

  testWidgets('in a group, the sender\'s name and their words start at the same left edge, the time after the name', (tester) async {
    // Matt, 2026-11-25: "For channels on slack and other groups please use the same chat UI without the bubbles we use
    // with text channels on circles" (lib/ui/chat/flat_line.dart; test/ui/chat/flat_groups_test.dart).
    final sheet = await loadSheet(tester);
    // Said now, not minutes ago: just after midnight that is yesterday, and says so.
    final at = DateTime.now();
    final crew = FakeNetwork('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: '20', title: 'Weekend crew', date: at, snippet: 'tent is packed', group: true),
    ], {
      '20': [InboxMessage(id: '1', text: 'tent is packed', date: at, mine: false, sender: 'Priya')],
    });
    await _shoot(tester, sheet, InboxChatScreen(network: crew, chatId: '20'), 'x-inbox-group-align', dark: false);
    expect(tester.getTopLeft(find.text('Priya')).dx, moreOrLessEquals(tester.getTopLeft(find.text('tent is packed')).dx, epsilon: 0.5));
    expect(tester.getTopLeft(find.text(clock(at))).dx, greaterThan(tester.getTopRight(find.text('Priya')).dx));
  });

  testWidgets('a sticker, sent or received, is drawn on its own with no bubble behind it; a photo caption also sits on the page', (tester) async {
    final sheet = await loadSheet(tester);
    final dir = Directory.systemTemp.createTempSync('stickers');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sticker = File('${dir.path}/sticker.png')..writeAsBytesSync(File('assets/stickers/mischief/14.png').readAsBytesSync());
    final at = now.subtract(const Duration(minutes: 5));
    final crew = FakeNetwork('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: '30', title: 'Priya', date: at, snippet: 'Sticker'),
    ], {
      '30': [
        InboxMessage(id: '1', text: 'look at this', date: at, mine: false),
        InboxMessage(id: '2', text: '', date: at, mine: false, media: [InboxMedia(kind: 'sticker', fileId: 50, path: sticker.path, width: 512, height: 512)]),
        InboxMessage(id: '3', text: '', date: at.add(const Duration(minutes: 1)), mine: true, media: [InboxMedia(kind: 'sticker', fileId: 51, path: sticker.path, width: 512, height: 512)]),
        InboxMessage(id: '4', text: 'and a photo', date: at.add(const Duration(minutes: 2)), mine: true, media: const [InboxMedia(kind: 'photo', fileId: 52, width: 800, height: 600)]),
      ],
    });
    for (final dark in [false, true]) {
      await _shoot(tester, sheet, InboxChatScreen(network: crew, chatId: '30'), 'x-inbox-stickers', dark: dark);
      // The stickers' files read and decoded for real, then the picture taken again with them drawn.
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await _again(tester, 'x-inbox-stickers', dark: dark);
      expect(find.byType(InboxSticker), findsNWidgets(2));
      bool bubble(Widget w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).color != null;
      for (final e in find.byType(InboxSticker).evaluate()) {
        expect(find.ancestor(of: find.byWidget(e.widget), matching: find.byWidgetPredicate(bubble)), findsNothing, reason: 'no bubble behind a sticker');
      }
      expect(find.ancestor(of: find.text('and a photo'), matching: find.byWidgetPredicate(bubble)), findsNothing, reason: 'captions use the same flat layout');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('groups and DMs mark the first unread message', (tester) async {
    // Matt, 2026-11-16: "Add a "new messages" divider like discord has for all group chats across telegram signal and
    // RCS".
    final sheet = await loadSheet(tester);
    DateTime ago(int m) => now.subtract(Duration(minutes: m));
    final messages = [
      InboxMessage(id: '1', text: 'who is driving', date: ago(30), mine: false, sender: 'Priya'),
      InboxMessage(id: '2', text: 'I can', date: ago(25), mine: true),
      InboxMessage(id: '3', text: 'tent is packed', date: ago(10), mine: false, sender: 'Priya'),
      InboxMessage(id: '4', text: 'leaving at 8', date: ago(5), mine: false, sender: 'Dev'),
    ];
    final crew = FakeNetwork('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: '20', title: 'Weekend crew', date: ago(5), snippet: 'leaving at 8', group: true, unread: 2),
      InboxChat(network: 'telegram', id: '21', title: 'Jo Park', date: ago(5), snippet: 'leaving at 8', unread: 2),
    ], {'20': messages, '21': messages});
    await _shoot(tester, sheet, InboxChatScreen(network: crew, chatId: '20'), 'x-inbox-new-messages', dark: false);
    expect(find.byKey(const ValueKey('new-messages')), findsOneWidget);
    final divider = tester.getRect(find.byKey(const ValueKey('new-messages')));
    expect(divider.bottom, lessThanOrEqualTo(tester.getTopLeft(find.text('tent is packed')).dy), reason: 'above the older of the two unread');
    expect(divider.top, greaterThanOrEqualTo(tester.getBottomLeft(find.text('I can')).dy - 0.01));
    await _shoot(tester, sheet, InboxChatScreen(network: crew, chatId: '21'), 'x-inbox-new-messages-one', dark: false);
    expect(find.byKey(const ValueKey('new-messages')), findsOneWidget);
  });

  testWidgets('signing in: Bluesky\'s page, and Telegram\'s steps', (tester) async {
    final sheet = await loadSheet(tester);
    for (final dark in [false, true]) {
      await _shoot(tester, sheet, BlueskySignInScreen(network: Bluesky(entryway: 'http://127.0.0.1:9', plc: 'http://127.0.0.1:9')), '16-inbox-bluesky-sign-in', dark: dark);
      expect(find.textContaining('Allow access to your direct messages'), findsOneWidget);

      final unavailable = Telegram(apiId: 0, apiHash: '');
      await _shoot(tester, sheet, TelegramSignInScreen(network: unavailable), '16-inbox-telegram-unavailable', dark: dark);
      expect(find.textContaining('isn\'t in this build'), findsOneWidget);
    }
  });

  testWidgets('Bluesky is coming soon: no tab, no sign-in, and never started', (tester) async {
    Inbox.instance = null;
    final own = Inbox.instance;
    final bluesky = own.named('bluesky')!;
    expect(bluesky.soon, isTrue);
    expect(own.ready, isNot(contains(bluesky)));
    final sheet = await loadSheet(tester);
    addInboxSettings();
    addTearDown(() => SettingsSources.remove(inboxSettingsSections));
    for (final dark in [false, true]) {
      await _shoot(tester, sheet, const SettingsSectionScreen('inbox-bluesky'), '16-inbox-bluesky-soon', dark: dark);
      expect(find.text('Coming soon'), findsOneWidget);
      expect(find.text('Sign in'), findsNothing);
    }
  });

  testWidgets('on a phone Telegram starts before the number field is usable and Connections shows progress', (tester) async {
    NativeClient.overrideForTest = NativeClient.android;
    addTearDown(() => NativeClient.overrideForTest = null);
    final network = _StartingTelegram();
    addTearDown(network.dispose);
    Inbox.instance = Inbox.of([network]);
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, TelegramSignInScreen(network: network), AppState());
    final waiting = find.byWidgetPredicate((w) => w is Boned && w.label == 'Starting Telegram…');
    expect(waiting, findsOneWidget);
    expect(find.descendant(of: waiting, matching: find.byType(GlacierInput)).hitTestable(), findsNothing);
    addInboxSettings();
    addTearDown(() => SettingsSources.remove(inboxSettingsSections));
    await pumpScreen(tester, sheet, const SettingsSectionScreen('connections'), AppState());
    expect(find.descendant(of: find.byKey(const ValueKey('connection-telegram')), matching: find.text('Signing in…')), findsOneWidget);
  });

  testWidgets('the networks are under Settings › Connections, each with a page of its own', (tester) async {
    final sections = inboxSettingsSections();
    expect(sections.map((s) => s.label), ['Connections', 'Telegram', 'Bluesky']);
    expect(sections.where((s) => s.listed).map((s) => s.id), ['connections'], reason: 'one row in Settings\' list, not one a network');
    final sheet = await loadSheet(tester);
    addInboxSettings();
    addTearDown(() => SettingsSources.remove(inboxSettingsSections));
    for (final dark in [false, true]) {
      await _shoot(tester, sheet, SettingsSectionScreen('connections', key: ValueKey('connections-$dark')), '16-inbox-connections', dark: dark);
      expect(find.text('SIGNED IN'), findsOneWidget);
      expect(find.byKey(const ValueKey('connection-telegram')), findsOneWidget);
      expect(find.byKey(const ValueKey('connection-bluesky')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('connection-telegram')));
      await tester.pumpAndSettle();
      expect(find.text('@matt'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      // Back to Connections, as its way back does.
      Navigator.of(tester.element(find.text('Sign out'))).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('connection-telegram')), findsOneWidget);
      await _shoot(tester, sheet, const SettingsSectionScreen('inbox-telegram'), '16-inbox-settings', dark: dark);
      expect(find.text('Sign out'), findsOneWidget);
    }
  });

  testWidgets('contacts: Telegram\'s and Signal\'s with the phone\'s, one row a person with each place\'s mark, filters, and which way to write', (tester) async {
    final sheet = await loadSheet(tester);
    final phone = ListPhone(const [])
      ..contacts.addAll([
        {'address': '+15551230001', 'name': 'Maya Chen', 'label': 'Mobile'},
        {'address': '+15551230005', 'name': 'Dad', 'label': 'Home'},
      ])
      ..install();
    final tg = ContactsNetwork('telegram', 'Telegram', const [
      InboxContact(network: 'telegram', id: '11', name: 'Maya C', number: '+15551230001', handle: '@mayac'),
      InboxContact(network: 'telegram', id: '12', name: 'Jo Park', handle: '@jopark'),
    ]);
    final sg = ContactsNetwork('signal', 'Signal', const [
      InboxContact(network: 'signal', id: 'aci-maya', name: 'Maya', number: '+1 555 123 0001'),
      InboxContact(network: 'signal', id: 'aci-riley', name: 'Riley Fox', number: '+447700900123'),
    ]);
    Inbox.instance = Inbox.of([tg, sg]);
    for (final dark in [false, true]) {
      await _shoot(tester, sheet, const ContactsScreen(), '16-inbox-contacts', dark: dark);
    }
    // One row for Maya though she is in three places; Jo and Riley from the networks; filters for each network.
    expect(find.text('Maya Chen'), findsOneWidget);
    expect(find.text('Jo Park'), findsOneWidget);
    expect(find.text('Riley Fox'), findsOneWidget);
    for (final f in ['All', 'Phone', 'Telegram', 'Signal']) {
      expect(find.text(f), findsOneWidget, reason: 'the $f filter');
    }

    // Signal's filter: only those on Signal.
    // The chips scroll since Friends joined them (2026-11-17): brought into view first.
    await tester.ensureVisible(find.text('Signal'));
    await tester.tap(find.text('Signal'));
    await settle(tester);
    expect(find.text('Maya Chen'), findsOneWidget);
    expect(find.text('Riley Fox'), findsOneWidget);
    expect(find.text('Jo Park'), findsNothing);
    expect(find.text('Dad'), findsNothing);
    // The chips scroll since Friends joined them (2026-11-17): brought into view first.
    await tester.ensureVisible(find.text('All'));
    await tester.tap(find.text('All'));
    await settle(tester);

    // Maya can be written to three ways: which is asked, each with its mark.
    await tester.tap(find.text('Maya Chen'));
    await settle(tester);
    await _again(tester, '16-inbox-contacts-which', dark: true);
    expect(find.text('Message Maya Chen with'), findsOneWidget);
    expect(find.text('Text message'), findsOneWidget);
    expect(find.text('@mayac'), findsOneWidget, reason: 'Telegram\'s choice says who on Telegram');
    await tester.tap(find.widgetWithText(GlacierPressable, 'Signal').last);
    await settle(tester);
    expect(sg.chatsWith, ['aci-maya']);

    // Jo is on Telegram alone: straight there, nothing asked.
    await tester.pumpWidget(const SizedBox());
    await _shoot(tester, sheet, const ContactsScreen(), '16-inbox-contacts', dark: true);
    await tester.tap(find.text('Jo Park'));
    await settle(tester);
    expect(find.text('Message Jo Park with'), findsNothing);
    expect(tg.chatsWith, ['12']);

    // Dad is only on the phone: his conversation, by number.
    await tester.pumpWidget(const SizedBox());
    await _shoot(tester, sheet, const ContactsScreen(), '16-inbox-contacts', dark: true);
    await tester.tap(find.text('Dad'));
    await settle(tester);
    expect(phone.threads, ['+15551230005']);
  });

  testWidgets('a chat\'s keyboard comes back on returning to the app, and on a press while the field has focus', (tester) async {
    final sheet = await loadSheet(tester);
    await _shoot(tester, sheet, InboxChatScreen(network: telegram, chatId: '10'), '16-inbox-chat-keys', dark: false);
    final field = find.byType(EditableText);
    await tester.tap(field);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue, reason: 'the first press opens it');

    // Leaving the app: Android hides the keyboard, the field keeps its focus.
    tester.testTextInput.hide();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);

    // Back: the keys come back with the cursor.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue, reason: 'shown again on returning');

    // Hidden by the back gesture, then a press on the field that still has focus: shown again.
    tester.testTextInput.hide();
    await tester.pump();
    await tester.tap(field);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue, reason: 'a press asks for the keyboard even with focus already there');
  });

  testWidgets('Mark all read reads every unread chat, the ones a filter hides too, and in a network\'s own tab', (tester) async {
    final sheet = await loadSheet(tester);
    final signal = FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 's1', title: 'Ana', date: now.subtract(const Duration(minutes: 5)), snippet: 'lunch?', unread: 1),
      // Hidden from Messages by the filter as the app ships: still unread, still read by Mark all read.
      InboxChat(network: 'signal', id: 's2', title: 'Vote Pat', date: now.subtract(const Duration(minutes: 6)), snippet: 'Paid for by Friends of Pat. Election day is Tuesday!', unread: 1, stranger: true),
    ], const {});
    Inbox.instance = Inbox.of([telegram, signal]);
    await pumpScreen(tester, sheet, const ConversationsScreen(), AppState());
    await settle(tester);
    expect(find.text('Vote Pat'), findsNothing, reason: 'hidden by the filter');
    expect(tester.widget<QuickRow>(find.byKey(const ValueKey('quick-mark-read'))).count, greaterThanOrEqualTo(3), reason: 'the chats count, not the texts alone');
    await tester.tap(find.byKey(const ValueKey('quick-mark-read')));
    await settle(tester);
    expect(signal.read, containsAll(['s1', 's2']));
    expect(telegram.read, contains('10'));
  });

  testWidgets('Mark all read counts and reads Telegram\'s and Signal\'s chats with the texts', (tester) async {
    final phone = ListPhone([
      ListPhone.conversation(1, '+15551230001', 'Sounds good, see you at 7!', name: 'Maya Chen', minutes: 4, unread: true),
      ListPhone.conversation(2, '+15551230005', 'Call me when you land', name: 'Dad', minutes: 300),
    ])..install();
    final signal = FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 's1', title: 'Ana', date: now.subtract(const Duration(minutes: 6)), snippet: 'see you there', unread: 1),
      InboxChat(network: 'signal', id: 's2', title: 'Ben', date: now.subtract(const Duration(hours: 5)), snippet: 'ok'),
    ], {});
    Inbox.instance = Inbox.of([telegram, signal]);
    final sheet = await loadSheet(tester);
    await _shoot(tester, sheet, const ConversationsScreen(), '16-inbox-mark-read', dark: false);
    final button = find.byKey(const ValueKey('quick-mark-read'));
    expect(tester.widget<QuickRow>(button).count, 3, reason: 'Maya\'s text, Jo Park on Telegram, Ana on Signal');
    await tester.tap(button);
    await settle(tester);
    expect(telegram.read, ['10'], reason: 'only the unread chat');
    expect(signal.read, ['s1']);
    expect(phone.asked, contains('markRead 1'));
    expect(phone.asked.where((a) => a == 'markRead 2'), isEmpty);
  });

  testWidgets('with only chats unread, the button is not greyed out and reads them', (tester) async {
    final signal = FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 's1', title: 'Ana', date: now.subtract(const Duration(minutes: 6)), snippet: 'see you there', unread: 4),
    ], {});
    Inbox.instance = Inbox.of([telegram, signal]);
    final sheet = await loadSheet(tester);
    await _shoot(tester, sheet, const ConversationsScreen(), '16-inbox-mark-read-chats', dark: false);
    expect(tester.widget<QuickRow>(find.byKey(const ValueKey('quick-mark-read'))).count, 2, reason: 'no unread texts; Jo Park and Ana');
    await tester.tap(find.byKey(const ValueKey('quick-mark-read')));
    await settle(tester);
    expect(telegram.read, ['10']);
    expect(signal.read, ['s1']);
  });

  testWidgets('a link in a Signal or Telegram message is underlined, opens when pressed, and gets its card', (tester) async {
    final opened = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method == 'openLink') {
        opened.add((call.arguments as Map)['url'] as String);
        return true;
      }
      return null;
    });
    final sheet = await loadSheet(tester);
    final at = now.subtract(const Duration(minutes: 5));
    final signal = FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 's1', title: 'Ana', date: at, snippet: 'look'),
    ], {
      's1': [InboxMessage(id: '1', text: 'look at https://example.com/menu tonight', date: at, mine: false)],
    });
    await _shoot(tester, sheet, InboxChatScreen(network: signal, chatId: 's1'), 'x-inbox-link', dark: false);
    expect(find.byType(LinkedText), findsOneWidget);
    expect(find.byType(EmbedCard), findsOneWidget, reason: 'Link previews is on as the app ships');
    // The press on the link: its span's recognizer, as a tap on those words runs it.
    final rich = tester.widgetList<RichText>(find.descendant(of: find.byType(LinkedText), matching: find.byType(RichText))).first;
    TapGestureRecognizer? tap;
    rich.text.visitChildren((span) {
      if (span is TextSpan && span.recognizer is TapGestureRecognizer) tap = span.recognizer as TapGestureRecognizer;
      return tap == null;
    });
    expect(tap, isNotNull, reason: 'the link is pressable');
    tap!.onTap!();
    await tester.pump();
    expect(opened.single, contains('example.com/menu'));
  });

  testWidgets('a Telegram chat opened beside the list is marked in it, as a conversation of texts is', (tester) async {
    final sheet = await loadSheet(tester);
    await pumpScreen(tester, sheet, const AppShell(), AppState(), size: const Size(1200, 800));
    await settle(tester);
    bool marked(String title) => tester.widget<InboxChatRow>(find.ancestor(of: find.text(title).first, matching: find.byType(InboxChatRow)).first).selected;
    expect(marked('Jo Park'), isFalse);
    await tester.tap(find.text('Jo Park').first);
    await settle(tester);
    expect(marked('Jo Park'), isTrue);
    expect(marked('Weekend crew'), isFalse);
  });

  testWidgets('channels show a megaphone icon and replace the composer with a read-only footer unless the user may post', (tester) async {
    final sheet = await loadSheet(tester);
    final at = now.subtract(const Duration(minutes: 2));
    final net = FakeNetwork('telegram', 'Telegram', [
      InboxChat(network: 'telegram', id: '-6', title: 'Daily News', date: at, snippet: 'Morning update', group: true, channel: true, canSend: false, adminsWrite: true),
      InboxChat(network: 'telegram', id: '-7', title: 'My Channel', date: at, snippet: 'Draft note', group: true, channel: true, canSend: true, adminsWrite: true),
      InboxChat(network: 'telegram', id: '-8', title: 'Quiet Group', date: at, snippet: 'Rules', group: true, canSend: false, adminsWrite: true),
    ], {
      '-6': [InboxMessage(id: '1', text: 'Morning update', date: at, mine: false, sender: 'Daily News')],
      '-7': [InboxMessage(id: '1', text: 'Draft note', date: at, mine: true)],
      '-8': [InboxMessage(id: '1', text: 'Rules', date: at, mine: false, sender: 'Admin')],
    });
    Inbox.instance = Inbox.of([net]);

    // List row shows the megaphone icon only on broadcast channels.
    await pumpScreen(tester, sheet, Column(children: [
      for (final chat in net.chats) InboxChatRow(chat: chat, onPress: () {}),
    ]), AppState());
    expect(find.byKey(const ValueKey('channel-icon')), findsNWidgets(2));

    // Read-only channel: megaphone icon in header, channel subtitle, no composer, read-only footer.
    await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: '-6'), AppState());
    expect(find.byKey(const ValueKey('chat-channel-icon')), findsOneWidget);
    expect(find.text('Telegram channel'), findsOneWidget);
    expect(find.byKey(const ValueKey('group-members')), findsNothing);
    expect(find.byType(InboxComposer), findsNothing);
    expect(find.byKey(const ValueKey('inbox-read-only')), findsOneWidget);
    expect(find.text('Only admins can post here'), findsOneWidget);

    // Writable admin in a channel: megaphone icon, composer shown with the quiet admin line above it.
    await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: '-7'), AppState());
    expect(find.byKey(const ValueKey('chat-channel-icon')), findsOneWidget);
    expect(find.byType(InboxComposer), findsOneWidget);
    expect(find.byKey(const ValueKey('inbox-read-only')), findsNothing);
    expect(find.byKey(const ValueKey('inbox-read-only-admin')), findsOneWidget);

    // Read-only non-channel group: no channel icon, group subtitle, no composer, read-only footer.
    await pumpScreen(tester, sheet, InboxChatScreen(network: net, chatId: '-8'), AppState());
    expect(find.byKey(const ValueKey('chat-channel-icon')), findsNothing);
    expect(find.text('Telegram group'), findsOneWidget);
    expect(find.byType(InboxComposer), findsNothing);
    expect(find.byKey(const ValueKey('inbox-read-only')), findsOneWidget);
  });

  testWidgets('non-workspace networks show typing indicators in chat and sidebar and send typing from the composer', (tester) async {
    final sheet = await loadSheet(tester);
    final at = now.subtract(const Duration(minutes: 1));
    final signal = FakeNetwork('signal', 'Signal', [
      InboxChat(network: 'signal', id: 's1', title: 'Ana', date: at, snippet: 'hey'),
      InboxChat(network: 'signal', id: 's2', title: 'Ben', date: at.subtract(const Duration(minutes: 5)), snippet: 'later'),
      InboxChat(network: 'signal', id: 's-ro', title: 'Announcements', date: at.subtract(const Duration(minutes: 10)), snippet: 'news', group: true, channel: true, canSend: false, adminsWrite: true),
    ], {
      's1': [InboxMessage(id: '1', text: 'hey', date: at, mine: false, sender: 'Ana')],
      's-ro': [InboxMessage(id: '1', text: 'news', date: at, mine: false, sender: 'Announcements')],
    });
    Inbox.instance = Inbox.of([signal]);

    // Sidebar row: quill appears only on the chat where someone is typing.
    await pumpScreen(tester, sheet, Column(children: [
      for (final chat in signal.chats) InboxChatRow(key: ValueKey('row-${chat.id}'), chat: chat, onPress: () {}),
    ]), AppState());
    expect(find.byType(TypingQuill), findsNothing);
    signal.setTyping('s1', ['Ana']);
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey('row-s1')), matching: find.byType(TypingQuill)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('row-s2')), matching: find.byType(TypingQuill)), findsNothing);
    signal.setTyping('s1', const []);
    await tester.pump();
    expect(find.byType(TypingQuill), findsNothing);

    // Open Signal chat: reserved typing line stays the same height with no layout shift, displays typing text and quill, then hides it.
    await pumpScreen(tester, sheet, InboxChatScreen(network: signal, chatId: 's1'), AppState());
    final line = find.byKey(const ValueKey('inbox-typing'));
    expect(line, findsOneWidget);
    final room = tester.getSize(line);
    expect(find.text('Ana is typing…'), findsNothing);
    expect(find.byType(TypingQuill), findsNothing);

    signal.setTyping('s1', ['Ana']);
    await tester.pump();
    expect(find.descendant(of: line, matching: find.text('Ana is typing…')), findsOneWidget);
    expect(find.descendant(of: line, matching: find.byType(TypingQuill)), findsOneWidget);
    expect(tester.getSize(line).height, room.height);

    signal.setTyping('s1', const []);
    await tester.pump();
    expect(find.text('Ana is typing…'), findsNothing);
    expect(find.byType(TypingQuill), findsNothing);
    expect(tester.getSize(line).height, room.height);

    // Typing into the composer invokes network.typing(chatId).
    expect(signal.typed, isEmpty);
    await tester.enterText(find.byType(EditableText).last, 'hi');
    await tester.pump();
    expect(signal.typed, ['s1']);

    // Read-only channel: no typing line and no composer (cannot send typing).
    signal.typed.clear();
    signal.setTyping('s-ro', ['Admin']);
    await pumpScreen(tester, sheet, InboxChatScreen(network: signal, chatId: 's-ro'), AppState());
    expect(find.byKey(const ValueKey('inbox-typing')), findsNothing);
    expect(find.text('Admin is typing…'), findsNothing);
    expect(find.byType(InboxComposer), findsNothing);
    expect(signal.typed, isEmpty);
  });
}
