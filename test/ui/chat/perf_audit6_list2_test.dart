import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/conversation_feed.dart';
import 'package:ghost_messaging/chat/message_format.dart';
import 'package:ghost_messaging/chat/notes_to_self.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent;
import 'package:ghost_messaging/notes/notes_doc.dart';
import 'package:ghost_messaging/plugins/cleaner.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/ui.dart' show SectionTabs;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/common/common.dart' show IconTap;
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/calls/hangout_screen.dart' show HangoutScreen;
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';
// ignore: implementation_imports
import 'package:uplink_notes/src/editor/view/line.dart' show EditorLine;
// ignore: implementation_imports
import 'package:uplink_notes/src/editor/view/syntax_tree.dart' show SyntaxWork;
import 'package:uplink_notes/uplink_notes.dart' show MarkdownView;

import '../../support/circle_records.dart';
import '../../support/list_harness.dart';
import '../../support/test_plugins.dart' show TicketsPlugin;

/// The sixth performance audit's second pass in the list of conversations (lib/ui/chat/conversations.dart,
/// lib/chat/conversation_feed.dart), each finding measured by a count: `PERF|<finding>|<what>|<number>|<unit>`.
///
/// list21: the list was read and drawn again at every page opened or closed, with nothing changed, seen or not.
/// list22: Notes' row parsed and laid out the whole note to show its first lines, again at every key typed in it.

void _perf(String id, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$n|$unit');
}

/// How often the list, and its rows, were built while [during] ran.
Future<({int list, int rows})> _built(WidgetTester tester, Future<void> Function() during) async {
  var list = 0, rows = 0;
  debugOnRebuildDirtyWidget = (e, once) {
    if (e.widget is ConversationsScreen) list++;
    if (e.widget is ConversationRow) rows++;
  };
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return (list: list, rows: rows);
}

/// Two seconds: a page's slide, the feed's wait after a run of changes, and the drawing after it.
Future<void> _twoSeconds(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The circles' rooms with nobody else in them.
class _NoRoute implements VoiceRoute {
  _NoRoute(this.me);
  @override
  final String me;
  @override
  Future<List<String>> join(String room, String token) async => const [];
  @override
  void leave(String room) {}
  @override
  void send(String room, Uint8List bytes) {}
  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => const Stream.empty();
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => const Stream.empty();
  @override
  Stream<({String room, List<String> members})> get looks => const Stream.empty();
}

/// The phone behind the list: 200 conversations, a minute apart, the newest first.
ListPhone _phone() => ListPhone([
      for (var i = 1; i <= 200; i++) ListPhone.conversation(i, '+1555123${'$i'.padLeft(4, '0')}', 'See you at $i', name: 'Friend $i', minutes: i),
    ])
      ..install();

List<Person> _people(int i) => [Person(address: '+1555123${'$i'.padLeft(4, '0')}', name: 'Friend $i')];

/// The app's window over [_phone], a computer's size or a phone's.
Future<AppShellState> _window(WidgetTester tester, {bool phone = false}) async {
  await pumpScreen(tester, await loadSheet(tester), const AppShell(), AppState(),
      size: phone ? const Size(412, 892) : const Size(1400, 900), platform: phone ? 'mobile' : 'desktop');
  await _twoSeconds(tester);
  return AppShellState.live!;
}

/// The window put away, and what it left waiting let go.
Future<void> _shut(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

/// A circle of three texting spaces, joined for the test, and their chats listened to from the start, as the app listens
/// to every space for as long as it runs (Voice): a space's page finds its room open, and leaves it so.
Future<Circle> _circle() async {
  final circle = Circle(
    seed: '7' * 64,
    owner: '',
    manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [
      for (final (i, s) in ['General', 'Lounge', 'Games'].indexed) CircleSpace(seed: '7${'abc'[i]}' * 32, name: s, kind: SpaceKind.text, order: i),
    ]),
  );
  await Circles.instance.join(circle);
  Voice.instance.testRoute = _NoRoute(NetKeys.generate().id);
  for (final c in circle.channels) {
    unawaited(Voice.instance.hold(c));
  }
  addTearDown(() async {
    for (final c in circle.channels) {
      await Voice.instance.release(c);
    }
    Voice.instance.clearHangouts();
    Voice.instance.testRoute = null;
    await Circles.instance.clear();
  });
  return circle;
}

/// The note's port, kept in memory.
class _Port implements NotesPort {
  String kept = '';
  @override
  String read() => kept;
  @override
  void write(String json) => kept = json;
  @override
  Future<bool> send(Map<String, Object?> body, {required bool keep}) async => true;
  @override
  int now() => 1000;
}

/// A note kept for months, [lines] long: a heading for each week, some words, a list and a quote, blank lines between.
String _longNote(int lines) {
  final out = <String>[];
  for (var i = 1; out.length < lines; i++) {
    out.addAll([
      '## Week $i',
      '',
      'Met **Sam** about the plan, and wrote to _Ann_ about what is left of it.',
      '',
      '- [x] call the bank',
      '- [ ] tickets for `ZRH`',
      '- things to bring',
      '',
      '> Keep this one short.',
      '',
    ]);
  }
  return out.take(lines).join('\n');
}

/// Notes' row alone, as wide as a computer's list, over [doc].
Future<void> _notesRow(WidgetTester tester, NotesDoc doc) async {
  await pumpScreen(
    tester,
    await loadSheet(tester),
    Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 340,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ConversationRow(
            conversation: Conversation(
              id: 7,
              date: DateTime(2026, 12, 9, 9),
              people: const [Person(address: notesAddress, name: 'Notes')],
              snippet: 'an old thought',
              unread: false,
              error: false,
              archived: false,
              pinned: true,
              encrypted: true,
            ),
            notes: doc,
            onPress: () {},
            onLongPress: () {},
          ),
        ]),
      ),
    ),
    classicListState(),
    platform: 'desktop',
  );
}

