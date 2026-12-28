import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/hidden_chats.dart';
import 'package:ghost_messaging/chat/notes_to_self.dart' show notesAddress;
import 'package:ghost_messaging/desktop/notices.dart';
import 'package:ghost_messaging/desktop/platform.dart' show MacPlatform;
import 'package:ghost_messaging/inbox/alerts.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/notes/notes_doc.dart';
import 'package:ghost_messaging/plugins/ui.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/account/app_lock_ui.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/chat/hidden_chats.dart';
import 'package:ghost_messaging/ui/chat/notes_screen.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart' show HomeWidgets;

import '../../support/list_harness.dart';
import '../../support/search_pilot.dart';

class _Signal extends InboxNetwork {
  int reads = 0, loads = 0;
  @override
  String get id => 'signal';
  @override
  String get name => 'Signal';
  @override
  InboxState get state => InboxState.ready;
  @override
  String? get error => null;
  @override
  String? get account => null;
  @override
  final chats = [InboxChat(network: 'signal', id: 'device:1', title: 'Secret name', date: DateTime.now(), snippet: 'Secret message', unread: 2)];
  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {
    loads++;
  }

  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {
    reads++;
  }

  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {}
}

class _SendingPhone implements SmsCalls, PhoneSide {
  _SendingPhone(this.phone);
  final SmsCalls phone;
  final sent = <String>[];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'send') {
      sent.add((arguments as Map)['body'] as String);
      return 1 as T;
    }
    return phone.invokeMethod<T>(method, arguments);
  }
}

class _NoteStorage implements NotesPort {
  String saved = '';
  int posts = 0;

  @override
  String read() => saved;
  @override
  void write(String json) => saved = json;
  @override
  int now() => 1700000000000;
  @override
  Future<bool> send(Map<String, Object?> body, {required bool keep}) async {
    posts++;
    return true;
  }
}

class _Store extends AppLockStore {
  String? saved;
  bool fail = false;
  @override
  Future<String?> read() async => saved;
  @override
  Future<void> write(String value) async {
    if (fail) throw StateError('unavailable');
    saved = value;
  }
}

HiddenChats _new(_Store store) => HiddenChats(
  storage: store,
  makeLock: (pin) => AppLock(store: pin, memoryKiB: 16, passes: 1, timers: false),
);

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _enter(WidgetTester t, String pin) async {
  for (final digit in pin.split('')) {
    await t.tap(_key('pin-key-$digit'));
    await t.pump();
  }
  await t.tap(_key('pin-submit'));
  await settle(t);
}

