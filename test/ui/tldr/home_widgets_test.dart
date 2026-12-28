// Android's home screen widgets (lib/ui/tldr/home_widgets.dart): the data they are handed, clearing it when the account
// changes, and where each row opens. A space's secret seed must never be in that data.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/dashboard.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/list_harness.dart';

class _Day extends TldrDay {
  _Day(AppState app, this.cards) : super(app: app, cacheOnly: true);
  @override
  final List<TldrCard> cards;
  @override
  List<TldrCard> get conversations => cards;
}

class _Accounts extends Account {
  _Accounts(Account original)
    : super(
        relay: original.relay,
        port: original.port,
        store: original.store,
        profiles: original.profiles,
      );
  void onDevice(String id) {
    Net.instance.id = id;
    notifyListeners();
  }
}

class _ChangingPrefs extends AppState {
  bool available = true;
  @override
  String choice(String key, String fallback) {
    if (key == TldrLayout.preference && !available) {
      throw StateError('layout unavailable');
    }
    return super.choice(key, fallback);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'home widgets isolate a failed refresh and invalidate data on an account change',
    (t) async {
      const channel = MethodChannel('ghost_messaging/sms');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final log = <String?>[];
      final original = Account.instance;
      final previous = Net.instance.id;
      final account = _Accounts(original);
      Account.instance = account;
      final app = _ChangingPrefs();
      final widgets = HomeWidgets(app);
      try {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => throw MissingPluginException(),
        );
        await widgets.refresh();
        widgets.clear();
        await t.pump();
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => throw PlatformException(code: 'busy'),
        );
        await widgets.refresh();
        widgets.clear();
        await t.pump();
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'homeWidgetKinds') return ['brief'];
          if (call.method == 'homeWidgetData') {
            log.add(call.arguments as String?);
          }
          if (call.method == 'conversationsPage') {
            return {'items': [], 'next': null};
          }
          return null;
        });
        await widgets.refresh();
        widgets.didChangeAppLifecycleState(AppLifecycleState.paused);
        await settle(t);
        expect(jsonDecode(log.last!), contains('brief'));
        account.onDevice('device-two');
        await settle(t);
        expect(log, contains(null));
        app.available = false;
        await widgets.refresh();
        await settle(t);
        expect(log.last, isNull);
        app.available = true;
        await widgets.refresh();
        await settle(t);
        expect(log.last, isNotNull);
        await t.pumpWidget(const SizedBox());
        final context = t.element(find.byType(SizedBox).first);
        var calls = 0;
        BuildContext? lookup() => (++calls == 1 || calls > 4) ? null : context;
        final stale = widgets.open('removed', lookup);
        for (var i = 0; i < 23; i++) {
          await t.pump(const Duration(milliseconds: 155));
        }
        await stale;
        expect(calls, greaterThan(2));
      } finally {
        widgets.dispose();
        await t.pump();
        Account.instance = original;
        Net.instance.id = previous;
      }
    },
  );

  testWidgets(
    'home widget rows open their own chat, network, reminder and space without exposing a seed',
    (t) async {
      ListPhone([]).install();
      final app = AppState()..setFlag('summaries', false);
      final now = DateTime.now();
      final then = now.subtract(const Duration(minutes: 5));
      final a = VoiceChannel(
        seed: 'd3' * 32,
        name: 'Projects',
        kind: SpaceKind.text,
      );
      final b = VoiceChannel(
        seed: 'f8' * 32,
        name: 'Studio',
        kind: SpaceKind.voice,
      );
      final person = Person(
        address: '@jo',
        name: 'Jo',
        photo: 'content://com.android.contacts/contacts/1/photo',
      );
      final thread = Conversation(
        id: 8,
        date: now,
        people: [person],
        snippet: 'Dinner',
        unread: true,
        error: false,
        archived: false,
        pinned: true,
        draft: 'See you soon',
      );
      TldrCard make(
        String key,
        String title,
        Object target, {
        VoiceChannel? room,
      }) {
        final line = (
          text: 'Dinner tomorrow at 6 PM',
          at: then,
          who: 'Jo',
          mine: false,
        );
        return TldrCard(
          key: key,
          title: title,
          kind: room == null ? TldrKind.dm : TldrKind.chat,
          opens: target,
          people: room == null ? [person] : [],
          last: then,
          count: 1,
          unread: 1,
          lines: [line],
          events: [
            TldrEvent(
              line,
              id: 'm1',
              space: room == a ? null : room,
              tagged: room != null,
            ),
          ],
        );
      }

      final direct = make('text:8', 'Jo', thread);
      final snoozed = Snoozed.instance..start(app);
      addTearDown(snoozed.reset);
      await snoozed.snoozeMessage('text:8', 'm1', now.add(const Duration(hours: 1)), words: 'Old preview');
      final day = _Day(app, [
        direct,
        make('space:${a.seed}', a.name, a, room: a),
        make('space:${b.seed}', b.name, b, room: b),
      ]);
      final telegram = FakeNetwork('telegram', 'Telegram', [], {});
      Inbox.instance = Inbox.of([telegram]);
      Voice.instance.testApp = app;
      Voice.instance.own = [a, b];
      Voice.instance.putLook(b.room, ['guest']);
      Scheduled.instance.start(app);
      Scheduled.instance.add(
        (kind: 'text', target: '8', who: 'Jo'),
        'Save a seat',
        now.add(const Duration(minutes: 5)),
      );
      final sheet = await loadSheet(t);
      try {
        final actions = <String, ValueChanged<BuildContext>>{};
        final data = await HomeWidgets.snapshot(day, {
          'people',
          'unread',
          'drafts',
          'next',
          'networks',
          'lounge',
          'space',
          'map',
          'mentions',
          'followups',
        }, actions: actions);
        List<Map> rows(String key) => (data[key] as List).cast<Map>();
        expect(jsonEncode(data), isNot(contains(a.seed)));
        expect(rows('people').single['photo'], person.photo);
        expect(rows('drafts').single['text'], 'See you soon');
        expect(rows('next').first['text'], 'Save a seat');
        expect(
          rows('next').where((r) => r['text'] == 'Dinner tomorrow at 6 PM'),
          isNotEmpty,
        );
        expect(rows('lounge').single['count'], 1);
        expect(rows('mentions'), isNotEmpty);
        expect(jsonEncode(rows('followups')), contains('Dinner tomorrow at 6 PM'));
        expect(jsonEncode(data), isNot(contains('Old preview')));
        app.setFlag('notif_preview', false);
        final hidden = <String, ValueChanged<BuildContext>>{};
        expect(await HomeWidgets.snapshot(day, {'followups'}, actions: hidden), isEmpty);
        expect(hidden, isEmpty);
        app.setFlag('notif_preview', true);
        expect(
          rows('space').map((r) => r['name']),
          containsAll(['Projects', 'Studio']),
        );
        expect(rows('map'), hasLength(3));
        // Removing a favorite must never replace it with a different recent chat.
        final roomsOnly = _Day(app, day.cards.skip(1).toList());
        expect(
          (await HomeWidgets.snapshot(roomsOnly, {'people'}))['people'],
          isEmpty,
        );
        roomsOnly.dispose();
        app.set(
          TldrLayout.preference,
          '[["favorites",0,0,6,5,{"sources":["text:91"]}],'
          '["unread",6,0,6,5,{"networks":["uplink"]}],'
          '["recent",0,5,12,5,{"networks":["text"]}]]',
        );
        final filtered = await HomeWidgets.snapshot(day, {
          'people',
          'unread',
          'chats',
        });
        expect(filtered['people'], isEmpty);
        expect(filtered['localUnread'], isEmpty);
        expect((filtered['unread'] as List).first['count'], isNull);
        expect((filtered['chats'] as List).single['name'], 'Jo');
        app.set(TldrLayout.preference, '');
        await pumpScreen(t, sheet, const Center(child: Text('Launcher')), app);
        final context = t.element(find.text('Launcher'));
        void tap(Map item) => actions[item['tap']]!(context);
        actions['messages']!(context);
        tap(rows('people').first);
        tap(rows('space').first);
        tap(rows('mentions').first);
        tap(rows('unread').last);
        tap(rows('networks').firstWhere((r) => r['network'] == 'telegram'));
        expect(ConversationsScreen.wantTab.value, isNotNull);
        ConversationsScreen.wantTab.value = null;
        final empty = _Day(app, [direct]);
        final emptyShortcuts = await HomeWidgets.snapshot(empty, {
          'networks',
        }, actions: actions);
        tap((emptyShortcuts['networks'] as List).first as Map);
        empty.dispose();
        for (final item in [
          rows('unread').first,
          rows('networks').firstWhere((r) => r['network'] == 'text'),
          rows('next').first,
        ]) {
          tap(item);
          await settle(t);
          expect(Navigator.of(context).canPop(), isTrue);
          Navigator.of(context).pop();
          await settle(t);
        }
        await t.pumpWidget(const SizedBox.shrink());
      } finally {
        Scheduled.instance.reset();
        Voice.instance.putLook(b.room, []);
        Voice.instance.own = [];
        Voice.instance.testApp = null;
        Inbox.instance = null;
        day.dispose();
        await t.pump(const Duration(seconds: 5));
      }
    },
  );
}