final Finder _peek = find.byKey(const ValueKey('notes-peek'));

/// The lines of the note standing in the row, each a widget with its paragraph.
List<EditorLine> _lines(WidgetTester tester) => tester.widgetList<EditorLine>(find.descendant(of: _peek, matching: find.byType(EditorLine))).toList();

/// How many of [now] were not there [before]: made again, and laid out again.
int _made(List<EditorLine> before, List<EditorLine> now) {
  final had = Set<EditorLine>.identity()..addAll(before);
  return now.where((line) => !had.contains(line)).length;
}

/// The old texting app's state and this one's, said as an Android phone says them; anything else is asked of [rest].
class _Android implements SmsCalls, PhoneSide {
  _Android(this.rest);
  final SmsCalls rest;
  Map<String, Object?> arriving = {};
  Map<String, Object?> status = {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => switch (method) {
        'arriving' => arriving as T,
        'status' => status as T,
        _ => await rest.invokeMethod<T>(method, arguments),
      };
}

/// A phone that can't be asked.
class _Away implements SmsCalls, PhoneSide {
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => throw 'no answer';
}

/// A computer's phone, which says what it does for one ([caps]) once it is reached.
class _Paired implements SmsCalls, CapableCalls {
  _Paired(this.phone);
  final SmsCalls phone;
  @override
  Set<String> caps = {};
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) => phone.invokeMethod<T>(method, arguments);
}

/// A plugin that takes as long over each conversation as a slice of sorting may (TagStore): exactly sixty-four are sorted
/// as a lot is handed over, and one at a time between frames, however fast the machine.
class _SlowTickets extends TicketsPlugin {
  @override
  List<Classifier> get classifiers => [
        for (final classify in super.classifiers)
          (facts) {
            for (final taken = Stopwatch()..start(); taken.elapsedMilliseconds < 2;) {}
            return classify(facts);
          },
      ];
}

/// The phone behind the list: [of] conversations, a minute apart, the newest first; number [ticket] says a ticket's
/// number and is with someone unknown, which gives it to [TicketsPlugin]'s section.
ListPhone _withTicket(int ticket, {required int of}) => ListPhone([
      for (var i = 1; i <= of; i++)
        i == ticket ? ListPhone.conversation(i, '70001', 'Your ticket 4411 is ready', minutes: i) : ListPhone.conversation(i, '+1555123${'$i'.padLeft(4, '0')}', 'See you at $i', name: 'Friend $i', minutes: i),
    ])
      ..install();

/// The Tickets section's chip over the list.
final Finder _tickets = find.descendant(
  of: find.byType(SectionTabs),
  matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.label == 'Tickets' || (w.properties.label ?? '').startsWith('Tickets, '))),
);

/// The fields class [name] of lib/sms.dart declares, whatever their types: the names at the end of each declaration.
Set<String> _fieldsOf(String name) {
  final source = File('lib/sms.dart').readAsStringSync();
  final from = source.indexOf('\nclass $name {');
  final body = source.substring(from, source.indexOf('\n}', from));
  final names = RegExp(r'\w+(?:, \w+)*$');
  return {for (final m in RegExp(r'^  final ([^;=]+);', multiLine: true).allMatches(body)) ...names.firstMatch(m[1]!)![0]!.split(', ')};
}

/// What the row said of a note before it stopped reading early (list22), to the letter.
String _wordsBefore(String note, {int most = 200}) {
  final lead = RegExp(r'^\s*(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?|\d+[.)]\s+|>\s*)+');
  final words = [
    for (final line in note.split('\n'))
      if (line.replaceFirst(lead, '').trim() case final w when w.isNotEmpty && !w.startsWith('```') && !RegExp(r'^[-|: ]+$').hasMatch(w)) MessageFormat.plain(w),
  ].join(' ').replaceAll(RegExp(r'\s+'), ' ');
  return words.length <= most ? words : '${words.substring(0, most).trimRight()}…';
}

