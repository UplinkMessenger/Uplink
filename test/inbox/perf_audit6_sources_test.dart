// A loaded machine takes its time over thousands of messages; a test cut short would go on counting under the ones
// after it.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' show min;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/app/command_search.dart';
import 'package:ghost_messaging/app/finding.dart';
import 'package:uplink_core/uplink_core.dart' as core;
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/inbox/account_helper.dart';
import 'package:ghost_messaging/inbox/discord_voice.dart' show discordCallChannel;
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/matrix.dart';
import 'package:ghost_messaging/inbox/signal.dart';
import 'package:ghost_messaging/inbox/telegram.dart';
import 'package:ghost_messaging/inbox/whatsapp.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart' show NetKeys;
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner, RoomEvent;
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/workspace_access.dart' show WorkspaceRef;
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/ui/command_palette/command_palette.dart';
import 'package:ghost_messaging/ui/common/common.dart' show Avatar;
import 'package:ghost_messaging/ui/shell/nav_style.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/workspace/discord_voice_rows.dart' show DiscordVoiceTile;
import 'package:ghost_messaging/ui/workspace/workspace_screen.dart';
import 'package:ghost_messaging/chat/typing.dart' show TypingQuill;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout_store.dart' show AppHangoutStore;
import 'package:ghost_messaging/voice/hangout.dart' show HangoutMessage;
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart' show GlacierPressable;

import '../support/circle_records.dart';
import 'inbox_account_helper_test.dart' show FakeHelper;
import 'inbox_account_helper_test.dart' as helper show settle;
import 'inbox_matrix_test.dart' as mx;
import 'inbox_screens_test.dart' show FakeNetwork;
import 'inbox_signal_test.dart' as sig;
import 'inbox_telegram_test.dart' show FakeTd;
import 'inbox_whatsapp_test.dart' as wa;
import '../support/list_harness.dart';
import 'map_helper.dart';
import '../support/space_store.dart';

/// The sixth performance audit, batch "sources": what the search (the command palette) goes through again, and what
/// becomes of the row chosen in it, for news it shows nothing of; and what a server's list of channels makes anew for
/// someone typing there, for a word from another network and for a loudness changed. Each measurement prints
/// `PERF|<finding>|<what>|<number>|<unit>`; a count is held to [most] or to [least].
void perf(String finding, String what, num number, String unit, {int? most, int? least}) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
  if (most != null) expect(number, lessThanOrEqualTo(most), reason: what);
  if (least != null) expect(number, greaterThanOrEqualTo(least), reason: what);
}

/// A network whose state and account a test changes. It says that someone is typing as the networks do: aside.
class _Chats extends FakeNetwork {
  _Chats(super.id, super.name, super.chats, super.messages);
  InboxState now = InboxState.ready;
  String as = '@matt';
  @override
  InboxState get state => now;
  @override
  String? get account => as;
  void typing(String chat) => tellAside(() => notifyChat(chat));

  /// Each chat takes as long to read as the search reads at a time, so it reads one of them every 4 ms however quick
  /// the machine is.
  bool slow = false;
  @override
  List<InboxMessage> messagesOf(String chatId) {
    final watch = Stopwatch()..start();
    while (slow && watch.elapsedMicroseconds < 2700) {}
    return super.messagesOf(chatId);
  }
}

/// The core as the app has it, with the questions it has still to answer counted: fake time does not bring those.
class _AuditSearch implements MessageSearch {
  _AuditSearch(this.length, this.message) : _search = MessageSearch(length, message);

  final MessageSearch _search;
  @override
  final int length;
  @override
  final core.SearchMessage Function(int) message;
  static int pending = 0;

  @override
  Future<core.SearchFound?> find(String typed) {
    pending++;
    return _search.find(typed).whenComplete(() => pending--);
  }

  @override
  void close() => _search.close();
}

class _Account extends Account {
  _Account() : super(relay: HubAccountRelay(), port: SmsAccountPort(), store: MemoryMeStore(), profiles: AppAccountProfiles());
  void change(String address) {
    store = MemoryMeStore()..kept['acct_address'] = address;
    notifyListeners();
  }
}

/// The phone, with the [key] of the account's own files, and taking [reading] to give a conversation's messages.
class _Phone implements SmsCalls, PhoneSide {
  _Phone({this.key});
  final original = Sms.calls;
  final String? key;
  Duration? reading;
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method == 'secretRead') return (arguments['name'] == Me.mineSecret ? key : null) as T?;
    if (reading case final wait? when method == 'messages') await Future<void>.delayed(wait);
    return original.invokeMethod<T>(method, arguments);
  }
}

/// A helper account that can be made to tell of everything aside, as networks do of what is in no message and no row.
class _Aside extends AccountHelper {
  _Aside(super.service, {super.link, super.folder});
  bool aside = false;
  @override
  void notifyListeners() => aside ? tellAside(super.notifyListeners) : super.notifyListeners();
}

