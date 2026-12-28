// Using the TL;DR page's widgets (lib/ui/tldr/tldr_dashboard.dart): replies, live rooms, media, activity and weekly
// catch-up. Summaries come from a stand-in, and pressing a card must open the exact chat it came from.
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ai/qwen.dart';
import 'package:ghost_messaging/ai/summary_pacer.dart';
import 'package:ghost_messaging/ai/summary_sync.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/composer_handoff.dart';
import 'package:ghost_messaging/chat/mentions.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/chat/snooze.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ai/local_ai.dart';
import 'package:ghost_messaging/perf/profile.dart' show ProfileTask;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/tldr/tldr.dart' show TldrScope;
import 'package:ghost_messaging/tldr/tldr_layout.dart';
import 'package:ghost_messaging/ui/circles/circle_screen.dart' show joinPressedSpace, resetJoinPressedSpace;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/common/boned.dart' show BonedList;
import 'package:ghost_messaging/ui/calls/hangout_screen.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/tldr/tldr_dashboard.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../../inbox/inbox_account_helper_test.dart' as helper show FakeHelper, settle;
import '../../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/spotify_stand_ins.dart' show FakeHub, FakeRoute;
import '../../support/space_store.dart';

class _Phone implements SmsCalls, PhoneSide {
  _Phone(this.phone);
  final ListPhone phone;
  final original = Sms.calls;
  final parts = <int, Uint8List>{};
  bool failDiscard = false;
  bool failRead = false;
  Completer<void>? pauseHistory;
  String draft = 'Finish my note';
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'conversationsPage' && pauseHistory != null) {
      await pauseHistory!.future;
    }
    if (method == 'part') return parts[arguments['id']] as T?;
    if (method == 'draft') return draft as T?;
    if (method == 'setDraft') {
      if (failDiscard) throw StateError('read only');
      draft = arguments['text'] as String;
      phone.conversations.first['draft'] = draft;
      return null;
    }
    if (method == 'markRead' && failRead) throw StateError('read only');
    return original.invokeMethod<T>(method, arguments);
  }
}