/// Notes of every shape there is, by what they are: each has something in the lines the row shows that what follows
/// could change, or a block that is open where the note could be cut.
Map<String, String> _notes() {
  String many(String line, int n) => [for (var i = 1; i <= n; i++) line.replaceAll('%', '$i')].join('\n');
  final words = many('Paragraph % says a **little** of _this_ and that.\n', 60);
  return {
    'a thousand lines': _longNote(1000),
    'a code block open at line 40': '# Code\n\n${many('Some words, %.\n', 15)}\n```dart\n${many('final x% = %;\n', 60)}\n```\n\n$words',
    'a code block closed before the cut': '# Code\n\n```dart\n${many('final x% = %;', 30)}\n```\n\n$words',
    'a code block never closed': '# Code\n\n~~~\n${many('x = %\n', 80)}',
    'a code block in tildes, with backticks in it': '~~~~\n```\n~~~\n~~~~\n\n$words',
    'a code block in a list': '- one\n\n  ```\n  a\n\n  b\n${many('  c%\n', 40)}\n  ```\n\n$words',
    'a code block in a quote': '> one\n> ```\n> a\n${many('> c%', 50)}\n\n$words',
    'front matter': '---\ntitle: Trip\ntags:\n  - one\n  - two\n---\n# Trip\n\n$words',
    'front matter as long as it may be': '---\n${many('key%: value', 38)}\n---\n# Trip\n\n$words',
    'front matter longer than it may be': '---\n${many('key%: value', 60)}\n---\n# Trip\n\n$words',
    'front matter with blank lines, and pluses': '+++\n${many('key%: value\n', 18)}\n+++\n# Trip\n\n$words',
    'a rule, and no front matter': '---\nNot a key, some words.\n\n$words\n---\n\n$words',
    'lines of one letter': many('a', 300),
    'lines of one letter, apart': many('a\n', 300),
    'blank lines, and then words': '${'\n' * 120}Here at last.\n',
    'blank lines alone after a word': 'One word.${'\n' * 120}',
    'one paragraph of many lines': many('line % of it, *all', 200),
    'emphasis opened at the top and closed far down': '*Opened here\n${many('and on it goes, %', 70)}\nand closed.*\n\n$words',
    'a heading of many lines, underlined at its foot': '${many('Said %', 80)}\n===\n\n$words',
    'a formula over many lines': '\$\$\n${many('x_{%} = y\n', 40)}\$\$\n\n$words',
    'a formula closed before the cut': '\$\$\nx^2\n\$\$\n\n$words',
    'an edge of a formula, and its other far down': 'Costs\n\n\$\$\n\n$words\n\n\$\$\n\nend',
    'prices and maths': 'It is \$5 and \$6, and \$x^2\$ too.\n\n$words',
    'HTML over blank lines': '<!-- hidden\n\n$words\n\n-->\n\nShown',
    'HTML of a kind that runs on': '<details>\n<summary>More</summary>\n\n$words\n</details>',
    'a list with no blank line': '# Shopping\n${many('- [ ] thing number %', 200)}',
    'a list in a list, with none': many('- one %\n  - two\n    - three *of', 60),
    'a numbered list': many('%. thing', 200),
    'a quote of many lines': '> [!WARNING] Careful\n${many('> line %', 100)}\n\n$words',
    'a quote with paragraphs': '> [!note]\n${many('> line %\n>', 40)}\n\n$words',
    'a table': '| a | b |\n| --- | :-: |\n${many('| % | **x** |', 80)}\n\n$words',
    'a table begun at the cut': '${many('words %', 39)}\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n$words',
    'terms and what they mean': many('Term %\n: what it means\n', 60),
    'code set in by four spaces': '    code\n\n    more\n\n$words\n\n    code again\n\n$words',
    'lines ended as Windows ends them': _longNote(200).replaceAll('\n', '\r\n'),
    'a line ended as an old Mac did': '~~~\nabc\r~~~\n\n$words',
    'spaces no pattern takes for blank': many('word\n\u00a0', 80),
    'marks of every kind': many('==hi== ~~gone~~ ^up^ :tada: [[Page]] #tag [a](https://x.org) <https://x.org> %\n', 60),
  };
}

/// A note put together at random, of the lines people and Markdown's own rules make: [most] of them.
String _anyNote(Random random, int most) {
  const lines = [
    'milk', 'Call *Ann* back', 'a **bold', 'move** on', '_all of', 'it_', 'two  ', r'one\', '`code', 'open` it', '~~gone', 'gone~~', '==hi==', '^up^', 'H~2~O',
    '# Heading', '### Smaller #', '#tag', '#', 'Setext', '===', '---', '- - -', '***', '- item', '* item', '+ item', '-', '- ', '-\titem', '  - nested', '    - deeper',
    '- [ ] to do', '- [x] done', '1. first', '2. second', '10) tenth', '> quoted', '> > twice', '>', '> [!tip] Tip', '> - in it', '| a | b |', '| --- | --- |', '|---|:-:|', '| 1 | 2 |', 'a | b',
    '```', '```dart', '````', '~~~', '  ```', '> ```', '- ```', 'final x = 1;', '    code', '\tcode', '<div>', '</div>', '<!-- note', '-->', '<b>bold</b>', '<https://x.org>',
    r'$$', r'  $$', r'$$x^2$$', r'$x$ and $y$', r'costs $5', 'Term', ': meaning', ':tada: done', '[a](https://x.org)', '[a]: https://x.org', '[^1]: a note', 'said[^1]', '[[Page]]', '![pic](x.png)',
    'https://x.org/a_b_c', '\u00a0', '   ', '\t', 'مرحبا', '日本語のメモ', '👩‍👧 home', 'key: value', '  - listed',
  ];
  final out = <String>[];
  if (random.nextInt(5) == 0) {
    final fence = random.nextBool() ? '---' : '+++';
    out.addAll([fence, for (var i = random.nextInt(random.nextInt(4) == 0 ? 45 : 6); i >= 0; i--) random.nextInt(9) == 0 ? '' : 'key$i: value', fence]);
  }
  // How often a line is blank, and how few kinds of line the note is made of, are each note's own.
  final blank = [0, 2, 4, 8][random.nextInt(4)], kinds = 1 + random.nextInt(lines.length);
  final from = random.nextInt(lines.length);
  while (out.length < most) {
    out.add(blank > 0 && random.nextInt(blank) == 0 ? '' : lines[(from + random.nextInt(kinds)) % lines.length]);
  }
  return out.join('\n');
}