/// A call that goes nowhere, for who is in it.
class _NoRoute implements VoiceRoute {
  @override
  String get me => 'me-id';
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

class _Media implements VoiceMedia {
  @override
  final ValueNotifier<Map<String, double>> levels = ValueNotifier(const {});
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  set muted(bool on) {}
  @override
  set deafened(bool on) {}
  @override
  Future<void> setVideo(bool on) async {}
  @override
  VoicePeer peer(String id, {required void Function(Map<String, dynamic> candidate) onCandidate}) => throw UnimplementedError();
  @override
  void setPeerVolume(String id, double volume) {}
  @override
  void setPeerMuted(String id, bool muted) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what a network counts as a change of what may show', () {
    late Directory dir;
    setUp(() {
      ListPhone(const []).install();
      dir = Directory.systemTemp.createTempSync('perf-audit6-sources');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    const change = (told: true, counted: true), aside = (told: true, counted: false), nothing = (told: false, counted: false);

    /// Whether [n] tells its listeners as [go] goes on, and whether it counts a change.
    Future<({bool told, bool counted})> during(InboxNetwork n, FutureOr<void> Function() go) async {
      final was = n.changeCount;
      var told = false;
      void hear() => told = true;
      n.addListener(hear);
      await go();
      await helper.settle();
      n.removeListener(hear);
      return (told: told, counted: n.changeCount != was);
    }

    test('any of them: all it tells of, but what it tells aside', () async {
      final n = _Chats('telegram', 'Telegram', [], {})..listStore = AppState();
      expect(await during(n, n.notifyListeners), change);
      expect(await during(n, () => n.notifyChat('c1')), change);
      expect(await during(n, () => n.typing('c1')), aside);
      expect(await during(n, () => n.archive('c1', true)), change);
      expect(await during(n, () => n.deleteChat('c2')), change);
      expect(await during(n, () => n.block('c3', name: 'Person 3')), change);
      // Uplink's own lists as they come from another device: nobody is told, so whoever goes by the count compares
      // them as well.
      expect(await during(n, () => n.setLocal('archived', 'c4', true)), nothing);
      // Someone who is told that a person types reads the chat in the same breath: that counts.
      var reads = 1;
      void read() {
        if (reads-- > 0) n.notifyChat('c1');
      }

      n.addListener(read);
      expect(await during(n, () => n.typing('c1')), change);
      n.removeListener(read);
      expect(await during(n, () => n.typing('c1')), aside);
    });

    for (final (service, team, chat) in [(slackService, 'T1', 'T1-D1'), (discordService, '100', 'guild:100:1')]) {
      test('${service.name}: a message, its words, a name, a block, signing out; not someone typing', () async {
        final link = FakeHelper()..linked = true;
        link.answer = (r) => r['op'] == 'workspaces' ? [{'id': team, 'name': 'Acme', 'me': 'U1', 'my_name': 'Matt', 'connected': true}] : null;
        final n = AccountHelper(service, link: () async => link.lines, folder: dir.path);
        addTearDown(n.dispose);
        await n.start(AppState());
        await helper.settle();
        const id = '1763200000.000001';
        expect(await during(n, () => link.event({'ev': 'message', 'chat': chat, 'team': team, 'group': service == discordService, 'id': id, 'from': 'U9', 'name': 'Nia', 'mine': false, 'ts': 1763200000000, 'text': 'Hello', 'media': const <Object?>[]})), change);
        expect(n.messagesOf(chat).single.text, 'Hello');
        expect(await during(n, () => link.event({'ev': 'typing', 'chat': chat, 'from': 'U9'})), aside);
        expect(n.typingIn(chat), ['Nia']);
        expect(await during(n, () => link.event({'ev': 'edited', 'chat': chat, 'target': id, 'text': 'Hello there'})), change);
        expect(n.messagesOf(chat).single.text, 'Hello there');
        expect(await during(n, () => link.event({'ev': 'name', 'id': 'U9', 'name': 'Nia Oda'})), change);
        expect(await during(n, () => link.event({'ev': 'chat', 'id': chat, 'team': team, 'unread': 3, 'last': 1763200100000})), change);
        expect(await during(n, () => n.block(chat, name: 'Nia')), change);
        expect(await during(n, () => link.event({'ev': 'unlinked'})), change);
        expect(n.state, InboxState.signedOut);
      });
    }

    test('Signal, WhatsApp, Matrix and Telegram: a message and a block; of someone typing they say nothing', () async {
      final s = sig.FakeHelper()..linked = true, w = wa.FakeHelper()..linked = true, td = FakeTd();
      final x = mx.FakeHelper()
        ..status = mx.signedIn
        ..answer = (r) => r['op'] == 'rooms' ? [mx.dm()] : null;
      final signal = Signal(link: () async => s.lines, folder: '${dir.path}/signal');
      final whatsapp = WhatsApp(link: () async => w.lines, folder: '${dir.path}/whatsapp');
      final matrix = Matrix(link: () async => x.lines, folder: '${dir.path}/matrix');
      final telegram = Telegram(apiId: 1, apiHash: 'test', folder: '${dir.path}/telegram', link: () async => td.lines);
      for (final InboxNetwork n in [signal, whatsapp, matrix, telegram]) {
        addTearDown(n.dispose);
        await n.start(AppState());
      }
      await telegram.begin();
      td.auth('authorizationStateReady');
      await helper.settle();
      td.say({
        '@type': 'updateNewChat',
        'chat': {
          'id': 10, 'title': 'Jo Park', 'type': {'@type': 'chatTypePrivate', 'user_id': 7}, //
          'positions': [{'list': {'@type': 'chatListMain'}, 'order': '10'}],
        },
      });
      // A first list of chats is told of together, a moment after it began.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await helper.settle();
      const at = 1763300000000;
      for (final (InboxNetwork n, chat, message, typing) in [
        (
          signal,
          'aci-jo',
          () => s.event({'ev': 'message', 'chat': 'aci-jo', 'group': false, 'from': 'aci-jo', 'name': 'Jo', 'mine': false, 'ts': at, 'text': 'Hello', 'media': const <Object?>[]}),
          () => s.event({'ev': 'typing', 'chat': 'aci-jo', 'from': 'aci-jo'}),
        ),
        (
          whatsapp,
          wa.jo,
          () => w.event({'ev': 'message', 'chat': wa.jo, 'group': false, 'id': 'M1', 'from': wa.jo, 'name': 'Jo', 'mine': false, 'ts': at, 'text': 'Hello', 'media': const <Object?>[]}),
          () => w.event({'ev': 'typing', 'chat': wa.jo, 'from': wa.jo}),
        ),
        (
          matrix,
          '!dm:matrix.org',
          () => x.event(mx.msg('!dm:matrix.org', r'$m9', text: 'Hello', ts: at + 1)),
          () => x.event({'ev': 'typing', 'room': '!dm:matrix.org', 'from': '@jo:matrix.org'}),
        ),
        (
          telegram,
          '10',
          () => td.say({
            '@type': 'updateNewMessage',
            'message': {'id': 77, 'chat_id': 10, 'is_outgoing': false, 'date': at ~/ 1000, 'sender_id': {'@type': 'messageSenderUser', 'user_id': 7}, 'content': {'@type': 'messageText', 'text': {'text': 'Hello'}}},
          }),
          () => td.say({'@type': 'updateChatAction', 'chat_id': 10, 'sender_id': {'@type': 'messageSenderUser', 'user_id': 7}, 'action': {'@type': 'chatActionTyping'}}),
        ),
      ]) {
        expect(n.state, InboxState.ready, reason: n.name);
        expect(await during(n, message), change, reason: n.name);
        expect(n.messagesOf(chat).last.text, 'Hello', reason: n.name);
        expect(await during(n, typing), nothing, reason: n.name);
        expect(await during(n, () => n.block(chat, name: 'Jo')), change, reason: n.name);
      }
    });
  });

