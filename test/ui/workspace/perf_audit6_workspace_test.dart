// A loaded machine takes its time over 300 channels; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/workspace_layout.dart';
import 'package:ghost_messaging/market/market_state.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart' show GhostPlugin;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/plugins_page/catalog_art.dart';
import 'package:ghost_messaging/ui/plugins_page/plugin_cards.dart' show PluginCard;
import 'package:ghost_messaging/ui/plugins_page/plugins_page.dart';
import 'package:ghost_messaging/ui/shell/shell.dart' show AppShell;
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart';
import 'package:glacier/glacier.dart' show GlacierFocusRing;

import '../../inbox/inbox_account_helper_test.dart' show FakeHelper;
import '../../inbox/inbox_account_helper_test.dart' as helper show settle;
import '../../support/hover.dart';
import '../../support/list_harness.dart';
import '../../support/market_fakes.dart';

/// The sixth performance audit, batch "workspace": what a Discord server's (a Slack workspace's) list does for a word
/// from somewhere else, what finding a listed channel by its id costs, how much of the Plugins page is painted when the
/// pointer comes over one card, and what a search of it splits. Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

double _median(List<int> micros) => (([...micros]..sort())[micros.length ~/ 2]).toDouble();

const _t0 = 1763200000000;
const _big = {'id': '100', 'name': 'Big server', 'me': '9', 'my_name': 'Matt', 'connected': true};
const _small = {'id': '200', 'name': 'Small server', 'me': '9', 'my_name': 'Matt', 'connected': true};

String _id(int i) => 'guild:100:$i';
Key _row(int i) => ValueKey('workspace-chat-${_id(i)}');

/// Channel [i] of the big server as Discord lists it: twenty-five to a category, every tenth a thread of the one
/// before it.
Map<String, Object?> _channel(int i) => {
      'id': _id(i), 'name': 'channel-$i', 'member': true, //
      'category': 'Category ${i ~/ 25}', 'category_id': 'cat${i ~/ 25}', 'category_position': i ~/ 25, 'position': i % 25,
      if (i % 10 == 9) ...{'thread': true, 'parent': _id(i - 1), 'parent_name': 'channel-${i - 1}'},
    };

/// The same said as a chat, as a channel with something in it is.
Map<String, Object?> _said(int i, [Map<String, Object?> more = const {}]) =>
    {'ev': 'chat', 'title': 'Big server › #channel-$i', 'group': true, 'team': '100', 'kind': 'channel', ..._channel(i), ...more};

Map<String, Object?> _message(int i, String id, String text) => {
      'ev': 'message', 'chat': _id(i), 'group': true, 'id': id, 'from': '42', 'name': 'Aya', 'mine': false, //
      'ts': _t0 + 9000000, 'text': text, 'media': const <Object?>[],
    };

/// Discord signed in with a server of [channels] channels, the first [said] of them said as chats, and a second of
/// one. [answer] goes before what is made up here; null leaves it to that.
Future<(AccountHelper, FakeHelper)> _guild(Directory dir, {int channels = 300, int said = 150, Object? Function(Map<String, Object?> r)? answer}) async {
  final link = FakeHelper()..linked = true;
  link.answer = (r) =>
      answer?.call(r) ??
      switch (r['op']) {
        'workspaces' => [_big, _small],
        'channels' => r['team'] == '100'
            ? [for (var i = 0; i < channels; i++) _channel(i)]
            : [
                {'id': 'guild:200:1', 'name': 'lobby', 'member': true, 'position': 0},
              ],
        'voice_channels' => r['team'] == '100'
            ? [
                for (var i = 0; i < 4; i++) {'id': '90$i', 'name': 'Voice $i', 'category': 'Category 0', 'category_id': 'cat0', 'category_position': 0, 'position': i},
              ]
            : const [],
        _ => null,
      };
  final n = AccountHelper(discordService, link: () async => link, folder: dir.path);
  await n.start(AppState());
  await helper.settle();
  for (var i = 0; i < said; i++) {
    link.event(_said(i));
  }
  await helper.settle();
  return (n, link);
}

