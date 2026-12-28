// A loaded machine takes its time over 60 drawn lines; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async' show Completer;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/claude/claude_agent.dart' show FakeClaudeShell;
import 'package:ghost_messaging/claude/claude_dm.dart';
import 'package:ghost_messaging/claude/claude_network.dart';
import 'package:ghost_messaging/claude/claude_runner.dart';
import 'package:ghost_messaging/github/github.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/chat_links.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/matrix.dart';
import 'package:ghost_messaging/inbox/merged_chats.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/threads.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';
import 'package:ghost_messaging/sms.dart' show Conversation;
import 'package:ghost_messaging/ui/common/common.dart';
import 'package:ghost_messaging/ui/chat/flat_line.dart';
import 'package:ghost_messaging/ui/work/work_ledger.dart';
import 'package:ghost_messaging/ui/inbox/inbox_thread.dart';
import 'package:ghost_messaging/ui/inbox/inbox_ui.dart';

import 'inbox_account_helper_test.dart' show FakeHelper;
import 'inbox_matrix_test.dart' as mx;
import 'inbox_signal_test.dart' as sig;
import 'inbox_whatsapp_test.dart' as wa;
import '../support/list_harness.dart' as ui;

/// The sixth performance audit, batch "inbox3" (lib/ui/inbox/inbox_ui.dart, lib/ui/inbox/inbox_thread.dart): which lines of an open
/// chat or thread of a linked network are built again for what happens in it, and how often a key builds its box. Each
/// measurement prints `PERF|<finding>|<what>|<number>|<unit>`; a count is held to [most], once the test is through.
void perf(String finding, String what, num number, String unit, {int? most}) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
  if (most != null && number > most) _over.add('$what: $number, held to $most');
}

final _over = <String>[];

const _t0 = 1763200000000;

/// Who says the [i]th message of a chat: three in a row each from three people and this account.
(String, String, bool) _by(int i) => switch ((i ~/ 3) % 4) {
      0 => ('U3', 'Maya Chen', false),
      1 => ('U4', 'Kevin Moss', false),
      2 => ('U5', 'Ana Ruiz', false),
      _ => ('me-1', 'Matt', true),
    };
int _at(int i) => _t0 + i * 60000;
String _words(int i) => 'Message $i, with a few more words to make it a line.';

/// Slack and the others as they are, with what the lines ask of them counted. A picture asked for is not brought down,
/// but by [fetch].
class _Account extends AccountHelper {
  _Account(super.service, {super.link, super.folder});

  /// Whose face was asked for, and which files.
  final faces = <String>[];
  final wanted = <int>[];

  @override
  void requestFace(String who, {String? chat, String? workspace}) {
    faces.add(who);
    super.requestFace(who, chat: chat, workspace: workspace);
  }

  @override
  Future<String?> fileOf(int fileId) async {
    wanted.add(fileId);
    return null;
  }

  Future<String?> fetch(int fileId) => super.fileOf(fileId);
}

/// How often the internet is asked for something; the answer is whatever [had] gives (nothing, in a test).
class _Internet extends HttpOverrides {
  _Internet(this.had);
  final HttpOverrides had;
  int asked = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    asked++;
    return had.createHttpClient(context);
  }
}

/// A card of a kind of its own, as a task's is (AssistantTaskCard).
class _TaskCard extends InboxCard {
  const _TaskCard({super.title});
}

/// A chat of a network, and how the network says what happens in it.
class _Chat {
  _Chat(this.n, this.id, {required this.say, required this.react, required this.read, required this.named, this.of = const []});
  final InboxNetwork n;
  final String id;

  /// Has the network say the [i]th message; that someone put a thumbs up on it; that someone read this account's own
  /// messages up to it.
  final void Function(int i) say, react, read;

  /// Has it say the name of someone who has said nothing here; null where the network never does (Matrix: a name
  /// comes with each message).
  final void Function()? named;

  /// The networks to put away with it.
  final List<InboxNetwork> of;
}

/// A helper's chat for the counts and the changes below, with everything its helper can say of it.
class _Helped {
  _Helped(this.n, this.wire, this.id);
  final _Account n;
  final FakeHelper wire;
  final String id;

  String name(int i) => n.id == 'slack' ? '${1763200000 + i * 60}.000001' : '${100000 + i}';
  void event(String ev, Map<String, Object?> e) => wire.event({'ev': ev, 'chat': id, ...e});
  void say(int i, {String? text, Map<String, Object?> more = const {}}) {
    final (who, name, mine) = _by(i);
    event('message', {'group': true, 'id': this.name(i), 'from': who, 'name': name, 'mine': mine, 'ts': _at(i), 'text': text ?? _words(i), 'media': const <Object?>[], ...more});
  }

  void reply(int i, {int root = 0}) => say(i, more: {'thread': name(root), 'quote': {'id': name(root)}});
  void react(int i, String who, {String emoji = '👍', bool off = false}) => event('reaction', {'target': name(i), 'from': who, 'emoji': emoji, if (off) 'remove': true});
}