  group('sources1: the search', () {
    final shipped = PluginRegistry.instance, oldStore = FilesStore.instance;
    final pref = 'local_search_v1_${paletteId(['|'])}';
    late Directory data;
    late FilesStore store;
    late AppState app;
    late DateTime now;
    late List<InboxChat> chats;
    late Map<String, List<InboxMessage>> messages;
    late _Chats network;
    late ListPhone phone;
    late AppShellState shell;

    setUp(() {
      CommandPalette.debugMessageSearch = _AuditSearch.new;
      addTearDown(() => CommandPalette.debugMessageSearch = null);
      app = AppState()
        ..setTheme('dark')
        ..set(NavStyle.pref, NavStyle.rail.name);
      phone = ListPhone([])..install();
      PluginRegistry.instance = PluginRegistry(const []);
      data = Directory.systemTemp.createTempSync('perf-audit6-sources');
      store = FilesStore.forTest(base: null, signer: KeysSigner(NetKeys.generate()), data: data);
      FilesStore.instance = store;
      Voice.instance.testApp = app;
    });
    tearDown(() async {
      PluginRegistry.instance = shipped;
      Voice.instance.testApp = null;
      Inbox.instance = null;
      InboxNetwork.holding = null;
      FilesStore.instance = oldStore;
      await store.clear();
      data.deleteSync(recursive: true);
    });

    InboxMessage message(String id, String text, DateTime date) => InboxMessage(id: id, text: text, date: date, mine: false, sender: 'Someone');
    InboxChat chat(int c, String snippet, DateTime date) => InboxChat(network: 'telegram', id: 'c$c', title: 'Person $c', date: date, snippet: snippet);

    /// [many] chats of thirty messages each, the newest first. 'lantern' is in the newest message of the first and of
    /// the last of them and nowhere else, 'Petals fall' is the newest of the second.
    void make({int many = 200}) {
      now = DateTime.now();
      String newest(int c) => c == 0 || c == many - 1 ? 'By the lantern of $c' : (c == 1 ? 'Petals fall' : 'The newest of $c');
      chats = [for (var c = 0; c < many; c++) chat(c, newest(c), now.subtract(Duration(minutes: c)))];
      messages = {
        for (var c = 0; c < many; c++)
          'c$c': [for (var m = 29; m >= 0; m--) message('m$m', m == 0 ? newest(c) : 'Word $m of chat $c', now.subtract(Duration(minutes: c, seconds: m)))],
      };
      network = _Chats('telegram', 'Telegram', chats, messages)..listStore = app;
      Inbox.instance = Inbox.of([network]);
    }

    /// A message comes to chat [c].
    void say(int c, String id, String text) {
      final at = DateTime.now();
      messages['c$c'] = [...messages['c$c']!, message(id, text, at)];
      chats[c] = chat(c, text, at);
      network.notifyChat('c$c');
    }

    /// What the person has kept in the search before the app is opened.
    void keep(void Function(SearchLibrary library) put) {
      final library = SearchLibrary((raw) => app.keep(pref, raw));
      put(library);
      library.commit();
    }

    /// A saved search for 'lantern' in the messages, that does [effect].
    SavedSearch lamps(SearchTrigger trigger, SearchEffect effect) => SavedSearch('Lamps', SearchSpec('lantern', const [], kind: 'messages'))..configure(trigger, effect);

    List<String> rows() => [for (final r in CommandPalette.live!.rows) r.id];
    const row = 'command-hit-';

    /// The row drawn as the chosen one.
    String? chosen(WidgetTester t) {
      for (final w in t.widgetList<GlacierPressable>(find.byType(GlacierPressable))) {
        if (w.key case ValueKey<String>(:final value) when value.startsWith(row) && w.selected == true) return value.substring(row.length);
      }
      return null;
    }

    Future<void> frame(WidgetTester t) async {
      if (_AuditSearch.pending != 0) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      await t.pump(const Duration(milliseconds: 16));
    }

    /// Long enough for news to be looked at (300 ms) and for all of the messages to be gone through a chat at a time
    /// (4 ms between slices).
    Future<void> still(WidgetTester t) async {
      for (var i = 0; i < 80; i++) {
        await frame(t);
      }
    }

    Future<void> open(WidgetTester t, {bool search = true}) async {
      await pumpScreen(t, await loadSheet(t), const AppShell(), app, theme: 'dark', platform: 'desktop', size: const Size(1240, 850));
      await settle(t);
      shell = AppShellState.live!;
      if (!search) return;
      shell.quickSwitch();
      await settle(t);
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    }

    /// [word] typed and all of it searched, which finds these rows.
    final field = find.descendant(of: find.byKey(const ValueKey('command-preview')), matching: find.byType(EditableText));
    Future<void> type(WidgetTester t, String word, List<Object> found) async {
      await t.enterText(field, word);
      await still(t);
      expect(rows(), found);
    }

    Future<void> down(WidgetTester t) async {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
    }

    Future<void> tap(WidgetTester t, String id) async {
      final button = find.byKey(ValueKey('command-$id'));
      await t.ensureVisible(button);
      await t.pump();
      await t.tap(button);
      await still(t);
    }

    /// What the row chosen says.
    String? said(WidgetTester t) => CommandPalette.live!.rows.where((r) => r.id == chosen(t)).firstOrNull?.command.label;

    const first = 'msg:inbox:telegram:c0:m0', last = 'msg:inbox:telegram:c199:m0';

    /// What the search showed, a frame at a time, while [news] was taken in: the fewest rows there were, whether the
    /// row chosen gave way to another in any frame, and how many messages were gone through.
    Future<({int least, int lost, int read})> during(WidgetTester t, void Function() news) async {
      final was = said(t)!, read = CommandPalette.debugMessagesRead;
      var least = rows().length, lost = 0;
      news();
      for (var i = 0; i < 80; i++) {
        await frame(t);
        least = min(least, rows().length);
        if (said(t) != was) lost = 1;
      }
      return (least: least, lost: lost, read: CommandPalette.debugMessagesRead - read);
    }

    testWidgets('a row chosen in it, someone typing, and a message in another chat', (t) async {
      make();
      await open(t);
      await type(t, 'lantern', [first, last]);
      expect(chosen(t), first);
      await down(t);
      expect(chosen(t), last);
      final typing = await during(t, () => network.typing('c7'));
      perf('sources1', 'messages gone through again as someone types in a chat, a word being searched for in 200 chats of 30 messages', typing.read, 'messages', most: 0); // 6,000 before
      perf('sources1', 'the fewest of the 2 rows found left on the screen in any frame while that was taken in', typing.least, 'rows', least: 2); // 1 before
      perf('sources1', 'times the row chosen with the arrow key gave way to another by itself for it', typing.lost, 'times', most: 0); // 1 before
      expect(rows(), [first, last]);
      expect(chosen(t), last);
      final said = await during(t, () => say(5, 'fresh', 'Nothing of the kind'));
      perf('sources1', 'messages gone through again for one new message in another chat', said.read, 'messages', most: 6000); // as before
      perf('sources1', 'the fewest of the 2 rows found left on the screen in any frame while that message was taken in', said.least, 'rows', least: 2); // 1 before
      perf('sources1', 'times the row chosen gave way to another by itself for that message', said.lost, 'times', most: 0); // 1 before
      expect(rows(), [first, last]);
      expect(chosen(t), last);
      final helper = await during(t, HelperStore.instance.notifyListeners);
      perf('sources1', 'messages gone through again for a word from the helper store', helper.read, 'messages', most: 0); // 6,000 before
      // One that answers what is typed is a row of its own once it has been read, and the one chosen stays that.
      say(6, 'found', 'A third lantern');
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c6:found', first, last]);
      expect(chosen(t), last);
      await close(t);
    });

    testWidgets('nothing typed in it yet, and a message in another chat', (t) async {
      make();
      await open(t);
      const newest = ['inbox:telegram:c0', 'inbox:telegram:c1', 'inbox:telegram:c2', 'inbox:telegram:c3'];
      expect(rows().take(4), newest);
      await down(t);
      expect(chosen(t), newest[1]);
      // Its first page asks for no messages, so the news is on it as soon as it is looked at, with none gone through.
      final said = await during(t, () => say(5, 'fresh', 'Nothing of the kind'));
      expect(said, (least: rows().length, lost: 0, read: 0));
      expect(rows().take(4), ['inbox:telegram:c5', ...newest.take(3)]);
      expect(chosen(t), newest[1]);
      await close(t);
    });

    testWidgets('a message found by its one letter after a longer word, and a message in another chat', (t) async {
      make();
      say(2, 'zebra', 'A zebra');
      await open(t);
      const zebra = 'msg:inbox:telegram:c2:zebra';
      await type(t, 'zebra', [zebra]);
      // One letter alone reads no messages, and finds those read already.
      await t.enterText(field, 'z');
      await still(t);
      expect(rows(), contains(zebra));
      for (var i = 0; i < 60 && chosen(t) != zebra; i++) {
        await down(t);
      }
      expect(chosen(t), zebra);
      final said = await during(t, () => say(5, 'fresh', 'Nothing of the kind'));
      expect(said.lost, 0);
      expect(chosen(t), zebra);
      await close(t);
    });

    testWidgets('a file of one\'s own chosen in it, and someone typing', (t) async {
      make();
      final account = Account.instance, phone = _Phone(key: '1a' * 32);
      Account.instance = _Account()..change('account-a');
      Sms.calls = phone;
      addTearDown(() {
        Sms.calls = phone.original;
        Account.instance = account;
      });
      final drive = Drive.channelOf(List.filled(32, 0x1a));
      store.put(drive, [
        SpaceFile(id: '5' * 32, name: 'Petals.png', size: 80, mime: 'image/png', sha: '', key: Uint8List(32), prefix: Uint8List(8), by: 'ava', byName: 'Ava', at: 5),
      ]);
      final file = 'file:${drive.seed}:${'5' * 32}';
      await open(t);
      await type(t, 'petals', ['msg:inbox:telegram:c1:m0', file]);
      await down(t);
      expect(chosen(t), file);
      final typing = await during(t, () => network.typing('c7'));
      perf('sources1', 'times a file of My files chosen in the search gave way to another row by itself as someone typed in a chat', typing.lost, 'times', most: 0); // 1 before
      expect(rows(), ['msg:inbox:telegram:c1:m0', file]);
      expect(chosen(t), file);
      final said = await during(t, () => say(5, 'fresh', 'Nothing of the kind'));
      perf('sources1', 'times that file gave way to another row for one new message in a chat', said.lost, 'times', most: 0); // 1 before
      expect(rows(), ['msg:inbox:telegram:c1:m0', file]);
      expect(chosen(t), file);
      await close(t);
    });

    testWidgets('a rule for messages as they arrive, the search shut, and someone typing', (t) async {
      make();
      // Thirty-one of the chats have something newer than the rule.
      keep((library) => library.searches.add(lamps(SearchTrigger.arrival, SearchEffect.digest)
        ..enabledAt = now.subtract(const Duration(minutes: 30, seconds: 30)).millisecondsSinceEpoch));
      int digest() => SearchLibrary((_) {}, raw: app.choice(pref, '')).digest.length;
      await open(t, search: false);
      await still(t);
      expect(digest(), 1);
      final read = CommandPalette.debugMessagesRead;
      network.typing('c7');
      await still(t);
      perf('sources1', 'messages gone through again by a rule for new messages, the search shut, as someone types in a chat (31 chats of 30 newer than the rule)', CommandPalette.debugMessagesRead - read, 'messages', most: 0); // 930 before
      expect(digest(), 1);
      say(5, 'fresh', 'Another lantern');
      await still(t);
      expect(digest(), 2, reason: 'a message that answers the rule is still found as it comes');
      await close(t);
    });

    testWidgets('the app shut while a rule is going through the messages', (t) async {
      make();
      keep((library) => library.searches.add(lamps(SearchTrigger.arrival, SearchEffect.digest)
        ..enabledAt = now.subtract(const Duration(minutes: 30, seconds: 30)).millisecondsSinceEpoch));
      await open(t, search: false);
      await still(t);
      network.slow = true;
      final before = CommandPalette.debugMessagesRead;
      say(5, 'fresh', 'Nothing of the kind');
      // It looks 450 ms after the news, a chat every 8 ms.
      await t.pump(const Duration(milliseconds: 460));
      final read = CommandPalette.debugMessagesRead;
      expect(read - before, inExclusiveRange(0, 930));
      await close(t);
      expect(t.takeException(), isNull);
      expect(CommandPalette.debugMessagesRead, read, reason: 'it goes no further');
    });

    testWidgets('a filter\'s count, a message kept by a tag, the test of a rule and a chat searched alone, as a message comes', (t) async {
      make();
      phone.conversations.add(ListPhone.conversation(1, '+15550101', 'Meet at noon', name: 'Mina', minutes: 1));
      Map<String, Object?> text(int id, String body, DateTime at) => {'id': id, 'kind': 'sms', 'body': body, 'date': at.millisecondsSinceEpoch};
      final old = DateTime.fromMillisecondsSinceEpoch(1700000000000), place = paletteId(['c:1', '', null, '+15550101']);
      phone.messages[1] = [text(3, 'Meet at noon', now), text(2, 'Where is it', old.add(const Duration(minutes: 1))), text(1, 'The key is by the door', old)];
      keep((library) => library
        ..searches.add(lamps(SearchTrigger.manual, SearchEffect.digest))
        ..toggleTag(paletteId([place, 'message', 'The key is by the door', old.millisecondsSinceEpoch]), 'Doors', thread: place));
      await open(t);

      // The numbers beside a filter's values: the thirty newest messages of each chat, and Mina's.
      await t.enterText(field, 'is:');
      await still(t);
      int read() => int.parse(CommandPalette.live!.rows.firstWhere((r) => r.command.label == 'Read').command.shortcut!);
      expect(read(), 6001);
      var least = read();
      say(5, 'fresh', 'Nothing of the kind');
      for (var i = 0; i < 100; i++) {
        await frame(t);
        least = min(least, read());
      }
      perf('sources1', 'times the number of messages beside a filter fell by itself as one more message came', least < 6001 ? 1 : 0, 'times', most: 0); // 1 before
      expect(read(), 6001);

      // A message of a conversation's past, kept by a tag: read from the phone for the search.
      const kept = 'msg:c:1:sms:1';
      await type(t, 'tag:doors', [kept]);
      final tagged = await during(t, () => say(5, 'fresh2', 'Nothing of the kind'));
      perf('sources1', 'the fewest of the 1 message found by its tag left on the screen in any frame while another message was taken in', tagged.least, 'rows', least: 1); // 0 before
      await still(t);
      expect(rows(), [kept]);

      // A rule tried out: what it would do, and each message it would do it to.
      await type(t, 'lantern', [first, last, 'quick:saved:0']);
      await t.enterText(field, '');
      await still(t);
      await tap(t, 'hit-quick:saved:0');
      await tap(t, 'hit-quick:test');
      List<String> labels() => [for (final r in CommandPalette.live!.rows) r.command.label];
      expect(labels(), ['Apply to 2 results', 'By the lantern of 0', 'By the lantern of 199']);
      await down(t);
      await down(t);
      expect(said(t), 'By the lantern of 199');
      final tried = await during(t, () => say(6, 'found', 'A third lantern'));
      perf('sources1', 'times the message chosen in the test of a rule gave way to another row by itself as another message for it came', tried.lost, 'times', most: 0); // 1 before
      expect(said(t), 'By the lantern of 199');
      await still(t);
      expect(labels(), ['Apply to 3 results', 'By the lantern of 0', 'A third lantern', 'By the lantern of 199']);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await still(t);
      expect(find.byKey(const ValueKey('command-back')), findsNothing);
      await tap(t, 'filter-all');

      // One conversation searched alone, and a message coming to it: the phone takes a moment to read it.
      final calls = _Phone()..reading = const Duration(milliseconds: 40);
      Sms.calls = calls;
      addTearDown(() => Sms.calls = calls.original);
      await t.enterText(field, 'Mina');
      await still(t);
      expect(chosen(t), 'c:1');
      await tap(t, 'related');
      expect(rows(), ['msg:c:1:sms:3', 'msg:c:1:sms:2', kept]);
      await down(t);
      expect(chosen(t), 'msg:c:1:sms:2');
      final alone = await during(t, () {
        final at = DateTime.now().add(const Duration(seconds: 1));
        phone.messages[1]!.insert(0, text(4, 'Later then', at));
        phone.conversations.first
          ..['date'] = at.millisecondsSinceEpoch
          ..['snippet'] = 'Later then';
        Sms.instance.changes.add(1);
      });
      perf('sources1', 'the fewest of the 3 messages of one conversation left on the screen in any frame while one more came to it', alone.least, 'rows', least: 3); // 1 before
      perf('sources1', 'times the message chosen there gave way to another by itself for that', alone.lost, 'times', most: 0); // 1 before
      await still(t);
      expect(rows(), ['msg:c:1:sms:4', 'msg:c:1:sms:3', 'msg:c:1:sms:2', kept]);
      expect(chosen(t), 'msg:c:1:sms:2');
      await close(t);
    });

    testWidgets('whatever is done while it is being read again, what has come is found at the end', (t) async {
      make();
      // Older than the thirty newest of its chat, which alone are searched until older ones are asked for.
      messages['c3'] = [for (var m = 35; m > 29; m--) message('m$m', m == 33 ? 'An anchor' : 'Word $m of chat 3', now.subtract(Duration(minutes: 3, seconds: m))), ...messages['c3']!];
      await open(t);
      network.slow = true;

      /// A message comes, and two of the 200 chats have been read again for it.
      Future<void> reading(int c, String id, String text) async {
        say(c, id, text);
        await t.pump(const Duration(milliseconds: 306));
      }

      // Read for the first time as one comes.
      await t.enterText(field, 'lantern');
      await t.pump(const Duration(milliseconds: 100));
      await reading(7, 'early', 'An early lantern');
      await still(t);
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c7:early', first, last]);

      // One more message.
      await reading(6, 'third', 'A third lantern');
      say(8, 'fourth', 'A fourth lantern');
      await still(t);
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c8:fourth', 'msg:inbox:telegram:c6:third', 'msg:inbox:telegram:c7:early', first, last]);

      // Another word.
      await reading(9, 'petals', 'The petals again');
      await t.enterText(field, 'petals');
      await still(t);
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c1:m0', 'msg:inbox:telegram:c9:petals']);

      // Nothing typed.
      await reading(10, 'newest', 'Newest of all');
      await t.enterText(field, '');
      await still(t);
      await still(t);
      expect(rows().take(4), ['inbox:telegram:c10', 'inbox:telegram:c9', 'inbox:telegram:c8', 'inbox:telegram:c6']);

      // Older messages asked for: this and what comes from then on.
      await t.enterText(field, 'anchor');
      await still(t);
      expect(rows(), isEmpty);
      await reading(11, 'word', 'Nothing of the kind');
      await tap(t, 'coverage');
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c3:m33']);
      say(12, 'anchor', 'One more anchor');
      await still(t);
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c12:anchor', 'msg:inbox:telegram:c3:m33']);

      // One chat searched alone, and a message coming to it; then all of them again.
      await type(t, 'lantern of 0', [first]);
      await reading(13, 'word', 'Nothing of the kind');
      await tap(t, 'related');
      expect(rows(), hasLength(30));
      expect(rows(), everyElement(startsWith('msg:inbox:telegram:c0:')));
      say(0, 'house', 'Seen from the lighthouse');
      await still(t);
      expect(rows(), hasLength(31));
      expect(rows().first, 'msg:inbox:telegram:c0:house');
      await tap(t, 'scope');
      await type(t, 'lighthouse', ['msg:inbox:telegram:c0:house']);

      // Put away: nothing is read on.
      await reading(14, 'word', 'Nothing of the kind');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(shell.paletteOpen, isFalse);
      final read = CommandPalette.debugMessagesRead;
      await still(t);
      expect(CommandPalette.debugMessagesRead, read);
      await close(t);
    });

    testWidgets('a filter by a tag that a rule gives each new message', (t) async {
      make();
      keep((library) => library.searches.add(lamps(SearchTrigger.arrival, SearchEffect.review)
        ..enabledAt = now.subtract(const Duration(minutes: 30, seconds: 30)).millisecondsSinceEpoch));
      await open(t, search: false);
      await still(t);
      shell.quickSwitch();
      await settle(t);
      await type(t, 'tag:review', [first]);
      say(5, 'fresh', 'Another lantern');
      await still(t);
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c5:fresh', first]);
      expect(chosen(t), first);
      // The tag it gives has what the filters go by made anew as well, some messages at a time, while the rows are looked
      // up by that.
      await type(t, 'is:read lantern', ['msg:inbox:telegram:c5:fresh', first, last]);
      await down(t);
      await down(t);
      expect(chosen(t), last);
      say(6, 'found', 'A third lantern');
      await still(t);
      await still(t);
      expect(rows(), ['msg:inbox:telegram:c6:found', 'msg:inbox:telegram:c5:fresh', first, last]);
      expect(chosen(t), last);
      await close(t);
    });

    testWidgets('Enter pressed as it is made anew, before that is on the screen', (t) async {
      var wrong = 0;
      final opened = <String?>[];
      for (final news in <void Function()>[
        () => network.typing('c7'),
        () => say(5, 'fresh', 'Nothing of the kind'),
        () => unawaited(network.block('c199', name: 'Person 199')),
      ]) {
        make();
        await open(t);
        await type(t, 'lantern', [first, last]);
        await down(t);
        expect(chosen(t), last);
        news();
        // The news has been looked at (after 300 ms), and no frame has been drawn since.
        await t.binding.delayed(const Duration(milliseconds: 302));
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(t);
        opened.add(network.watched);
        if (network.watched != null && network.watched != 'c199') wrong++;
        await close(t);
      }
      perf('sources1', 'times of 3 that Enter opened another row than the one shown as chosen (as someone typed, as a message came, as the chat chosen was blocked)', wrong, 'times', most: 0); // 3 before
      expect(opened, ['c199', 'c199', null], reason: 'the chat shown as chosen, and none once that is blocked');

      // With the new rows on the screen it opens the one chosen there.
      await network.block('c199', name: 'Person 199', on: false);
      make();
      await open(t);
      await type(t, 'lantern', [first, last]);
      await down(t);
      unawaited(network.block('c199', name: 'Person 199'));
      await t.binding.delayed(const Duration(milliseconds: 302));
      await t.pump();
      expect(rows(), [first]);
      expect(chosen(t), first);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(t);
      expect(network.watched, 'c0');
      await close(t);
    });

    testWidgets('what is blocked, held back or signed out is gone from it as soon as that is looked at', (t) async {
      make();
      await open(t);
      await type(t, 'lantern', [first, last]);
      await network.block('c199', name: 'Person 199');
      await t.pump(const Duration(milliseconds: 301));
      expect(rows(), isNot(contains(last)));
      await still(t);
      expect(rows(), [first]);
      await network.block('c199', name: 'Person 199', on: false);
      await still(t);
      expect(rows(), [first, last]);
      final held = {'c0'};
      InboxNetwork.holding = (_) => held;
      network.notifyListeners();
      await t.pump(const Duration(milliseconds: 301));
      expect(rows(), isNot(contains(first)));
      await still(t);
      expect(rows(), [last]);

      network
        ..now = InboxState.signedOut
        ..notifyListeners();
      await t.pump(const Duration(milliseconds: 301));
      expect(rows(), isEmpty);
      await still(t);
      expect(rows(), isEmpty);
      await close(t);
    });

    testWidgets('what someone blocked has said in a group, in a space or in a text is found still, and not in TL;DR', (t) async {
      make();
      // All that has 'lantern' in it goes into TL;DR.
      keep((library) => library.searches.add(lamps(SearchTrigger.arrival, SearchEffect.digest)
        ..enabledAt = now.subtract(const Duration(days: 1)).millisecondsSinceEpoch));
      phone.conversations.add(ListPhone.conversation(1, '+15550101', 'A lantern, says eve', name: 'Eve', minutes: 1));
      chats.addAll([
        InboxChat(network: 'telegram', id: 'fay', title: 'Fay', date: now),
        InboxChat(network: 'telegram', id: 'group', title: 'The group', date: now, group: true),
      ]);
      // Fay goes by another id than the chat with her.
      messages['fay'] = [InboxMessage(id: 'fay', text: 'A lantern, says fay', date: now, mine: false, sender: 'Fay', senderId: 'fay-2')];
      messages['group'] = [
        for (final who in const ['ann', 'ben']) InboxMessage(id: who, text: 'A lantern, says $who', date: now, mine: false, sender: who, senderId: who),
      ];
      final circle = Circle(
        seed: 'ab' * 32,
        owner: '',
        manifest: CircleManifest(owner: '', version: 1, name: 'Orchid', hue: 'indigo', spaces: [CircleSpace(seed: 'ae' * 32, name: 'Notes', kind: SpaceKind.text)]),
      );
      AppHangoutStore(app).keepMessages(circle.channels.single.chatRoom, [
        for (final who in const ['cleo', 'dan']) HangoutMessage(id: who, from: who, name: who, text: 'A lantern, says $who', at: now.millisecondsSinceEpoch),
      ]);
      await t.runAsync(() async {
        Voice.instance.messagesIn(circle.channels.single);
        await pumpEventQueue();
      });
      // Followed by this test, and no other before it.
      await Circles.instance.clear();
      await Circles.instance.join(circle);
      addTearDown(() async {
        Buddies.instance = null;
        await Circles.instance.clear();
      });
      void friends(List<String> blocked) {
        Buddies.instance.all = [for (final who in blocked) Buddy(username: who, id: who, key: '', state: 'blocked')];
        network.notifyListeners();
      }

      void eve(bool blocked) {
        phone.conversations.first['blocked'] = blocked;
        Sms.instance.changes.add(1);
      }

      List<String> who() => [
            for (final r in CommandPalette.live!.rows)
              if (r.id.startsWith('msg:')) r.command.label.split(' ').last,
          ]..sort();

      /// Long enough for all of it to be read again more than once, [there] in the rows in every frame.
      Future<void> through(List<String> there) async {
        for (var i = 0; i < 240; i++) {
          await frame(t);
          expect(who(), there);
        }
      }

      /// The search shut and opened again.
      Future<void> again([ChatSearch? search]) async {
        for (var i = 0; i < 6 && shell.paletteOpen; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
        }
        shell.quickSwitch(search: search);
        await settle(t);
      }

      await open(t);
      await t.enterText(field, 'lantern');
      await still(t);
      await still(t);
      const all = ['0', '199', 'ann', 'ben', 'cleo', 'dan', 'eve', 'fay'];
      expect(who(), all);
      network.slow = true;
      await network.block('ann', name: 'Ann');
      await through(all);
      friends(const ['cleo']);
      await through(all);
      eve(true);
      await through(all);

      // The filters leave out what is from a conversation blocked, and that alone.
      eve(false);
      await through(all);
      await t.enterText(field, 'is:read lantern');
      await still(t);
      await still(t);
      expect(who(), ['0', '199', 'ann', 'ben', 'eve', 'fay']);
      eve(true);
      for (var i = 0; i < 40 && who().contains('eve'); i++) {
        await frame(t);
      }
      expect(who(), isNot(contains('eve')));
      for (var i = 0; i < 240; i++) {
        await frame(t);
        expect(who(), isNot(contains('eve')));
      }
      expect(who(), ['0', '199', 'ann', 'ben', 'fay']);

      // TL;DR has nothing that was said by any of them.
      await again(ChatSearch.digest());
      await still(t);
      await still(t);
      await still(t);
      expect(who(), ['0', '199', 'ben', 'dan', 'fay']);
      await network.block('ben', name: 'Ben');
      await network.block('fay-2', name: 'Fay');
      await t.pump(const Duration(milliseconds: 301));
      expect(who(), isNot(anyOf(contains('ben'), contains('fay'))));
      for (var i = 0; i < 240; i++) {
        await frame(t);
        expect(who(), isNot(anyOf(contains('ben'), contains('fay'))));
      }
      expect(who(), ['0', '199', 'dan']);
      friends(const ['cleo', 'dan']);
      await t.pump(const Duration(milliseconds: 301));
      expect(who(), isNot(contains('dan')));
      await still(t);
      await still(t);
      await still(t);
      expect(who(), ['0', '199']);

      // A circle left, and a group that is no more.
      await again();
      await t.enterText(field, 'lantern');
      await still(t);
      await still(t);
      await still(t);
      expect(who(), all);
      await Circles.instance.leave(circle);
      chats.removeLast();
      network.notifyListeners();
      await t.pump(const Duration(milliseconds: 301));
      for (final gone in const ['ann', 'ben', 'cleo', 'dan']) {
        expect(who(), isNot(contains(gone)));
      }
      await still(t);
      await still(t);
      await still(t);
      expect(who(), ['0', '199', 'eve', 'fay']);
      await close(t);
    });

    testWidgets('what Uplink\'s own lists keep out is gone with the next word of any network, and nothing gone comes back', (t) async {
      make();
      final other = _Chats('signal', 'Signal', [], {})..listStore = app;
      Inbox.instance = Inbox.of([network, other]);
      await open(t);
      await type(t, 'lantern', [first, last]);
      final held = {'c199'};
      for (final (what, put) in <(String, void Function(bool on))>[
        ('archived', (on) => network.setLocal('archived', 'c199', on)),
        ('deleted', (on) => network.setLocal('deleted', 'c199', on)),
        ('blocked', (on) => network.keepBlocked('c199', name: 'Person 199', on: on)),
        ('held back', (on) => InboxNetwork.holding = on ? (n) => identical(n, network) ? held : const {} : null),
      ]) {
        put(true);
        other.typing('x');
        await t.pump(const Duration(milliseconds: 301));
        expect(rows(), isNot(contains(last)), reason: what);
        await still(t);
        expect(rows(), [first], reason: what);
        put(false);
        other.typing('x');
        await still(t);
        expect(rows(), [first, last], reason: 'no longer $what');
      }

      // Gone while a message is being taken in.
      network.slow = true;
      say(5, 'fresh', 'Nothing of the kind');
      await t.pump(const Duration(milliseconds: 306));
      await network.block('c199', name: 'Person 199');
      await t.pump(const Duration(milliseconds: 301));
      expect(rows(), isNot(contains(last)));
      await still(t);
      await still(t);
      expect(rows(), [first]);
      await network.block('c199', name: 'Person 199', on: false);
      await still(t);
      await still(t);
      expect(rows(), [first, last]);

      // Another person signed in to the same network.
      network
        ..as = '@other'
        ..notifyListeners();
      await t.pump(const Duration(milliseconds: 301));
      expect(rows(), isNot(contains(last)));
      await still(t);
      expect(rows(), [first, last]);
      await close(t);
    });
  });