/// The fonts the note is drawn in, so a heavier letter or a leaning one is seen in a picture.
Future<void> _fonts() async {
  for (final (name, file) in [('Inter Variable', 'assets/fonts/InterVariable-latin.ttf'), ('JetBrains Mono Variable', 'assets/fonts/JetBrainsMonoVariable-latin.ttf'), ('Arimo', 'assets/fonts/ArimoVariable.ttf')]) {
    await (FontLoader(name)..addFont(File(file).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)))).load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // One day for each test, so no midnight falls in it: the first reading of a new day is told.
  setUp(() {
    final now = DateTime.now();
    ConversationFeed.clock = () => now;
  });
  tearDown(() => ConversationFeed.clock = DateTime.now);

  group('list21: the list read again with nothing changed', () {
    testWidgets('how often the feed tells the list', (tester) async {
      _phone();
      final feed = ConversationFeed();
      addTearDown(feed.dispose);
      unawaited(feed.load());
      await settle(tester);
      expect(feed.items, hasLength(200));
      var told = 0;
      feed.addListener(() => told++);
      for (var i = 1; i <= 20; i++) {
        // As a page opened in place of conversation i's does (ConversationsScreen's `_back`).
        feed.changed(i);
        await settle(tester);
      }
      _perf('list21', 'times the feed told the list for 20 readings again of 200 conversations with nothing changed', told, 'notifies');
      expect(feed.items, hasLength(200));
      expect(told, 0);
    });

    testWidgets('one conversation opened in place of another, beside the list', (tester) async {
      _phone();
      final shell = await _window(tester);
      shell.openThread(1, _people(1));
      await _twoSeconds(tester);
      const switches = 10;
      final searches = ConversationsScreen.searchChanges.value;
      final built = await _built(tester, () async {
        for (var i = 0; i < switches; i++) {
          shell.openThread(2 + i, _people(2 + i));
          await _twoSeconds(tester);
        }
      });
      final asked = ConversationsScreen.searchChanges.value - searches;
      expect(shell.thread, 1 + switches);
      _perf('list21', 'builds of the whole list for $switches conversations opened one in place of another, on a computer', built.list, 'builds');
      _perf('list21', 'conversation rows built for those $switches', built.rows, 'row builds');
      _perf('list21', 'times saved searches were woken for those $switches', asked, 'wakes');
      // The row of the conversation open is marked for it: that one is the window's own.
      expect(built.list, switches);
      expect(asked, 0);
      await _shut(tester);
    });

    testWidgets('and where the old texting app\'s state takes a frame to come back (an Android phone, a computer beside one)', (tester) async {
      final phone = _phone();
      final shell = await _window(tester);
      shell.openThread(1, _people(1));
      await _twoSeconds(tester);
      const switches = 10;
      final built = await _built(tester, () async {
        for (var i = 0; i < switches; i++) {
          phone.held.addAll({'arriving', 'status'});
          shell.openThread(2 + i, _people(2 + i));
          await tester.pump(const Duration(milliseconds: 50));
          // `arriving` answers, then `status`, each a frame of its own.
          phone
            ..release()
            ..held.add('status');
          await tester.pump(const Duration(milliseconds: 50));
          phone.release();
          await _twoSeconds(tester);
        }
      });
      _perf('list21', 'builds of the whole list for $switches conversations opened one in place of another, each answer a frame late', built.list, 'builds');
      expect(built.list, switches);
      await _shut(tester);
    });

    testWidgets('one space of a circle opened in place of another, the list out of sight under the circle', (tester) async {
      _phone();
      final circle = await _circle();
      final shell = await _window(tester);
      shell.openCircle(circle);
      await _twoSeconds(tester);
      shell.openSpace(circle.channels[0]);
      await _twoSeconds(tester);
      HangoutScreen open() => tester.widget<HangoutScreen>(find.byType(HangoutScreen));
      expect(open().channel.seed, circle.channels[0].seed);
      const switches = 10;
      final searches = ConversationsScreen.searchChanges.value;
      final built = await _built(tester, () async {
        for (var i = 1; i <= switches; i++) {
          shell.openSpace(circle.channels[i % 3]);
          await _twoSeconds(tester);
        }
      });
      expect(open().channel.seed, circle.channels[switches % 3].seed);
      _perf('list21', 'builds of the whole list, out of sight, for $switches spaces of a circle opened one in place of another', built.list, 'builds');
      _perf('list21', 'conversation rows built out of sight for those $switches', built.rows, 'row builds');
      _perf('list21', 'times saved searches were woken for those $switches spaces', ConversationsScreen.searchChanges.value - searches, 'wakes');
      expect((built.list, built.rows, ConversationsScreen.searchChanges.value - searches), (0, 0, 0));
      await _shut(tester);
    });

    testWidgets('a message that comes, one marked read, one deleted: the rows, their order and the Messages badge, in sight and under a circle', (tester) async {
      final phone = _phone();
      final circle = await _circle();
      final shell = await _window(tester);
      List<ConversationRow> rows() => tester.widgetList<ConversationRow>(find.byType(ConversationRow, skipOffstage: false)).toList();
      final stood = [for (final row in rows()) row.conversation.id];
      expect(stood.take(8), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(shell.messagesUnread.value, 0);

      /// What the phone has of conversation [id] is [as], and it says so.
      Future<void> phoneHas(int id, Map<String, Object?>? as) async {
        final at = phone.conversations.indexWhere((c) => c['id'] == id);
        as == null ? phone.conversations.removeAt(at) : phone.conversations[at] = as;
        Sms.instance.changes.add(id);
        await _twoSeconds(tester);
      }

      for (final (id, hidden) in [(30, false), (31, true)]) {
        if (hidden) {
          shell.openCircle(circle);
          await _twoSeconds(tester);
          shell.openSpace(circle.channels[0]);
          await _twoSeconds(tester);
          expect(find.byType(HangoutScreen), findsOneWidget);
        }
        final was = phone.conversations.firstWhere((c) => c['id'] == id);
        final come = {...was, 'snippet': 'Are you there?', 'date': DateTime.now().millisecondsSinceEpoch, 'unread': true};
        await phoneHas(id, come);
        expect([for (final row in rows()) row.conversation.id].take(4), [id, 1, 2, 3], reason: 'the newest is on top, hidden: $hidden');
        expect(rows().first.conversation.snippet, 'Are you there?');
        expect(shell.messagesUnread.value, 1, reason: 'hidden: $hidden');

        await phoneHas(id, {...come, 'unread': false});
        expect([for (final row in rows()) row.conversation.id].take(4), [id, 1, 2, 3]);
        expect(rows().first.conversation.unread, isFalse);
        expect(shell.messagesUnread.value, 0, reason: 'hidden: $hidden');

        await phoneHas(id, null);
        expect([for (final row in rows()) row.conversation.id], stood, reason: 'gone, and nothing else moved, hidden: $hidden');
        expect(shell.messagesUnread.value, 0);
      }
      await _shut(tester);
    });

    testWidgets('a conversation left for the list, on a phone', (tester) async {
      _phone();
      final shell = await _window(tester, phone: true);
      const times = 10;
      var list = 0, rows = 0;
      for (var i = 0; i < times; i++) {
        shell.openThread(1 + i, _people(1 + i));
        await _twoSeconds(tester);
        final built = await _built(tester, () async {
          shell.close();
          await _twoSeconds(tester);
        });
        list += built.list;
        rows += built.rows;
      }
      _perf('list21', 'builds of the whole list for coming back to it $times times on a phone, nothing changed', list, 'builds');
      _perf('list21', 'conversation rows built for those $times', rows, 'row builds');
      expect(list, lessThanOrEqualTo(times));
      await _shut(tester);
    });
  });

  group('list21: what has changed is told', () {
    final at = DateTime(2026, 12, 20, 9).millisecondsSinceEpoch;
    const maya = {'address': '+15551230003', 'name': 'Maya', 'photo': null};
    final three = <String, Object?>{'id': 3, 'date': at, 'people': [maya], 'snippet': 'See you there', 'unread': false, 'error': false, 'archived': false};

    // What the phone says of conversation 3, each thing of it said otherwise, by the field it is read into.
    final otherwise = <String, Map<String, Object?>>{
      'date': {'date': at + 60000},
      'people': {
        'people': [maya, ListPhone.person('+15551230004', 'Sam')]
      },
      'snippet': {'snippet': 'Or not'},
      'unread': {'unread': true},
      'error': {'error': true},
      'archived': {'archived': true},
      'pinned': {'pinned': true},
      'muted': {'muted': true},
      'blocked': {'blocked': true},
      'name': {'name': 'The walk'},
      'groupId': {'group': 'g1'},
      'draft': {'draft': 'I was'},
      'encrypted': {'encrypted': true},
      'heard': {'heard': 'Is this you?'},
    };
    // And of the one person in it.
    const mayaOtherwise = <String, Object?>{'address': '+15551230009', 'name': 'Maya Ruiz', 'photo': 'content://maya', 'business': 'Maya and Co', 'gmGroup': 'g7'};
    final changes = {
      ...otherwise,
      for (final MapEntry(:key, :value) in mayaOtherwise.entries)
        'the person\'s $key': {
          'people': [
            {...maya, key: value}
          ]
        },
    };

    test('every field of a conversation, and of the people in it, is compared', () {
      expect(_fieldsOf('Conversation'), {'id', ...otherwise.keys}, reason: 'a field new to Conversation is compared in its `same`, and said otherwise here');
      expect(_fieldsOf('Person'), {...mayaOtherwise.keys}, reason: 'a field new to Person is compared in its `same`, and said otherwise here');
      Conversation read([Map<String, Object?> change = const {}]) => Conversation.from({...three, ...change});
      expect(sameConversations([read()], [read()]), isTrue);
      expect(sameConversations([read()], [read({'id': 4})]), isFalse);
      for (final MapEntry(:key, :value) in changes.entries) {
        expect(sameConversations([read()], [read(value)]), isFalse, reason: key);
        expect(sameConversations([read(value)], [read(value)]), isTrue, reason: key);
      }
      final one = read(), two = read({'id': 4});
      expect(sameConversations([one, two], [two, one]), isFalse, reason: 'the order');
      expect(sameConversations([one, two], [one]), isFalse, reason: 'one gone');
      expect(sameConversations([one], [one, two]), isFalse, reason: 'one more');
      expect(sameConversations([], []), isTrue);
    });

    testWidgets('the feed tells of it once, whatever it is, and not again', (tester) async {
      final phone = ListPhone([for (final id in [1, 2, 3, 4, 5]) {...three, 'id': id, 'date': at - id * 1000}])..install();
      final feed = ConversationFeed();
      addTearDown(feed.dispose);
      unawaited(feed.load());
      await settle(tester);
      var told = 0;
      feed.addListener(() => told++);
      final had = phone.conversations[2];

      /// How often the feed tells once the phone has conversation 3 [as] this and says it changed.
      Future<int> after(Map<String, Object?>? as) async {
        told = 0;
        phone.conversations.removeWhere((c) => c['id'] == 3);
        if (as != null) phone.conversations.add(as);
        feed.changed(3);
        await settle(tester);
        return told;
      }

      final held = feed.items;
      expect(await after(had), 0);
      expect(feed.items, same(held), reason: 'the list held is the very one it was');
      for (final MapEntry(:key, :value) in changes.entries) {
        final now = {...had, ...value};
        expect(await after(now), 1, reason: key);
        expect(feed.items!.firstWhere((c) => c.id == 3).same(Conversation.from(now)), isTrue, reason: key);
        expect(await after(now), 0, reason: '$key, said already');
        expect(await after(had), 1, reason: '$key, as it was again');
      }
      expect([for (final c in feed.items!) c.id], [1, 2, 3, 4, 5]);
      expect(await after({...had, 'date': at}), 1);
      expect([for (final c in feed.items!) c.id], [3, 1, 2, 4, 5], reason: 'the order');
      expect(await after(null), 1);
      expect([for (final c in feed.items!) c.id], [1, 2, 4, 5], reason: 'one gone');
      expect(await after(null), 0);
    });

    testWidgets('an error that has passed is told, though the rows are the ones there were', (tester) async {
      _phone();
      final feed = ConversationFeed();
      addTearDown(feed.dispose);
      unawaited(feed.load());
      await settle(tester);
      final phone = Sms.calls;
      addTearDown(() => Sms.calls = phone);
      Sms.calls = _Away();
      unawaited(feed.load());
      await settle(tester);
      expect((feed.error, feed.items!.length), ('no answer', 200));
      var told = 0;
      feed.addListener(() => told++);
      Sms.calls = phone;
      feed.changed(1);
      await settle(tester);
      expect((feed.error, told), (null, 1));
      feed.changed(1);
      await settle(tester);
      expect(told, 1);
    });

    testWidgets('the first reading of a new day is told, whose rows say their times by the day', (tester) async {
      _phone();
      final feed = ConversationFeed();
      addTearDown(feed.dispose);
      unawaited(feed.load());
      await settle(tester);
      var told = 0;
      feed.addListener(() => told++);
      Future<int> readAgain() async {
        told = 0;
        feed.changed(1);
        await settle(tester);
        return told;
      }

      expect(await readAgain(), 0);
      final today = ConversationFeed.clock();
      ConversationFeed.clock = () => today.add(const Duration(days: 1));
      expect(await readAgain(), 1);
      expect(await readAgain(), 0);
    });

    testWidgets('a row changed by hand while it was being read: what the phone has is what is shown', (tester) async {
      final phone = ListPhone([for (final id in [1, 2, 3]) {...three, 'id': id, 'date': at - id * 1000, 'unread': id == 3}])..install();
      final feed = ConversationFeed();
      addTearDown(feed.dispose);
      unawaited(feed.load());
      await settle(tester);
      var told = 0;
      feed.addListener(() => told++);
      bool unread() => feed.items!.firstWhere((c) => c.id == 3).unread;

      // The phone has not heard of it when it answers.
      phone.held.add('conversationsPage');
      feed.changed(3);
      await settle(tester);
      feed.patch(3, (c) => c.copyWith(unread: false));
      expect((told, unread()), (1, false));
      phone.release();
      await settle(tester);
      expect((told, unread()), (2, true));

      // And has.
      phone.held.add('conversationsPage');
      feed.changed(3);
      await settle(tester);
      feed.patch(3, (c) => c.copyWith(unread: false));
      phone.conversations[2]['unread'] = false;
      phone.release();
      await settle(tester);
      expect((told, unread()), (3, false));
    });

    testWidgets('the notice of the old texting app follows what the phone says of it', (tester) async {
      _phone();
      final was = Sms.calls, android = _Android(was);
      Sms.calls = android;
      addTearDown(() => Sms.calls = was);
      final shell = await _window(tester);
      final notice = find.text('Texts from some people not arriving?');
      Finder of(String app) => find.textContaining('If RCS chats were on in $app,');
      var id = 0;
      // One page put in place of another, as the phone is asked at.
      Future<void> turn() async {
        id++;
        shell.openThread(id, _people(id));
        await _twoSeconds(tester);
      }

      await turn();
      await turn();
      expect(notice, findsNothing);
      android.arriving = {'oldInstalled': true, 'oldHasRcs': true};
      await turn();
      expect((notice.evaluate().length, of('your old texting app').evaluate().length), (1, 1));
      android.arriving = {'oldInstalled': true, 'oldHasRcs': true, 'oldLabel': 'Messages'};
      await turn();
      expect(of('Messages'), findsOneWidget);
      android.status = {'isDefault': false, 'bridge': true, 'sms': true, 'contacts': true, 'notifications': true, 'phone': true};
      await turn();
      expect(notice, findsNothing, reason: 'beside Google Messages');
      android.status = {...android.status, 'isDefault': true};
      await turn();
      expect(of('Messages'), findsOneWidget);
      android.arriving = {'oldInstalled': false, 'oldHasRcs': true, 'oldLabel': 'Messages'};
      await turn();
      expect(notice, findsNothing, reason: 'taken off the phone');
      await _shut(tester);
    });

    // What the list is drawn by and no conversation says: none of what is read again below is new.
    group('though it is in none of the conversations:', () {
      late PluginRegistry shipped;
      late SmsCalls calls;
      setUp(() {
        shipped = PluginRegistry.instance;
        calls = Sms.calls;
      });
      tearDown(() {
        PluginRegistry.instance = shipped;
        Sms.calls = calls;
      });

      /// How often the list is told as [thread] is said to have changed, and nothing has.
      Future<int> told(WidgetTester tester, int thread) async {
        final was = ConversationsScreen.searchChanges.value;
        Sms.instance.changes.add(thread);
        await settle(tester);
        return ConversationsScreen.searchChanges.value - was;
      }

      testWidgets('one sorted as the newest are read again, a plugin having been switched on meanwhile', (tester) async {
        final plugin = _SlowTickets();
        PluginRegistry.instance = PluginRegistry([plugin]);
        final phone = _withTicket(80, of: 100);
        final state = classicListState()..setFlag(PluginRegistry.switchKey(plugin), false);
        await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), state);
        phone.held.add('conversationsPage');
        expect(await told(tester, 1), 0);
        // Sixty-four are sorted as the list is drawn with the plugin on, and the rest as the phone's answer is handed over.
        state.setFlag(PluginRegistry.switchKey(plugin), true);
        await tester.pump();
        expect(_tickets, findsNothing);
        phone.release();
        await tester.pump();
        await settle(tester);
        expect(_tickets, findsOneWidget);
        expect(await told(tester, 1), 0);
        await _shut(tester);
      });

      testWidgets('one far down a long list, sorted as the newest are read again for a text that came while the app opened', (tester) async {
        PluginRegistry.instance = PluginRegistry([_SlowTickets()]);
        final phone = _withTicket(140, of: 200)..held.add('conversationsPage');
        await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
        expect(await told(tester, 1), 0);
        phone.release();
        // The list is drawn as it was read, a hundred and four of it sorted, before what waits has its turn: the sorting
        // of the rest, and the newest read again.
        await tester.pump();
        await tester.pump();
        expect(find.text('See you at 1'), findsOneWidget);
        expect(_tickets, findsNothing);
        await _twoSeconds(tester);
        expect(_tickets, findsOneWidget);
        expect(await told(tester, 1), 0);
        await _shut(tester);
      });

      testWidgets('what the phone a computer is paired with does for one: deleting, by the cleaner and of those chosen', (tester) async {
        PluginRegistry.instance = PluginRegistry([TicketsPlugin(), const CleanerPlugin()]);
        _withTicket(2, of: 3);
        final paired = _Paired(calls);
        Sms.calls = paired;
        await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), classicListState());
        final cleaner = find.byKey(const ValueKey('quick-Clean up'));
        final delete = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Delete');
        expect(cleaner, findsNothing);
        paired.caps = {'deleteThreads'};
        expect(await told(tester, -1), 1);
        expect(cleaner, findsOneWidget);
        expect(await told(tester, -1), 0);
        paired.caps = {};
        expect(await told(tester, -1), 1);
        expect(cleaner, findsNothing);

        await tester.longPress(find.text('See you at 1'));
        await settle(tester);
        await tester.tap(find.text('Select').last);
        await settle(tester);
        expect(find.text('1 selected'), findsOneWidget);
        expect(delete, findsNothing);
        paired.caps = {'deleteThreads'};
        expect(await told(tester, -1), 1);
        expect(delete, findsOneWidget);
        await _shut(tester);
      });
    });
  });

  group('list22: Notes\' row beside a long note', () {
    testWidgets('what the row makes of a note of 1,000 lines, and again for each key typed in it', (tester) async {
      final note = _longNote(1000);
      final doc = NotesDoc(_Port())..edited(note);
      await _notesRow(tester, doc);
      expect(_peek, findsOneWidget);
      final first = _lines(tester);
      _perf('list22', 'lines of a note of 1,000 lines made and laid out for the 4.2 its row shows', first.length, 'line widgets');
      expect(first.length, inInclusiveRange(40, 64));
      final shown = tester.widget<MarkdownView>(_peek).markdown;

      // Keys at the note's end, where most of them are.
      const keys = 20;
      SyntaxWork.reset();
      var parsed = 0, made = 0, letters = 0;
      var lines = first;
      for (var i = 0; i < keys; i++) {
        final was = SyntaxWork.whole + SyntaxWork.again;
        doc.edited('${doc.text}x');
        await tester.pump();
        final now = _lines(tester);
        made += _made(lines, now);
        lines = now;
        final reads = SyntaxWork.whole + SyntaxWork.again - was;
        parsed += reads;
        letters += reads * tester.widget<MarkdownView>(_peek).markdown.length;
      }
      _perf('list22', 'notes parsed whole, and kept, for $keys keys typed at the end of that note, its row beside it', parsed, 'parses');
      _perf('list22', 'letters of the note parsed for those $keys keys (the note is ${note.length})', letters, 'characters');
      _perf('list22', 'lines made and laid out again for those $keys keys', made, 'line widgets');
      expect((parsed, letters, made), (0, 0, 0));
      expect(tester.widget<MarkdownView>(_peek).markdown, shown);

      // And at its top, in what the row shows.
      SyntaxWork.reset();
      lines = _lines(tester);
      made = 0;
      for (var i = 0; i < 5; i++) {
        doc.edited(doc.text.replaceFirst('Met ', 'Met x'));
        await tester.pump();
        final now = _lines(tester);
        made += _made(lines, now);
        lines = now;
      }
      expect(SyntaxWork.whole, 5);
      expect(tester.widget<MarkdownView>(_peek).markdown, contains('Met xxxxx**Sam**'));
      expect(made, lessThanOrEqualTo(5 * 64));
      _perf('list22', 'lines made and laid out again for 5 keys typed in the lines the row shows', made, 'line widgets');
      expect(tester.takeException(), isNull);
      doc.flush();
      await _shut(tester);
    });

    test('letters of a note read for what a screen reader is told of it', () {
      final note = _longNote(100000);
      final long = note.substring(0, 100000);
      notePreviewRead = 0;
      final words = notePreviewWords(long);
      expect(words, startsWith('Week 1 Met Sam about the plan'));
      expect(words, endsWith('…'));
      _perf('list22', 'letters read of a note of 100,000 for the 200 its row says, at each drawing of the row', notePreviewRead, 'characters');
      expect(notePreviewRead, lessThan(1000));
      expect(words, _wordsBefore(long));
    });

    test('what a screen reader is told is what it was, of any note', () {
      final random = Random(22);
      for (final note in [..._notes().values, '', '\n', '   ', '**', '**\nb', 'a \n b', for (var i = 0; i < 400; i++) _anyNote(random, random.nextInt(120))]) {
        for (final most in [0, 1, 7, 40, 200, 5000]) {
          expect(notePreviewWords(note, most: most), _wordsBefore(note, most: most), reason: '$most of:\n$note');
        }
      }
    });

    test('the head of a note is its first forty lines and on to where nothing is open, sixty-four at most; the whole note where there is no such place', () {
      final notes = _notes();
      int linesOf(String name) => notePreviewHead(notes[name]!).split('\n').length;
      bool whole(String name) => identical(notePreviewHead(notes[name]!), notes[name]);
      expect(linesOf('a thousand lines'), inInclusiveRange(40, 42));
      expect(linesOf('a list with no blank line'), 40);
      expect(linesOf('front matter as long as it may be'), 40);
      expect(linesOf('a code block closed before the cut'), inInclusiveRange(40, 42));
      for (final name in [
        'a code block open at line 40', 'a code block never closed', 'a code block in a list', 'a code block in a quote', 'a formula over many lines', 'an edge of a formula, and its other far down',
        'HTML over blank lines', 'one paragraph of many lines', 'emphasis opened at the top and closed far down', 'a heading of many lines, underlined at its foot', 'lines ended as Windows ends them', 'a line ended as an old Mac did',
      ]) {
        expect(whole(name), isTrue, reason: name);
      }

      // A note no longer than that is given as it is, and so is one a line longer with nothing after it to cut.
      for (final short in ['', 'One line', '# Two\n', [for (var i = 0; i < 40; i++) 'line $i\n'].join().trimRight()]) {
        expect(identical(notePreviewHead(short), short), isTrue);
      }

      final random = Random(2);
      var cut = 0;
      for (final note in [...notes.values, for (var i = 0; i < 2000; i++) _anyNote(random, 30 + random.nextInt(120))]) {
        final head = notePreviewHead(note);
        if (identical(head, note)) continue;
        cut++;
        expect(note.startsWith('$head\n'), isTrue);
        expect('\n'.allMatches(head).length + 1, inInclusiveRange(40, 64));
        // Whatever is typed below the line the cut stands before, the head is the same words.
        final next = note.indexOf('\n', head.length + 1);
        final kept = next < 0 ? note : note.substring(0, next);
        for (final below in ['', '\n', '\nx', '\n```\nx', '\n\$\$\n', '\n-->\n---\n', '\n${_anyNote(random, 20)}']) {
          expect(notePreviewHead('$kept$below'), head, reason: 'followed by $below');
        }
      }
      expect(cut, greaterThan(500));
    });

    testWidgets('the row draws the head of a note as it drew the whole of it', (tester) async {
      await tester.runAsync(_fonts);
      // A note, and what of it is drawn under it.
      final shown = ValueNotifier(('', ''));
      addTearDown(shown.dispose);
      final whole = GlobalKey(), head = GlobalKey();
      Widget drawn(GlobalKey key, String markdown) => RepaintBoundary(
            key: key,
            child: MarkdownView(markdown: markdown, lines: ConversationRow.notePeekLines),
          );
      await pumpScreen(
        tester,
        await loadSheet(tester),
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 260,
            child: ValueListenableBuilder(
              valueListenable: shown,
              builder: (context, shown, _) => Column(mainAxisSize: MainAxisSize.min, children: [drawn(whole, shown.$1), drawn(head, shown.$2)]),
            ),
          ),
        ),
        classicListState(),
        platform: 'desktop',
      );

      Future<(Size, Uint8List)> picture(GlobalKey of) async {
        final box = of.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 2);
        final bytes = (await image.toByteData())!.buffer.asUint8List();
        image.dispose();
        return (box.size, bytes);
      }

      Future<bool> alike(String words, String cut) async {
        shown.value = (words, cut);
        await tester.pump();
        final (a, b) = (await tester.runAsync(() async => (await picture(whole), await picture(head))))!;
        expect(a.$1.height, greaterThan(50));
        return a.$1 == b.$1 && _equal(a.$2, b.$2);
      }

      // What the pictures would show of a note cut anywhere: these are drawn otherwise by what stands far below.
      for (final name in ['emphasis opened at the top and closed far down', 'an edge of a formula, and its other far down']) {
        final words = _notes()[name]!;
        expect(await alike(words, words.split('\n').take(40).join('\n')), isFalse, reason: name);
      }

      final random = Random(4);
      final notes = [..._notes().entries, for (var i = 0; i < 260; i++) MapEntry('note $i', _anyNote(random, 60 + random.nextInt(60)))];
      var cut = 0;
      final different = <String>[];
      for (final MapEntry(key: name, value: words) in notes) {
        final cutTo = notePreviewHead(words);
        if (identical(cutTo, words)) continue;
        cut++;
        if (!await alike(words, cutTo)) different.add('$name:\n$words');
      }
      expect(tester.takeException(), isNull);
      expect(different, isEmpty);
      expect(cut, greaterThan(100));
      await _shut(tester);
    });
  });
}

bool _equal(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