/// What is built while [during] runs and in the frames after it: messages as lines, texts as bubbles, message boxes,
/// and widgets in all.
Future<({int lines, int bubbles, int boxes, int all})> _built(WidgetTester tester, void Function() during) async {
  var lines = 0, bubbles = 0, boxes = 0, all = 0;
  debugOnRebuildDirtyWidget = (e, once) {
    all++;
    if (e.widget is InboxLine) lines++;
    if ('${e.widget.runtimeType}' == '_InboxBubble') bubbles++;
    if (e.widget is InboxComposer) boxes++;
  };
  try {
    during();
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return (lines: lines, bubbles: bubbles, boxes: boxes, all: all);
}

/// The one frame after [change].
Future<void> _then(WidgetTester tester, void Function() change) {
  change();
  return tester.pump(const Duration(milliseconds: 16));
}

/// The line of the message [id].
Finder _line(String id) => find.byWidgetPredicate((w) => w is InboxLine && w.message.id == id, description: 'the line of $id');
Finder _in(String id, Finder what) => find.descendant(of: _line(id), matching: what);

/// [path] drawn as a picture, and as someone's face.
Finder _picture(String path) => find.byWidgetPredicate((w) {
      if (w is! Image) return false;
      final p = w.image is ResizeImage ? (w.image as ResizeImage).imageProvider : w.image;
      return p is FileImage && p.file.path == path;
    }, description: 'the picture $path');
Finder _face(String path) => find.byWidgetPredicate((w) => w is Avatar && w.people.first.photo == path, description: 'the face $path');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState app;
  setUp(() {
    ui.ListPhone(const []).install();
    dir = Directory.systemTemp.createTempSync('perf-audit6-inbox3');
    app = AppState();
    ChatLinks.reset(app);
    MergedChats.reset();
  });
  tearDown(() {
    Inbox.instance = null;
    ChatLinks.reset();
    MergedChats.reset();
    dir.deleteSync(recursive: true);
    final over = [..._over];
    _over.clear();
    expect(over, isEmpty);
  });

  /// [service] signed in, with one group chat (where [id] is given, a chat with one person) and nothing said in it.
  Future<_Helped> helped(WidgetTester tester, HelperService service, {String? id, String title = '#general'}) async {
    final wire = FakeHelper()..linked = true;
    // A Discord chat with one person is in no server.
    final team = switch (service.id) { 'slack' => 'T1', 'discord' when id == null => '10', _ => null };
    wire.answer = (r) => switch (r['op']) {
          'workspaces' => [if (service.workspaces) {'id': team ?? '10', 'name': 'Acme', 'me': 'me-1', 'connected': true}],
          'chats' => const <Object?>[],
          'history' || 'thread' => const {'messages': <Object?>[]},
          _ => null,
        };
    final n = _Account(service, link: () async => wire.lines, folder: '${dir.path}/${service.id}');
    final h = _Helped(n, wire, id ?? switch (service.id) { 'slack' => 'T1-C1', 'discord' => 'guild:10:100', _ => 't1' });
    await n.start(app);
    wire.event({'ev': 'linked', 'linked': true, 'conversation_v2': true, 'connected': true, 'me': 'me-1', 'name': 'Matt', 'handle': 'matt'});
    wire.event({
      'ev': 'chat', 'id': h.id, 'team': ?team, 'title': title, 'group': id == null, 'member': true, 'can_send': true,
      if (team != null) ...{'kind': id == null ? 'channel' : 'dm', 'name': title.replaceFirst('#', '')},
    });
    await tester.pump();
    expect(n.state, InboxState.ready);
    Inbox.instance = Inbox.of([n]);
    return h;
  }

  Future<_Chat> account(WidgetTester tester, HelperService service) async {
    final h = await helped(tester, service);
    return _Chat(h.n, h.id,
        say: h.say,
        react: (i) => h.react(i, 'U5'),
        read: (i) => h.event('receipt', {'id': h.name(i), 'from': 'U5', 'kind': 'read', 'ts': _at(i)}),
        named: () => h.wire.event({'ev': 'name', 'id': 'U99', 'name': 'Someone Elsewhere'}),
        of: [h.n]);
  }

  Future<_Chat> signal(WidgetTester tester) async {
    final wire = sig.FakeHelper()..linked = true;
    final n = Signal(link: () async => wire.lines, folder: '${dir.path}/signal');
    await n.start(app);
    wire.event({'ev': 'group', 'id': 'crew', 'title': 'Weekend crew'});
    await tester.pump();
    return _Chat(n, 'crew',
        say: (i) {
          final (who, name, mine) = _by(i);
          wire.event({'ev': 'message', 'chat': 'crew', 'group': true, 'from': mine ? '' : 'aci-$who', 'name': mine ? '' : name, 'mine': mine, 'ts': _at(i), 'text': _words(i), 'media': const <Object?>[]});
        },
        react: (i) => wire.event({'ev': 'reaction', 'chat': 'crew', 'target_ts': _at(i), 'from': 'aci-U5', 'emoji': '👍'}),
        read: (i) => wire.event({'ev': 'receipt', 'from': 'aci-U5', 'kind': 'read', 'ts': [for (var k = 0; k <= i; k++) if (_by(k).$3) _at(k)]}),
        named: () => wire.event({'ev': 'name', 'aci': 'aci-U99', 'name': 'Someone Elsewhere'}),
        of: [n]);
  }

  Future<_Chat> whatsapp(WidgetTester tester) async {
    final wire = wa.FakeHelper()..linked = true;
    final n = WhatsApp(link: () async => wire.lines, folder: '${dir.path}/whatsapp');
    await n.start(app);
    wire.event({'ev': 'group', 'id': wa.crew, 'title': 'Weekend crew'});
    await tester.pump();
    String jid(String who) => '1555010${who.substring(1)}@s.whatsapp.net';
    return _Chat(n, wa.crew,
        say: (i) {
          final (who, name, mine) = _by(i);
          wire.event({'ev': 'message', 'chat': wa.crew, 'group': true, 'id': 'M$i', 'from': mine ? wa.me : jid(who), 'name': mine ? '' : name, 'mine': mine, 'ts': _at(i), 'text': _words(i), 'media': const <Object?>[]});
        },
        react: (i) => wire.event({'ev': 'reaction', 'chat': wa.crew, 'target_id': 'M$i', 'from': jid('U5'), 'emoji': '👍'}),
        read: (i) => wire.event({'ev': 'receipt', 'chat': wa.crew, 'from': jid('U5'), 'kind': 'read', 'ids': [for (var k = 0; k <= i; k++) if (_by(k).$3) 'M$k']}),
        named: () => wire.event({'ev': 'name', 'jid': jid('U99'), 'name': 'Someone Elsewhere'}),
        of: [n]);
  }

  Future<_Chat> matrix(WidgetTester tester) async {
    const room = '!crew:matrix.org';
    final wire = mx.FakeHelper()
      ..status = mx.signedIn
      ..answer = (r) => switch (r['op']) { 'rooms' => [mx.group(), mx.dm()], 'messages' => const {'messages': <Object?>[], 'end': ''}, _ => null };
    final n = Matrix(link: () async => wire.lines, folder: '${dir.path}/matrix');
    await n.start(app);
    await tester.pump();
    return _Chat(n, room,
        say: (i) {
          final (who, name, mine) = _by(i);
          wire.event(mx.msg(room, '\$m$i', from: mine ? mx.me : '@${who.toLowerCase()}:matrix.org', name: name, text: _words(i), ts: _at(i)));
        },
        react: (i) => wire.event({'ev': 'reaction', 'room': room, 'id': '\$r$i', 'target': '\$m$i', 'from': '@u5:matrix.org', 'emoji': '👍'}),
        read: (i) => wire.event({'ev': 'receipt', 'room': room, 'id': '\$m$i', 'from': '@u5:matrix.org'}),
        named: null,
        of: [n]);
  }

  /// One person's Slack and Discord chats put together, three messages in the one and three in the other by turns.
  Future<_Chat> linked(WidgetTester tester) async {
    final slack = await helped(tester, slackService, id: 'T1-D1', title: 'Maya');
    final discord = await helped(tester, discordService, id: '100', title: 'maya_c');
    Inbox.instance = Inbox.of([slack.n, discord.n]);
    final p = ChatLinks.instance.link('slack:T1-D1', 'discord:100');
    _Helped at(int i) => (i ~/ 3).isEven ? slack : discord;
    return _Chat(MergedChats.instance, p,
        say: (i) => at(i).say(i, more: {'group': false}),
        react: (i) => at(i).react(i, 'U3'),
        read: (i) => at(i).event('receipt', {'id': at(i).name(i), 'from': 'U3', 'kind': 'read', 'ts': _at(i)}),
        named: () => slack.wire.event({'ev': 'name', 'id': 'U99', 'name': 'Someone Elsewhere'}),
        of: [slack.n, discord.n]);
  }

  /// The screen gone and the networks with it, so nothing of theirs is still to come.
  Future<void> putAway(WidgetTester tester, List<InboxNetwork> of) async {
    await tester.pumpWidget(const SizedBox.shrink());
    MergedChats.reset();
    for (final n in of) {
      n.dispose();
    }
    await ui.settle(tester);
  }

  group('inbox31: the lines of an open chat', () {
    for (final (name, open) in <(String, Future<_Chat> Function(WidgetTester))>[
      ('Slack', (t) => account(t, slackService)),
      ('Discord', (t) => account(t, discordService)),
      ('Messenger', (t) => account(t, messengerService)),
      ('Instagram', (t) => account(t, instagramService)),
      ('X', (t) => account(t, xService)),
      ('Signal', signal),
      ('WhatsApp', whatsapp),
      ('Matrix', matrix),
      ('Linked chats', linked),
    ]) {
      testWidgets('$name, 60 messages open', (tester) async {
        final c = await open(tester);
        if (c.of.length == 1) Inbox.instance = Inbox.of(c.of);
        for (var i = 0; i < 60; i++) {
          c.say(i);
        }
        await tester.pump();
        expect(c.n.messagesOf(c.id), hasLength(60));
        await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: c.n, chatId: c.id), app);
        final held = find.byType(InboxLine).evaluate().length;
        expect(held, greaterThan(8));
        perf('inbox31', '$name: lines of 60 messages that are on the screen', held, 'lines');

        final came = await _built(tester, () => c.say(60));
        expect(find.textContaining('Message 60,', findRichText: true), findsWidgets);
        perf('inbox31', '$name: lines built for one new message', came.lines, 'lines', most: 1);
        final reacted = await _built(tester, () => c.react(57));
        expect(find.text('👍'), findsWidgets);
        perf('inbox31', '$name: lines built for a reaction on one of them', reacted.lines, 'lines', most: 1);
        final read = await _built(tester, () => c.read(60));
        perf('inbox31', '$name: lines built as this account\'s own are read', read.lines, 'lines', most: 0);
        final named = c.named == null ? null : await _built(tester, c.named!);
        if (named != null) perf('inbox31', '$name: lines built for a name learned elsewhere', named.lines, 'lines', most: 0);
        if (name == 'Slack') {
          perf('inbox31', 'Slack: widgets of every kind built for one new message', came.all, 'widgets');
          perf('inbox31', 'Slack: widgets of every kind built for a reaction on one of them', reacted.all, 'widgets');
          perf('inbox31', 'Slack: widgets of every kind built for a name learned elsewhere', named!.all, 'widgets');
        }
        expect(tester.takeException(), isNull);
        await putAway(tester, c.of);
      });
    }

    testWidgets('texts linked with a chat of Slack\'s', (tester) async {
      final texts = ui.ListPhone.conversation(7, '+15550100', 'Text 5', name: 'Maya', minutes: 1);
      final phone = ui.ListPhone([texts])..install();
      phone.messages[7] = [
        for (var i = 5; i >= 0; i--) {'id': i + 1, 'kind': 'sms', 'address': '+15550100', 'body': 'Text $i', 'date': _at(i), 'outgoing': i.isOdd, 'state': 'sent'},
      ];
      final h = await helped(tester, slackService, id: 'T1-D1', title: 'Maya');
      final p = ChatLinks.instance.link('text:+15550100', 'slack:T1-D1');
      final merged = MergedChats.instance..noteTexts([Conversation.from(texts)]);
      for (var i = 6; i < 12; i++) {
        h.say(i, more: {'from': 'U3', 'name': 'Maya Chen', 'mine': false, 'group': false});
      }
      await tester.pump();
      await merged.load(p);
      expect(merged.messagesOf(p), hasLength(12));
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: merged, chatId: p), app);
      expect(find.byType(InboxLine), findsNWidgets(6));
      expect(find.text('Text 5'), findsOneWidget);
      final came = await _built(tester, () => h.say(12, more: {'group': false}));
      expect(find.byType(InboxLine), findsNWidgets(7));
      perf('inbox31', 'Six texts linked with a Slack chat: bubbles built for one new message', came.bubbles, 'bubbles', most: 0);
      perf('inbox31', 'Six texts linked with a Slack chat: lines built for one new message', came.lines, 'lines', most: 1);
      expect(tester.takeException(), isNull);
      await putAway(tester, [h.n]);
    });

    testWidgets('a thread of Slack\'s', (tester) async {
      final h = await helped(tester, slackService);
      h.say(0, more: {'replies': 8});
      for (var i = 1; i <= 8; i++) {
        h.reply(i);
      }
      await tester.pump();
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxThreadScreen(network: h.n, chatId: h.id, root: h.n.messagesOf(h.id).first, chat: '#general'), app);
      expect(find.byType(InboxLine), findsNWidgets(9));

      InboxThreads.debugMade = 0;
      final elsewhere = await _built(tester, () => h.say(20));
      perf('inbox31', 'A Slack thread of 8 replies: times they are looked for, for one message in its channel', InboxThreads.debugMade, 'times', most: 1);
      perf('inbox31', 'A Slack thread of 8 replies: lines built for one message in its channel', elsewhere.lines, 'lines', most: 0);
      final reacted = await _built(tester, () => h.react(5, 'U5'));
      expect(_in(h.name(5), find.text('👍')), findsOneWidget);
      perf('inbox31', 'A Slack thread of 8 replies: lines built for a reaction on one of them', reacted.lines, 'lines', most: 1);
      final named = await _built(tester, () => h.wire.event({'ev': 'name', 'id': 'U99', 'name': 'Someone Elsewhere'}));
      perf('inbox31', 'A Slack thread of 8 replies: lines built for a name learned elsewhere', named.lines, 'lines', most: 0);
      expect(tester.takeException(), isNull);
      await putAway(tester, [h.n]);
    });

    testWidgets('a task\'s thread, at each word of what it is doing', (tester) async {
      Inbox.instance = Inbox.of(const []);
      ClaudeNetwork.debugReset();
      ClaudeNetwork.forTest = (
        send: (method, url, headers, body) => Completer<({int status, String body})>().future,
        log: ClaudeTaskMemory(),
        shell: (dir) => FakeClaudeShell((c) async => (code: 0, out: 'ok')),
        key: 'none',
      );
      addTearDown(() {
        ClaudeNetwork.debugReset();
        ClaudeNetwork.forTest = null;
      });
      ClaudeNetwork.startApp(app);
      app.set('plugin_claude', 'on');
      app.set('claude_desk', jsonEncode(const ClaudeDeskSetup(runHere: false).toJson()));
      final n = ClaudeNetwork.instance, dm = n.dm;
      final task = await dm.write('Fix the TL;DR crash');
      for (var i = 0; i < 6; i++) {
        await dm.write('Step $i of it is done.', root: task, by: i.isEven ? ClaudeBy.claude : ClaudeBy.me);
      }
      await dm.say(dm.stateOf(task).copyWith(status: ClaudeTaskStatus.running, runner: 'Matt\'s Mac', doing: 'Starting'));
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxThreadScreen(network: n, chatId: ClaudeNetwork.chatId, root: n.messageOf(dm.message(task)!), chat: 'Claude'), app);
      expect(find.byType(InboxLine), findsNWidgets(7));
      var lines = 0;
      InboxThreads.debugMade = 0;
      for (var i = 0; i < 5; i++) {
        lines += (await _built(tester, () => dm.say(dm.stateOf(task).copyWith(doing: 'Running test $i')))).lines;
        expect(find.textContaining('Running test $i', findRichText: true), findsWidgets);
      }
      perf('inbox31', 'A task\'s thread of 6 answers: lines built for five words of what it is doing', lines, 'lines', most: 5);
      perf('inbox31', 'A task\'s thread of 6 answers: times they are looked for, for five words of what it is doing', InboxThreads.debugMade, 'times');
      expect(tester.takeException(), isNull);
      await ui.pumpScreen(tester, await ui.loadSheet(tester), const SizedBox(), app);
    });

    /// What is changed in a chat or a thread of it, each looked for in the one frame after it. [from] is the first of
    /// four messages in a row from Ana, [more] what each of hers says besides, and [send] says something here.
    Future<void> changes(WidgetTester tester, _Helped h, {required int from, required Map<String, Object?> more, required Future<void> Function(String text) send}) async {
      final n = h.n;
      String id(int i) => h.name(i);
      void ana(int i, {String? text, List<Object?> media = const []}) => h.say(i, text: text, more: {'from': 'U5', 'name': 'Ana Ruiz', 'mine': false, 'media': media, ...more});
      final face = '${dir.path}/ana.png';
      File(face).writeAsBytesSync(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));

      // Someone's name, and their face, on the first line of what they said.
      expect(_in(id(from), find.text('Ana Ruiz')), findsOneWidget);
      expect(_in(id(from + 1), find.text('Ana Ruiz')), findsNothing);
      await _then(tester, () => h.wire.event({'ev': 'name', 'id': 'U5', 'name': 'Ana Lopez'}));
      expect(_in(id(from), find.text('Ana Lopez')), findsOneWidget);
      expect(_in(id(from), _face(face)), findsNothing);
      await _then(tester, () => h.wire.event({'ev': 'name', 'id': 'U5', 'avatar': face}));
      expect(_in(id(from), _face(face)), findsOneWidget);

      // Words changed.
      await _then(tester, () => h.event('edited', {'target': id(from + 1), 'text': 'Said otherwise'}));
      expect(_in(id(from + 1), find.textContaining('Said otherwise', findRichText: true)), findsWidgets);
      expect(_in(id(from + 1), find.textContaining('(edited)', findRichText: true)), findsWidgets);
      expect(_in(id(from + 1), find.textContaining('Message ${from + 1},', findRichText: true)), findsNothing);

      // An app's card, and the same card saying something else.
      await _then(tester, () => h.event('cards', {'target': id(from + 1), 'cards': [{'title': 'Firing: disk full'}]}));
      expect(_in(id(from + 1), find.textContaining('Firing: disk full', findRichText: true)), findsWidgets);
      await _then(tester, () => h.event('cards', {'target': id(from + 1), 'cards': [{'title': 'Resolved: disk full'}]}));
      expect(_in(id(from + 1), find.textContaining('Resolved: disk full', findRichText: true)), findsWidgets);
      expect(_in(id(from + 1), find.textContaining('Firing: disk full', findRichText: true)), findsNothing);

      // Reactions: one, another of the kind, one taken off, and this account's own.
      FlatLine drawn(int i) => tester.widget<FlatLine>(_in(id(i), find.byType(FlatLine)));
      await _then(tester, () => h.react(from + 2, 'U3'));
      expect(drawn(from + 2).reactions, [(emoji: '👍', count: 1, mine: false)]);
      await _then(tester, () => h.react(from + 2, 'U4'));
      expect(drawn(from + 2).reactions, [(emoji: '👍', count: 2, mine: false)]);
      await _then(tester, () => h.react(from + 2, 'U4', off: true));
      expect(drawn(from + 2).reactions, [(emoji: '👍', count: 1, mine: false)]);
      await _then(tester, () => h.react(from + 2, 'me-1'));
      expect(drawn(from + 2).reactions, [(emoji: '👍', count: 2, mine: true)]);

      // This account named in it.
      expect(drawn(from + 3).mentionsMe, isFalse);
      await _then(tester, () => h.say(from + 3, more: {'from': 'U5', 'mine': false, 'mentions': ['me-1'], ...more}));
      expect(drawn(from + 3).mentionsMe, isTrue);

      // A picture that comes, and is brought down.
      await _then(tester, () => ana(from + 4, text: 'Look', media: [{'pointer': {'key': 'p$from'}, 'mime': 'image/png', 'name': 'tent.png'}]));
      final file = n.messagesOf(h.id).singleWhere((m) => m.id == id(from + 4)).media.single.fileId;
      final had = h.wire.answer;
      h.wire.answer = (r) {
        if (r['op'] == 'download') File('${r['path']}').writeAsBytesSync(File(face).readAsBytesSync());
        return had(r);
      };
      final path = (await tester.runAsync(() => n.fetch(file)))!;
      expect(find.descendant(of: _line(id(from + 4)), matching: _picture(path)), findsNothing);
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.descendant(of: _line(id(from + 4)), matching: _picture(path)), findsOneWidget);

      // The first of a run gone: the next has its name and its face.
      await _then(tester, () => h.event('deleted', {'target': id(from)}));
      expect(_line(id(from)), findsNothing);
      expect(_in(id(from + 1), find.text('Ana Lopez')), findsOneWidget);
      expect(_in(id(from + 1), _face(face)), findsOneWidget);

      // One of this account's that is refused.
      h.wire.answer = (r) => r['op'] == 'send' ? throw StateError('Refused') : had(r);
      final sending = send('Will not go');
      await tester.pump(const Duration(milliseconds: 16));
      await sending;
      await tester.pump(const Duration(milliseconds: 16));
      final failed = n.messagesOf(h.id).last;
      expect((failed.text, failed.state), ('Will not go', 'failed'));
      expect(find.descendant(of: find.byWidgetPredicate((w) => w is InboxLine && w.message.text == 'Will not go'), matching: find.text('Not sent')), findsOneWidget);
      await _then(tester, () => n.deleteMessage(h.id, failed.id));
      expect(find.text('Not sent'), findsNothing);
      h.wire.answer = had;
      expect(tester.takeException(), isNull);
    }

    testWidgets('each change reaches its line, in the frame after it', (tester) async {
      final h = await helped(tester, slackService);
      for (var i = 0; i < 60; i++) {
        h.say(i);
      }
      for (var i = 60; i < 64; i++) {
        h.say(i, more: {'from': 'U5', 'name': 'Ana Ruiz', 'mine': false});
      }
      await tester.pump();
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: h.n, chatId: h.id), app);
      await changes(tester, h, from: 60, more: const {}, send: (text) => h.n.send(h.id, text).catchError((_) {}));
      await ui.settle(tester);
      await putAway(tester, [h.n]);
    });

    testWidgets('and in a thread', (tester) async {
      final h = await helped(tester, slackService);
      final more = {'thread': h.name(0), 'quote': {'id': h.name(0)}};
      h.say(0);
      h.reply(1);
      h.reply(2);
      for (var i = 60; i < 64; i++) {
        h.say(i, more: {'from': 'U5', 'name': 'Ana Ruiz', 'mine': false, ...more});
      }
      await tester.pump();
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxThreadScreen(network: h.n, chatId: h.id, root: h.n.messagesOf(h.id).first, chat: '#general'), app);
      expect(find.byType(InboxLine), findsNWidgets(7));
      // The message it hangs from.
      await _then(tester, () => h.event('edited', {'target': h.name(0), 'text': 'Asked otherwise'}));
      expect(_in(h.name(0), find.textContaining('Asked otherwise', findRichText: true)), findsWidgets);
      await _then(tester, () => h.wire.event({'ev': 'name', 'id': 'U3', 'name': 'Maya Okafor'}));
      expect(_in(h.name(0), find.text('Maya Okafor')), findsOneWidget);
      await changes(tester, h, from: 60, more: more, send: (text) => h.n.replyInThread(h.id, h.name(0), text).catchError((_) {}));
      await ui.settle(tester);
      await putAway(tester, [h.n]);
    });

    testWidgets('someone the network gives no name is called by the chat\'s, as it is now', (tester) async {
      final h = await helped(tester, slackService, id: 'T1-D1', title: 'Jo');
      h.say(0, more: {'from': 'U7', 'name': '', 'group': false});
      await tester.pump();
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: h.n, chatId: h.id), app);
      expect(_in(h.name(0), find.text('Jo')), findsOneWidget);
      await _then(tester, () => h.wire.event({'ev': 'chat', 'id': h.id, 'title': 'Jo Park'}));
      expect(_in(h.name(0), find.text('Jo Park')), findsOneWidget);
      await putAway(tester, [h.n]);
    });

    testWidgets('who reacted, named as it is asked: one of two gone and another come at the same count', (tester) async {
      final h = await helped(tester, slackService);
      for (var i = 0; i < 12; i++) {
        h.say(i);
      }
      h.wire.event({'ev': 'name', 'id': 'U8', 'name': 'Olu Adeyemi'});
      h.wire.event({'ev': 'name', 'id': 'U9', 'name': 'Rosa Diaz'});
      h.react(10, 'U8');
      await tester.pump();
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: h.n, chatId: h.id), app, size: const Size(1200, 800));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<void> rest() async {
        await mouse.moveTo(Offset.zero);
        await tester.pump();
        await mouse.moveTo(tester.getCenter(_in(h.name(10), find.text('👍')).first));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 50));
      }

      await rest();
      expect(find.text('Olu Adeyemi'), findsOneWidget);
      await _then(tester, () {
        h.react(10, 'U8', off: true);
        h.react(10, 'U9');
      });
      await rest();
      expect(find.text('Rosa Diaz'), findsOneWidget);
      expect(find.text('Olu Adeyemi'), findsNothing);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await putAway(tester, [h.n]);
    });

    testWidgets('a face and a picture still to come are asked for again as something else happens, those here are not', (tester) async {
      final h = await helped(tester, slackService);
      final face = '${dir.path}/kevin.png';
      File(face).writeAsBytesSync(const [1]);
      h.wire.event({'ev': 'name', 'id': 'U4', 'name': 'Kevin Moss', 'avatar': face});
      List<Object?> picture(String key) => [{'pointer': {'key': key}, 'mime': 'image/png', 'name': '$key.png'}];
      for (var i = 0; i < 12; i++) {
        h.say(i, more: {'media': switch (i) { 9 => picture('waited'), 10 => picture('here'), _ => const <Object?>[] }});
      }
      await tester.pump();
      int file(int i) => h.n.messagesOf(h.id).singleWhere((m) => m.id == h.name(i)).media.single.fileId;
      h.wire.answer = (r) {
        if (r['op'] == 'download') File('${r['path']}').writeAsBytesSync(const [1]);
        return r['op'] == 'history' ? const {'messages': <Object?>[]} : null;
      };
      await tester.runAsync(() => h.n.fetch(file(10)));
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: h.n, chatId: h.id), app, size: const Size(412, 1600));
      expect(find.byType(InboxLine), findsNWidgets(12));
      expect(h.n.wanted, contains(file(9)));
      h.n.faces.clear();
      h.n.wanted.clear();
      await _built(tester, () => h.react(1, 'U5'));
      expect(h.n.faces.toSet(), {'U3', 'U5', 'me-1'}, reason: 'whoever has none, by the first line of what they said');
      expect(h.n.wanted.toSet(), {file(9)});
      await putAway(tester, [h.n]);
    });

    testWidgets('a link to GitHub is asked about again as something else happens, once what was read of it is old', (tester) async {
      final h = await helped(tester, slackService);
      for (var i = 0; i < 12; i++) {
        h.say(i, text: i == 9 ? 'See https://github.com/octo/client/pull/12' : null);
      }
      await tester.pump();
      app.set('plugin_github', 'on');
      final had = HttpOverrides.current!, internet = _Internet(had);
      HttpOverrides.global = internet;
      addTearDown(() async {
        HttpOverrides.global = had;
        await GitHub.leave('');
      });
      var now = DateTime(2026, 10, 5, 9);
      GitHub.forUser('').now = () => now;
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: h.n, chatId: h.id), app);
      expect(_in(h.name(9), find.byType(WorkLedger)), findsOneWidget);
      expect(internet.asked, 1);
      await _built(tester, () => h.react(10, 'U5'));
      expect(internet.asked, 1, reason: 'read less than three minutes ago');
      now = now.add(const Duration(minutes: 4));
      await _built(tester, () => h.react(11, 'U5'));
      expect(internet.asked, 2);
      expect(tester.takeException(), isNull);
      await putAway(tester, [h.n]);
    });
  });

  group('inbox31: whether two messages say the same', () {
    final source = File('lib/inbox/inbox_models.dart').readAsStringSync();

    /// What a [type] is made of, by its constructor in the source.
    Set<String> fields(String type) => {
          for (final m in RegExp(r'this\.(\w+)').allMatches(RegExp('const $type\\((.*?)\\);', dotAll: true).firstMatch(source)!.group(1)!)) m.group(1)!,
        };

    T of<T>(Map<String, Object?> now, String field, T had) => now.containsKey(field) ? now[field] as T : had;
    final at = DateTime(2026, 10, 5, 9), later = DateTime(2026, 10, 5, 10);
    Future<List<String>> names() async => const ['Ana'];

    // Each with something in every field, and what [now] says in place of it.
    InboxMention mention([Map<String, Object?> now = const {}]) => InboxMention(start: of(now, 'start', 0), length: of(now, 'length', 3), user: of(now, 'user', 'U1'), username: of(now, 'username', 'ana'));
    InboxReaction reaction([Map<String, Object?> now = const {}]) => InboxReaction(emoji: of(now, 'emoji', '👍'), count: of(now, 'count', 1), mine: of(now, 'mine', false), loadNames: of(now, 'loadNames', names));
    InboxMedia media([Map<String, Object?> now = const {}]) => InboxMedia(
          kind: of(now, 'kind', 'video'), fileId: of(now, 'fileId', 1), mime: of(now, 'mime', 'video/mp4'), path: of(now, 'path', '/a.mp4'), name: of(now, 'name', 'a.mp4'), size: of(now, 'size', 10),
          width: of(now, 'width', 20), height: of(now, 'height', 30), duration: of(now, 'duration', 40), thumbId: of(now, 'thumbId', 2), thumbPath: of(now, 'thumbPath', '/a.jpg'),
        );
    InboxCardField field([Map<String, Object?> now = const {}]) => InboxCardField(of(now, 'title', 'Host'), of(now, 'value', 'db-1'), short: of(now, 'short', true));
    InboxCard card([Map<String, Object?> now = const {}]) => InboxCard(
          color: of(now, 'color', 0xFFFF0000), pretext: of(now, 'pretext', 'Alert'), author: of(now, 'author', 'Grafana'), title: of(now, 'title', 'Firing'), link: of(now, 'link', 'https://a.example/1'),
          source: of(now, 'source', 'https://a.example/2'), images: of(now, 'images', [(url: 'https://a.example/3.png', alt: 'A graph')]), text: of(now, 'text', 'Disk full'), fields: of(now, 'fields', [field()]),
          footer: of(now, 'footer', 'Prod'), date: of(now, 'date', at), buttons: of(now, 'buttons', [(text: 'Open', url: 'https://a.example/4')]),
        );
    InboxMessage message([Map<String, Object?> now = const {}]) => InboxMessage(
          id: of(now, 'id', '1'), localId: of(now, 'localId', 'l1'), via: of(now, 'via', 'slack'), text: of(now, 'text', 'Hello'), date: of(now, 'date', at), mine: of(now, 'mine', false),
          sender: of(now, 'sender', 'Ana'), senderId: of(now, 'senderId', 'U1'), state: of(now, 'state', 'sent'), event: of(now, 'event', false), edited: of(now, 'edited', false),
          versions: of(now, 'versions', ['Hell']), mentions: of(now, 'mentions', [mention()]), media: of(now, 'media', [media()]), reactions: of(now, 'reactions', [reaction()]),
          replyTo: of(now, 'replyTo', '0'), replyText: of(now, 'replyText', 'Hi'), replySender: of(now, 'replySender', 'Bo'), replyAuthor: of(now, 'replyAuthor', 'U2'),
          thread: of(now, 'thread', '0'), replyCount: of(now, 'replyCount', 2), replyUsers: of(now, 'replyUsers', ['U3']), lastReply: of(now, 'lastReply', at),
          broadcast: of(now, 'broadcast', false), mentioned: of(now, 'mentioned', false), unreadReply: of(now, 'unreadReply', false), pinned: of(now, 'pinned', false),
          cards: of(now, 'cards', [card()]), cardsOnly: of(now, 'cardsOnly', false), stays: of(now, 'stays', false), unsends: of(now, 'unsends', false),
          durableMedia: of(now, 'durableMedia', false),
        );

    for (final (type, make, others) in <(String, InboxMessage Function(Map<String, Object?> now), Map<String, Object?>)>[
      ('InboxMessage', message, {
        'durableMedia': true,
        'id': '2', 'localId': null, 'via': null, 'text': 'Hello!', 'date': later, 'mine': true, 'sender': 'Ana Ruiz', 'senderId': 'U9', 'state': 'failed', 'event': true, 'edited': true,
        'versions': <String>[], 'mentions': <InboxMention>[], 'media': <InboxMedia>[], 'reactions': <InboxReaction>[], 'replyTo': null, 'replyText': 'Hey', 'replySender': 'Bo Li', 'replyAuthor': null,
        'thread': null, 'replyCount': 3, 'replyUsers': ['U3', 'U4'], 'lastReply': later, 'broadcast': true, 'mentioned': true, 'unreadReply': true, 'pinned': true, 'cards': <InboxCard>[], 'cardsOnly': true, 'stays': true, 'unsends': true,
      }),
      ('InboxMedia', (now) => message({'media': [media(now)]}), {
        'kind': 'photo', 'fileId': 3, 'mime': null, 'path': null, 'name': 'b.mp4', 'size': 11, 'width': 21, 'height': 31, 'duration': 41, 'thumbId': null, 'thumbPath': '/b.jpg',
      }),
      ('InboxReaction', (now) => message({'reactions': [reaction(now)]}), {'emoji': '🎉', 'count': 2, 'mine': true, 'loadNames': null}),
      ('InboxMention', (now) => message({'mentions': [mention(now)]}), {'start': 1, 'length': 4, 'user': 'U2', 'username': 'bo'}),
      ('InboxCard', (now) => message({'cards': [card(now)]}), {
        'color': null, 'pretext': '', 'author': 'Prometheus', 'title': 'Resolved', 'link': null, 'source': null, 'images': [(url: 'https://a.example/3.png', alt: '')], 'text': 'Disk fine',
        'fields': <InboxCardField>[], 'footer': 'Staging', 'date': later, 'buttons': [(text: 'Open', url: 'https://a.example/5')],
      }),
      ('InboxCardField', (now) => message({'cards': [card({'fields': [field(now)]})]}), {'title': 'Disk', 'value': 'db-2', 'short': false}),
    ]) {
      test('$type, field by field', () {
        expect(others.keys.toSet(), fields(type), reason: 'each field of $type is looked at by sameInboxMessage, and has another value here');
        expect(sameInboxMessage(make(const {}), make(const {})), isTrue);
        for (final MapEntry(:key, :value) in others.entries) {
          expect(sameInboxMessage(make(const {}), make({key: value})), isFalse, reason: '$type.$key');
          expect(sameInboxMessage(make({key: value}), make(const {})), isFalse, reason: '$type.$key, the other way');
        }
      });
    }

    test('a row whose picture is still to be asked for is not the same as before, however alike', () {
      final waits = message({'media': [const InboxMedia(kind: 'video', fileId: 1, thumbId: 3)]}), alike = message({'media': [const InboxMedia(kind: 'video', fileId: 1, thumbId: 3)]});
      expect(sameInboxMessage(waits, alike), isTrue);
      expect(InboxSaid(waits) == InboxSaid(alike), isFalse, reason: 'drawn again, it asks for the picture');
      expect(InboxSaid(waits), InboxSaid(waits));
      final had = message(), again = message();
      expect(InboxSaid(had), InboxSaid(again));
      expect(InboxSaid(had).hashCode, InboxSaid(again).hashCode);
    });

    test('the same things in another order, and one more of them', () {
      final party = reaction({'emoji': '🎉'});
      expect(sameInboxMessage(message({'reactions': [reaction(), party]}), message({'reactions': [reaction(), party]})), isTrue);
      expect(sameInboxMessage(message({'reactions': [reaction(), party]}), message({'reactions': [party, reaction()]})), isFalse);
      expect(sameInboxMessage(message({'reactions': [reaction(), party]}), message({'reactions': [reaction()]})), isFalse);
    });

    test('a card of another kind, and that there are two kinds: an app\'s, and a task\'s', () {
      expect(sameInboxMessage(message({'cards': [const InboxCard(title: 'Fix it')]}), message({'cards': [const _TaskCard(title: 'Fix it')]})), isFalse);
      final kinds = [
        for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart'))
            for (final m in RegExp(r'class (\w+)[^{]*\b(?:extends|implements|with) (?:[\w, ]+, )?InboxCard\b').allMatches(f.readAsStringSync())) m.group(1),
      ];
      expect(kinds, ['AssistantTaskCard'], reason: 'what another kind has of its own is to be compared too (sameInboxMessage)');
    });
  });

  group('inbox33: a key in the box', () {
    Future<_Helped> open(WidgetTester tester, HelperService service) async {
      final h = await helped(tester, service);
      for (var i = 0; i < 6; i++) {
        h.say(i);
      }
      await tester.pump();
      final had = h.wire.answer;
      h.wire.answer = (r) => switch (r['op']) {
            'people' => [{'id': 'U3', 'name': 'Maya Chen', 'handle': 'maya'}, {'id': 'U4', 'name': 'Kevin Moss', 'handle': 'kev'}],
            'channels' => [{'id': h.id, 'name': 'general', 'member': true}, {'id': 'T1-C2', 'name': 'design', 'member': true}],
            _ => had(r),
          };
      await ui.pumpScreen(tester, await ui.loadSheet(tester), InboxChatScreen(network: h.n, chatId: h.id), app);
      await tester.showKeyboard(find.byType(EditableText));
      await ui.settle(tester);
      return h;
    }

    void put(WidgetTester tester, String text, [int? cursor]) =>
        tester.testTextInput.updateEditingValue(TextEditingValue(text: text, selection: TextSelection.collapsed(offset: cursor ?? text.length)));
    VoidCallback? send(WidgetTester tester) => tester.widget<IconTap>(find.byKey(const ValueKey('composer-send'))).onPressed;
    final later = find.byKey(const ValueKey('composer-send-hold'));

    for (final service in [slackService, discordService, messengerService]) {
      testWidgets('${service.name}: twenty letters, and a step of the cursor', (tester) async {
        final h = await open(tester, service);
        const words = 'See you all at noon.';
        expect(words, hasLength(20));
        var boxes = 0, all = 0;
        for (var i = 1; i <= words.length; i++) {
          final b = await _built(tester, () => put(tester, words.substring(0, i)));
          boxes += b.boxes;
          all += b.all;
        }
        final step = await _built(tester, () => put(tester, words, 4));
        perf('inbox33', '${service.name}: times the box is built for twenty letters and a step of the cursor', boxes + step.boxes, 'builds', most: 1);
        perf('inbox33', '${service.name}: widgets of every kind built for twenty letters and a step of the cursor', all + step.all, 'widgets');
        expect(send(tester), isNotNull);
        expect(later, findsOneWidget);
        await putAway(tester, [h.n]);
      });

      testWidgets('${service.name}: Send, for words begun with a space or a new line', (tester) async {
        final h = await open(tester, service);
        for (final (what, lead) in [('a space', ' '), ('a new line', '\n')]) {
          await _then(tester, () => put(tester, lead));
          expect(send(tester), isNull, reason: 'nothing to send yet');
          await _then(tester, () => put(tester, '${lead}a'));
          perf('inbox33', '${service.name}: Send can be pressed once a letter follows $what (1 yes, 0 no)', send(tester) == null ? 0 : 1, 'yes or no');
          expect(send(tester), isNotNull);
          expect(later, findsOneWidget);
          await _then(tester, () => put(tester, lead));
          expect(send(tester), isNull, reason: 'nothing to send again');
          await _then(tester, () => put(tester, ''));
        }
        await putAway(tester, [h.n]);
      });
    }

    testWidgets('people after an @ and channels after a #: offered, put away as the cursor leaves, and put in', (tester) async {
      final h = await open(tester, slackService);
      Future<void> looked() async {
        await tester.pump(const Duration(milliseconds: 200));
        await ui.settle(tester);
      }

      const maya = ValueKey('mention-U3'), general = ValueKey('mention-channel:C1');
      put(tester, 'Ask');
      await looked();
      expect(find.byKey(const ValueKey('mention-suggestions')), findsNothing);
      put(tester, 'Ask @ma');
      await looked();
      expect(find.byKey(maya), findsOneWidget);
      expect(find.byKey(const ValueKey('mention-U4')), findsNothing);
      await _then(tester, () => put(tester, 'Ask @ma', 1));
      expect(find.byKey(maya), findsNothing, reason: 'the cursor left it');
      put(tester, 'Ask @ma');
      await looked();
      expect(later, findsOneWidget);
      await tester.tap(find.byKey(maya));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'Ask @Maya Chen ');
      expect(find.byKey(maya), findsNothing);
      expect(later, findsNothing, reason: 'a message naming someone is not kept for later');
      expect(send(tester), isNotNull);
      // Named no more: a backspace into the name takes all of it.
      await _then(tester, () => put(tester, 'Ask @Maya Che', 13));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text.trim(), 'Ask');
      expect(later, findsOneWidget, reason: 'it names nobody now');
      put(tester, 'In #gen');
      await looked();
      expect(find.byKey(general), findsOneWidget);
      expect(find.byKey(const ValueKey('mention-channel:C2')), findsNothing);
      await tester.tap(find.byKey(general));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'In #general ');
      expect(later, findsNothing);
      await _then(tester, () => put(tester, ''));
      expect(send(tester), isNull);
      expect(tester.takeException(), isNull);
      await putAway(tester, [h.n]);
    });

    testWidgets('a draft with someone named in it, back after another message was changed, is kept for later once they are out of it', (tester) async {
      final h = await open(tester, slackService);
      final box = tester.state<InboxComposerState>(find.byType(InboxComposer));
      put(tester, 'Ask @ma');
      await tester.pump(const Duration(milliseconds: 200));
      await ui.settle(tester);
      await tester.tap(find.byKey(const ValueKey('mention-U3')));
      await tester.pump(const Duration(milliseconds: 16));
      expect(later, findsNothing);
      await _then(tester, () => box.edit(h.n.messagesOf(h.id).last));
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, _words(5));
      await ui.settle(tester);
      final stop = find.byWidgetPredicate((w) => w is IconTap && w.label == 'Stop editing').hitTestable();
      expect(stop, findsOneWidget);
      await tester.tap(stop);
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, 'Ask @Maya Chen ');
      expect(later, findsNothing);
      expect(send(tester), isNotNull);
      await tester.showKeyboard(find.byType(EditableText));
      await tester.pump(const Duration(milliseconds: 16));
      await _then(tester, () => put(tester, 'Ask @Maya Che', 13));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text.trim(), 'Ask');
      expect(later, findsOneWidget);
      expect(tester.takeException(), isNull);
      await putAway(tester, [h.n]);
    });
  });
}