  group('sources2: a server\'s list of channels', () {
    late Directory dir;
    setUp(() {
      ListPhone(const []).install();
      dir = Directory.systemTemp.createTempSync('perf-audit6-sources');
    });
    tearDown(() {
      Voice.instance.session = null;
      Inbox.instance = null;
      InboxNetwork.holding = null;
      dir.deleteSync(recursive: true);
    });

    const server = {'id': '100', 'name': 'Big server', 'me': '9', 'my_name': 'Matt', 'connected': true};
    const ann = {'id': '11', 'name': 'Ann Lee'};
    String id(int i) => 'guild:100:$i';

    /// Channel [i] of the server as Discord lists it, twenty-five to a category.
    Map<String, Object?> channel(int i) => {
          'id': id(i), 'name': 'channel-$i', 'member': true, //
          'category': 'Category ${i ~/ 25}', 'category_id': 'cat${i ~/ 25}', 'category_position': i ~/ 25, 'position': i % 25,
        };
    Map<String, Object?> said(int i, [Map<String, Object?> more = const {}]) =>
        {'ev': 'chat', 'title': '#channel-$i', 'group': true, 'team': '100', 'kind': 'channel', ...channel(i), ...more};
    Map<String, Object?> message(int i, String id_, String text) => {
          'ev': 'message', 'chat': id(i), 'group': true, 'id': id_, 'from': '42', 'name': 'Aya', 'mine': false, //
          'ts': 1763200000000 + 9000000, 'text': text, 'media': const <Object?>[],
        };

    /// Discord signed in with one server of 300 channels, half of them with something in them, and two voice channels,
    /// [people] in the first. [as] is how it says the server.
    Future<(_Aside, FakeHelper)> guild(String name, {List<Object?> Function()? people, Map<String, Object?> Function()? as}) async {
      final link = FakeHelper()..linked = true;
      link.answer = (r) => switch (r['op']) {
            'workspaces' => [as?.call() ?? server],
            'channels' => [for (var i = 0; i < 300; i++) channel(i)],
            'voice_channels' => [
                {'id': '900', 'name': 'Lounge', 'category_position': -1, 'position': 0, 'people': people?.call() ?? const []},
                {'id': '901', 'name': 'Studio', 'category_position': -1, 'position': 1},
              ],
            _ => null,
          };
      final n = _Aside(discordService, link: () async => link.lines, folder: '${dir.path}/$name');
      await n.start(AppState());
      await helper.settle();
      for (var i = 0; i < 150; i++) {
        link.event(said(i));
      }
      await helper.settle();
      return (n, link);
    }

    Finder tile(int i) => find.byKey(ValueKey('workspace-chat-${id(i)}'));

    /// The server's page on a computer, beside a second network with nothing to do with it.
    Future<(_Aside, FakeHelper, AccountHelper, AppState)> open(WidgetTester tester, {List<Object?> Function()? people, Map<String, Object?> Function()? as}) async {
      final (n, link) = (await tester.runAsync(() => guild('one', people: people, as: as)))!;
      final other = AccountHelper(slackService, link: () async => null, folder: '${dir.path}/other');
      Inbox.instance = Inbox.of([n, other]);
      final app = AppState();
      n.listStore = app;
      await show(tester, n, app);
      return (n, link, other, app);
    }

    Future<void> close(WidgetTester tester, List<AccountHelper> networks) async {
      for (final n in networks) {
        await n.flush();
        n.dispose();
      }
      await tester.pumpWidget(const SizedBox());
    }

    /// What was said is heard, and the next frame drawn.
    Future<void> heard(WidgetTester tester) async {
      await tester.runAsync(helper.settle);
      await tester.pump();
    }

    /// What the page did while [during] ran: its list worked out, rows of channels made anew.
    Future<({int lists, int rows})> paged(Future<void> Function() during) async {
      var rows = 0;
      final lists = workspaceListsMade, was = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget is WorkspaceChatTile) rows++;
      };
      try {
        await during();
      } finally {
        debugOnRebuildDirtyWidget = was;
      }
      return (lists: workspaceListsMade - lists, rows: rows);
    }

