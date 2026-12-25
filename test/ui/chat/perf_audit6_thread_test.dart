import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart' show SliverMultiBoxAdaptorParentData;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/reaction_usage.dart';
import 'package:ghost_messaging/chat/reactions.dart' show reactionChoices;
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/emoji/emoji_data.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/chat/links.dart';
import 'package:ghost_messaging/plugins/actions.dart';
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/store_build.dart';
import 'package:ghost_messaging/ui/chat/chat_rail.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap, dayHeading;
import 'package:ghost_messaging/ui/chat/emoji_picker.dart';
import 'package:ghost_messaging/ui/chat/link_cards.dart';
import 'package:ghost_messaging/ui/chat/message_hover_bar.dart';
import 'package:ghost_messaging/ui/chat/message_line.dart';
import 'package:ghost_messaging/ui/chat/skeleton.dart' show SkeletonChat;
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/vault/exchange.dart' show VaultCard;
import 'package:glacier/glacier.dart' show TokenSheet;

import '../../support/chat_vault.dart';
import '../../support/list_harness.dart';
import '../../support/profile_actions.dart';

/// The sixth front-end performance audit, batch "thread": what a conversation's screen works out again at each build
/// (lib/ui/chat/thread.dart, the plugins under its messages, the quick reactions, the Dial-Up transcript, the emoji
/// picker's search). Each measure is a count, printed as `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// A phone made up for these tests: each conversation's messages as `messages` gives them (newest first), what `e2e`
/// answers where it answers anything, and a hold on `messages` so its answer can come a frame after `e2e`'s.
class _Phone {
  final messages = <int, List<Map<String, Object?>>>{};

  /// What `e2e` answers of the one person; null, nothing (as test/support/list_harness.dart's phone).
  Map<String, Object?>? e2e;
  int e2eAsked = 0;

  /// `messages` waits for this, where it is set.
  Completer<void>? hold;

  void install() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'status':
          return const {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
        case 'messages':
          final waiting = hold;
          if (waiting != null) await waiting.future;
          return [...?messages[(args['thread'] as num).toInt()]];
        case 'e2e':
          e2eAsked++;
          final said = e2e;
          return said == null ? null : {'address': args['address'], ...said};
        case 'prefs':
          return <String, String>{};
        case 'ghostPeers':
        case 'netSmsAvailable':
          return false;
        default:
          return null;
      }
    });
  }
}

final _base = DateTime(2026, 11, 17, 9);

/// What message [i] of a made-up conversation says: one in ten has a link, one a day and a time, one an iPhone's
/// "(sent with Slam)".
String _bodyOf(int i) => switch (i % 10) {
      3 => 'Have a look at https://example.com/page/$i when you can',
      5 => 'Dinner on Friday at 7? (line $i)',
      7 => 'Well done number $i (sent with Slam)',
      _ => 'Text $i, long enough to take a line or two of the bubble',
    };

/// [count] texts with [address], newest first, a minute apart from [from]; every other one the person's own.
List<Map<String, Object?>> _texts(int thread, int count, {required String address, String Function(int i) body = _bodyOf, DateTime? from, bool allIncoming = false}) => [
      for (var i = count - 1; i >= 0; i--)
        {
          'id': thread * 10000 + i,
          'kind': 'sms',
          'address': address,
          'body': body(i),
          'date': (from ?? _base).millisecondsSinceEpoch + i * 60000,
          'outgoing': !allIncoming && i.isOdd,
          'state': !allIncoming && i.isOdd ? 'delivered' : 'received',
          'read': true,
        },
    ];

/// How many times [ThreadScreen] was built again while [during] ran.
Future<int> _threadBuilds(Future<void> Function() during) async {
  var n = 0;
  debugOnRebuildDirtyWidget = (e, once) {
    if (e.widget is ThreadScreen) n++;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return n;
}

/// The keys of the bubbles' rows that are built now (near the screen), as 'kind:id'.
List<String> _rowKeys(WidgetTester tester) => [
      for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('row-'), skipOffstage: false).evaluate())
        ((e.widget.key! as ValueKey<String>).value).substring(4),
    ];

/// The plugins as the app ships them, with the switches' mark and each asking whether a plugin is on counted, Quick
/// actions on a clock of the test's, one more plugin that counts each time it is asked what goes under a message, and
/// one with a switch of its own.
class _Registry extends PluginRegistry {
  _Registry(this.under, this.own, DateTime Function() now)
      : super([
          for (final p in shippedPlugins)
            if (!StoreBuild.leavesOutPlugin(p.id)) p is ActionsPlugin ? ActionsPlugin(now: now) : p,
          under,
          own,
        ]);
  final _UnderCounter under;
  final _OwnSwitch own;
  int switchesAsked = 0, onAsked = 0;

  @override
  String switches(PluginStore store) {
    switchesAsked++;
    return super.switches(store);
  }

  @override
  bool isOn(GhostPlugin plugin, PluginStore store) {
    onAsked++;
    return super.isOn(plugin, store);
  }
}

class _UnderCounter extends UplinkPlugin {
  _UnderCounter() : super(id: 'perfunder', name: 'Counts', onByDefault: true);
  int asked = 0;

  /// The tags the last message asked about came with.
  TagSet tags = TagSet.none;

  @override
  String get description => 'Counts each time a message is asked about.';

  @override
  List<SlotFill> get slots => [
        Slots.underMessage.fill((context, place, prefs) {
          asked++;
          tags = place.tags;
          return const [];
        }),
      ];
}

/// A plugin whose switch is its own, as a network's is: it moves with no choice written and nobody told. While it is
/// on, every message is tagged.
class _OwnSwitch extends UplinkPlugin implements OwnSwitch {
  _OwnSwitch() : super(id: 'perfown', name: 'Own switch');

  @override
  bool on = false;

  @override
  Future<void> turn(bool to) async => on = to;

  @override
  String get description => 'Tags every message while it is on.';

  @override
  List<Classifier> get classifiers => [(facts) => const [Tag('perfown')]];
}

/// The friends list, with each read of it as a list shows it ([Buddies.shownFriends]) and each asking whether an
/// address is someone blocked counted.
class _Buddies extends ProfileFriends {
  int shown = 0, blocksAsked = 0;

  @override
  bool isBlockedAddress(String address) {
    blocksAsked++;
    return super.isBlockedAddress(address);
  }

  @override
  List<Buddy> get shownFriends {
    shown++;
    return super.shownFriends;
  }
}

class _NoPort extends Fake implements FriendsPort {}

/// Friends with nothing behind them: nobody is told of typing, and no relay is looked for.
class _Friends extends Friends {
  _Friends() : super(_NoPort());
  bool reachable = false;
  @override
  bool get available => reachable;
  @override
  Future<void> look() async {}
  @override
  Future<void> sendTyping(String address, bool on) async {}
  @override
  Future<bool> sendText(String address, String words) async => true;
  @override
  bool isFriend(String address) => false;
  void say() => notifyListeners();
}