/// What a workspace's page did while [during] ran: its list worked out, listed channels gone through, rows rebuilt.
Future<({int lists, int read, int rows, int micros})> _paged(Future<void> Function() during) async {
  var rows = 0;
  final lists = workspaceListsMade, read = AccountHelper.debugListedRead, was = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (e, _) {
    if (e.widget is WorkspaceChatTile) rows++;
  };
  final watch = Stopwatch()..start();
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = was;
  }
  return (lists: workspaceListsMade - lists, read: AccountHelper.debugListedRead - read, rows: rows, micros: watch.elapsedMicroseconds);
}

/// The plugins' cards on the page.
final _cards = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('plugins-card-'));

/// What was painted of the Plugins page while [during] ran: render objects (a layer put in as it was last drawn,
/// unpainted, is none), how many cards those were of, counted anew each frame, and the spotlight's backdrop.
Future<({int objects, int cards, int backdrops})> _painted(Future<void> Function() during) async {
  var objects = 0, cards = 0;
  RenderObject? page;
  Duration? frame;
  // The cards of this frame that were not painted yet.
  final left = <RenderObject>{};
  final backdrops = SpotlightBackdrop.debugPaints, was = debugOnProfilePaint;
  debugOnProfilePaint = (o) {
    if (o.isRepaintBoundary && !o.debugNeedsPaint) return;
    page ??= find.byType(PluginsPage).evaluate().firstOrNull?.renderObject;
    if (frame != (frame = SchedulerBinding.instance.currentFrameTimeStamp)) left.addAll([for (final card in _cards.evaluate()) card.renderObject!]);
    RenderObject? card;
    for (RenderObject? p = o; p != null; p = p.parent) {
      if (left.contains(p)) card = p;
      if (!identical(p, page)) continue;
      objects++;
      if (left.remove(card)) cards++;
      return;
    }
  };
  try {
    await during();
  } finally {
    debugOnProfilePaint = was;
  }
  return (objects: objects, cards: cards, backdrops: SpotlightBackdrop.debugPaints - backdrops);
}