    testWidgets('300 channels: someone typing in five of them, ten words from elsewhere, and a loudness dragged', (tester) async {
      final (n, link, other, _) = await open(tester, people: () => [ann]);
      Finder quill(int i) => find.descendant(of: tile(i), matching: find.byType(TypingQuill));
      expect(quill(0), findsNothing);
      final typing = await paged(() async {
        for (var i = 0; i < 5; i++) {
          link.event({'ev': 'typing', 'chat': id(i), 'from': '42'});
          await heard(tester);
        }
      });
      perf('sources2', 'times the server\'s list was worked out as someone began typing in 5 of its 300 channels, a frame after each', typing.lists, 'lists', most: 0); // 5 before
      perf('sources2', 'channel rows made anew for those 5 (only the rows on the screen are ever made)', typing.rows, 'rows', most: 0); // 125 before
      for (var i = 0; i < 5; i++) {
        expect(quill(i), findsOneWidget, reason: 'the quill shows on channel $i all the same');
      }
      // Who types is taken away five seconds after they were last heard of, looked at every second.
      final over = await paged(() async {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 6500)));
        await tester.pump();
      });
      perf('sources2', 'times the list was worked out as those 5 stopped', over.lists, 'lists', most: 0); // 1 before
      perf('sources2', 'channel rows made anew as those 5 stopped', over.rows, 'rows', most: 0); // 25 before
      for (var i = 0; i < 5; i++) {
        expect(quill(i), findsNothing, reason: 'and goes from channel $i');
      }

