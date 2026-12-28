import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_lock/app_lock.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/hidden_chats.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/plugins/ui.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/account/app_lock_ui.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/chat/hidden_chats.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../../support/list_harness.dart';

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
