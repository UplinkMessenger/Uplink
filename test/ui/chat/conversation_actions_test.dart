import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/friends/people.dart' show startSnoozed;
import 'package:ghost_messaging/plugins/codes.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/spam.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/topics/topics.dart';
import 'package:ghost_messaging/ui/account/account_screens.dart' show ShowWordsScreen, ChangePasswordScreen;
import 'package:ghost_messaging/ui/look/background_picker.dart';
import 'package:ghost_messaging/ui/chat/chat_settings.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/chat/compose.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/people/new_group.dart';
import 'package:ghost_messaging/ui/account/secure_reminder.dart';
import 'package:ghost_messaging/ui/settings/settings.dart' show SettingsSectionScreen;
import 'package:ghost_messaging/ui/chat/thread.dart' show ThreadScreen;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart' show VoiceChannel, SpaceKind;
import 'package:glacier/glacier.dart' show TokenSheet, GlacierSwitch;

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/chat_group.dart';
import '../../support/list_harness.dart';

// Use the list harness for reads and writes. Keep the attempted deletions and
// model a phone refusing individual operations without changing its store.
class _Store implements SmsCalls, PhoneSide {
  _Store(this.phone, this.channel);
  final ListPhone phone;
  final SmsCalls channel;
  final refusals = <String>{};
  bool importing = false;
  final deleted = <List<int>>[];
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final args = (arguments as Map?) ?? const {};
    if (method == 'arriving' && importing) {
      return {'oldInstalled': true, 'oldHasRcs': true, 'oldLabel': 'Inbox before Uplink', 'old': 'fixture.invalid'}
          as T;
    }
    if (refusals.contains(method) || refusals.contains('$method ${args['thread']}')) {
      throw PlatformException(code: 'denied', message: '$method unavailable');
    }
    if (method == 'deleteThreads') {
      final ids = List<int>.from(args['threads'] as List);
      deleted.add(ids);
      phone.conversations.removeWhere((c) => ids.contains(c['id']));
      return null;
    }
    return channel.invokeMethod<T>(method, arguments);
  }
}

Finder _button(String name) => find.byWidgetPredicate((w) => w is IconTap && w.label == name, description: name);

class _Connected extends FakeNetwork {
  _Connected(List<InboxChat> chats) : super('telegram', 'Telegram', chats, {});
  final refused = <String>{};
  final attempted = <String>[];
  @override
  Future<void> markRead(String chatId) async {
    attempted.add(chatId);
    if (refused.contains(chatId)) throw StateError('Chat offline');
    await super.markRead(chatId);
  }
}