Future<void> _menu(WidgetTester t) async {
  await t.tap(find.byType(FilterButton));
  await settle(t);
  final hidden = _key('hidden-chats-filter');
  await t.ensureVisible(hidden);
  await settle(t);
  await t.tap(hidden);
  await settle(t);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HiddenChats chats;
  late _Store store;
  setUp(() {
    final original = HiddenChats.instance;
    store = _Store();
    HiddenChats.instance = chats = _new(store);
    addTearDown(() {
      chats.dispose();
      HiddenChats.instance = original;
    });
    ListPhone([
        ListPhone.conversation(1, '+15551230001', 'Private preview', name: 'Maya Chen'),
        ListPhone.conversation(2, '+15551230002', 'Public preview', name: 'Sam Rivera'),
      ])
      ..messages[1] = [
        {'id': 1, 'kind': 'sms', 'thread': 1, 'date': 0, 'body': 'Private message body', 'outgoing': false, 'address': '+15551230001'},
      ]
      ..install();
  });

  test('a PIN is mandatory, persistent and stored independently from app lock', () async {
    await expectLater(chats.hide({'t:1': {}}), throwsStateError);
    final pin = await chats.pin();
    await pin.setPin('739628');
    await chats.hide({'t:1': {}, 'n:signal:one:two': {}});
    expect(store.saved, isNot(contains('739628')));
    expect(chats.hidesText(1), isTrue);
    expect(chats.hidesChat('signal', 'one:two'), isTrue);
    expect(chats.hidesChat('telegram', 'one:two'), isFalse);
    expect((await Sms.instance.conversationsPage()).items.map((c) => c.id), [2]);
    expect(await Sms.instance.conversation(1), isNull);
    expect((await Sms.instance.conversation(1, includeHidden: true))?.title, 'Maya Chen');
    expect(await pin.check('1111'), isFalse);
    final next = _new(store);
    addTearDown(next.dispose);
    await next.load();
    expect(next.hidesText(1), isTrue);
    final reloaded = await next.pin();
    expect(reloaded.fails, 1);
    expect(await reloaded.check('739628'), isTrue);
    store.fail = true;
    await expectLater(next.restore('t:1'), throwsStateError);
    expect(next.hidesText(1), isTrue);
    store.fail = false;
    await next.restore('t:1');
    expect(next.hidesText(1), isFalse);
  });

  test('a paired desktop stores its hidden chat PIN separately from app lock', () async {
    final folder = await Directory.systemTemp.createTemp('hidden-chats-');
    addTearDown(() => folder.delete(recursive: true));
    final device = FolderLockStore(folder, keychain: false);
    await device.write('existing app lock');
    final local = FolderLockStore.hiddenChats(device);
    await local.write('hidden chat lock');
    expect(await FolderLockStore.hiddenChats(device).read(), 'hidden chat lock');
    expect(await device.read(), 'existing app lock');
  });

  test('the phone vault stores the protected index under its own key and never enables biometric unlock', () async {
    final saved = <String, String>{'app_lock': 'unchanged'};
    const channel = MethodChannel('ghost_messaging/sms');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments as Map?;
      if (call.method == 'secretKeep') {
        final entry = arguments!;
        saved[entry['name'] as String] = entry['value'] as String;
      }
      if (call.method == 'secretRead') return saved[arguments!['name']];
      if (call.method == 'conversations') {
        return [
          ListPhone.conversation(1, '+15551230001', 'Private preview'),
          ListPhone.conversation(2, '+15551230002', 'Public preview'),
        ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final local = HiddenChats(makeLock: (pin) => AppLock(store: pin, memoryKiB: 16, passes: 1, timers: false));
    addTearDown(local.dispose);
    await local.load();
    await (await local.pin()).setPin('6931');
    await local.hide({'t:1': {}});
    expect(saved['app_lock'], 'unchanged');
    expect(saved['hidden_chats_v1'], isNot(contains('Private preview')));
    final reopened = HiddenChats.instance = HiddenChats();
    addTearDown(reopened.dispose);
    await HiddenChats.start();
    expect(reopened.hidesText(1), isTrue);
    expect((await Sms.instance.conversations()).map((c) => c.id), [2]);
    expect(await (await reopened.pin()).askCanBiometric(), isFalse);
  });

  test('a keychain marker without a readable verifier protects the paired device on startup', () async {
    final dir = await Directory.systemTemp.createTemp('hidden-unavailable-');
    addTearDown(() => dir.delete(recursive: true));
    final marker = File('${dir.path}/hidden-chats-v1.json');
    await marker.writeAsString('keychain');
    final previous = AppLock.instance;
    final device = AppLock.instance = AppLock(store: FolderLockStore(dir));
    final oldVault = MacPlatform.useSystemVaultForTest;
    MacPlatform.useSystemVaultForTest = false;
    const channel = MethodChannel('ghost_desktop/system');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final reads = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'keyRead') reads.add((call.arguments as Map)['account'] as String);
      return null;
    });
    addTearDown(() {
      MacPlatform.useSystemVaultForTest = oldVault;
      messenger.setMockMethodCallHandler(channel, null);
    });
    addTearDown(() {
      AppLock.instance = previous;
      device.dispose();
    });
    await HiddenChats.start();
    final local = HiddenChats.instance;
    addTearDown(local.dispose);
    expect(reads, ['hidden-chats-v1']);
    expect(local.unavailable, isTrue);
    expect(local.hidesText(1), isTrue);
    await expectLater(local.pin(), throwsStateError);
    expect(await marker.readAsString(), 'keychain');
  });

  test('an invalid record cannot reset the PIN or reveal protected chats', () async {
    store.saved = 'incomplete';
    await chats.load();
    expect(chats.unavailable, isTrue);
    expect(chats.hidesText(1), isTrue);
    expect(chats.hidesChat('signal', 'device:1'), isTrue);
    await expectLater(chats.pin(), throwsStateError);
    await expectLater(chats.restore('t:1'), throwsStateError);
    expect(store.saved, 'incomplete');
  });

  testWidgets('a hidden Signal chat stays off the list and a deep link never loads or marks it read', (t) async {
    final signal = _Signal();
    expect(signal.shownChats, hasLength(1));
    await (await chats.pin()).setPin('1987');
    await chats.hide({'n:signal:device:1': {}});
    expect(signal.shownChats, isEmpty);
    expect(signal.unreadChats, 0);
    await pumpScreen(t, await loadSheet(t), InboxChatScreen(network: signal, chatId: 'device:1'), AppState());
    expect(find.text('Unlock hidden chats'), findsOneWidget);
    expect(find.text('Secret name'), findsNothing);
    expect(signal.loads, 0);
    expect(signal.reads, 0);
    await t.pumpWidget(const SizedBox());
    await chats.restore('n:signal:device:1');
    expect(signal.shownChats, hasLength(1));
    expect(signal.unreadChats, greaterThan(0));
    signal.dispose();
  });

  test('merged chats cover member threads and services until restored', () async {
    await (await chats.pin()).setPin('4281');
    await chats.hide({
      'n:linked:friend': {'n:signal:a', 't:1'},
    });
    expect(chats.hidesText(1), isTrue);
    expect(chats.hidesChat('signal', 'a'), isTrue);
    await chats.restore('n:linked:friend');
    expect(chats.isEmpty, isTrue);
  });

  testWidgets('device lock closes an unlocked session, and Back first returns from its private child', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final previous = AppLock.instance;
    final device = AppLock.instance = AppLock(store: _Store(), memoryKiB: 16, passes: 1, timers: false);
    addTearDown(() {
      AppLock.instance = previous;
      device.dispose();
    });
    await device.load();
    await device.setPin('7493');
    await (await chats.pin()).setPin('1298');
    await chats.hide({'t:1': {}});
    await pumpScreen(t, await loadSheet(t), HiddenChatGuard(chat: 't:1', builder: (_) => const Text('Private preview')), AppState());
    await t.tap(find.text('Unlock hidden chats'));
    await settle(t);
    await _enter(t, '1298');
    expect(find.text('Unhide'), findsOneWidget);
    await t.tap(find.text('Maya Chen'));
    await settle(t);
    expect(find.byType(ThreadScreen), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(ThreadScreen), findsNothing);
    expect(find.text('Unhide'), findsOneWidget);
    final refreshed = t.binding.reassembleApplication();
    await settle(t);
    await refreshed;
    expect(find.text('Maya Chen'), findsOneWidget);
    await device.lockNow();
    await settle(t);
    expect(device.locked, isTrue);
    expect(find.text('Maya Chen'), findsNothing);
    expect(find.text('Unlock hidden chats'), findsOneWidget);
    expect(chats.hidesText(1), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a deep link and a pane open during hide both require the PIN', (t) async {
    await (await chats.pin()).setPin('2398');
    await pumpScreen(t, await loadSheet(t), HiddenChatGuard(chat: 't:1', builder: (_) => const Text('Private preview')), AppState());
    expect(find.text('Private preview'), findsOneWidget);
    await chats.hide({'t:1': {}});
    await settle(t);
    expect(find.text('Private preview'), findsNothing);
    expect(find.text('Unlock hidden chats'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an unreadable store hides all rows until a successful retry', (t) async {
    store.saved = 'invalid';
    await chats.load();
    await pumpScreen(t, await loadSheet(t), const ConversationsScreen(), AppState(), size: const Size(500, 960));
    expect(find.text('Chats are locked until Uplink can read your hidden chat settings.'), findsOneWidget);
    expect(find.text('Maya Chen'), findsNothing);
    await openHiddenChats(t.element(find.byType(ConversationsScreen)));
    await settle(t);
    expect(find.text('Could not open hidden chats'), findsWidgets);
    expect(find.byType(PinSetScreen), findsNothing);
    store.saved = null;
    await t.tap(find.text('Try again'));
    await settle(t);
    expect(chats.unavailable, isFalse);
    expect(find.text('Maya Chen'), findsOneWidget);
    await openHiddenChats(t.element(find.byType(ConversationsScreen)));
    await settle(t);
    expect(find.text('No hidden chats'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('a failed PIN startup reports an error without revealing protected rows', (t) async {
    await (await chats.pin()).setPin('7643');
    await chats.hide({'t:1': {}});
    final broken = HiddenChats(storage: store, makeLock: (_) => throw StateError('device locked'));
    HiddenChats.instance = broken;
    addTearDown(broken.dispose);
    await broken.load();
    await pumpScreen(t, await loadSheet(t), const Text('Host'), AppState());
    await openHiddenChats(t.element(find.text('Host')));
    await settle(t);
    expect(find.text('Could not open hidden chats'), findsOneWidget);
    expect(find.text('Maya Chen'), findsNothing);
    expect(broken.hidesText(1), isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('linked chats protect both services, dismiss notifications and restore only after a successful write', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final app = AppState();
    final signal = _Signal();
    final old = DeskNotices.instance;
    final cleared = <String>[], shown = <String>[];
    final notices = DeskNotices(
      show: (key, {required title, required body}) async {
        shown.add(key);
        return true;
      },
      clear: (key) async => cleared.add(key),
      words: () => true, banners: () => false,
    );
    DeskNotices.use(notices);
    Inbox.instance = Inbox.of([signal]);
    ChatLinks.reset(app);
    MergedChats.reset();
    addTearDown(() {
      DeskNotices.use(old);
      Inbox.instance = null;
      ChatLinks.reset();
      MergedChats.reset();
      signal.dispose();
    });
    final text = (await Sms.instance.conversation(1))!;
    final merged = MergedChats.instance..noteTexts([text]);
    final person = ChatLinks.instance.link('signal:device:1', 'text:+15551230001');
    final row = merged.chatOf(person)!;
    final key = HiddenChats.network(merged.id, person);
    await (await chats.pin()).setPin('8671');
    await pumpScreen(t, await loadSheet(t), const Text('Host'), app);
    store.fail = true;
    await hideChats(t.element(find.text('Host')), [row]);
    await settle(t);
    expect(find.text('Could not hide chats on this device'), findsOneWidget);
    expect(chats.isEmpty, isTrue);
    expect(cleared, isEmpty);
    store.fail = false;
    await hideChats(t.element(find.text('Host')), [row]);
    await settle(t);
    expect(chats.keys, [key]);
    expect(chats.textMembers(key), [1]);
    expect(signal.shownChats, isEmpty);
    expect(merged.shownChats, isEmpty);
    expect(merged.membersOf(person), hasLength(2));
    expect(cleared, unorderedEquals([DeskNotices.keyOf(1), 'inbox:signal:device:1', 'inbox:linked:$person']));
    notices.friend({'thread': 1, 'body': 'Private preview'});
    notices.text(text);
    notices.inbox(const InboxAlert(key: 'signal:device:1', network: 'Signal', title: 'Secret name', body: 'Secret message'));
    expect(shown, isEmpty);
    MergedChats.reset(); // the private list must rebuild its own text member after a restart
    await chats.hide({'n:offline:removed': {}});
    unawaited(openHiddenChats(t.element(find.text('Host'))));
    await settle(t);
    await _enter(t, '8671');
    expect(find.text(row.title), findsOneWidget);
    expect(find.text('Conversation unavailable'), findsOneWidget);
    expect(MergedChats.instance.membersOf(person), hasLength(2));
    await t.tap(find.text(row.title));
    await settle(t);
    expect(t.widget<InboxChatScreen>(find.byType(InboxChatScreen)).chatId, person);
    await t.binding.handlePopRoute();
    await settle(t);
    store.fail = true;
    await t.tap(find.text('Unhide').first);
    await settle(t);
    expect(find.text('Could not restore chat'), findsOneWidget);
    expect(chats.hidesText(1), isTrue);
    store.fail = false;
    await t.tap(find.text('Unhide').first);
    await settle(t);
    expect(chats.keys, ['n:offline:removed']);
    expect(signal.shownChats, hasLength(1));
    expect(MergedChats.instance.shownChats, hasLength(1));
    expect(chats.hidesText(1), isFalse);
    notices.text(text);
    expect(shown, [DeskNotices.keyOf(1)]);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('the selected row menu can hide multiple texts without archiving or deleting them', (t) async {
    await (await chats.pin()).setPin('4872');
    await pumpScreen(t, await loadSheet(t), const ConversationsScreen(), classicListState(), size: const Size(540, 980));
    await t.longPress(find.text('Maya Chen'));
    await settle(t);
    await t.tap(find.text('Select'));
    await settle(t);
    await t.tap(find.text('Sam Rivera'));
    await settle(t);
    expect(find.text('2 selected'), findsOneWidget);
    await t.tap(find.text('Maya Chen'), buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Hide chats'));
    await settle(t);
    expect(chats.keys, unorderedEquals(['t:1', 't:2']));
    expect(find.text('Private preview'), findsNothing);
    expect(find.text('Public preview'), findsNothing);
    expect(find.text('2 selected'), findsNothing);
    expect((await Sms.instance.conversation(2, includeHidden: true))?.archived, isFalse);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('the selection toolbar hides only the checked text', (t) async {
    await (await chats.pin()).setPin('4872');
    await pumpScreen(t, await loadSheet(t), const ConversationsScreen(), classicListState(), size: const Size(540, 980));
    await t.longPress(find.text('Maya Chen'));
    await settle(t);
    await t.tap(find.text('Select'));
    await settle(t);
    await t.tap(find.byWidgetPredicate((w) => w is IconTap && w.label == 'Hide chats'));
    await settle(t);
    expect(chats.keys, ['t:1']);
    expect(find.text('Maya Chen'), findsNothing);
    expect(find.text('Sam Rivera'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('the context menu hides a network conversation and keeps its thread and side panel covered', (t) async {
    final signal = _Signal();
    Inbox.instance = Inbox.of([signal]);
    addTearDown(() {
      Inbox.instance = null;
      signal.dispose();
    });
    await (await chats.pin()).setPin('4612');
    final sheet = await loadSheet(t);
    final app = classicListState();
    await pumpScreen(t, sheet, const ConversationsScreen(), app, size: const Size(540, 980));
    await t.tap(find.text('Secret name'), buttons: kSecondaryButton);
    await settle(t);
    await t.tap(find.text('Hide chat'));
    await settle(t);
    expect(chats.hidesChat(signal.id, 'device:1'), isTrue);
    expect(find.text('Secret name'), findsNothing);
    expect(find.text('Sam Rivera'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    final root = InboxMessage(id: 'root', text: 'Private topic', date: DateTime.utc(2026), mine: false);
    for (final page in [
      InboxThreadScreen(network: signal, chatId: 'device:1', root: root, chat: 'Secret name'),
      InboxThreadPanel(network: signal, chatId: 'device:1', root: root, chat: 'Secret name', onClose: () {}),
    ]) {
      await pumpScreen(t, sheet, page, app);
      expect(find.text('Unlock hidden chats'), findsOneWidget);
      expect(find.text('Secret name'), findsNothing);
      expect(find.text('Private topic'), findsNothing);
      expect(find.byType(InboxThreadView), findsNothing);
    }
    expect(signal.loads, 0);
    expect(signal.reads, 0);
    await chats.restore('n:signal:device:1');
    await settle(t);
    expect(find.byType(InboxThreadView), findsOneWidget);
    expect(find.text('Unlock hidden chats'), findsNothing);
    await pumpScreen(t, sheet, InboxThreadScreen(network: signal, chatId: 'device:1', root: root, chat: 'Secret name'), app);
    expect(find.byType(InboxThreadView), findsOneWidget);
    await chats.hide({'n:signal:device:1': {}});
    await settle(t);
    expect(find.text('Unlock hidden chats'), findsOneWidget);
    expect(find.byType(InboxThreadView), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a hidden note never starts loading its content on an external navigation', (t) async {
    await (await chats.pin()).setPin('9452');
    await chats.hide({'t:1': {}});
    final port = _NoteStorage();
    final doc = NotesDoc(port);
    addTearDown(doc.dispose);
    await pumpScreen(t, await loadSheet(t), NotesScreen(thread: 1, people: const [Person(address: notesAddress)], doc: doc), AppState());
    expect(find.text('Unlock hidden chats'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    expect(find.textContaining('Private message body', findRichText: true), findsNothing);
    expect(doc.text, isEmpty);
    expect(port.posts, 0);
    await chats.restore('t:1');
    await settle(t);
    expect(doc.text, 'Private message body');
    expect(port.posts, 1);
    await t.tap(_key('notes-earlier'));
    await settle(t);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).earlier, isTrue);
    await chats.hide({'t:1': {}});
    await settle(t);
    expect(find.text('Unlock hidden chats'), findsOneWidget);
    expect(find.textContaining('Private message body', findRichText: true), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('hiding a chat cancels a pending draft check and requires another send after restore', (t) async {
    final phone = _SendingPhone(Sms.calls);
    Sms.calls = phone;
    addTearDown(() => Sms.calls = phone.phone);
    await (await chats.pin()).setPin('4382');
    final validation = Completer<bool>();
    int checks = 0;
    final page = ThreadScreen(
      thread: 1,
      people: const [Person(address: '+15551230001')],
      draft: 'Check this update',
      validateDraft: () {
        checks++;
        return validation.future;
      },
    );
    await pumpScreen(t, await loadSheet(t), page, AppState());
    await t.tap(_key('composer-send'));
    await settle(t);
    expect(checks, 1);
    await chats.hide({'t:1': {}});
    await settle(t);
    expect(find.text('Unlock hidden chats'), findsOneWidget);
    expect(_key('composer-send'), findsNothing);
    validation.complete(true);
    await settle(t);
    expect(phone.sent, isEmpty);
    await chats.restore('t:1');
    await settle(t);
    expect(phone.sent, isEmpty);
    await t.tap(_key('composer-send'));
    await settle(t);
    expect(checks, 2);
    expect(phone.sent, ['Check this update']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  for (final hidden in [false, true]) {
    testWidgets('searching an archived text respects the PIN even outside Messages (hidden $hidden)', (t) async {
      final phone = ListPhone([ListPhone.conversation(7, '+15551230007', 'Earlier', name: 'Kim', archived: true)], listsArchived: false)
        ..messages[7] = [
          {'id': 5, 'kind': 'sms', 'thread': 7, 'body': 'Weekend gardens', 'date': 1700000000000, 'outgoing': false, 'address': '+15551230007'},
        ]
        ..install();
      final archived = Conversation.from(phone.conversations.single);
      final app = AppState()..setTheme('dark')..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(t, await loadSheet(t), const AppShell(), app, theme: 'dark', platform: 'desktop', size: const Size(1180, 860));
      final action = ChatSearch.text(t.element(find.byType(CommandPalette)), archived, () {})!;
      if (hidden) {
        await (await chats.pin()).setPin('9853');
        await chats.hide({'t:7': {}});
        await settle(t);
      }
      action.onPress();
      await settle(t);
      await t.enterText(searchPilotField, 'gardens');
      await settle(t);
      final labels = CommandPalette.live!.rows.map((r) => r.command.label);
      expect(labels, hidden ? isEmpty : ['Weekend gardens']);
      expect(phone.asked.where((a) => a.startsWith('markRead')), isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('message search never returns the hidden chat or its preview', (t) async {
    await (await chats.pin()).setPin('3920');
    await chats.hide({'n:telegram:0': {}});
    final network = await openSearchPilot(t, {
      '0': [InboxMessage(id: 'one', text: 'Travel private', date: DateTime.utc(2026), mine: false)],
      '1': [InboxMessage(id: 'two', text: 'Travel public', date: DateTime.utc(2026), mine: false)],
    });
    await t.enterText(searchPilotField, 'travel');
    await settle(t);
    expect(CommandPalette.live!.rows.map((r) => r.command.label), ['Travel public']);
    await closeSearchPilot(t, network);
  });

  testWidgets('hiding a chat immediately clears stale launcher data before the next snapshot', (t) async {
    await (await chats.pin()).setPin('8765');
    final writes = <String?>[];
    const channel = MethodChannel('ghost_messaging/sms');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'homeWidgetKinds') return ['brief'];
      if (call.method == 'homeWidgetData') writes.add(call.arguments as String?);
      if (call.method == 'conversationsPage') return {'items': [], 'next': null};
      return null;
    });
    final widgets = HomeWidgets(AppState());
    try {
      await widgets.refresh();
      await settle(t);
      expect(writes.last, isNotNull);
      writes.clear();
      await chats.hide({'t:1': {}});
      await settle(t);
      expect(writes.first, isNull);
      expect(writes.last, isNotNull);
      expect(writes.last, isNot(contains('Private preview')));
    } finally {
      widgets.dispose();
      await t.pump();
    }
  });

  testWidgets('cancelling first-time setup leaves the conversation in Messages', (t) async {
    await pumpScreen(t, await loadSheet(t), const AppShell(), AppState()..set(NavStyle.pref, NavStyle.rail.name));
    await t.longPress(find.text('Maya Chen').first);
    await settle(t);
    await t.tap(find.text('Hide chat'));
    await settle(t);
    await _enter(t, '1111');
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.text('Maya Chen'), findsWidgets);
    expect(chats.configured, isFalse);
    expect(store.saved, isNull);
    await t.pumpWidget(const SizedBox());
  });

  for (final (platform, size) in [('mobile', const Size(360, 760)), ('desktop', const Size(1100, 800))]) {
    testWidgets('set, verify, relock and restore on $platform', (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final app = AppState()..set(NavStyle.pref, NavStyle.rail.name);
      await pumpScreen(t, await loadSheet(t), const AppShell(), app, size: size, platform: platform, theme: 'dark');
      await settle(t);
      await t.longPress(find.text('Maya Chen').first);
      await settle(t);
      await t.tap(find.text('Hide chat'));
      await settle(t);
      expect(find.byType(PinSetScreen), findsOneWidget);
      await _enter(t, '7294');
      await _enter(t, '7295');
      expect(chats.isEmpty, isTrue);
      expect(chats.configured, isFalse);
      await _enter(t, '7294');
      await _enter(t, '7294');
      expect(chats.hidesText(1), isTrue);
      expect(find.text('Private preview'), findsNothing);
      expect(ConversationsScreen.live!.every.map((c) => c.id), [2]);
      await _menu(t);
      expect(find.text('Maya Chen'), findsNothing);
      await _enter(t, '1243');
      expect(find.text('Wrong PIN. Try again.'), findsOneWidget);
      expect(find.text('Maya Chen'), findsNothing);
      await _enter(t, '7294');
      expect(find.text('Maya Chen'), findsOneWidget);
      expect(find.text('Private preview'), findsNothing);
      await t.tap(find.text('Maya Chen'));
      await settle(t);
      expect(find.byType(ThreadScreen), findsOneWidget);
      expect(find.textContaining('Private message body', findRichText: true), findsWidgets);
      expect(find.text('Unlock hidden chats'), findsNothing);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(t);
      expect(find.text('Maya Chen'), findsNothing);
      expect(find.textContaining('Private message body', findRichText: true), findsNothing);
      expect(find.byType(ThreadScreen), findsNothing);
      await _menu(t);
      expect(find.byType(PinSetScreen), findsOneWidget);
      await _enter(t, '7294');
      await t.tap(find.text('Unhide'));
      await settle(t);
      expect(chats.isEmpty, isTrue);
      expect(find.text('No hidden chats'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }
}
