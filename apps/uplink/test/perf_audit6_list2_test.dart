import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/conversation_feed.dart';
import 'package:ghost_messaging/chat/notes_to_self.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/net/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show RoomEvent;
import 'package:ghost_messaging/notes/notes_doc.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/conversations.dart';
import 'package:ghost_messaging/ui/hangout_screen.dart' show HangoutScreen;
import 'package:ghost_messaging/ui/shell.dart';
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/voice.dart';
// ignore: implementation_imports
import 'package:uplink_notes/src/editor/view/line.dart' show EditorLine;
// ignore: implementation_imports
import 'package:uplink_notes/src/editor/view/syntax_tree.dart' show SyntaxWork;
import 'package:uplink_notes/uplink_notes.dart' show MarkdownView;

import 'support/list_harness.dart';

/// The sixth performance audit's second pass in the list of conversations (lib/ui/conversations.dart,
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
Circle _circle() {
  final circle = Circle(
    seed: '7' * 64,
    owner: '',
    manifest: CircleManifest(owner: '', version: 1, name: 'Night Owls', hue: 'indigo', icon: 'sparkles', spaces: [
      for (final (i, s) in ['General', 'Lounge', 'Games'].indexed) CircleSpace(seed: '7${'abc'[i]}' * 32, name: s, kind: SpaceKind.text, order: i),
    ]),
  );
  Circles.instance.join(circle);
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

/// The fields class [name] of lib/sms.dart declares, whatever their types: the names at the end of each declaration.
Set<String> _fieldsOf(String name) {
  final source = File('lib/sms.dart').readAsStringSync();
  final from = source.indexOf('\nclass $name {');
  final body = source.substring(from, source.indexOf('\n}', from));
  final names = RegExp(r'\w+(?:, \w+)*$');
  return {for (final m in RegExp(r'^  final ([^;=]+);', multiLine: true).allMatches(body)) ...names.firstMatch(m[1]!)![0]!.split(', ')};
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
      final circle = _circle();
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
      final circle = _circle();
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
  });

  group('list22: Notes\' row beside a long note', () {
    testWidgets('what the row makes of a note of 1,000 lines, and again for each key typed in it', (tester) async {
      final note = _longNote(1000);
      final doc = NotesDoc(_Port())..edited(note);
      await _notesRow(tester, doc);
      expect(_peek, findsOneWidget);
      final first = _lines(tester);
      _perf('list22', 'lines of a note of 1,000 lines made and laid out for the 4.2 its row shows', first.length, 'line widgets');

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
    });
  });
}