/// What is drawn on the screen at [at]: a pixel's red, green, blue and alpha.
Future<List<int>> _drawnAt(WidgetTester tester, Offset at) async => (await tester.runAsync(() async {
      final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
      final image = await layer.toImage((at * tester.view.devicePixelRatio) & const Size(1, 1));
      final bytes = (await image.toByteData())!;
      image.dispose();
      return bytes.buffer.asUint8List().toList();
    }))!;

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() {
    ListPhone(const []).install();
    dir = Directory.systemTemp.createTempSync('perf-audit6-workspace');
  });
  tearDown(() {
    Inbox.instance = null;
    dir.deleteSync(recursive: true);
  });

  group('spaces23: finding a listed channel by its id', () {
    test('each of a server\'s 300, half of them with a chat', () async {
      final (n, _) = await _guild(dir);
      addTearDown(n.dispose);
      final ids = [for (final ch in await n.channels('100')) ch.chatId];
      expect(ids, [for (var i = 0; i < 300; i++) _id(i)]);
      AccountHelper.debugListedRead = 0;
      for (final (i, id) in ids.indexed) {
        expect(n.channelOf(id)?.name, 'channel-$i');
      }
      perf('spaces23', 'listed channels gone through to find each of a server\'s 300 channels once', AccountHelper.debugListedRead, 'channels');
      expect(AccountHelper.debugListedRead, lessThanOrEqualTo(300));
      AccountHelper.debugListedRead = 0;
      final micros = <int>[];
      for (var round = 0; round < 100; round++) {
        final watch = Stopwatch()..start();
        for (final id in ids) {
          n.channelOf(id);
        }
        micros.add(watch.elapsedMicroseconds);
      }
      perf('spaces23', 'listed channels gone through to find each of them 100 times more', AccountHelper.debugListedRead, 'channels');
      expect(AccountHelper.debugListedRead, 0);
      perf('spaces23', 'noisy timing: finding each of the 300 once, the median of those 100 rounds (debug build)', _median(micros), 'microseconds');
    });

    test('one listed twice, one in two servers, and a list read again', () async {
      var topic = 'as first listed';
      final (n, link) = await _guild(dir, said: 0, answer: (r) => switch ((r['op'], r['team'])) {
            ('channels', '100') => [
                {'id': 'guild:100:1', 'name': 'general', 'topic': 'the first', 'member': true},
                {'id': 'guild:100:2', 'name': 'quiet', 'topic': 'the first', 'member': true},
                {'id': 'guild:100:1', 'name': 'general', 'topic': 'the last', 'member': true},
                {'id': 'guild:100:2', 'name': 'quiet', 'topic': 'the last', 'member': true},
                {'id': 'shared', 'name': 'shared', 'topic': 'the big server\'s', 'member': true},
                {'id': 'guild:100:3', 'name': 'news', 'topic': topic, 'member': true},
              ],
            ('channels', _) => [
                {'id': 'shared', 'name': 'shared', 'topic': 'the small server\'s', 'member': true},
              ],
            _ => null,
          });
      addTearDown(n.dispose);
      expect(n.channelOf(_id(1)), isNull, reason: 'nothing is listed yet');
      await n.channels('200');
      await n.channels('100');
      link.event({'ev': 'chat', 'id': _id(1), 'title': '#general', 'group': true, 'team': '100', 'kind': 'channel', 'name': 'general', 'member': true});
      await helper.settle();
      expect(n.channelOf(_id(1))!.topic, 'the last', reason: 'one with a chat is as the last of its server\'s list has it');
      expect(n.channelOf(_id(2))!.topic, 'the first', reason: 'one without is the first found');
      expect(n.channelOf('shared')!.topic, 'the small server\'s', reason: 'the server listed first comes first');
      expect(n.channelOf(_id(3))!.topic, 'as first listed');
      expect(n.channelOf(_id(4)), isNull);
      // The list read again, as it is once something was muted there: the new one is what is looked in.
      topic = 'as listed again';
      link.event({'ev': 'muted', 'team': '100'});
      await helper.settle();
      expect(n.channelOf(_id(3))!.topic, 'as listed again');
      expect(n.channelOf(_id(1))!.topic, 'the last');
    });
  });

  group('spaces23: a server\'s list on the screen', () {
    /// The big server's page beside a second network with nothing to do with it.
    Future<(AccountHelper, FakeHelper, AccountHelper, AppState)> open(WidgetTester tester, {int channels = 300, int said = 150, Object? Function(Map<String, Object?> r)? answer}) async {
      final (n, link) = (await tester.runAsync(() => _guild(dir, channels: channels, said: said, answer: answer)))!;
      final other = AccountHelper(slackService, link: () async => null, folder: '${dir.path}/other');
      Inbox.instance = Inbox.of([n, other]);
      final app = AppState();
      n.listStore = app;
      await pumpScreen(tester, await loadSheet(tester), WorkspaceScreen(network: n, workspace: '100'), app, size: const Size(340, 860), platform: 'desktop', theme: 'dark');
      await tester.runAsync(helper.settle);
      await settle(tester);
      expect(find.byKey(_row(0)), findsOneWidget);
      return (n, link, other, app);
    }

    Future<void> close(WidgetTester tester, AccountHelper n, AccountHelper other) async {
      n.flush();
      n.dispose();
      other.dispose();
      await tester.pumpWidget(const SizedBox());
    }

    testWidgets('300 channels: 5 words from another network and 5 from the helper store, a frame after each', (tester) async {
      final (n, link, other, _) = await open(tester);
      Future<void> elsewhere() async {
        for (var i = 0; i < 5; i++) {
          other.notifyListeners();
          await tester.pump();
          HelperStore.instance.notifyListeners();
          await tester.pump();
        }
      }

      final once = await _paged(elsewhere);
      perf('spaces23', 'times the server\'s list was worked out for 10 words from elsewhere, a frame after each', once.lists, 'lists');
      perf('spaces23', 'listed channels gone through for those 10', once.read, 'channels');
      perf('spaces23', 'channel rows rebuilt for those 10 (only the rows on the screen are ever built)', once.rows, 'rows');
      expect((once.lists, once.read), (0, 0));
      final micros = <int>[for (var round = 0; round < 5; round++) (await _paged(elsewhere)).micros];
      perf('spaces23', 'noisy timing: those 10 frames whole, the median of 5 rounds (debug build)', _median(micros), 'microseconds');

      // A word of the server's own: its list is worked out again, for that frame.
      final own = await _paged(() async {
        link.event(_message(7, 'm1', 'Hello'));
        await tester.runAsync(helper.settle);
        await tester.pump();
      });
      expect(tester.widget<WorkspaceChatTile>(find.byKey(_row(7))).unread, 1);
      perf('spaces23', 'times the list was worked out for one message in one of its channels', own.lists, 'lists');
      perf('spaces23', 'listed channels gone through for that message', own.read, 'channels');
      expect((own.lists, own.read), (1, 0));
      await close(tester, n, other);
    });

    testWidgets('what changes there is on the page at its next frame, and every row is made anew', (tester) async {
      final thirty = [for (var i = 0; i < 30; i++) _channel(i)];
      var people = <Object?>[];
      final servers = [_big, _small];
      final (n, link, other, app) = await open(tester, channels: 30, said: 10, answer: (r) => switch ((r['op'], r['team'])) {
            ('workspaces', _) => [...servers],
            ('channels', '100') => [...thirty],
            ('voice_channels', '100') => [
                {'id': '900', 'name': 'Lounge', 'category_position': -1, 'position': 0, 'people': people},
              ],
            _ => null,
          });
      Future<void> heard() async {
        await tester.runAsync(helper.settle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      WorkspaceChatTile row(int i) => tester.widget<WorkspaceChatTile>(find.byKey(_row(i)));
      double top(int i) => tester.getTopLeft(find.byKey(_row(i))).dy;

      // A word from elsewhere: nothing on the page is another, and it stays as it was drawn.
      final was = row(1), beside = row(2);
      other.notifyListeners();
      await tester.pump(const Duration(milliseconds: 16));
      expect(identical(row(1), was), isTrue);
      expect((row(1).name, row(1).unread, row(1).muted), ('channel-1', 0, false));

      // Something said in a channel, and read again. Every row is made anew with its own (what they do and whether they
      // are chosen is this build's).
      link.event(_message(1, 'm1', 'Hello'));
      await heard();
      expect(row(1).unread, 1);
      expect(identical(row(2), beside), isFalse);
      await tester.runAsync(() => n.markRead(_id(1)));
      await heard();
      expect(row(1).unread, 0);

      // Renamed, made, and a thread put under its channel.
      link.event(_said(2, {'name': 'renamed', 'title': '#renamed'}));
      link.event({..._said(1), 'id': _id(70), 'name': 'brand-new', 'title': '#brand-new', 'position': 1});
      link.event({..._said(1), 'id': _id(71), 'name': 'side talk', 'title': 'side talk', 'thread': true, 'parent': _id(1), 'parent_name': 'channel-1'});
      await heard();
      expect(find.text('renamed'), findsOneWidget);
      expect(find.text('channel-2'), findsNothing);
      expect(find.text('brand-new'), findsOneWidget);
      expect(find.text('side talk'), findsOneWidget);
      expect(tester.getTopLeft(find.text('side talk')).dy, inExclusiveRange(top(1), top(2)));

      // Archived in Uplink: kept with the app's choices, and the network says nothing of it.
      n.setLocal('archived', _id(70), true);
      other.notifyListeners();
      await heard();
      expect(find.text('brand-new'), findsNothing);
      n.setLocal('archived', _id(70), false);
      other.notifyListeners();
      await heard();
      expect(find.text('brand-new'), findsOneWidget);

      // The whole server muted in Discord, and unmuted. Channel 12 is listed and has no chat.
      expect(row(12).muted, isFalse);
      servers[0] = {..._big, 'muted': true};
      link.event({'ev': 'muted', 'team': '100'});
      await heard();
      expect(row(12).muted, isTrue);
      servers[0] = _big;
      link.event({'ev': 'muted', 'team': '100'});
      await heard();
      expect(row(12).muted, isFalse);

      // Someone comes into the voice channel, and goes.
      expect(find.text('Ann Lee'), findsNothing);
      people = [
        {'id': '11', 'name': 'Ann Lee'},
      ];
      link.event({'ev': 'voice_states', 'team': '100'});
      await heard();
      expect(find.text('Ann Lee'), findsOneWidget);
      people = [];
      link.event({'ev': 'voice_states', 'team': '100'});
      await heard();
      expect(find.text('Ann Lee'), findsNothing);

      // Arranged by the person: moved, moved again with nothing else said, and back to Discord's own order.
      final layouts = WorkspaceLayouts.of(app);
      final layout = layouts.layoutOf('discord:100');
      List<LayoutGroup> drawn() => layout.arrange([for (var i = 0; i < 10; i++) if (i % 10 != 9) LayoutItem(id: _id(i), group: 'cat0', groupName: 'Category 0', groupPosition: 0, position: i, name: 'channel-$i')]);
      expect(top(3), greaterThan(top(1)));
      layout.move(drawn(), _id(3), 'cat0', before: _id(0));
      layouts.save('discord:100');
      await heard();
      expect(top(3), lessThan(top(0)));
      layout.move(drawn(), _id(4), 'cat0', before: _id(3));
      layouts.save('discord:100');
      await heard();
      expect(top(4), lessThan(top(3)));
      layout.reset();
      layouts.save('discord:100');
      await heard();
      expect([top(0), top(1), top(3), top(4)], orderedEquals([top(0), top(1), top(3), top(4)]..sort()));

      // A folded category is folded over the same list, and opened.
      await tester.tap(find.text('CATEGORY 0'));
      await tester.pump();
      // Its rows close up first.
      await settle(tester);
      expect(find.byKey(_row(1)), findsNothing);
      await tester.tap(find.text('CATEGORY 0'));
      await tester.pump();
      expect(find.byKey(_row(1)), findsOneWidget);

      // Another server on the same page, and back.
      final sheet = await loadSheet(tester);
      Future<void> show(String server) async {
        await pumpScreen(tester, sheet, WorkspaceScreen(network: n, workspace: server), app, size: const Size(340, 860), platform: 'desktop', theme: 'dark');
        await heard();
      }

      await show('200');
      expect(find.text('lobby'), findsOneWidget);
      expect(find.byKey(_row(1)), findsNothing);
      await show('100');
      expect(find.text('lobby'), findsNothing);
      expect(find.byKey(_row(1)), findsOneWidget);
      await close(tester, n, other);
    });
  });

  group('spaces24: the Plugins page', () {
    late MarketState market;
    late AppState state;
    final oldInstalled = InstalledPlugins.instance, oldMarket = MarketState.instance, oldRegistry = PluginRegistry.instance;
    setUp(() {
      PluginRegistry.instance = PluginRegistry(shippedPlugins);
      market = marketOver(FakeRelay(), Directory('${dir.path}/market'));
      MarketState.instance = market;
      state = AppState();
    });
    tearDown(() {
      InstalledPlugins.instance = oldInstalled;
      MarketState.instance = oldMarket;
      PluginRegistry.instance = oldRegistry;
    });

    /// The catalog as the rail opens it, on a computer: what was painted in the forty frames after its first, while the
    /// spotlight's cards come in.
    Future<({int objects, int cards, int backdrops})> catalog(WidgetTester tester, {required String theme}) async {
      InstalledPlugins.instance = await installedFor(state, Directory('${dir.path}/plugins'));
      state.setTheme(theme);
      await pumpScreen(tester, await loadSheet(tester), const AppShell(), state, size: const Size(1280, 860), platform: 'desktop', theme: theme);
      await tester.tap(_key('rail-more'));
      await settle(tester);
      await tester.tap(_key('rail-plugins'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final coming = await _painted(() async {
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      await settle(tester);
      expect(_key('plugins-card-humancheck'), findsOneWidget);
      return coming;
    }

    /// The pointer comes over the card of [plugin] and stays: ten frames of 16 ms.
    Future<({int objects, int cards, int backdrops})> hover(WidgetTester tester, String plugin) async {
      final card = _key('plugins-card-$plugin');
      await tester.ensureVisible(card);
      // Until the scrollbar has faded, too.
      await settle(tester);
      await settle(tester);
      await settle(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      final rest = await _painted(() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      expect(rest.objects, 0, reason: 'at rest nothing of the page is painted');
      final out = await _painted(() async {
        await mouse.moveTo(tester.getCenter(card));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      await mouse.removePointer();
      await settle(tester);
      return out;
    }

    /// The pointer over one card draws that one again, once a frame at most, and none of the others; and few enough
    /// [objects] in all.
    void onlyOne(({int objects, int cards, int backdrops}) painted, {required int objects}) {
      expect(painted.cards, inInclusiveRange(1, 10));
      expect(painted.objects, lessThan(objects));
    }

    /// The first plugin in the grid under the spotlight.
    String inGrid(WidgetTester tester) => tester
        .widgetList(_cards)
        .map((w) => (w.key! as ValueKey<String>).value.substring('plugins-card-'.length))
        .firstWhere((id) => !featuredPlugins.contains(id));

    for (final theme in ['dark', 'light']) {
      testWidgets('the pointer comes over one card of the catalog, $theme', (tester) async {
        final coming = await catalog(tester, theme: theme);
        perf('spaces24', 'render objects painted in the 40 frames after the catalog opened, $theme look', coming.objects, 'objects');
        expect(coming.objects, lessThan(8000));
        perf('spaces24', 'cards on the catalog, $theme look', _cards.evaluate().length, 'cards');
        final grid = await hover(tester, inGrid(tester));
        perf('spaces24', 'cards painted as the pointer comes over one card of the grid, over 10 frames, $theme look', grid.cards, 'card paints');
        perf('spaces24', 'render objects painted as the pointer comes over one card of the grid, 10 frames, $theme look', grid.objects, 'objects');
        perf('spaces24', 'times the spotlight\'s backdrop was painted for it, $theme look', grid.backdrops, 'paints');
        onlyOne(grid, objects: 2500);
        final small = await hover(tester, featuredPlugins[1]);
        perf('spaces24', 'cards painted as the pointer comes over a small spotlight card, over 10 frames, $theme look', small.cards, 'card paints');
        perf('spaces24', 'render objects painted as the pointer comes over a small spotlight card, 10 frames, $theme look', small.objects, 'objects');
        perf('spaces24', 'times the spotlight\'s backdrop was painted for that, $theme look', small.backdrops, 'paints');
        onlyOne(small, objects: 2500);
        final lead = await hover(tester, featuredPlugins.first);
        perf('spaces24', 'cards painted as the pointer comes over the spotlight\'s large card, over 10 frames, $theme look', lead.cards, 'card paints');
        perf('spaces24', 'render objects painted as the pointer comes over the spotlight\'s large card, 10 frames, $theme look', lead.objects, 'objects');
        perf('spaces24', 'times its own backdrop was painted for that, $theme look', lead.backdrops, 'paints');
        onlyOne(lead, objects: 2500);
      });
    }

    testWidgets('the pointer comes over one card of the shelves, Sharp look', (tester) async {
      InstalledPlugins.instance = await installedFor(state, Directory('${dir.path}/plugins'));
      state.set('look', 'sharp');
      await pumpScreen(tester, await loadSheet(tester), PluginsPage(registry: PluginRegistry.instance, market: market), state, size: const Size(1180, 860), platform: 'desktop');
      final cards = find.byType(PluginCard);
      final id = tester.widget<PluginCard>(cards.first).plugin.id;
      perf('spaces24', 'cards on the shelves page, Sharp look', cards.evaluate().length, 'cards');
      final one = await hover(tester, id);
      perf('spaces24', 'cards painted as the pointer comes over one card of the shelves, over 10 frames, Sharp look', one.cards, 'card paints');
      perf('spaces24', 'render objects painted as the pointer comes over one card of the shelves, 10 frames, Sharp look', one.objects, 'objects');
      onlyOne(one, objects: 6500);
    });

    testWidgets('a card has the pointer\'s ground and stays where it is, is ringed past its own edge with the keyboard, and says it is added', (tester) async {
      await catalog(tester, theme: 'dark');
      final card = _key('plugins-card-${inGrid(tester)}');
      await tester.ensureVisible(card);
      await settle(tester);
      final words = find.descendant(of: card, matching: find.byType(Text)).first;
      final at = tester.getTopLeft(words);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(card));
      await settle(tester);
      expect(tester.getTopLeft(words), at);
      expect(hoverGround(card), tester.getRect(card));
      await mouse.moveTo(Offset.zero);
      await settle(tester);
      expect(tester.getTopLeft(words), at);
      expect(hoverGround(card), isNull);
      await mouse.removePointer();

      // The ring stands two points outside the card and is two points wide: between the cards, where only it is drawn.
      final beside = tester.getRect(card).centerLeft - const Offset(3, 0);
      final bare = await _drawnAt(tester, beside);
      final focus = FocusManager.instance, node = Focus.of(tester.element(find.descendant(of: card, matching: find.byType(GlacierFocusRing)).first));
      focus.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => focus.highlightStrategy = FocusHighlightStrategy.automatic);
      node.requestFocus();
      await settle(tester);
      expect(await _drawnAt(tester, beside), isNot(bare));
      node.unfocus();
      await settle(tester);
      expect(await _drawnAt(tester, beside), bare);

      await tester.ensureVisible(_key('plugins-add-humancheck'));
      await settle(tester);
      await tester.tap(_key('plugins-add-humancheck'));
      await settle(tester);
      expect(_key('plugins-added-humancheck'), findsOneWidget);
      expect(_key('plugins-add-humancheck'), findsNothing);
    });

    testWidgets('a six-letter search, letter by letter', (tester) async {
      await catalog(tester, theme: 'dark');
      final field = find.descendant(of: _key('market-search'), matching: find.byType(EditableText));
      List<String> found() => [
            for (final e in _cards.evaluate()) (e.widget.key! as ValueKey<String>).value.substring('plugins-card-'.length),
          ];
      final all = found();
      pluginQueriesSplit = 0;
      for (var i = 1; i <= 6; i++) {
        final query = 'record'.substring(0, i);
        await tester.enterText(field, query);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        // What is found is what each plugin says of itself.
        expect(found().toSet(), {for (final p in marketPlugins(PluginRegistry.instance, market)) if (pluginMatches(p, query)) p.id}, reason: query);
        pluginQueriesSplit -= marketPlugins(PluginRegistry.instance, market).length;
      }
      perf('spaces24', 'plugins on the catalog that is searched', marketPlugins(PluginRegistry.instance, market).length, 'plugins');
      perf('spaces24', 'times the query was split into its words while six letters were typed', pluginQueriesSplit, 'times');
      expect(pluginQueriesSplit, 6);
      await tester.enterText(field, 'zzzz');
      await settle(tester);
      expect(found(), isEmpty);
      expect(find.text('Nothing called “zzzz”.'), findsOneWidget);
      // Nothing but spaces and marks is no word: the first is no search, the second finds nothing.
      await tester.enterText(field, '  ');
      await settle(tester);
      expect(found(), all);
      await tester.enterText(field, '?!');
      await settle(tester);
      expect(found(), isEmpty);
    });

    test('noisy timing: 100 plugins against a six-letter query', () {
      final shipped = PluginRegistry.instance.plugins.toList();
      final hundred = <GhostPlugin>[for (var i = 0; i < 100; i++) shipped[i % shipped.length]];
      List<int> timed(int Function() once) {
        for (var i = 0; i < 10; i++) {
          once();
        }
        return [
          for (var i = 0; i < 50; i++)
            () {
              final watch = Stopwatch()..start();
              once();
              return watch.elapsedMicroseconds;
            }(),
        ];
      }

      final each = timed(() => hundred.where((p) => pluginMatches(p, 'record')).length);
      perf('spaces24', 'noisy timing: 100 plugins searched, the query split for each, the median of 50 (debug build)', _median(each), 'microseconds');
      final once = timed(() => hundred.where(pluginMatcher('record')).length);
      perf('spaces24', 'noisy timing: the same 100 searched, the query split once, the median of 50 (debug build)', _median(once), 'microseconds');
      for (final query in ['record', 'a', 'voice mail', 'zzzz', '?!']) {
        expect(hundred.where(pluginMatcher(query)).toList(), hundred.where((p) => pluginMatches(p, query)).toList(), reason: query);
      }
    });
  });
}