      final elsewhere = await paged(() async {
        for (var i = 0; i < 5; i++) {
          other.notifyListeners();
          await tester.pump(const Duration(milliseconds: 16));
          HelperStore.instance.notifyListeners();
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      perf('sources2', 'channel rows made anew for 5 words from another network and 5 from the helper store, a frame after each', elsewhere.rows, 'rows', most: 0); // 250 before
      expect(elsewhere.lists, 0);

      final loud = await paged(() async {
        for (var i = 0; i < 20; i++) {
          Voice.instance.setVolume('someone', i / 20);
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      perf('sources2', 'channel rows made anew as someone\'s loudness is dragged through 20 steps', loud.rows, 'rows', most: 0); // 500 before
      expect(loud.lists, 0);
      await close(tester, [n, other]);
    });

    testWidgets('what the page shows of the server is there at its next frame', (tester) async {
      var people = <Object?>[], as = <String, Object?>{...server};
      final (n, link, other, app) = await open(tester, people: () => people, as: () => as);
      WorkspaceChatTile row(int i) => tester.widget<WorkspaceChatTile>(tile(i));
      DiscordVoiceTile lounge() => tester.widget<DiscordVoiceTile>(find.byWidgetPredicate((w) => w is DiscordVoiceTile && w.channel.id == '900'));

      // Something said in a channel, and read again.
      expect(row(1).unread, 0);
      link.event(message(1, 'm1', 'Hello'));
      await heard(tester);
      expect(row(1).unread, 1);
      await tester.runAsync(() => n.markRead(id(1)));
      await heard(tester);
      expect(row(1).unread, 0);

      // From here on the network says all it says aside, as it does of what is in no message and no row.
      n.aside = true;

      // Someone comes into a voice channel, their picture is found, and they go.
      people = [ann];
      link.event({'ev': 'voice_states', 'team': '100'});
      await heard(tester);
      expect(find.text('Ann Lee'), findsOneWidget);
      link.event({'ev': 'voice_avatar', 'id': '11', 'avatar': '${dir.path}/ann.png'});
      await heard(tester);
      final face = find.descendant(of: find.byKey(const ValueKey('workspace-voice-900-11')), matching: find.byType(Avatar));
      expect(tester.widget<Avatar>(face).people.single.photo, '${dir.path}/ann.png');
      await tester.runAsync(helper.settle);
      people = [];
      link.event({'ev': 'voice_states', 'team': '100'});
      await heard(tester);
      expect(find.text('Ann Lee'), findsNothing);

      // A call in one of them joined and left.
      expect(lounge().here, isFalse);
      Voice.instance
        ..session = VoiceSession(channel: discordCallChannel(guild: '100', channel: '900', name: 'Lounge'), route: _NoRoute(), media: _Media(), name: 'Me')
        ..notifyListeners();
      await tester.pump(const Duration(milliseconds: 16));
      expect(lounge().here, isTrue);
      Voice.instance
        ..session = null
        ..notifyListeners();
      await tester.pump(const Duration(milliseconds: 16));
      expect(lounge().here, isFalse);

      // A channel Discord's list has not got, archived in Uplink, blocked and held back: the network says nothing of
      // it, and the next word from anywhere shows it.
      n.aside = false;
      link.event({...said(1), 'id': id(700), 'name': 'brand-new', 'title': '#brand-new', 'position': 1});
      await heard(tester);
      expect(find.text('brand-new'), findsOneWidget);
      n.aside = true;
      final held = {id(700)};
      // What the page hears: another network, and Uplink's own rooms.
      final words = [other.notifyListeners, () => Voice.instance.setVolume('someone', .4)];
      for (final (what, put) in <(String, void Function(bool on))>[
        ('archived', (on) => n.setLocal('archived', id(700), on)),
        ('blocked', (on) => n.keepBlocked(id(700), name: 'brand-new', on: on)),
        ('deleted', (on) => n.setLocal('deleted', id(700), on)),
        ('held back', (on) => InboxNetwork.holding = on ? (x) => identical(x, n) ? held : const {} : null),
      ]) {
        for (final word in words) {
          put(true);
          word();
          await tester.pump(const Duration(milliseconds: 16));
          expect(find.text('brand-new'), findsNothing, reason: what);
          put(false);
          word();
          await tester.pump(const Duration(milliseconds: 16));
          expect(find.text('brand-new'), findsOneWidget, reason: 'no longer $what');
        }
      }

      // Something of the server saved to come back to: its line is on the page.
      expect(find.text('Saved messages'), findsNothing);
      n.sources.save('tool', WorkspaceRef.capture(n, id(1), message: n.messagesOf(id(1)).single)!, 'Hello');
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Saved messages'), findsOneWidget);
      n.aside = false;

      // The whole server muted for a while. The mute runs out by itself: the next word from anywhere shows it.
      final muted = find.descendant(of: find.byKey(const ValueKey('workspace-title')), matching: find.textContaining('Muted'));
      for (final word in words) {
        expect(muted, findsNothing);
        as = {...server, 'muted': true, 'muted_until': DateTime.now().add(const Duration(milliseconds: 2500)).millisecondsSinceEpoch};
        link.event({'ev': 'muted', 'team': '100'});
        await heard(tester);
        expect(muted, findsOneWidget);
        expect(row(12).muted, isTrue);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2600)));
        expect(muted, findsOneWidget);
        word();
        await tester.pump(const Duration(milliseconds: 16));
        expect(muted, findsNothing);
      }

      // A channel muted for a while, then one archived in Uplink, which Discord lists all the same: the next word of the
      // network shows that the mute has run out, someone typing in another channel as well.
      n.setLocal('archived', id(4), true);
      for (final i in [3, 4]) {
        link.event(said(i, {'muted': true, 'muted_until': DateTime.now().add(const Duration(milliseconds: 1500)).millisecondsSinceEpoch}));
        await heard(tester);
        expect(row(i).muted, isTrue);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1600)));
        other.notifyListeners();
        await tester.pump(const Duration(milliseconds: 16));
        link.event({'ev': 'typing', 'chat': id(i + 5), 'from': '42'});
        await heard(tester);
        expect(row(i).muted, isFalse, reason: 'channel $i');
      }

      // Another account's network on the same page: what it says from now on is heard.
      final (second, said2) = (await tester.runAsync(() => guild('two')))!;
      Inbox.instance = Inbox.of([n, other, second]);
      await show(tester, second, app);
      expect(row(2).unread, 0);
      said2.event(message(2, 'm2', 'Hello from there'));
      await heard(tester);
      expect(row(2).unread, 1);

      // Signed out of the server.
      expect(find.text('Not signed in to this workspace'), findsNothing);
      said2.event({'ev': 'unlinked'});
      await heard(tester);
      expect(find.text('Not signed in to this workspace'), findsOneWidget);
      await close(tester, [n, other, second]);
    });
  });
}

/// [n]'s server on the screen of a computer.
Future<void> show(WidgetTester tester, AccountHelper n, AppState app) async {
  await pumpScreen(tester, await loadSheet(tester), WorkspaceScreen(network: n, workspace: '100'), app, size: const Size(340, 860), platform: 'desktop', theme: 'dark');
  await tester.runAsync(helper.settle);
  await settle(tester);
  expect(find.byKey(const ValueKey('workspace-chat-guild:100:0')), findsOneWidget);
}