/// A 32-bit FNV-1a of [parts], so two runs can be told to have drawn the same lines.
int _mark(Iterable<String> parts) {
  var h = 0x811c9dc5;
  for (final p in parts) {
    for (final u in '$p\u0000'.codeUnits) {
      h = ((h ^ u) * 0x01000193) & 0xffffffff;
    }
  }
  return h;
}

/// `EmojiData.search` as it was written before the audit, kept here to compare with.
List<EmojiEntry> _oldSearch(EmojiData data, String query, {int limit = 80}) {
  final q = query.trim().toLowerCase().replaceAll(RegExp(r'^:|:$'), '');
  if (q.isEmpty) return const [];
  final words = [for (final w in q.split(RegExp(r'\s+'))) if (w.isNotEmpty) w];
  final scored = <(EmojiEntry, int, int)>[];
  for (final (i, e) in data.all.indexed) {
    final label = e.label.toLowerCase();
    final parts = label.split(RegExp(r'[ :-]'));
    var total = 0;
    var ok = true;
    for (final w in words) {
      final s = e.codes.contains(w) || label == w
          ? 100
          : e.codes.any((c) => c.startsWith(w))
              ? 60
              : parts.any((p) => p.startsWith(w))
                  ? 50
                  : e.tags.any((t) => t.toLowerCase() == w)
                      ? 45
                      : e.tags.any((t) => t.toLowerCase().startsWith(w))
                          ? 30
                          : label.contains(w)
                              ? 15
                              : 0;
      if (s == 0) {
        ok = false;
        break;
      }
      total += s;
    }
    if (ok) scored.add((e, total, i));
  }
  scored.sort((a, b) => a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$3.compareTo(b.$3));
  return [for (final s in scored.take(limit)) s.$1];
}

/// The reactions' order as lib/chat/reaction_usage.dart worked it out before the audit, from the kept string.
List<String> _oldOrdered(AppState app, List<String> base, {bool any = true}) {
  final used = <String, ({int count, int at})>{};
  for (final item in app.choice(ReactionUsage.key, '').split('\u001f')) {
    final p = item.split('\u001e');
    if (p.length != 3 || p[0].isEmpty) continue;
    final count = int.tryParse(p[1]), at = int.tryParse(p[2]);
    if (count == null || at == null || count <= 0) continue;
    used[p[0]] = (count: count, at: at);
  }
  final byUse = used.keys.toList()
    ..sort((a, b) {
      final c = used[b]!.count.compareTo(used[a]!.count);
      return c != 0 ? c : used[b]!.at.compareTo(used[a]!.at);
    });
  final out = <String>[];
  for (final e in byUse) {
    if (out.length >= base.length) break;
    if (any || base.contains(e)) out.add(e);
  }
  for (final e in base) {
    if (out.length >= base.length) break;
    if (!out.contains(e)) out.add(e);
  }
  return out;
}

/// 200 searches as someone might type them: letters, words, shortcodes, several words, capitals and odd spacing.
List<String> _queries() {
  const words = ['pizza', ':thumbsup:', 'red heart', 'flag', 'OK', 'côte', 'heart', 'smile', 'cat face', 'hand', 'thumbs up', 'fire', 'star', ' moon ', 'sun ', 'flag: united', 'man technologist', 'woman', 'blue', 'green circle', 'zzzqqq', 'e-mail', 'T-Rex', 'up-down', 'keycap', ':smile', 'smile:', 'New York', 'party  popper', 'a b'];
  final out = <String>[
    for (var c = 0x61; c <= 0x7a; c++) String.fromCharCode(c),
    ...words,
    for (final w in words) w.toUpperCase(),
    for (final w in words)
      if (w.trim().length > 2) w.trim().substring(0, 2),
    for (final w in words)
      if (w.trim().length > 3) w.trim().substring(0, 3),
  ];
  var i = 0;
  while (out.length < 200) {
    out.add('${words[i % words.length]} ${String.fromCharCode(0x61 + i % 26)}');
    i++;
  }
  return out.take(200).toList();
}