void main() {
  late ListPhone phone;
  late _Phone calls;
  late AppState app;
  late FakeNetwork network;
  late VoiceChannel room;
  final now = DateTime.now();

  setUp(() {
    // Exercise desktop discovery on every runner. A cached scan from a
    // previous widget test would still use that test's fake clock.
    Qwen.debugInference = true;
    Qwen.instance.debugReset();
    app = AppState()
      ..set(NavStyle.pref, NavStyle.classic.name)
      ..setFlag(tldrChoice, true);
    phone = ListPhone([
      ListPhone.conversation(1, '+15550101', 'Join us for coffee?', name: 'Kai', unread: true, minutes: 2),
      ListPhone.conversation(2, '+15550102', 'When shall we meet?', name: 'Sam', minutes: 4),
    ])..install();
    for (final i in [1, 2]) {
      phone.messages[i] = [
        {
          'id': 10 + i,
          'kind': 'sms',
          'address': '+1555010$i',
          'body': phone.conversations[i - 1]['snippet'],
          'date': now.subtract(Duration(minutes: i * 2)).millisecondsSinceEpoch,
          'outgoing': false,
          'read': i == 2,
          'state': 'received',
        },
      ];
    }
    calls = _Phone(phone);
    Sms.calls = calls;
    final at = now.subtract(const Duration(minutes: 7));
    network = FakeNetwork(
      'telegram',
      'Telegram',
      [
        InboxChat(
          network: 'telegram',
          id: 'hotel',
          title: 'Travel team',
          date: at,
          snippet: 'New train time',
          unread: 1,
        ),
      ],
      {
        'hotel': [InboxMessage(id: 'entry', text: 'New train time', mine: false, date: at)],
      },
    );
    Inbox.instance = Inbox.of([network]);
    LocalAi.instance.debugReset();
    LocalAi.debugCalls = (method, args) async => switch (method) {
      'status' => 'available',
      'replies' => ['Count me in', 'Another time'],
      _ => null,
    };
    Voice.instance.testApp = app;
    Scheduled.instance.start(app);
    Snoozed.instance.start(app);
    Voice.instance.clearRead();
    room = VoiceChannel(seed: 'd8' * 32, name: 'Studio', kind: SpaceKind.voice);
  });
  tearDown(() async {
    Qwen.instance.debugReset();
    Qwen.debugInference = null;
    Sms.calls = calls.original;
    Inbox.instance = null;
    LocalAi.debugCalls = null;
    LocalAi.instance.debugReset();
    Scheduled.instance.reset();
    Snoozed.instance.reset();
    Voice.instance.putLook(room.room, []);
    Voice.instance.own = [];
    Voice.instance.clearHangouts();
    Voice.instance.testApp = null;
    Voice.instance.clearRead();
    ComposerHandoff.take('text:1');
    ComposerHandoff.take('space:${room.seed}');
    await Circles.instance.clear();
  });

  Finder by(String name) => find.byKey(ValueKey('tldr-$name'));
  Finder inside(String name, String text) =>
      find.descendant(of: by('widget-$name'), matching: find.textContaining(text));
  Future<void> open(WidgetTester t, String layout, {bool shell = false, bool ai = false}) async {
    app
      ..set(TldrLayout.preference, layout)
      ..setFlag('summaries', ai);
    await pumpScreen(
      t,
      await loadSheet(t),
      shell ? const AppShell() : const TldrDashboard(),
      app,
      size: const Size(1290, 1050),
      platform: 'desktop',
    );
    await settle(t);
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pump();
    await t.tap(f);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  Future<void> options(WidgetTester t, String id) async {
    await tap(t, by('options-$id'));
    await tap(t, find.text('Widget settings'));
  }

  Future<void> draft(WidgetTester t) async {
    await tap(t, by('card-text:1'));
    await tap(t, find.descendant(of: by('replies-text:1'), matching: find.text('Count me in')));
    expect(by('draft'), findsOneWidget);
  }

  Future<void> discard(WidgetTester t) async {
    final icon = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Discard draft');
    await tap(t, find.descendant(of: by('widget-drafts'), matching: icon).first);
    await tap(t, find.text('Discard draft').last);
  }

  testWidgets('A saved draft can be discarded after a storage error without deleting newer edits', (t) async {
    phone.conversations.first['draft'] = calls.draft;
    calls.failDiscard = true;
    await open(t, '[["drafts",0,0,12,6]]');
    expect(inside('drafts', calls.draft), findsOneWidget);
    await discard(t);
    expect(find.textContaining('Couldn’t discard draft'), findsWidgets);
    expect(calls.draft, 'Finish my note');
    calls.failDiscard = false;
    calls.draft = 'Newer words';
    await discard(t);
    expect(calls.draft, 'Newer words');
    calls.draft = 'Finish my note';
    await discard(t);
    expect(calls.draft, isEmpty);
    expect(inside('drafts', 'No drafts'), findsOneWidget);
    await close(t);
  });

  const drafts = '[["brief",0,0,7,7],["mentions",7,0,5,7],["drafts",0,7,12,5]]';
  testWidgets('Discarding a local suggested reply also clears the brief editor', (t) async {
    await open(t, drafts, ai: true);
    await draft(t);
    expect(inside('drafts', 'Count me in'), findsOneWidget);
    await discard(t);
    expect(by('draft'), findsNothing);
    expect(inside('drafts', 'No drafts'), findsOneWidget);
    await close(t);
  });

  testWidgets('The message menu resumes the right draft and exposes follow-up and read actions', (t) async {
    await open(t, drafts, ai: true);
    await draft(t);
    await t.longPress(by('card-text:1'));
    await settle(t);
    expect(find.text('Follow up'), findsOneWidget);
    expect(find.text('Mark as read'), findsOneWidget);
    await tap(t, find.text('Continue draft'));
    expect(ComposerHandoff.take('text:1'), 'Count me in');
    expect(by('draft'), findsNothing);
    await close(t);
  });

  testWidgets('Submitting an edited response hands its text to the composer once', (t) async {
    await open(t, drafts, ai: true);
    await draft(t);
    final field = find.descendant(of: by('draft'), matching: find.byType(EditableText));
    await t.enterText(field, 'See you at ten');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(ComposerHandoff.take('text:1'), 'See you at ten');
    expect(ComposerHandoff.take('text:1'), isNull);
    await close(t);
  });

  testWidgets('The local drafts tile resumes a reply without marking a conversation read', (t) async {
    await open(t, drafts, ai: true);
    await draft(t);
    await tap(t, inside('drafts', 'Count me in'));
    expect(ComposerHandoff.take('text:1'), 'Count me in');
    expect(inside('drafts', 'No drafts'), findsOneWidget);
    expect(phone.asked, isNot(contains('markRead 1')));
    await close(t);
  });

  testWidgets('Recent selections reveal read threads and pinned favorites open their source', (t) async {
    phone.conversations.first['pinned'] = true;
    await open(t, '[["brief",0,0,7,7],["recent",7,0,5,7],["favorites",0,7,12,5]]', shell: true);
    await tap(t, by('recent-text:2'));
    expect(by('spotlight-text:2'), findsOneWidget);
    await tap(t, inside('favorites', 'Kai'));
    expect(AppShellState.live!.thread, 1);
    await close(t);
  });

  testWidgets('An activity chart responds to accessibility increments, pointer hover, exit and drag', (t) async {
    await open(t, '[["activity",0,0,12,6]]');
    final chart = by('pulse-chart');
    final node = t.getSemantics(chart);
    final owner = node.owner!;
    owner.performAction(node.id, SemanticsAction.increase);
    await settle(t);
    expect(inside('activity', ' – '), findsOneWidget);
    owner.performAction(node.id, SemanticsAction.decrease);
    await settle(t);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(chart));
    await settle(t);
    expect(inside('activity', ' – '), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await settle(t);
    expect(inside('activity', ' – '), findsNothing);
    await mouse.removePointer();
    await t.drag(chart, const Offset(120, 0));
    await settle(t);
    expect(inside('activity', ' – '), findsOneWidget);
    await close(t);
  });

  testWidgets('Media settings persist density, content kind and network choice after clearing a source', (t) async {
    await open(t, '[["media",0,0,12,6]]');
    await tap(t, by('edit'));
    await options(t, 'media');
    await tap(t, by('density-spacious'));
    await tap(t, by('media-type-photo'));
    await tap(t, by('network-text'));
    await tap(t, by('widget-source-text:1'));
    await tap(t, find.text('All').last);
    await tap(t, by('settings-apply'));
    await tap(t, by('save'));
    final selection = TldrLayout.decode(app.choice(TldrLayout.preference, '')).slots.single.options;
    expect(selection.density, WidgetDensity.spacious);
    expect(selection.media, 'photo');
    expect(selection.networks, {'text'});
    expect(selection.sources, isEmpty);
    await close(t);
  });

  testWidgets('Upcoming settings offer scheduled conversations without exposing their message text', (t) async {
    Voice.instance.own = [room];
    final time = now.add(const Duration(minutes: 25));
    await Scheduled.instance.add((kind: 'text', target: '1', who: 'Kai'), 'Private one', time);
    await Scheduled.instance.add((kind: 'space', target: room.seed, who: 'Studio'), 'Private two', time);
    await open(t, '[["upcoming",0,0,12,6]]');
    await tap(t, by('edit'));
    await options(t, 'upcoming');
    expect(by('widget-source-text:1'), findsOneWidget);
    expect(by('widget-source-${Snoozed.space(room.room)}'), findsOneWidget);
    expect(find.textContaining('Private'), findsNothing);
    await close(t);
  });

  testWidgets('An unmatched widget picker query keeps the dashboard intact', (t) async {
    await open(t, '[["feed",0,0,12,6]]');
    await tap(t, by('edit'));
    await tap(t, by('add'));
    await t.enterText(
      find.descendant(of: by('widget-search'), matching: find.byType(EditableText)),
      'nothing-matches-this-search',
    );
    await settle(t);
    expect(find.text('Nothing found'), findsOneWidget);
    expect(by('add-feed'), findsNothing);
    await close(t);
  });

  testWidgets('Live rooms update when people leave and remain available in source settings', (t) async {
    Voice.instance.own = [room];
    Voice.instance.putLook(room.room, ['guest']);
    await open(t, '[["live",0,0,12,6]]');
    expect(inside('live', 'Studio'), findsOneWidget);
    Voice.instance.putLook(room.room, []);
    await settle(t);
    expect(inside('live', 'Studio'), findsNothing);
    await tap(t, by('edit'));
    await options(t, 'live');
    expect(by('widget-source-${Snoozed.space(room.room)}'), findsOneWidget);
    await close(t);
  });

  testWidgets('Space quick replies keep the original space and do not send automatically', (t) async {
    Voice.instance.own = [room];
    final store = MemoryHangoutStore()
      ..keepMessages(room.chatRoom, [
        HangoutMessage(
          id: 'photo',
          from: 'ava',
          name: 'Ava',
          text: '@Me Rose photos?',
          mentions: const [Mention(0, 3, 'me')],
          at: now.millisecondsSinceEpoch,
        ),
      ]);
    Voice.instance.putHangout(HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: store));
    await open(t, '[["needsReply",0,0,12,7,{"networks":["uplink"]}]]', ai: true);
    await tap(t, inside('needsReply', 'Count me in').first);
    expect(ComposerHandoff.take('space:${room.seed}'), 'Count me in');
    expect(Voice.instance.messagesIn(room), hasLength(1));
    await close(t);
  });

  testWidgets('Marking an unread card can be retried after the phone refuses the update', (t) async {
    calls.failRead = true;
    await open(t, drafts);
    Future<void> mark() async {
      await t.longPress(by('card-text:1'));
      await settle(t);
      await tap(t, find.text('Mark as read'));
    }

    await mark();
    expect(find.textContaining('Couldn’t mark all'), findsOneWidget);
    expect(phone.conversations.first['unread'], isTrue);
    await t.pump(const Duration(seconds: 8));
    await settle(t);
    calls.failRead = false;
    await mark();
    expect(phone.conversations.first['unread'], isFalse);
    expect(phone.asked.where((row) => row == 'markRead 1'), hasLength(1));
    await close(t);
  });

  testWidgets('Weekly catch-up lists missing history and offers source messages while local AI is unavailable', (
    t,
  ) async {
    phone.messages.remove(2);
    LocalAi.debugCalls = (method, args) async => method == 'status' ? 'unavailable' : null;
    await open(t, drafts, ai: true);
    await tap(t, by('week'));
    await tap(t, find.text('Start weekly catch-up'));
    final progress = find.byKey(const ValueKey('week-progress'));
    await tap(t, progress);
    expect(find.textContaining('Local AI is unavailable'), findsOneWidget);
    await tap(t, find.textContaining('Incomplete history'));
    expect(find.textContaining('Resummarize to retry'), findsOneWidget);
    expect(find.text('Sam'), findsWidgets);
    await t.tapAt(const Offset(340, 600));
    await settle(t);
    await tap(t, progress);
    expect(find.textContaining('Resummarize to retry'), findsNothing);
    expect(find.textContaining('Incomplete history'), findsOneWidget);
    await close(t);
  });

  testWidgets('Weekly catch-up hides model diagnostics and clears the memory warning after a successful retry', (
    t,
  ) async {
    Qwen.instance.debugReset(summaryError: StateError('Out of memory while reading PRIVATE TRANSCRIPT'));
    LocalAi.debugCalls = (method, args) async => switch (method) {
      'status' => 'available',
      'summarize' => 'Travel plans discussed',
      _ => null,
    };
    await open(t, drafts, ai: true);
    await tap(t, by('week'));
    await tap(t, find.text('Start weekly catch-up'));
    final progress = find.byKey(const ValueKey('week-progress'));
    await tap(t, progress);
    expect(find.textContaining('Not enough memory'), findsOneWidget);
    expect(find.textContaining('PRIVATE TRANSCRIPT'), findsNothing);
    await tap(t, find.byKey(const ValueKey('week-retry')));
    await t.pump(SummaryPacer.maxBackgroundRest);
    await settle(t);
    expect(Qwen.instance.summaryFailure, isNull);
    expect(find.textContaining('Travel plans discussed'), findsWidgets);
    await tap(t, progress);
    expect(find.textContaining('Not enough memory'), findsNothing);
    await close(t);
  });

  testWidgets('Weekly catch-up shows missing summaries when the selected provider returns no text', (t) async {
    await open(t, drafts, ai: true);
    await tap(t, by('week'));
    await tap(t, find.text('Start weekly catch-up'));
    expect(find.textContaining('No AI summary for these messages.'), findsWidgets);
    expect(phone.conversations.first['unread'], isTrue);
    await close(t);
  });

  testWidgets('A compact live-room count opens the join drawer and closes it after selection', (t) async {
    Voice.instance.own = [room];
    Voice.instance.putLook(room.room, ['guest']);
    await open(t, '[["live",0,0,3,3]]');
    await tap(t, inside('live', 'In voice'));
    expect(find.text('Studio'), findsOneWidget);
    await tap(t, find.text('Join').last);
    expect(find.text('Studio'), findsNothing);
    expect(inside('live', 'In voice'), findsOneWidget);
    await close(t);
  });

  testWidgets('Compact activity marks a touched hour without changing the message list', (t) async {
    await open(t, '[["activity",0,0,3,3]]');
    final chart = by('pulse-chart');
    final node = t.getSemantics(chart);
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await settle(t);
    expect(t.getSemantics(chart).label, contains(' – '));
    expect(phone.conversations.first['unread'], isTrue);
    await close(t);
  });

  testWidgets('A linked-account feed item pushes the matching chat on a standalone dashboard', (t) async {
    await open(t, '[["feed",0,0,12,7,{"networks":["telegram"]}]]');
    await tap(t, inside('feed', 'New train time').first);
    final page = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(page.chatId, 'hotel');
    expect(page.showMessage, 'entry');
    await close(t);
  });

  testWidgets('A compact needs-reply selection opens the exact SMS thread and closes the message drawer', (t) async {
    await open(t, '[["needsReply",0,0,3,3,{"sources":["text:1"]}]]', shell: true);
    await tap(t, inside('needsReply', 'Open threads'));
    await tap(t, find.textContaining('Join us for coffee?').last);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);
    expect(phone.asked, isNot(contains('markRead 2')));
    await close(t);
  });

  testWidgets('Older space reminders can reopen their space without showing deleted text on the dashboard', (t) async {
    Voice.instance.own = [room];
    final store = MemoryHangoutStore()
      ..keepMessages(room.chatRoom, [
        HangoutMessage(id: 'today', from: 'ava', name: 'Ava', text: 'Morning!', at: now.millisecondsSinceEpoch),
      ]);
    Voice.instance.putHangout(HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: store));
    final chat = Snoozed.space(room.room);
    await Snoozed.instance.snoozeMessage(chat, 'deleted', now.add(const Duration(hours: 3)), words: 'Expired message');
    await open(t, '[["followUps",0,0,12,6]]', shell: true);
    expect(inside('followUps', 'Expired message'), findsNothing);
    await tap(t, inside('followUps', 'Open thread'));
    expect(t.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.room, room.room);
    expect(Snoozed.instance.followUpAt(chat, 'deleted'), isNotNull);
    await close(t);
  });

  testWidgets('A medium live tile joins its Circle voice space once and opens the same room', (t) async {
    final circle = Circle(
      seed: 'ca' * 32,
      owner: '',
      manifest: CircleManifest(owner: '', version: 1, name: 'Drawing', spaces: [CircleSpace.make('Lounge')]),
    );
    await Circles.instance.join(circle);
    room = circle.channels.single;
    Voice.instance.putLook(room.room, ['ava']);
    Voice.instance.putHangout(
      HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: MemoryHangoutStore()),
    );
    final joined = <String>[];
    joinPressedSpace = (target) async => joined.add(target.room);
    addTearDown(resetJoinPressedSpace);
    await open(t, '[["live",0,0,5,5]]', shell: true);
    expect(inside('live', 'Drawing · Lounge'), findsOneWidget);
    await tap(
      t,
      inside('live', 'Join'),
    );
    expect(joined, [room.room]);
    expect(t.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.room, room.room);
    await close(t);
  });

  testWidgets('the seating chart previews a different Circle room before Join opens only the selected one', (t) async {
    final circle = Circle(
      seed: 'cb' * 32,
      owner: '',
      manifest: CircleManifest(
        owner: '',
        version: 1,
        name: 'Drawing',
        spaces: [CircleSpace.make('Hall'), CircleSpace.make('Lounge', order: 1)],
      ),
    );
    await Circles.instance.join(circle);
    final hall = circle.channels.first;
    room = circle.channels.last;
    Voice.instance.putLook(hall.room, ['mia']);
    addTearDown(() => Voice.instance.putLook(hall.room, []));
    Voice.instance.putLook(room.room, ['ava', 'sam']);
    Voice.instance.putHangout(
      HangoutRoom(channel: room, route: FakeRoute(FakeHub(), 'me'), name: 'Me', store: MemoryHangoutStore()),
    );
    final joined = <String>[];
    joinPressedSpace = (target) async => joined.add(target.room);
    addTearDown(resetJoinPressedSpace);
    await open(t, '[["seatingChart",0,0,12,5]]', shell: true);
    expect(inside('seatingChart', 'Drawing · Hall · 1'), findsOneWidget);
    await tap(t, by('seatingChart-mark-1'));
    expect(inside('seatingChart', 'Drawing · Lounge · 2'), findsOneWidget);
    expect(joined, isEmpty);
    expect(find.byType(HangoutScreen), findsNothing);
    await tap(t, by('seatingChart-open'));
    expect(joined, [room.room]);
    expect(t.widget<HangoutScreen>(find.byType(HangoutScreen)).channel.room, room.room);
    await close(t);
  });

  testWidgets('A full Discord room on the live tile explains its limit before attempting a connection', (t) async {
    final dir = Directory.systemTemp.createTempSync('dashboard-discord');
    final reading = Completer<void>();
    final link = helper.FakeHelper()
      ..linked = true
      ..answer = (request) => switch (request['op']) {
        'workspaces' => [
          {'id': '100', 'name': 'Book Club', 'me': '9', 'connected': true},
        ],
        'voice_channels' => reading.future.then((_) => [
          {
            'id': '300',
            'name': 'Duo',
            'limit': 2,
            'people': [
              {'id': '11', 'name': 'Ann'},
              {'id': '12', 'name': 'Ben'},
            ],
          },
        ]),
        _ => null,
      };
    final discord = AccountHelper(discordService, link: () async => link.lines, folder: dir.path);
    addTearDown(() {
      discord.dispose();
      dir.deleteSync(recursive: true);
    });
    await t.runAsync(() async {
      await discord.start(app);
      await helper.settle();
    });
    Inbox.instance = Inbox.of([discord]);
    await open(t, '[["live",0,0,12,6]]');
    final waiting = find.descendant(of: by('widget-live'), matching: find.byType(BonedList));
    final rows = find.descendant(of: waiting, matching: find.byType(GlacierPressable));
    expect(rows, findsWidgets);
    expect(t.widgetList<GlacierPressable>(rows).map((row) => row.onPressed), everyElement(isNull));
    expect(rows.hitTestable(), findsNothing);
    expect(link.ops, isNot(contains('voice_join')));
    reading.complete();
    await settle(t);
    expect(waiting, findsNothing);
    expect(inside('live', 'Ann, Ben'), findsOneWidget);
    await tap(t, inside('live', 'Book Club · Duo'));
    expect(find.textContaining('This voice channel is full'), findsOneWidget);
    expect(link.ops.where((op) => op == 'voice_channels'), hasLength(1));
    expect(link.ops, isNot(contains('voice_join')));
    await close(t);
  });

  testWidgets('A shared MMS picture renders from local bytes and goes back to its matching thread', (t) async {
    calls.parts[8321] = File('assets/art/ghost-mark.png').readAsBytesSync();
    phone.messages[1]!.single.addAll({
      'kind': 'mms',
      'parts': [
        {'id': 8321, 'type': 'image/png', 'name': 'receipt.png'},
      ],
    });
    await open(t, '[["media",0,0,12,6]]', shell: true);
    final image = find.descendant(of: by('widget-media'), matching: find.byType(Image));
    final source = t.widget<Image>(image).image as ResizeImage;
    expect((source.imageProvider as MemoryImage).bytes, calls.parts[8321]);
    await tap(t, image);
    expect(t.widget<ThreadScreen>(find.byType(ThreadScreen)).thread, 1);
    await close(t);
  });

  testWidgets('The shared media tile uses a local video thumbnail and opens the linked message', (t) async {
    const source = 'assets/art/ghost-mark.png';
    final hotel = network.chats.single;
    final message = InboxMessage(
      id: 'clip',
      text: 'Travel update',
      mine: false,
      date: now,
      media: const [InboxMedia(kind: 'video', fileId: 53, name: 'train.mp4', thumbPath: source)],
    );
    network = FakeNetwork(
      'telegram',
      'Telegram',
      [hotel],
      {
        'hotel': [message],
      },
    );
    Inbox.instance = Inbox.of([network]);
    await open(t, '[["media",0,0,12,6]]');
    final preview = find.descendant(of: by('widget-media'), matching: find.byType(Image));
    final picture = t.widget<Image>(preview).image as ResizeImage;
    expect((picture.imageProvider as FileImage).file.path, source);
    expect(network.wanted, isEmpty);
    await tap(t, preview);
    final page = t.widget<InboxChatScreen>(find.byType(InboxChatScreen));
    expect(page.chatId, 'hotel');
    expect(page.showMessage, 'clip');
    await close(t);
  });

  testWidgets('The brief and favorites empty states respect different filters and offer source settings', (t) async {
    await open(t, '[["brief",0,0,12,5,{"sources":["text:8"]}],["favorites",0,5,12,5]]');
    expect(inside('brief', 'No matching messages'), findsOneWidget);
    await tap(t, inside('favorites', 'Choose favorites'));
    expect(find.text('Widget settings'), findsOneWidget);
    expect(by('widget-source-text:1'), findsOneWidget);
    expect(phone.conversations.first['unread'], isTrue);
    await close(t);
  });

  testWidgets('Right-clicking the highlighted message resumes its edited draft once', (t) async {
    await open(t, drafts, ai: true);
    await draft(t);
    final field = find.descendant(of: by('draft'), matching: find.byType(EditableText));
    await t.enterText(field, 'After lunch');
    await settle(t);
    await t.tap(inside('brief', 'Join us for coffee?').first, buttons: kSecondaryButton);
    await settle(t);
    await tap(t, find.text('Continue draft'));
    expect(ComposerHandoff.take('text:1'), 'After lunch');
    expect(ComposerHandoff.take('text:1'), isNull);
    await close(t);
  });

  testWidgets('A no-match source search keeps previous edits and saves only the selected Circle room', (t) async {
    final circle = Circle(
      seed: 'c9' * 32,
      owner: '',
      manifest: CircleManifest(
        owner: '',
        version: 1,
        name: 'Book Club',
        spaces: [for (var i = 0; i < 10; i++) CircleSpace.make('Chapter $i', kind: SpaceKind.text, order: i)],
      ),
    );
    await Circles.instance.join(circle);
    final scope = TldrScope.circle(circle);
    scope.setEnabled(app, true);
    app.setFlag('summaries', true);
    await pumpScreen(
      t,
      await loadSheet(t),
      TldrDashboard.forScope(scope),
      app,
      size: const Size(1150, 980),
      platform: 'desktop',
    );
    final answer = Completer<String?>();
    final run = SummaryPacer.instance.run(ProfileTask.trial, () => answer.future);
    await settle(t);
    final active = t.widget<TldrSummingCard>(by('ai-thinking'));
    expect(active.count, 'Benchmark');
    expect(by('week'), findsNothing);
    answer.complete('completed');
    await t.pump();
    expect(await run, 'completed');
    await tap(t, by('sources'));
    final target = circle.channels.first;
    final input = find.byType(EditableText);
    await tap(t, by('source-${target.room}'));
    await t.enterText(input, 'Missing chapter');
    await settle(t);
    expect(find.text('Nothing found'), findsOneWidget);
    expect(find.text('Deselect all'), findsNothing);
    await tap(t, by('sources-save'));
    final hidden = app.choice('tldr_hidden_v1:${scope.key}', '');
    expect(hidden, '["${target.room}"]');
    expect(hidden, isNot(contains(target.seed)));
    await close(t);
  });

  testWidgets('The progress control distinguishes a manual summary from weekly catch-up', (t) async {
    await open(t, drafts, ai: true);
    final answer = Completer<String?>();
    final run = SummaryPacer.instance.run(ProfileTask.manual, () => answer.future);
    await settle(t);
    expect(t.widget<TldrSummingCard>(by('ai-thinking')).count, 'Summarize');
    await tap(t, by('week'));
    expect(find.text('Start weekly catch-up'), findsOneWidget);
    expect(find.byKey(const ValueKey('week-inspector')), findsNothing);
    answer.complete(null);
    await t.pump();
    expect(await run, isNull);
    app.setFlag('summaries', false);
    await tap(t, find.text('Start weekly catch-up'));
    expect(find.textContaining('Turn on summaries in Settings'), findsOneWidget);
    await close(t);
  });

  testWidgets('A partial weekly result counts only messages from successful batches', (t) async {
    final original = phone.messages[1]!.single;
    phone.messages[1] = [
      for (var i = 23; i > 0; i--)
        {
          ...original,
          'id': i + 100,
          'body': 'Note $i',
          'date': now.subtract(Duration(minutes: 25 - i)).millisecondsSinceEpoch,
        },
    ];
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method == 'summarize' && (args['text'] as String).contains('Note 23')) return 'The last three plans';
      return null;
    };
    await open(t, drafts, ai: true);
    await tap(t, by('week'));
    await tap(t, find.text('Start weekly catch-up'));
    await t.pump(SummaryPacer.maxBackgroundRest);
    await settle(t);
    final row = find.byKey(const ValueKey('week-row-text:1'));
    expect(find.descendant(of: row, matching: find.text('The last three plans')), findsOneWidget);
    await tap(t, row);
    expect(find.textContaining('3 of 23 summarized'), findsOneWidget);
    await close(t);
  });

  testWidgets('The brief discloses when desktop summaries are shared with a paired device', (t) async {
    app
      ..setFlag('summaries', true)
      ..setFlag(SummarySync.sendKey, true);
    final sync = SummarySync(desktop: true, account: () => 'offline', send: (_) async => true)..start(app);
    SummarySync.debugInstance = sync;
    addTearDown(() {
      SummarySync.debugInstance = null;
      sync.dispose();
    });
    final original = phone.messages[1]!.single;
    phone.messages[1]!.add({
      ...original,
      'id': 9,
      'body': 'My train is early',
      'date': now.subtract(const Duration(minutes: 3)).millisecondsSinceEpoch,
    });
    LocalAi.debugCalls = (method, args) async => switch (method) {
      'status' => 'available',
      'summarize' => 'Kai would like to meet for coffee.',
      _ => null,
    };
    await open(t, drafts, ai: true);
    expect(inside('brief', 'Kai would like to meet for coffee.'), findsOneWidget);
    expect(find.text('Summaries from your devices'), findsOneWidget);
    expect(find.text('Summaries stay on this device'), findsNothing);
    await close(t);
  });

  testWidgets('The daily brief waits for a paired desktop before falling back to local summaries', (t) async {
    app
      ..setFlag('summaries', true)
      ..setFlag(SummarySync.receiveKey, true);
    final sync = SummarySync(desktop: false, account: () => 'offline', send: (_) async => fail('unexpected upload'))
      ..start(app);
    SummarySync.debugInstance = sync;
    addTearDown(() {
      SummarySync.debugInstance = null;
      sync.dispose();
    });
    final original = phone.messages[1]!.single;
    phone.messages[1]!.add({
      ...original,
      'id': 9,
      'body': 'My train is early',
      'date': now.subtract(const Duration(minutes: 3)).millisecondsSinceEpoch,
    });
    var local = 0;
    LocalAi.debugCalls = (method, args) async {
      if (method == 'status') return 'available';
      if (method != 'summarize') return null;
      local++;
      return 'Kai would like to meet for coffee.';
    };
    await open(t, drafts, ai: true);
    final card = t.widget<TldrSummingCard>(by('ai-thinking'));
    expect(card.words, 'Daily brief');
    expect(card.count, '1 of 1');
    expect(local, 0);
    await t.pump(SummarySync.desktopGrace);
    await settle(t);
    expect(local, 1);
    expect(inside('brief', 'Kai would like to meet for coffee.'), findsOneWidget);
    expect(by('ai-thinking'), findsNothing);
    await close(t);
  });

  testWidgets('Closing the weekly inspector keeps a waiting history scan visible until the phone responds', (t) async {
    await open(t, drafts, ai: true);
    calls.pauseHistory = Completer<void>();
    await tap(t, by('week'));
    await tap(t, find.text('Start weekly catch-up'));
    expect(find.byKey(const ValueKey('week-inspector')), findsOneWidget);
    await t.tapAt(const Offset(20, 20));
    await settle(t);
    expect(find.byKey(const ValueKey('week-inspector')), findsNothing);
    final card = t.widget<TldrSummingCard>(by('ai-thinking'));
    expect(card.words, 'Weekly catch-up');
    expect(card.count, isNull);
    expect(card.share, 0);
    calls.pauseHistory!.complete();
    await t.pump(SummaryPacer.maxBackgroundRest);
    await settle(t);
    expect(by('ai-thinking'), findsNothing);
    await tap(t, by('week'));
    expect(find.text('Start weekly catch-up'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('choice-menu')), matching: find.text('Weekly catch-up')), findsOneWidget);
    await close(t);
  });
}