void main() {
  late ListPhone phone;
  late _Store store;
  late AppState app;
  final archive = find.byKey(const ValueKey('archived-row-label'));
  const one = 'Morning plans';
  const two = 'On the way';

  setUp(() {
    final installed = PluginRegistry.instance;
    PluginRegistry.instance = PluginRegistry(const []);
    addTearDown(() => PluginRegistry.instance = installed);
    Inbox.instance = Inbox.of([]);
    addTearDown(() => Inbox.instance = null);
    app = classicListState();
    Snoozed.instance.start(app);
    addTearDown(Snoozed.instance.reset);
    phone = ListPhone([
      ListPhone.conversation(1, '+15550100111', one, name: 'Maya', unread: true),
      ListPhone.conversation(2, '+15550100222', two, name: 'Devon', minutes: 5),
    ])..install();
    final old = Sms.calls;
    Sms.calls = store = _Store(phone, old);
    addTearDown(() => Sms.calls = old);
  });

  Future<void> show(WidgetTester t, {bool transcript = false}) async {
    final sheet = await loadSheet(t);
    final tokens = transcript
        ? TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules])
        : sheet;
    await pumpScreen(t, tokens, const ConversationsScreen(), app, size: const Size(492, 1030));
  }

  Future<void> tap(WidgetTester t, Finder item) async {
    await t.ensureVisible(item);
    await t.tap(item);
    await settle(t);
  }

  Future<void> choose(WidgetTester t, String message, String choice) async {
    await t.longPress(find.text(message).first);
    await settle(t);
    await tap(t, find.text(choice).last);
  }

  Future<void> background(WidgetTester t, String choice) async {
    await t.tapAt(const Offset(184, 793), buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text(choice).last);
  }

  Future<void> back(WidgetTester t, Finder page) async {
    Navigator.of(t.element(page)).pop();
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> expireToast(WidgetTester t) async {
    await t.pump(const Duration(seconds: 6));
    await settle(t);
  }

  testWidgets('a snoozed thread leaves Messages, stays searchable, and can be returned from search', (t) async {
    await show(t);
    await choose(t, one, 'Snooze…');
    await tap(t, find.text('For an hour'));
    expect(Snoozed.instance.hides(Snoozed.text(1)), isTrue);
    expect(find.text(one), findsNothing);
    expect(find.text(two), findsOneWidget);
    await t.enterText(find.byType(EditableText).first, 'Maya');
    await settle(t);
    expect(find.text(one), findsOneWidget);
    await choose(t, one, 'Unsnooze');
    expect(Snoozed.instance.hides(Snoozed.text(1)), isFalse);
    await t.enterText(find.byType(EditableText).first, '');
    await settle(t);
    expect(find.text(one), findsOneWidget);
    await close(t);
  });

  testWidgets('Undo reverses a snooze without waiting for the deadline', (t) async {
    await show(t);
    await choose(t, one, 'Snooze…');
    await tap(t, find.text('For 3 hours'));
    await tap(t, find.text('Undo'));
    expect(Snoozed.instance.count, 0);
    expect(find.text(one), findsOneWidget);
    await close(t);
  });

  testWidgets('read and chat settings affect just the selected thread and refresh its row', (t) async {
    await show(t);
    await choose(t, one, 'Mark as read');
    expect(phone.asked, contains('markRead 1'));
    expect(phone.conversations.first['unread'], isFalse);
    await choose(t, two, 'Chat settings');
    expect(find.byType(ChatSettingsScreen), findsOneWidget);
    await back(t, find.byType(ChatSettingsScreen));
    expect(phone.alone, contains(2));
    await close(t);
  });

  testWidgets('the archive link opens the archive and closing it refreshes Messages', (t) async {
    phone.conversations.last['archived'] = true;
    await show(t);
    expect(find.text(two), findsNothing);
    await tap(t, archive);
    expect(find.text(two), findsOneWidget);
    expect(find.text(one), findsNothing);
    expect(phone.archiveReads, greaterThan(0));
    final before = phone.lots.length;
    await back(t, find.byType(ConversationsScreen).last);
    expect(phone.lots.length, greaterThan(before));
    await close(t);
  });

  testWidgets('a background context menu composes, creates groups and marks only unread threads as read', (t) async {
    await show(t);
    await background(t, 'New chat');
    expect(find.byType(ComposeScreen), findsOneWidget);
    await back(t, find.byType(ComposeScreen));
    await background(t, 'New group');
    expect(find.byType(NewGroupScreen), findsOneWidget);
    await back(t, find.byType(NewGroupScreen));
    await background(t, 'Mark all as read in Messages');
    expect(phone.asked.where((a) => a.startsWith('markRead')), ['markRead 1']);
    await close(t);
  });

  for (final refused in [true, false]) {
    testWidgets('bulk deletion asks first and reconciles the selected rows (refused $refused)', (t) async {
      await show(t);
      await background(t, 'Select all');
      expect(find.text('2 selected'), findsOneWidget);
      await background(t, 'Clear selection');
      expect(find.text('2 selected'), findsNothing);
      await background(t, 'Select all');
      if (refused) store.refusals.add('deleteThreads');
      await tap(t, _button('Delete'));
      expect(store.deleted, isEmpty);
      await tap(t, find.text('Delete 2 conversations'));
      if (refused) {
        expect(find.textContaining('deleteThreads unavailable'), findsOneWidget);
        expect(find.text('2 selected'), findsOneWidget);
        expect(phone.conversations, hasLength(2));
      } else {
        expect(store.deleted.single, unorderedEquals([1, 2]));
        expect(find.text('2 selected'), findsNothing);
        expect(phone.conversations, isEmpty);
      }
      await close(t);
    });
  }
  testWidgets('archive undo restores the row and mirrors both operations to the phone', (t) async {
    await show(t);
    await choose(t, one, 'Archive');
    expect(find.text(one), findsNothing);
    await tap(t, find.text('Undo'));
    expect(phone.asked.where((s) => s.startsWith('archive')), ['archive 1 true', 'archive 1 false']);
    expect(find.text(one), findsOneWidget);
    await close(t);
  });
  testWidgets('refusing archive keeps the row visible and never offers a misleading Undo', (t) async {
    await show(t);
    store.refusals.add('archive');
    await choose(t, one, 'Archive');
    expect(find.textContaining('archive unavailable'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    expect(find.text(one), findsOneWidget);
    await close(t);
  });
  testWidgets('a refused archive undo rolls back the optimistic move instead of losing the error', (t) async {
    await show(t);
    await choose(t, one, 'Archive');
    store.refusals.add('archive');
    await tap(t, find.text('Undo'));
    expect(t.takeException(), isNull);
    expect(find.textContaining('archive unavailable'), findsOneWidget);
    expect(find.text(one), findsNothing);
    expect(phone.conversations.first['archived'], isTrue);
    await close(t);
  });
  testWidgets('a partial bulk archive keeps the refused row selected and lets the other rows finish', (t) async {
    await show(t);
    store.refusals.add('archive 1');
    await background(t, 'Select all');
    await tap(t, _button('Archive'));
    expect(t.takeException(), isNull);
    expect(find.textContaining('archive unavailable'), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text(one), findsOneWidget);
    expect(find.text(two), findsNothing);
    expect(phone.conversations.last['archived'], isTrue);
    await close(t);
  });

  for (final (action, method) in [
    ('Pin to top', 'threadFlag'),
    ('Mute notifications', 'threadFlag'),
    ('Delete conversation', 'deleteThread'),
  ]) {
    testWidgets('a refused $action keeps the conversation and gives the phone reason', (t) async {
      await show(t);
      store.refusals.add(method);
      await choose(t, one, action);
      if (action == 'Delete conversation') await tap(t, find.text('Delete'));
      expect(t.takeException(), isNull);
      expect(find.textContaining('$method unavailable'), findsOneWidget);
      expect(find.text(one), findsOneWidget);
      await close(t);
    });
  }
  testWidgets('chat settings keeps a rejected archive in place and lets the next request succeed', (t) async {
    await show(t);
    await choose(t, one, 'Chat settings');
    await t.drag(
      find.descendant(of: find.byType(ChatSettingsScreen), matching: find.byType(ListView)).first,
      const Offset(0, -1320),
    );
    await settle(t);
    store.refusals.add('archive');
    await tap(t, find.text('Archive').last);
    expect(t.takeException(), isNull);
    expect(find.textContaining('archive unavailable'), findsOneWidget);
    expect(phone.conversations.first['archived'], isFalse);
    await expireToast(t);
    store.refusals.clear();
    await tap(t, find.text('Archive').last);
    expect(phone.conversations.first['archived'], isTrue);
    expect(find.text('Move back to Messages'), findsOneWidget);
    await expireToast(t);
    await tap(t, find.text('Move back to Messages'));
    expect(phone.conversations.first['archived'], isFalse);
    await close(t);
  });

  testWidgets('chat settings rolls back a refused pin and offers background and export choices', (t) async {
    await show(t);
    await choose(t, one, 'Chat settings');
    await t.drag(
      find.descendant(of: find.byType(ChatSettingsScreen), matching: find.byType(ListView)).first,
      const Offset(0, -1320),
    );
    await settle(t);
    store.refusals.add('threadFlag');
    final pin = find.byWidgetPredicate((w) => w is GlacierSwitch && w.ariaLabel == 'Pin to top');
    await tap(t, pin);
    expect(t.widget<GlacierSwitch>(pin).checked, isFalse);
    expect(find.textContaining('save this setting'), findsOneWidget);
    await expireToast(t);
    await t.drag(
      find.descendant(of: find.byType(ChatSettingsScreen), matching: find.byType(ListView)).first,
      const Offset(0, 1320),
    );
    await settle(t);
    await tap(t, find.text('Chat background').last);
    expect(find.byType(BackgroundPicker), findsOneWidget);
    await back(t, find.byType(BackgroundPicker));
    await t.drag(
      find.descendant(of: find.byType(ChatSettingsScreen), matching: find.byType(ListView)).first,
      const Offset(0, -1320),
    );
    await settle(t);
    phone.messages[1] = [
      {'id': 1, 'kind': 'sms', 'thread': 1, 'date': 0, 'body': one, 'outgoing': false, 'address': '+15550100111'},
    ];
    await tap(t, find.text('Export conversation'));
    expect(find.text('Markdown'), findsOneWidget);
    expect(find.text('JSON'), findsOneWidget);
    await close(t);
  });

  testWidgets('bulk undo targets only successful moves and displays a refused reversal', (t) async {
    await show(t);
    await background(t, 'Select all');
    store.refusals.add('archive 1');
    await tap(t, _button('Archive'));
    expect(phone.asked.where((a) => a.startsWith('archive')), ['archive 2 true']);
    store.refusals.clear();
    store.refusals.add('archive 2');
    await tap(t, find.text('Undo'));
    expect(t.takeException(), isNull);
    expect(phone.asked.where((a) => a.startsWith('archive')), ['archive 2 true']);
    expect(find.textContaining('archive unavailable'), findsOneWidget);
    expect(find.text(one), findsOneWidget);
    expect(find.text(two), findsNothing);
    await close(t);
  });

  _Connected linked() {
    PluginRegistry.instance = PluginRegistry(const [CodesPlugin(), SpamPlugin()]);
    final n = _Connected([
      InboxChat(
        network: 'telegram',
        id: 'login',
        title: 'Sign in',
        date: DateTime.now(),
        snippet: 'Your verification code is 482913.',
        service: true,
        unread: 1,
      ),
      InboxChat(
        network: 'telegram',
        id: 'spam',
        title: 'Support impostor',
        date: DateTime.now(),
        snippet: 'Look here',
        flag: 'Impersonation',
        stranger: true,
        unread: 2,
      ),
      InboxChat(
        network: 'telegram',
        id: 'normal',
        title: 'Dara',
        date: DateTime.now(),
        snippet: 'Check the calendar',
        unread: 1,
      ),
    ])..listStore = app;
    addTearDown(n.dispose);
    Inbox.instance = Inbox.of([n]);
    return n;
  }

  for (final refuse in [false, true]) {
    testWidgets('the service tab marks its own unread rows and reports partial failures (refusal $refuse)', (t) async {
      app.set('look', 'orbit');
      app.set('theme', 'dark');
      final n = linked();
      if (refuse) n.refused.add('normal');
      await show(t);
      final tab = find.byKey(const ValueKey('selector-split-Telegram'));
      await t.ensureVisible(tab);
      await t.longPress(tab);
      await settle(t);
      await tap(t, find.text('Mark all as read'));
      expect(t.takeException(), isNull);
      expect(n.attempted, unorderedEquals(['normal', 'login', 'spam']));
      expect(n.read, hasLength(refuse ? 2 : 3));
      expect(find.textContaining(refuse ? '1 could not be' : '3 marked as read'), findsOneWidget);
      expect(phone.asked.where((m) => m.startsWith('markRead')), isEmpty);
      await close(t);
    });
  }

  testWidgets('a connected conversation can reject Mark as read and still open on the next menu choice', (t) async {
    final n = linked()..refused.add('normal');
    await show(t);
    Future<void> menu(String label) async {
      await t.tap(find.text('Dara'), buttons: kSecondaryButton);
      await settle(t);
      await tap(t, find.text(label).last);
    }

    await menu('Mark as read');
    expect(t.takeException(), isNull);
    expect(find.textContaining('mark this chat as read'), findsOneWidget);
    expect(n.read, isEmpty);
    n.refused.clear();
    await expireToast(t);
    await menu('Open');
    expect(find.byType(InboxChatScreen), findsOneWidget);
    expect(n.read, ['normal']);
    await close(t);
  });

  testWidgets('a mixed bulk read counts a refused chat separately from the successful text', (t) async {
    final n = linked()..refused.add('normal');
    await show(t);
    await background(t, 'Mark all as read in Messages');
    expect(t.takeException(), isNull);
    expect(phone.asked.where((m) => m.startsWith('markRead')), ['markRead 1']);
    expect(n.attempted, contains('normal'));
    expect(find.textContaining('1 could not be'), findsOneWidget);
    await close(t);
  });

  testWidgets('the Spam plugin can be turned off and back on without leaving a hidden conversation', (t) async {
    linked();
    await show(t);
    expect(find.text('Support impostor'), findsNothing);
    app.set(PluginRegistry.switchKey(const SpamPlugin()), 'off');
    await settle(t);
    expect(find.text('Support impostor'), findsOneWidget);
    expect(ConversationsScreen.live!.chatSection('telegram:spam'), isNull);
    app.set(PluginRegistry.switchKey(const SpamPlugin()), 'on');
    await settle(t);
    expect(find.text('Support impostor'), findsNothing);
    expect(ConversationsScreen.live!.chatSection('telegram:spam')?.id, SpamPlugin.section);
    await close(t);
  });

  testWidgets('a service code can be copied from the context menu and marks only the source chat read', (t) async {
    final n = linked();
    await show(t);
    ConversationsScreen.wantTab.value = CodesPlugin.section;
    await settle(t);
    expect(find.text('482913'), findsOneWidget);
    await t.tap(find.text('482913'), buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text('Copy 482913'));
    expect(phone.copied, ['482913']);
    expect(n.read, ['login']);
    await close(t);
  });
  testWidgets('a network spam flag can be dismissed and the conversation returns to Messages', (t) async {
    final n = linked();
    await show(t);
    expect(find.text('Support impostor'), findsNothing);
    ConversationsScreen.wantTab.value = SpamPlugin.section;
    await settle(t);
    expect(find.text('Impersonation'), findsOneWidget);
    final list = ConversationsScreen.live!;
    final section = list.chatSection('telegram:spam');
    expect(section?.id, SpamPlugin.section);
    expect(list.hiddenSection(section), isTrue);
    expect(list.unreadShown, 1);
    await t.tap(find.text('Impersonation'), buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text('Mark as read'));
    expect(n.read, ['spam']);
    await tap(t, find.text('Not spam'));
    expect(find.text('Support impostor'), findsOneWidget);
    expect(ConversationsScreen.live!.chatSection('telegram:spam'), isNull);
    expect(n.localList('notspam'), contains('spam'));
    await close(t);
  });

  testWidgets('a connected inbox opens its own conversation and acknowledges the correct history', (t) async {
    final n = linked();
    await show(t);
    expect(find.text('Dara'), findsOneWidget);
    await t.tap(find.text('Dara'));
    await settle(t);
    expect(find.byType(InboxChatScreen), findsOneWidget);
    expect(n.read, contains('normal'));
    expect(n.read, isNot(contains('login')));
    await close(t);
  });

  testWidgets('a failed page load explains what happened and Retry repopulates the list', (t) async {
    store.refusals.add('conversationsPage');
    await show(t);
    expect(find.textContaining('Nothing has been deleted'), findsOneWidget);
    store.refusals.clear();
    await tap(t, find.text('Try again'));
    expect(find.text(one), findsOneWidget);
    await close(t);
  });
  for (final words in [false, true]) {
    testWidgets('the account reminder opens the selected protection page and defers another prompt ($words)', (
      t,
    ) async {
      final was = accountWithoutPassword;
      accountWithoutPassword = () => true;
      addTearDown(() => accountWithoutPassword = was);
      await show(t);
      expect(find.byKey(const ValueKey('secure-notice')), findsOneWidget);
      await tap(t, find.text(words ? 'Back up your recovery words' : 'Set a password'));
      final page = words ? find.byType(ShowWordsScreen) : find.byType(ChangePasswordScreen);
      expect(page, findsOneWidget);
      expect(secureReminderDue(app), isFalse);
      await back(t, page);
      expect(find.byKey(const ValueKey('secure-notice')), findsNothing);
      await close(t);
    });
  }

  for (final arriving in [false, true]) {
    testWidgets('the empty list links to the relevant settings section for texts (RCS $arriving)', (t) async {
      final previous = Sms.textsOff;
      addTearDown(() => Sms.textsOff = previous);
      phone.conversations.clear();
      Sms.textsOff = !arriving;
      store.importing = arriving;
      await show(t);
      expect(find.textContaining(arriving ? 'RCS in' : 'Your texts are off'), findsWidgets);
      await tap(t, find.text(arriving ? 'What to do' : 'Turn on texts').last);
      final page = find.byType(SettingsSectionScreen);
      expect(t.widget<SettingsSectionScreen>(page).id, arriving ? 'android' : 'texts');
      await back(t, page);
      expect(find.byType(ConversationsScreen), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('a wakeup restores the snoozed conversation at the top and tells the reader once', (t) async {
    final previous = (Snoozed.woke, Snoozed.wokeMessage, Snoozed.notifies);
    addTearDown(() {
      Snoozed.woke = previous.$1;
      Snoozed.wokeMessage = previous.$2;
      Snoozed.notifies = previous.$3;
    });
    startSnoozed(app);
    final key = Snoozed.text(2);
    await Snoozed.instance.snooze(key, DateTime.now().add(const Duration(seconds: 10)), title: 'Devon');
    await show(t);
    AppCore.clock = () => DateTime.now().add(const Duration(seconds: 10));
    addTearDown(() => AppCore.clock = DateTime.now);
    await AppCore.of(app).running.settled;
    await settle(t);
    expect(Snoozed.instance.woken(key), isTrue);
    expect(find.text('Devon is back from snooze'), findsOneWidget);
    expect(t.getTopLeft(find.text(two)).dy, lessThan(t.getTopLeft(find.text(one)).dy));
    await close(t);
  });

  testWidgets('the followed-topics quick row opens the current device’s saved topic', (t) async {
    final id = Net.instance.id;
    Net.instance.id = 'offline-list-device';
    addTearDown(() => Net.instance.id = id);
    phone.messages[1] = [
      {
        'id': 1,
        'thread': 1,
        'date': 0,
        'kind': 'sms',
        'body': 'Help plan the autumn event',
        'outgoing': false,
        'address': '+15550100111',
      },
    ];
    final item = await FollowedTopics.readText(1, 'sms:1');
    expect(await FollowedTopics(app).attach('Autumn event', item!.ref), isTrue);
    await show(t);
    await tap(t, find.byKey(const ValueKey('followed-topics')));
    expect(find.text('Autumn event'), findsWidgets);
    expect(phone.asked.where((m) => m.startsWith('markRead')), isEmpty);
    await close(t);
  });

  testWidgets('a refused read refreshes the row and keeps it unread on the phone', (t) async {
    store.refusals.add('markRead');
    await show(t);
    await choose(t, one, 'Mark as read');
    expect(phone.alone, contains(1));
    expect(ConversationsScreen.live!.unreadShown, 1);
    expect(phone.conversations.first['unread'], isTrue);
    await close(t);
  });

  testWidgets('a known group voice shortcut opens its existing conversation instead of joining', (t) async {
    final group = ChatGroup(1).group;
    await show(t);
    ConversationsScreen.live!.openSpace(VoiceChannel.ofGroup(group.id, group.name));
    await settle(t);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);
    expect(find.text('Film club'), findsWidgets);
    expect(Voice.instance.session, isNull);
    await close(t);
  });

  testWidgets('a voice shortcut with no group record reports the missing connection and stays in Messages', (t) async {
    expect(Voice.instance.route, isNull);
    await show(t);
    ConversationsScreen.live!.openSpace(VoiceChannel.ofGroup('unknown', 'Unknown space'));
    await settle(t);
    expect(find.textContaining("relay server isn't connected"), findsOneWidget);
    expect(Voice.instance.session, isNull);
    expect(find.byType(ThreadScreen), findsNothing);
    await close(t);
  });

  for (final kind in [SpaceKind.text, SpaceKind.files]) {
    testWidgets('the conversation list routes a ${kind.name} space to the correct page without joining voice', (
      t,
    ) async {
      await show(t);
      final channel = VoiceChannel.make('Offline space', kind: kind);
      ConversationsScreen.live!.openSpace(channel);
      await settle(t);
      if (kind == SpaceKind.files) {
        expect(find.byKey(ValueKey('files-space-${channel.seed}')), findsOneWidget);
      } else {
        expect(t.widget<HangoutScreen>(find.byType(HangoutScreen)).channel, channel);
      }
      expect(phone.asked.where((m) => m.startsWith('markRead')), isEmpty);
      await close(t);
    });
  }

  testWidgets('a bevel list can select and clear its rows without closing the screen', (t) async {
    phone.conversations.last['error'] = true;
    await show(t, transcript: true);
    expect(find.textContaining('Not sent', findRichText: true), findsWidgets);
    await background(t, 'Select all');
    await tap(t, _button('Stop selecting').first);
    expect(_button('Delete'), findsNothing);
    await background(t, 'Select all');
    await t.binding.handlePopRoute();
    await settle(t);
    expect(_button('Delete'), findsNothing);
    expect(find.byType(ConversationsScreen), findsOneWidget);
    await close(t);
  });
}
