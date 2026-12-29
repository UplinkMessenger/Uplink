import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/chat_words.dart';
import '../../support/list_harness.dart';

void main() {
  testWidgets('Desktop Messages keeps recent Uplink DMs visible after a read on another device', (t) async {
    final folder = Directory.systemTemp.createTempSync('desktop-dm-');
    File('${folder.path}/standalone.json').writeAsStringSync(
      jsonEncode({
        'prefs': {'me_username': 'riley'},
        'buddies': jsonEncode([
          for (final name in ['sam', 'maya']) {'u': name, 'i': 'id-$name', 'k': '', 'n': 'Friend $name', 'b': '', 's': 'yes', 'a': 0},
        ]),
      }),
    );
    final before = Sms.calls, standalone = Sms.standalone, chats = UsernameChats.app;
    final own = StandaloneCalls(folder, keychain: false);
    await t.runAsync(own.load);
    Sms.calls = own;
    Sms.standalone = true;
    final app = AppState()..keep('me_username', 'riley');
    final device = AppCore.of(app);
    expect(device, same(own.chats.seat));
    await Me.instance.start(AppMeStore(app), ValueNotifier(0), () => null, core: device);
    await device.running.settled;
    final now = DateTime.now();
    final network = FakeNetwork('telegram', 'Telegram', [
      for (var j = 0; j < 65; j++)
        InboxChat(
          network: 'telegram',
          id: 's$j',
          unread: 5,
          title: 'chat $j',
          date: now.subtract(Duration(hours: j + 1)),
          snippet: 'Other message',
        ),
    ], {});
    Inbox.instance = Inbox.of([network]);
    addTearDown(() async {
      Sms.calls = before;
      Sms.standalone = standalone;
      UsernameChats.app = chats;
      Inbox.instance = null;
      await own.chats.close();
      await own.chats.seat.end();
      folder.deleteSync(recursive: true);
    });
    final old = await own.chats.textIn('@sam', 'Old conversation', now.millisecondsSinceEpoch - 3000);
    await own.chats.markRead(old.thread);
    await pumpScreen(t, await loadSheet(t), const AppShell(), app, size: const Size(1280, 850), platform: 'desktop', theme: 'dark');
    await settle(t);
    Future<void> refresh() async {
      // The local store subscribed while loading outside the widget clock.
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await settle(t);
      await settle(t);
    }

    void visible(int id, {required bool unread}) {
      final list = ConversationsScreen.live!;
      expect(list.every.firstWhere((c) => c.id == id).unread, unread);
      expect(find.byKey(ValueKey('swipe-$id')).hitTestable(), findsOneWidget);
    }

    visible(old.thread, unread: false);
    final dm = await own.chats.textIn('@maya', 'New conversation', now.millisecondsSinceEpoch);
    await refresh();
    visible(dm.thread, unread: true);
    expect(await own.chats.readUpTo('@maya', now.millisecondsSinceEpoch), isTrue);
    await refresh();
    visible(dm.thread, unread: false);
    visible(old.thread, unread: false);
    expect(ConversationsScreen.live!.unreadShown, 65);

    await own.chats.archive(dm.thread, true);
    await refresh();
    expect(find.byKey(ValueKey('swipe-${dm.thread}')), findsNothing);
    visible(old.thread, unread: false);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
