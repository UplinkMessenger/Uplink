// A network's page under Settings › Connections while what it runs on is being fetched for this computer
// (lib/inbox/helper_store.dart): how far along the download is, and a way to ask again where it failed.
//
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/settings/settings.dart';

import '../support/list_harness.dart';

/// A plugin network that runs on a helper, started as the real ones are: it asks the store for its helper, and is
/// not in this build where none comes.
class _Fetched extends InboxNetwork {
  @override
  String get id => 'signal';
  @override
  String get name => 'Signal';
  @override
  String? get helperName => 'signal';
  InboxState _state = InboxState.unavailable;
  @override
  InboxState get state => _state;
  @override
  String? get error => HelperStore.instance.error('signal');
  @override
  String? get account => null;
  @override
  List<InboxChat> get chats => const [];
  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {
    _state = await HelperStore.instance.locate('signal', beside: const []) == null ? InboxState.unavailable : InboxState.signedOut;
    notifyListeners();
  }

  @override
  Future<void> signOut() async {}
}

void main() {
  // The core checks the pin before requesting a helper. Pin 400 zero bytes
  // so a skipped download here really is a decision to wait for sign-in.
  const digest = '7a12e561363385e9dfeeab326368731c030ed4b374e7f5897ac819159d2884c5';

  testWidgets('Telegram only offers sign-in when configured and never retries a download it did not start', (tester) async {
    ListPhone(const []).install();
    final root = (await tester.runAsync(() => Directory.systemTemp.createTemp('telegram-screen')))!;
    addTearDown(() => root.deleteSync(recursive: true));
    var downloads = 0;
    HelperStore.instance = HelperStore(
      pins: const {'mac-arm64/tdjson': HelperPin(file: 'libtdjson.dylib', version: 'v', sha256: digest, bytes: 400)},
      root: root,
      platform: 'mac-arm64',
      fetch: (url, path, {most, required got, required stop}) async { downloads++; },
    );
    addTearDown(() => HelperStore.instance = HelperStore());
    addTearDown(() => Inbox.instance = null);
    final sheet = await loadSheet(tester);

    for (final tg in [Telegram(apiId: 0, apiHash: 'hash'), Telegram(apiId: 1, apiHash: ''), Telegram(apiId: 1, apiHash: 'hash')]) {
      Inbox.instance = Inbox.of([tg]);
      final app = AppState();
      await tester.runAsync(() => Inbox.instance.start(app));
      await tester.runAsync(() => Inbox.instance.enable(tg));
      await pumpScreen(tester, sheet, Builder(builder: (context) => networkPluginCard(context, tg)), app);
      expect(find.byKey(const ValueKey('helper-retry')), findsNothing);
      expect(find.text('Not in this build'), tg.configured ? findsNothing : findsOneWidget);
      expect(find.text('Sign in'), tg.configured ? findsOneWidget : findsNothing);
      expect(downloads, 0, reason: 'Telegram waits for sign-in before fetching TDLib');
    }
  });

  testWidgets('a network switched on says how much of its helper is here; where the download fails it says why and asks again', (tester) async {
    ListPhone(const []).install();
    final root = (await tester.runAsync(() => Directory.systemTemp.createTemp('helper-screen')))!;
    addTearDown(() => root.deleteSync(recursive: true));
    var asked = 0;
    late Completer<void> gate;
    HelperStore.instance = HelperStore(
      pins: const {'mac-arm64/signal': HelperPin(file: 'signal-sidecar', version: 'v', sha256: digest, bytes: 400)},
      root: root,
      platform: 'mac-arm64',
      fetch: (url, path, {most, required got, required stop}) async {
        asked++;
        got(100, 400);
        gate = Completer<void>();
        await gate.future;
        throw const SocketException('no route');
      },
    );
    addTearDown(() => HelperStore.instance = HelperStore());
    final signal = _Fetched();
    Inbox.instance = Inbox.of([signal]);
    addTearDown(() => Inbox.instance = null);
    final app = AppState();
    // A switch nobody set, and nothing of Signal's kept here: nothing is fetched, and it stays off.
    await tester.runAsync(() => Inbox.instance.start(app));
    expect(asked, 0);
    expect(app.choice('inbox_on_signal', ''), 'off');

    final sheet = await loadSheet(tester);
    addInboxSettings();
    addTearDown(() => SettingsSources.remove(inboxSettingsSections));
    await pumpScreen(tester, sheet, const SettingsSectionScreen('connections', key: ValueKey('connections')), app);
    final row = find.byKey(const ValueKey('connection-signal'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Setup needed')), findsNothing, reason: 'one that is off needs nothing yet');
    await pumpScreen(tester, sheet, const SettingsSectionScreen('inbox-signal'), app);
    expect(find.byKey(const ValueKey('helper-fetching')), findsNothing);
    expect(find.text('Not in this build'), findsNothing, reason: 'a helper this computer can fetch is not one the build lacks');

    // Switched on: the download starts, and the page says how far along it is.
    unawaited(Inbox.instance.enable(signal));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
    expect(asked, 1);
    expect(find.byKey(const ValueKey('helper-fetching')), findsOneWidget);
    expect(find.text('Downloading…'), findsOneWidget);
    expect(find.text('25% of what Signal needs on this device'), findsOneWidget);
    expect(find.text('Sign in'), findsNothing, reason: 'signing in waits for the helper');

    // The connection drops: the page offers to try again, and a press asks again.
    gate.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
    expect(find.byKey(const ValueKey('helper-fetching')), findsNothing);
    expect(find.byKey(const ValueKey('helper-retry')), findsOneWidget);
    expect(find.textContaining('Couldn\'t download it'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('helper-retry')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
    expect(asked, 2);
    expect(find.byKey(const ValueKey('helper-fetching')), findsOneWidget);
    gate.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester);
  });
}