void main() {
  const maya = Person(address: '+15551230007', name: 'Maya');
  const friend = Person(address: '@maya', name: 'Maya');
  late _Phone phone;
  late _Friends friends;

  setUp(() {
    phone = _Phone()..install();
    friends = _Friends();
    Friends.instance = friends;
    Embeds.forget();
    final fetch = Embeds.fetch;
    Embeds.fetch = (url) async => (status: 404, body: '');
    addTearDown(() {
      Friends.instance = null;
      Embeds.fetch = fetch;
      Embeds.forget();
    });
  });

  /// The app's plugins with the counters in ([_Registry]), until the test ends.
  _Registry registry(DateTime Function() now) {
    final was = PluginRegistry.instance;
    final r = _Registry(_UnderCounter(), _OwnSwitch(), now);
    PluginRegistry.instance = r;
    addTearDown(() => PluginRegistry.instance = was);
    return r;
  }

  Future<TokenSheet> transcriptSheet(WidgetTester tester) async {
    final sheet = await loadSheet(tester);
    return TokenSheet.kept([...sheet.rules, ...TokenSheet.parse(':root { --app-chrome-style: bevel; }').rules]);
  }

  ScrollPosition list(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position;

  group('thread1: what is found in each message\'s words, at every build of the conversation', () {
    testWidgets('a conversation changing with nothing new in it reads no message\'s words again', (tester) async {
      var now = DateTime(2026, 11, 17, 19, 29, 30);
      final plugins = registry(() => now);
      phone.messages[7] = _texts(7, 120, address: maya.address, body: (i) => i == 119 ? 'Call me at 7:30 pm' : _bodyOf(i));
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 7, people: [maya]), AppState());
      await settle(tester);
      expect(find.text('Call me at 7:30 pm'), findsOneWidget);
      expect(find.text('Today 7:30 PM'), findsOneWidget, reason: 'the time has not come yet today');

      Future<({int builds, int rows, int withBracket, int switches, int on, int actions, int links, int sentWith, int under})> change() async {
        final keys = _rowKeys(tester);
        plugins
          ..switchesAsked = 0
          ..onAsked = 0
          ..under.asked = 0;
        ActionsPlugin.debugScans = 0;
        EmbedsPlugin.debugScans = 0;
        debugSentWithScans = 0;
        final builds = await _threadBuilds(() async {
          Sms.instance.changes.add(7);
          await settle(tester);
        });
        return (
          builds: builds,
          rows: keys.length,
          // The rows whose words have a bracket in them: only those can end in "(sent with …)".
          withBracket: keys.where((k) => _bodyOf(int.parse(k.split(':').last) - 70000).contains('(')).length,
          switches: plugins.switchesAsked,
          on: plugins.onAsked,
          actions: ActionsPlugin.debugScans,
          links: EmbedsPlugin.debugScans,
          sentWith: debugSentWithScans,
          under: plugins.under.asked,
        );
      }

      final same = await change();
      expect(same.builds, greaterThan(0));
      expect(same.rows, greaterThan(8));
      expect(same.under, same.rows * same.builds, reason: 'every row near the screen is still built, and asked about, at each build');
      _perf('thread1', 'rows near the screen in a conversation of 120 messages', same.rows, 'rows');
      _perf('thread1', 'builds of the conversation for one change with nothing new', same.builds, 'builds');
      _perf('thread1', 'times the plugins\' switches were worked out, one change with nothing new', same.switches, 'calls');
      _perf('thread1', 'times a plugin was asked whether it is on (${plugins.plugins.length} plugins), one change with nothing new', same.on, 'calls');
      _perf('thread1', 'messages searched for dates, addresses and numbers, one change with nothing new', same.actions, 'scans');
      _perf('thread1', 'messages searched for links for their cards, one change with nothing new', same.links, 'scans');
      _perf('thread1', 'messages searched for "(sent with …)", one change with nothing new', same.sentWith, 'scans');
      expect(same.switches, same.builds, reason: 'worked out once for all the rows of a build');
      expect(same.on, lessThan(same.rows * plugins.plugins.length * 3 ~/ 4), reason: 'a row asks only the plugins with something to say of a message');
      expect(same.actions, 0, reason: 'the same words in the same minute');
      expect(same.links, 0, reason: 'the same words');
      expect(same.sentWith, lessThanOrEqualTo(same.withBracket * same.builds), reason: 'once a row, and only where there is a bracket');

      // A minute on, the time said has gone today: every button is worked out again, and says tomorrow.
      now = now.add(const Duration(minutes: 1));
      final later = await change();
      _perf('thread1', 'messages searched for dates, addresses and numbers, the first change in a new minute', later.actions, 'scans');
      expect(later.actions, later.rows, reason: 'each row once more, as the minute turned');
      expect(find.text('Tomorrow 7:30 PM'), findsOneWidget, reason: 'a button for a time still rolls over as the minute turns');
      expect(find.text('Today 7:30 PM'), findsNothing);

      // A message's words changed (an edit): its link's card and its buttons follow.
      phone.messages[7]![0] = {...phone.messages[7]![0], 'body': 'Call me on 12/24 instead'};
      Sms.instance.changes.add(7);
      await settle(tester);
      expect(find.text('Call me on 12/24 instead'), findsOneWidget);
      expect(find.text('Dec 24'), findsOneWidget);
      expect(find.text('Tomorrow 7:30 PM'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a plugin switched where nothing here is told of it is heard at the next build', (tester) async {
      final plugins = registry(DateTime.now);
      phone.messages[17] = _texts(17, 30, address: maya.address);
      final app = AppState();
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 17, people: [maya]), app);
      await settle(tester);
      Future<TagSet> tagsNow() async {
        plugins.under.tags = TagSet.none;
        Sms.instance.changes.add(17);
        await settle(tester);
        return plugins.under.tags;
      }

      expect((await tagsNow()).has('perfown'), isFalse);
      // A network signed in: its own switch, which no choice of the person's says anything of.
      plugins.own.on = true;
      expect((await tagsNow()).has('perfown'), isTrue);
      plugins.own.on = false;
      expect((await tagsNow()).has('perfown'), isFalse);
      // And one switched on Settings › Plugins, by its choice.
      expect(plugins.under.asked, greaterThan(0));
      plugins.setOn(plugins.under, AppStore(app), false);
      await settle(tester);
      plugins.under.asked = 0;
      Sms.instance.changes.add(17);
      await settle(tester);
      expect(plugins.under.asked, 0, reason: 'off: asked about no message');
    });

    test('Quick actions finds the same things at every clock, a millisecond either side of the minute and across midnight', () {
      const texts = [
        'at 7', 'tonight', '7:30 pm', 'see you tomorrow at 9:30am', 'Friday at 7', 'Nov 20', '11/5 3pm', 'tonight at 8', 'dinner at 8', 'today',
        'meet at 18:45 on 12/24', 'next monday', 'Your code is 482913', 'UPS 1Z999AA10123456784 arrives tomorrow', 'I am at 1647 Winston Ct, Hickory NC 28601', 'call 828-555-0142 after 5pm', 'nothing here', '',
      ];
      final clocks = [
        for (final minute in [DateTime(2026, 11, 17, 19, 30), DateTime(2026, 11, 17, 7), DateTime(2026, 11, 18), DateTime(2026, 12, 31, 23, 59), DateTime(2027, 1, 1), DateTime(2026, 11, 20, 20)])
          for (final off in const [Duration(milliseconds: -1), Duration.zero, Duration(milliseconds: 1), Duration(seconds: 30)]) minute.add(off),
      ];
      String said(List<MessageAction> found) => [for (final a in found) '${a.kind}|${a.label}|${a.value}|${a.at?.toIso8601String()}|${a.allDay}'].join('\n');
      var now = clocks.first;
      final plugin = ActionsPlugin(now: () => now);
      final fill = plugin.slots.whereType<WidgetFill<MessagePlace>>().single;
      var checked = 0;
      // Twice over, so the second pass meets whatever the first kept.
      for (var pass = 0; pass < 2; pass++) {
        for (final clock in clocks) {
          now = clock;
          for (final text in texts) {
            final place = MessagePlace(MessageFacts(thread: 1, senders: const ['+15551230007'], text: text, contact: true, outgoing: false), TagSet.none);
            final drawn = fill.build(_NoContext(), place, PluginPrefs.none);
            final chips = drawn.whereType<ActionChips>().firstOrNull;
            expect(said(chips?.actions ?? const []), said(actionsIn(text, clock)), reason: '"$text" at $clock');
            checked++;
          }
        }
      }
      expect(checked, 2 * clocks.length * texts.length);
    });

    test('a message\'s words lose "(sent with …)" as before, bracket or none', () {
      for (final body in ['Hello', 'Hello (sent with Slam)', 'Hello (Sent with Lasers effect) ', 'Hello (sent with nothing known)', '(sent with invisible ink)', 'a (b) c', 'no bracket sent with Slam', '']) {
        final sent = sentWith(body);
        final m = RegExp(r'\s*\(sent with ([a-z ]+?)(?: effect)?\)\s*$', caseSensitive: false).firstMatch(body);
        final known = m != null && const {'slam', 'loud', 'gentle', 'invisible ink', 'echo', 'spotlight', 'balloons', 'confetti', 'love', 'heart', 'lasers', 'fireworks', 'celebration', 'shooting star', 'sparkles'}.contains(m.group(1)!.trim().toLowerCase());
        expect(sent.text, known ? body.substring(0, m.start) : body, reason: body);
        expect(sent.screen != null || sent.bubble != null, known, reason: body);
      }
    });

    test('timing (noisy): what one row asks of a message\'s words at a build', () {
      final bodies = [for (var i = 0; i < 30; i++) _bodyOf(i)];
      final now = DateTime(2026, 11, 17, 19, 29, 30);
      final plugin = ActionsPlugin(now: () => now);
      final actions = plugin.slots.whereType<WidgetFill<MessagePlace>>().single;
      final places = [for (final b in bodies) MessagePlace(MessageFacts(thread: 1, senders: const ['+15551230007'], text: b, contact: true, outgoing: false), TagSet.none)];
      final context = _NoContext();
      const prefs = PluginPrefs.none;
      int run() {
        final watch = Stopwatch()..start();
        for (var n = 0; n < 200; n++) {
          for (var i = 0; i < bodies.length; i++) {
            actions.build(context, places[i], prefs);
            linksForCards(bodies[i]);
            sentWith(bodies[i]);
          }
        }
        return watch.elapsedMicroseconds;
      }

      run();
      final times = [for (var i = 0; i < 7; i++) run()]..sort();
      _perf('thread1', 'time for one row\'s buttons, link cards and "(sent with …)" (median of 7, noisy)', double.parse((times[3] / (200 * bodies.length)).toStringAsFixed(2)), 'microseconds per row');
    });
  });

  group('thread3: the Dial-Up transcript', () {
    testWidgets('a change makes the lines near the screen, not every message held, and draws what it drew', (tester) async {
      final plugins = registry(DateTime.now);
      // 420 held: ten of them on the day after the rest, so a day's heading stands a little way up the screen.
      phone.messages[8] = _texts(8, 420, address: maya.address, from: DateTime(2026, 11, 16, 17, 10));
      final sheet = await transcriptSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 8, people: [maya]), AppState());
      await settle(tester);
      expect(find.byType(MessageLine), findsWidgets);

      final lines = tester.widgetList<MessageLine>(find.byType(MessageLine, skipOffstage: false)).toList();
      // Bottom up, the newest first: each line is its message, named and said as it is.
      for (final (k, line) in lines.indexed) {
        final i = 419 - k;
        expect(line.name, i.isOdd ? 'You' : 'Maya');
        expect(line.body, i % 10 == 7 ? 'Well done number $i' : _bodyOf(i));
      }
      expect(tester.widgetList<HostLine>(find.byType(HostLine, skipOffstage: false)).map((h) => h.text), contains('*** ${dayHeading(DateTime(2026, 11, 17))} ***'), reason: 'the day turns ten messages up');
      expect(find.byType(SkeletonChat, skipOffstage: false), findsNothing, reason: 'the wait for earlier ones is at the top, far from the screen');

      plugins.under.asked = 0;
      ThreadScreen.debugLinesMade = 0;
      debugSentWithScans = 0;
      final builds = await _threadBuilds(() async {
        Sms.instance.changes.add(8);
        await settle(tester);
      });
      expect(builds, greaterThan(0));
      final after = tester.widgetList<MessageLine>(find.byType(MessageLine, skipOffstage: false)).toList();
      _perf('thread3', 'messages made into a line\'s widgets, one change with nothing new', ThreadScreen.debugLinesMade, 'lines');
      _perf('thread3', 'messages searched for "(sent with …)", one change with nothing new', debugSentWithScans, 'scans');
      _perf('thread3', 'messages held in the transcript', 420, 'messages');
      _perf('thread3', 'lines near the screen (built)', after.length, 'lines');
      _perf('thread3', 'builds of the conversation for one change with nothing new', builds, 'builds');
      _perf('thread3', 'messages the plugins were asked about, one change with nothing new', plugins.under.asked, 'messages');
      _perf('thread3', 'mark of the lines drawn (name, words, status), to compare runs', _mark([for (final l in after) '${l.name}|${l.body}|${l.status}']), 'fnv32');
      _perf('thread3', 'how far the transcript scrolls', list(tester).maxScrollExtent.round(), 'pixels');
      expect(after.length, lines.length);
      expect(ThreadScreen.debugLinesMade, lessThan(80), reason: 'the lines near the screen, whatever is held');
      expect(debugSentWithScans, lessThan(20), reason: 'none for a message far from the screen');

      // To the top: the earlier ones are read (there are none), and the room says where it starts.
      for (var i = 0; i < 4; i++) {
        list(tester).jumpTo(list(tester).maxScrollExtent);
        await settle(tester);
      }
      final top = tester.widgetList<HostLine>(find.byType(HostLine)).map((h) => h.text).toList();
      expect(top, contains('*** You are in "Maya". ***'));
      expect(top, contains('*** ${dayHeading(DateTime(2026, 11, 16))} ***'), reason: 'the first day\'s heading over the oldest message');
      expect(find.textContaining('Text 0, long enough', findRichText: true), findsOneWidget);
      expect(find.byType(SkeletonChat), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a shared login that opens a day has the day\'s heading in its own row, over it, so each mark is its message\'s row', (tester) async {
      Buddies.instance = _Buddies()..all = [const Buddy(username: 'maya', id: '0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', key: '', name: 'Maya')];
      addTearDown(() => Buddies.instance = null);
      final today = DateTime(2026, 11, 17, 9), yesterday = DateTime(2026, 11, 16, 9);
      Map<String, Object?> from(int i, String body, DateTime at) => {'id': 190 + i, 'kind': 'sms', 'address': friend.address, 'body': body, 'date': at.millisecondsSinceEpoch + i * 60000, 'outgoing': false, 'state': 'received', 'read': true};
      phone.messages[19] = [
        from(5, 'After it', today),
        from(4, VaultCard('aa' * 16, true, 0).text, today),
        from(3, 'Three', yesterday),
        from(2, 'Two', yesterday),
        from(1, 'One', yesterday),
      ];
      final sheet = await transcriptSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 19, people: [friend]), AppState());
      await settle(tester);

      /// The row of the list that [found] is in.
      int row(Finder found) {
        RenderObject at = tester.renderObject(found);
        while (at.parentData is! SliverMultiBoxAdaptorParentData) {
          at = at.parent!;
        }
        return (at.parentData! as SliverMultiBoxAdaptorParentData).index!;
      }

      final marks = tester.widget<ChatRail>(find.byType(ChatRail)).marks;
      expect(find.byType(MessageLine), findsNWidgets(4));
      for (final line in tester.widgetList<MessageLine>(find.byType(MessageLine))) {
        expect(marks[row(find.byWidget(line))].text, line.body);
      }
      final card = find.textContaining('From @maya'), heading = find.byWidgetPredicate((w) => w is HostLine && w.text == '*** ${dayHeading(today)} ***');
      expect(row(card), 1);
      expect(row(heading), 1);
      expect(tester.getBottomLeft(heading).dy, lessThanOrEqualTo(tester.getTopLeft(card).dy), reason: 'over the card, as it was');
      expect(tester.takeException(), isNull);
    });

    testWidgets('more behind what is held: the wait for earlier ones is the list\'s last row', (tester) async {
      registry(DateTime.now);
      // As many as are asked for at first (120), so there may be more behind them.
      phone.messages[18] = _texts(18, 120, address: maya.address);
      final sheet = await transcriptSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 18, people: [maya]), AppState());
      await settle(tester);
      phone.hold = Completer<void>();
      list(tester).jumpTo(list(tester).maxScrollExtent);
      await settle(tester);
      list(tester).jumpTo(list(tester).maxScrollExtent);
      await settle(tester);
      expect(tester.widget<SkeletonChat>(find.byType(SkeletonChat)).label, 'Loading earlier messages…');
      expect(tester.widgetList<HostLine>(find.byType(HostLine)).map((h) => h.text), isNot(contains('*** You are in "Maya". ***')), reason: 'not the top yet');
      phone.hold!.complete();
      phone.hold = null;
      for (var i = 0; i < 3; i++) {
        await settle(tester);
        list(tester).jumpTo(list(tester).maxScrollExtent);
      }
      await settle(tester);
      expect(tester.widgetList<HostLine>(find.byType(HostLine)).map((h) => h.text), contains('*** You are in "Maya". ***'));
      expect(tester.takeException(), isNull);
    });
  });

  group('thread5, lens-layout5: the quick reactions on each message', () {
    testWidgets('the reactions given are read out of their string once, not once a message', (tester) async {
      final app = AppState();
      final at = DateTime(2026, 12, 15, 12);
      for (var i = 0; i < ReactionUsage.most; i++) {
        ReactionUsage.note(app, String.fromCharCode(0x1F600 + i), now: at.add(Duration(minutes: i)));
      }
      phone.messages[15] = _texts(15, 60, address: maya.address);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 15, people: [maya]), app);
      await settle(tester);
      List<List<String>> quick() => [for (final w in tester.widgetList<MessageHoverBar>(find.byType(MessageHoverBar, skipOffstage: false))) w.quick];
      final before = quick();
      expect(before.length, greaterThan(8));
      expect(before, everyElement(_oldOrdered(app, reactionChoices).take(3).toList()));

      ReactionUsage.debugParses = 0;
      final builds = await _threadBuilds(() async {
        Sms.instance.changes.add(15);
        await settle(tester);
      });
      expect(builds, greaterThan(0));
      _perf('thread5', 'messages near the screen that can be reacted to', before.length, 'rows');
      _perf('thread5', 'builds of the conversation for one change with nothing new', builds, 'builds');
      _perf('thread5', 'times the 40 reactions given were read out of their string, one change with nothing new', ReactionUsage.debugParses, 'parses');
      expect(ReactionUsage.debugParses, 0, reason: 'none given since');
      expect(quick(), before);

      // A reaction given three times over goes first on every message, as it did.
      for (var i = 0; i < 3; i++) {
        ReactionUsage.note(app, '🔥', now: at.add(Duration(hours: 2, minutes: i)));
      }
      await settle(tester);
      final now = quick();
      expect(now, everyElement(_oldOrdered(app, reactionChoices).take(3).toList()));
      expect(now.first.first, '🔥');
    });

    test('the rows are what they were, whatever was given and asked in between', () {
      final app = AppState(), other = AppState();
      const telegram = ['❤️', '👍', '👎', '🤣', '😱', '😢', '🙏', '🔥', '🎉'];
      void same() {
        for (final a in [app, other]) {
          expect(ReactionUsage.ordered(a, reactionChoices), _oldOrdered(a, reactionChoices));
          expect(ReactionUsage.quick(a, reactionChoices), _oldOrdered(a, reactionChoices).take(3).toList());
          expect(ReactionUsage.ordered(a, telegram, any: false), _oldOrdered(a, telegram, any: false));
          expect(ReactionUsage.quick(a, telegram, any: false), _oldOrdered(a, telegram, any: false).take(3).toList());
        }
      }

      same();
      final at = DateTime(2026, 12, 15, 12);
      for (var i = 0; i < 60; i++) {
        ReactionUsage.note(i % 7 == 0 ? other : app, String.fromCharCode(0x1F600 + (i * 7) % 45), now: at.add(Duration(minutes: i)));
        same();
      }
      ReactionUsage.note(app, '🔥', now: at.add(const Duration(hours: 3)));
      ReactionUsage.note(app, '🔥', now: at.add(const Duration(hours: 4)));
      same();
      // A row handed out is the caller's own: changing it changes nothing kept.
      final mine = ReactionUsage.quick(app, reactionChoices)..clear();
      expect(mine, isEmpty);
      ReactionUsage.ordered(app, reactionChoices).clear();
      same();
      // Kept by a string that is no list at all.
      app.set(ReactionUsage.key, 'not\u001ea\u001elist\u001f\u001f🔥\u001e0\u001e1\u001f👍\u001e2\u001e5');
      same();
      expect(ReactionUsage.quick(app, reactionChoices).first, '👍');
    });

    test('a screen of messages asking for their quick rows reads what was given once', () {
      final app = AppState();
      final at = DateTime(2026, 12, 15, 12);
      for (var i = 0; i < ReactionUsage.most; i++) {
        ReactionUsage.note(app, String.fromCharCode(0x1F600 + i), now: at.add(Duration(minutes: i)));
      }
      ReactionUsage.debugParses = 0;
      for (var row = 0; row < 30; row++) {
        ReactionUsage.quick(app, reactionChoices);
      }
      _perf('lens-layout5', 'times the 40 reactions given were read out of their string for the quick rows of 30 messages (conversations, circle spaces and inbox chats share it)', ReactionUsage.debugParses, 'parses');
      expect(ReactionUsage.debugParses, 1);
      // One more given: read again for the next row, and once.
      ReactionUsage.note(app, '🔥', now: at.add(const Duration(hours: 2)));
      ReactionUsage.debugParses = 0;
      for (var row = 0; row < 30; row++) {
        expect(ReactionUsage.quick(app, reactionChoices), _oldOrdered(app, reactionChoices).take(3).toList());
      }
      _perf('lens-layout5', 'the same after one more reaction is given', ReactionUsage.debugParses, 'parses');
      expect(ReactionUsage.debugParses, 1);
    });

    test('timing (noisy): the quick row asked for over and over', () {
      final app = AppState();
      final at = DateTime(2026, 12, 15, 12);
      for (var i = 0; i < ReactionUsage.most; i++) {
        ReactionUsage.note(app, String.fromCharCode(0x1F600 + i), now: at.add(Duration(minutes: i)));
      }
      int run() {
        final watch = Stopwatch()..start();
        for (var n = 0; n < 10000; n++) {
          ReactionUsage.quick(app, reactionChoices);
        }
        return watch.elapsedMicroseconds;
      }

      run();
      final times = [for (var i = 0; i < 5; i++) run()]..sort();
      _perf('thread5', 'time for one message\'s quick reactions with 40 given (median of 5, noisy)', double.parse((times[2] / 10000).toStringAsFixed(3)), 'microseconds per call');
    });
  });

  group('thread7: the emoji picker\'s search', () {
    final data = EmojiData.parse(File('assets/emoji/emoji.tsv').readAsStringSync());

    test('every search finds what it found, in the same order', () {
      final queries = _queries();
      expect(queries.length, 200);
      EmojiData.debugSearches = 0;
      EmojiData.debugSplits = 0;
      var found = 0;
      for (final q in queries) {
        final now = data.search(q), was = _oldSearch(data, q);
        expect([for (final e in now) e.emoji], [for (final e in was) e.emoji], reason: 'searching "$q"');
        found += now.length;
        expect([for (final e in data.search(q, limit: 5)) e.emoji], [for (final e in _oldSearch(data, q, limit: 5)) e.emoji], reason: 'the first five of "$q"');
      }
      expect(found, greaterThan(2000), reason: 'the searches do find things');
      _perf('thread7', 'emoji in the list', data.all.length, 'emoji');
      _perf('thread7', 'names cut into their words over 400 searches', EmojiData.debugSplits, 'splits');
      expect(EmojiData.debugSplits, lessThanOrEqualTo(data.all.length), reason: 'each once, at the first search');
    });

    testWidgets('moving the cursor in the search, or picking an emoji, searches for nothing again', (tester) async {
      final sheet = await loadSheet(tester);
      final picked = <String>[];
      final app = AppState();
      await pumpScreen(tester, sheet, Stack(children: [const SizedBox.expand(), EmojiSheet(onPick: picked.add, data: data)]), app);
      await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'heart');
      await settle(tester);
      final found = data.search('heart');
      List<String> shown() => [
            for (final e in find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('emoji-') && !const {'emoji-search', 'emoji-tone', 'emoji-sheet'}.contains((w.key! as ValueKey<String>).value)).evaluate())
              (e.widget.key! as ValueKey<String>).value.substring(6),
          ];
      final first = shown();
      expect(first, isNotEmpty);
      expect(first, [for (final e in found.take(first.length)) e.emoji]);

      EmojiData.debugSearches = 0;
      EmojiData.debugSplits = 0;
      final field = tester.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('emoji-search')), matching: find.byType(EditableText)));
      field.controller.selection = const TextSelection.collapsed(offset: 2);
      await tester.pump(const Duration(milliseconds: 50));
      field.controller.selection = const TextSelection.collapsed(offset: 4);
      await tester.pump(const Duration(milliseconds: 50));
      for (final e in found.take(5)) {
        await tester.tap(find.byKey(ValueKey('emoji-${e.emoji}')));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(picked, [for (final e in found.take(5)) e.emoji]);
      _perf('thread7', 'searches run for two moves of the cursor and five emoji picked, the words unchanged', EmojiData.debugSearches, 'searches');
      _perf('thread7', 'names cut into their words for those', EmojiData.debugSplits, 'splits');
      expect(EmojiData.debugSearches, 0);
      expect(EmojiData.debugSplits, 0);
      expect(shown(), first, reason: 'the same emoji found, still shown');

      // The words changed: searched again, and what is found is shown.
      await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'pizza');
      await settle(tester);
      expect(find.byKey(const ValueKey('emoji-🍕')), findsOneWidget);
      expect(shown(), [for (final e in data.search('pizza')) e.emoji]);
      await tester.enterText(find.byKey(const ValueKey('emoji-search')), 'zzzqqq');
      await settle(tester);
      expect(find.text('No emoji for "zzzqqq"'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('emoji-search')), '');
      await settle(tester);
      expect(find.text('SMILEYS'), findsOneWidget);
      expect(find.text('RECENT'), findsOneWidget, reason: 'what was picked is kept as recent');
    });

    test('timing (noisy): one search of the whole list', () {
      final queries = _queries();
      int run() {
        final watch = Stopwatch()..start();
        for (final q in queries) {
          data.search(q);
        }
        return watch.elapsedMicroseconds;
      }

      run();
      final times = [for (var i = 0; i < 7; i++) run()]..sort();
      _perf('thread7', 'time for one search (median of 7 runs of 200, noisy)', (times[3] / queries.length).round(), 'microseconds per search');
    });
  });

  group('thread4: the chat map\'s marks and each row\'s place', () {
    for (final transcript in [false, true]) {
      testWidgets('a build with the same messages makes no mark again; a new message, a name or a block does (transcript $transcript)', (tester) async {
        final thread = transcript ? 54 : 51, look = transcript ? ' (the Dial-Up transcript)' : '';
        final buddies = _Buddies()..all = [const Buddy(username: 'maya', id: '0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', key: '', name: 'Maya')];
        Buddies.instance = buddies;
        addTearDown(() => Buddies.instance = null);
        phone.messages[thread] = _texts(thread, 420, address: friend.address, allIncoming: true);
        final app = AppState();
        final sheet = transcript ? await transcriptSheet(tester) : await loadSheet(tester);
        await pumpScreen(tester, sheet, ThreadScreen(thread: thread, people: const [friend]), app);
        await settle(tester);
        List<RailMark> marks() => tester.widget<ChatRail>(find.byType(ChatRail)).marks;
        String said(List<RailMark> m) => [for (final x in m) '${x.id}|${x.at}|${x.who}|${x.mine}|${x.name}|${x.text}|${x.attachment}|${x.quiet}|${x.summarize}'].join('\n');
        expect(find.byType(MessageLine), transcript ? findsWidgets : findsNothing);
        expect(marks().length, 420);
        expect(marks().first.name, 'Maya');
        expect(marks().every((m) => m.summarize), isTrue);

        final had = marks();
        ThreadScreen.debugMarksMade = 0;
        buddies.blocksAsked = 0;
        var builds = 0;
        for (var i = 0; i < 5; i++) {
          builds += await _threadBuilds(() async {
            // A choice of the person's changed: the whole conversation is built again, its messages as they were.
            app.set('perf_audit_probe', '$i');
            await tester.pump(const Duration(milliseconds: 50));
          });
        }
        expect(builds, 5);
        _perf('thread4', 'builds of the conversation with its 420 messages unchanged$look', builds, 'builds');
        _perf('thread4', 'marks made for the chat map over those builds$look', ThreadScreen.debugMarksMade, 'marks');
        _perf('thread4', 'times the friends list was asked whether they are blocked over those builds$look', buddies.blocksAsked, 'calls');
        _perf('thread4', 'whether the chat map was handed the list of marks it already had$look', identical(marks(), had) ? 1 : 0, '1 = the same list');
        expect(ThreadScreen.debugMarksMade, 0);
        expect(buddies.blocksAsked, builds, reason: 'once a build for the one person who writes');
        expect(marks(), same(had));
        expect(said(marks()), said(had));

        // A message comes: every mark is made again, the new one first.
        ThreadScreen.debugMarksMade = 0;
        buddies.blocksAsked = 0;
        phone.messages[thread] = [..._texts(thread, 421, address: friend.address, allIncoming: true)];
        Sms.instance.changes.add(thread);
        await settle(tester);
        expect(marks().length, 421);
        expect(marks().first.text, _bodyOf(420));
        _perf('thread4', 'marks made as one message comes$look', ThreadScreen.debugMarksMade, 'marks');
        _perf('thread4', 'times the friends list was asked whether they are blocked as one message comes$look', buddies.blocksAsked, 'calls');
        expect(buddies.blocksAsked, lessThan(10), reason: 'once a person, not once a message');

        // They are blocked: at the next build no mark of theirs is given to a summary.
        buddies.all = [const Buddy(username: 'maya', id: '0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', key: '', name: 'Maya', state: 'blocked')];
        app.set('perf_audit_probe', 'blocked');
        await tester.pump(const Duration(milliseconds: 50));
        expect(marks().every((m) => !m.summarize), isTrue, reason: 'someone blocked is left out of summaries as soon as the conversation is built again');
        buddies.all = [const Buddy(username: 'maya', id: '0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', key: '', name: 'Maya')];
        app.set('perf_audit_probe', 'friends again');
        await tester.pump(const Duration(milliseconds: 50));
        expect(marks().every((m) => m.summarize), isTrue);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('in a group, someone who writes for the first time is named on the map at the next build', (tester) async {
      const ann = Person(address: '+15551230011', name: 'Ann'), dan = Person(address: '+15551230012', name: 'Dan');
      Map<String, Object?> from(Person p, int i) => {'id': 600 + i, 'kind': 'sms', 'address': p.address, 'body': 'Line $i', 'date': _base.millisecondsSinceEpoch + i * 60000, 'outgoing': false, 'state': 'received', 'read': true};
      phone.messages[60] = [from(ann, 2), from(ann, 1)];
      final app = AppState();
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 60, people: [ann, dan]), app);
      await settle(tester);
      List<RailMark> marks() => tester.widget<ChatRail>(find.byType(ChatRail)).marks;
      // Whoever wrote is known by name a moment after the messages are read, with no build of its own.
      app.set('perf_audit_probe', 'a');
      await tester.pump(const Duration(milliseconds: 50));
      expect([for (final m in marks()) m.name], ['Ann', 'Ann']);
      phone.messages[60] = [from(dan, 3), from(ann, 2), from(ann, 1)];
      Sms.instance.changes.add(60);
      await settle(tester);
      app.set('perf_audit_probe', 'b');
      await tester.pump(const Duration(milliseconds: 50));
      expect([for (final m in marks()) m.name], ['Dan', 'Ann', 'Ann']);
    });

    for (final transcript in [false, true]) {
      testWidgets('the map calls each writer what it did, and leaves out who is blocked (transcript $transcript)', (tester) async {
        final buddies = _Buddies();
        Buddies.instance = buddies;
        addTearDown(() => Buddies.instance = null);
        const ann = Person(address: '@ann', name: 'Ann'), dan = Person(address: '@dan');
        Map<String, Object?> from(String address, int i, {bool mine = false}) => {'id': 610 + i, 'kind': 'sms', 'address': address, 'body': 'Line $i', 'date': _base.millisecondsSinceEpoch + i * 60000, 'outgoing': mine, 'state': mine ? 'sent' : 'received', 'read': true};
        final thread = transcript ? 62 : 61;
        phone.messages[thread] = [from('', 5), from('@dan', 4), from('@ann', 3), from('', 2, mine: true), from('@ann', 1)];
        final app = AppState();
        final sheet = transcript ? await transcriptSheet(tester) : await loadSheet(tester);
        await pumpScreen(tester, sheet, ThreadScreen(thread: thread, people: const [ann, dan]), app);
        await settle(tester);
        expect(find.byType(MessageLine), transcript ? findsWidgets : findsNothing);
        var n = 0;
        Future<List<RailMark>> marks() async {
          app.set('perf_audit_probe', '${n++}');
          await tester.pump(const Duration(milliseconds: 50));
          return tester.widget<ChatRail>(find.byType(ChatRail)).marks;
        }

        expect([for (final m in await marks()) m.name], [transcript ? 'They' : '', '@dan', 'Ann', 'You', 'Ann']);
        expect([for (final m in await marks()) m.summarize], everyElement(isTrue));
        buddies.all = [const Buddy(username: 'ann', id: '0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', key: '', name: 'Ann', state: 'blocked')];
        expect([for (final m in await marks()) m.summarize], [true, true, false, true, false]);
        buddies.all = [...buddies.all, const Buddy(username: 'dan', id: '0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b', key: '', name: 'Dan', state: 'blocked')];
        expect([for (final m in await marks()) m.summarize], [true, false, false, true, false]);
        buddies.all = [];
        expect([for (final m in await marks()) m.summarize], everyElement(isTrue));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a row keeps its place and what it holds as newer messages move it down', (tester) async {
      phone.messages[14] = _texts(14, 60, address: maya.address);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 14, people: [maya]), AppState());
      await settle(tester);
      final row = find.byKey(const ValueKey('row-sms:140059'));
      final state = tester.element(row);
      phone.messages[14] = _texts(14, 62, address: maya.address);
      Sms.instance.changes.add(14);
      await settle(tester);
      expect(find.byKey(const ValueKey('row-sms:140061')), findsOneWidget);
      expect(tester.element(row), same(state), reason: 'the row found by its key again, two places down, not made anew');
    });
  });

  group('thread2: where encryption stands, read again at each change', () {
    testWidgets('an answer that says what it said builds nothing; one that says something new still does', (tester) async {
      phone.e2e = {'state': 'none', 'verified': false, 'changed': false, 'hasGhost': true};
      phone.messages[9] = _texts(9, 30, address: maya.address);
      final app = AppState();
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 9, people: [maya]), app);
      await settle(tester);
      expect(find.text('Add friend'), findsNothing);

      /// The conversation changed; where encryption stands answers a frame before the messages do.
      Future<int> change() => _threadBuilds(() async {
            phone.hold = Completer<void>();
            Sms.instance.changes.add(9);
            await tester.pump(const Duration(milliseconds: 50));
            await tester.pump(const Duration(milliseconds: 50));
            phone.hold!.complete();
            phone.hold = null;
            await settle(tester);
          });

      final asked = phone.e2eAsked;
      final same = await change();
      expect(phone.e2eAsked, asked + 1, reason: 'still asked at every change');
      _perf('thread2', 'builds of the conversation for one change, encryption answering as before and a frame ahead of the messages', same, 'builds');
      expect(same, 1, reason: 'the messages\' own');

      // Encryption on now, and a safety number to compare: the header and the composer say so.
      phone.e2e = {'state': 'on', 'verified': false, 'changed': false, 'hasGhost': true, 'safety': '123456789012345678901234567890'};
      final turnedOn = await change();
      expect(turnedOn, 2, reason: 'what changed is drawn as it is read, ahead of the messages');
      expect(find.text('Encrypted message'), findsOneWidget);
      phone.e2e = {...phone.e2e!, 'plain': 2};
      expect(await change(), 2);
      phone.e2e = {...phone.e2e!, 'plain': 0, 'verified': true};
      expect(await change(), 2);
      phone.e2e = {...phone.e2e!, 'person': {'address': maya.address, 'name': 'Maya C'}};
      expect(await change(), 2);
      phone.e2e = {...phone.e2e!, 'friend': 'invited'};
      expect(await change(), 2);
      phone.e2e = {...phone.e2e!, 'others': ['0b' * 16]};
      expect(await change(), 2);
      phone.e2e = {...phone.e2e!, 'id': '0c' * 16};
      expect(await change(), 2);
      phone.e2e = {'state': 'none', 'verified': false, 'changed': false, 'hasGhost': true};
      expect(await change(), 2);
      expect(find.text('Text message'), findsOneWidget);

      // A relay found to answer, with encryption standing where it stood: Add friend is offered at once.
      expect(find.text('Add friend'), findsNothing);
      friends.reachable = true;
      friends.say();
      await settle(tester);
      expect(find.text('Add friend'), findsOneWidget, reason: 'friends changing still builds the conversation, whatever encryption answers');
    });

    test('every field of where encryption stands, and of the person in it, is compared', () {
      final source = File('lib/sms.dart').readAsStringSync();
      for (final (name, least) in const [('E2eState', 12), ('Person', 5)]) {
        final from = source.indexOf('class $name {');
        final body = source.substring(from, source.indexOf('\n}\n', from));
        final fields = [for (final m in RegExp(r'^  final [^;=]+ (\w+);', multiLine: true).allMatches(body)) m.group(1)!];
        expect(fields.length, greaterThanOrEqualTo(least), reason: name);
        final compared = body.substring(body.indexOf('bool same('), body.indexOf(';', body.indexOf('bool same(')));
        for (final field in fields) {
          expect(compared, contains(RegExp('other\\.$field\\b')), reason: '$name.same leaves out $field');
        }
      }
    });
  });

  group('thread6: the friend a chat by username is with, at each keystroke', () {
    testWidgets('ten letters typed read the friends list ten times, not once for every button', (tester) async {
      final buddies = _Buddies()
        ..all = [
          const Buddy(username: 'maya', id: '0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', key: '', name: 'Maya'),
          for (var i = 0; i < 99; i++) Buddy(username: 'friend$i', id: i.toRadixString(16).padLeft(32, '1'), key: '', name: 'Friend $i'),
        ];
      Buddies.instance = buddies;
      addTearDown(() => Buddies.instance = null);
      phone.messages[52] = _texts(52, 30, address: friend.address);
      final sheet = await loadSheet(tester);
      await pumpScreen(tester, sheet, const ThreadScreen(thread: 52, people: [friend]), AppState());
      await settle(tester);
      String controls() => [
            for (final k in const ['composer-plus', 'composer-share-location', 'composer-wallet', 'composer-send', 'composer-vault'])
              '$k:${find.byKey(ValueKey(k)).evaluate().length}:${find.byKey(ValueKey(k)).evaluate().isEmpty ? '' : (tester.widget(find.byKey(ValueKey(k))) is IconTap ? (tester.widget<IconTap>(find.byKey(ValueKey(k))).onPressed != null) : '')}',
          ].join(' ');
      final before = controls();
      expect(find.byKey(const ValueKey('composer-plus')), findsOneWidget);

      buddies.shown = 0;
      const words = 'hello maya';
      for (var i = 1; i <= words.length; i++) {
        await tester.enterText(find.byType(EditableText), words.substring(0, i));
        await tester.pump();
      }
      _perf('thread6', 'reads of the friends list (100 friends) for ten letters typed', buddies.shown, 'reads');
      expect(buddies.shown, words.length, reason: 'once a letter, for all the composer\'s buttons');
      _perf('thread6', 'mark of the composer\'s buttons, to compare runs', _mark([before, controls()]), 'fnv32');

      // The + still offers what it offered, for the friend as they are when it is pressed.
      await tester.enterText(find.byType(EditableText), '');
      await settle(tester);
      expect(controls(), before);
      tester.widget<IconTap>(find.byKey(const ValueKey('composer-plus'))).onPressed!();
      await settle(tester);
      expect(find.text('Send stardust'), findsOneWidget);
    });

    for (final still in [true, false]) {
      testWidgets('the + offers what can be sent to whoever is a friend when it is pressed (still one $still)', (tester) async {
        final buddies = _Buddies()..all = [const Buddy(username: 'maya', id: '0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a', key: '', name: 'Maya')];
        Buddies.instance = buddies;
        addTearDown(() => Buddies.instance = null);
        phone.messages[53] = _texts(53, 3, address: friend.address);
        final sheet = await loadSheet(tester);
        await pumpScreen(tester, sheet, const ThreadScreen(thread: 53, people: [friend]), chatWithVault());
        await settle(tester);
        expect(find.byKey(const ValueKey('composer-vault')), findsOneWidget);
        // Taken off the list with nothing built since: the button is the one drawn for a friend.
        if (!still) buddies.all = [];
        tester.widget<IconTap>(find.byKey(const ValueKey('composer-plus'))).onPressed!();
        await settle(tester);
        expect(find.text('Send stardust'), findsOneWidget);
        expect(find.text('Share secret'), still ? findsOneWidget : findsNothing);
      });
    }
  });

  testWidgets('thread1: the cards under a message are for its first two links, asked once or over and over', (tester) async {
    final registry = PluginRegistry(const [EmbedsPlugin()]);
    await pumpScreen(tester, await loadSheet(tester), const SizedBox(key: ValueKey('anchor')), AppState());
    final context = tester.element(find.byKey(const ValueKey('anchor')));
    List<String> cards(String text) => [
          for (final w in linkCardsUnder(context, text, registry: registry, padded: false)) (w as EmbedCard).url,
        ];
    const texts = {
      'see https://example.com/a and www.example.org/b, then https://example.com/a again and https://third.example/c': 2,
      'https://example.com/a https://example.com/a': 1,
      'https://one.example/x.': 1,
      'none here': 0,
      '': 0,
    };
    EmbedsPlugin.debugScans = 0;
    for (var pass = 0; pass < 2; pass++) {
      for (final MapEntry(key: text, value: count) in texts.entries) {
        final fresh = MessageLink.find(text).map((l) => l.address).toSet().take(2).toList();
        expect(cards(text), fresh, reason: '"$text"');
        expect(fresh.length, count, reason: '"$text"');
      }
    }
    expect(EmbedsPlugin.debugScans, lessThanOrEqualTo(3), reason: 'each text with a link in it is searched once');
  });
}

class _NoContext extends Fake implements BuildContext {}
