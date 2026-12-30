import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clock/clock.dart' as time show clock;
import 'package:flutter/rendering.dart' show RenderObject, RenderRepaintBoundary, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/ui/motion/light.dart' show LightPass;
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/reaction_usage.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/kit/picture_decode.dart' show pictureBytes;
import 'package:ghost_messaging/me/me.dart' show Me;
import 'package:ghost_messaging/me/picture_make.dart' show ProfilePicture;
import 'package:ghost_messaging/net/net.dart' show Net;
import 'package:ghost_messaging/plugins/embeds.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/plugins/shown_store.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/chats.dart';
import 'package:ghost_messaging/standalone/friend_directory.dart';
import 'package:ghost_messaging/stardust/stardust_v2.dart' show StardustV2;
import 'package:ghost_messaging/stardust/tips.dart' show TipBook, TipSaid, tipHashInChat;
import 'package:ghost_messaging/ui/chat/chat_rows.dart' show ChatListView, SendBubble;
import 'package:ghost_messaging/ui/common/common.dart' show IconTap, messageWhen;
import 'package:ghost_messaging/ui/chat/message_hover_bar.dart';
import 'package:ghost_messaging/ui/shell/shell.dart';
import 'package:ghost_messaging/ui/chat/thread.dart';
import 'package:ghost_messaging/ui/calls/watched.dart' show DrawnFor;

import '../support/chat_words.dart';
import '../support/list_harness.dart';
import '../support/profile_actions.dart';
import '../support/stardust_relay.dart';

/// The sixth front-end performance audit, batch "dm": of a direct message's page, what is drawn again for one message,
/// one step of its receipt, one return to the window (lib/ui/chat/thread.dart). Each measure is a count, printed as
/// `PERF|dm1|<what>|<number>|<unit>`; what each other change drew, as `DREW|<chat>|<what>|…`.
void _perf(String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|dm1|$what|$number|$unit');
}

/// With `--dart-define=DM_FILM=true` each frame after a change is printed as a mark of what the messages look like in it
/// (`FILM|<chat>|<what>|<frame>|<mark>`), so two versions of the page can be held against each other frame by frame.
const _film = bool.fromEnvironment('DM_FILM');

const _friendId = '04040404040404040404040404040404', _myId = '05050505050505050505050505050505';
const _maya = Person(address: '@maya', name: 'Maya', photo: '${FriendDirectory.photoPrefix}$_friendId');
const _number = Person(address: '+15551230007', name: 'Maya');
const _ann = Person(address: '+15551230001', name: 'Ann Lee'), _ben = Person(address: '+15551230002', name: 'Ben Ito');

/// Two pictures of one pixel, to tell a face from the one before it.
const _red = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC';
const _clear = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

/// When message [n] of a made-up conversation was written: three from one person a minute apart, then a pause. All of it
/// long past, so no time shown depends on the day the test is run.
DateTime _at(int n) => DateTime(2026, 11, 17, 9).add(Duration(minutes: n ~/ 3 * 8 + n % 3));
bool _mine(int n) => n ~/ 3 % 2 == 1;
String _said(int n) => switch (n % 8) {
      0 => 'See you at the station, bring the tickets $n',
      1 => 'Yes $n',
      2 => 'I had a look at the plan and it seems fine to me, only the second part could be shorter so that people read all of it $n',
      3 => 'https://example.com/page/$n about the thing we said',
      4 => 'Ok, thanks! $n',
      5 => 'What about **Friday** at 7? I can make most of the evening too $n',
      6 => 'ha $n',
      _ => 'We should ask Ben first, he knows the place $n',
    };

/// The app's own store of the chats by username (lib/standalone/chats.dart), answering the screens as a computer of its
/// own does (lib/standalone/standalone.dart). What it says can be done from here ([caps]) is the test's to change, as a
/// computer hears it of its phone.
class _Own implements SmsCalls, CapableCalls {
  _Own(List<Buddy> Function() buddies) : chats = UsernameChats(buddies: buddies, photos: true);
  final UsernameChats chats;

  @override
  Set<String> caps = const {'editMessage', 'deleteMessage', 'resendMms', 'retryDownload'};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => await _answer(method, (arguments as Map?) ?? const {}) as T?;

  Future<Object?> _answer(String method, Map a) async {
    int thread() => (a['thread'] as num).toInt();
    switch (method) {
      case 'messages':
        return chats.messages(thread(), (a['limit'] as num?)?.toInt() ?? 0);
      case 'conversation':
        final chat = chats[thread()];
        return chat == null ? null : chats.conversation(chat);
      case 'conversationsPage':
        return {'items': [for (final chat in await chats.sorted(archived: a['archived'] == true)) chats.conversation(chat)], 'next': null};
      case 'archivedCount':
        return 0;
      case 'e2e':
        return chats.friends.stateOf('${a['address']}');
      case 'markRead':
        await chats.markRead(thread());
        return null;
      case 'setOpenThread':
        await chats.setOpen((a['thread'] as num?)?.toInt() ?? -1);
        return null;
      case 'prefs':
        return <String, String>{};
      default:
        return null;
    }
  }
}

/// A phone's own store of texts, made up: newest first, each change of it told, as Android tells of one.
class _Phone implements SmsCalls, PhoneSide {
  static const thread = 7;
  final rows = <Map<String, Object?>>[];

  /// What stands between it and picture messages, and the pictures it has the bytes of.
  Map<String, Object?> mms = const {};
  final parts = <int, Uint8List>{};
  final partsAsked = <int>[];
  int _next = 5000;

  void _tell() => Sms.instance.changes.add(thread);

  /// A text comes, or ([mine]) one is kept to go.
  int adds(String words, DateTime at, {bool mine = false, String from = '+15551230007', String? state, Map<String, Object?> also = const {}}) {
    final id = _next++;
    rows.insert(0, {
      'id': id, 'kind': 'sms', 'address': from, 'body': words, 'date': at.millisecondsSinceEpoch, 'outgoing': mine, //
      'state': state ?? (mine ? 'sending' : 'received'), 'read': mine, ...also,
    });
    _tell();
    return id;
  }

  void becomes(int id, Map<String, Object?> what) {
    final i = rows.indexWhere((r) => r['id'] == id);
    rows[i] = {...rows[i], ...what};
    _tell();
  }

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async => _answer(method, (arguments as Map?) ?? const {}) as T?;

  Object? _answer(String method, Map a) {
    switch (method) {
      case 'messages':
        final limit = (a['limit'] as num?)?.toInt() ?? 0;
        return [...(limit > 0 ? rows.take(limit) : rows)];
      case 'markRead':
        if (rows.every((r) => r['read'] == true)) return null;
        for (final (i, r) in rows.indexed) {
          if (r['read'] != true) rows[i] = {...r, 'read': true};
        }
        _tell();
        return null;
      case 'send':
        adds('${a['body']}', DateTime.now(), mine: true);
        return thread;
      case 'mmsStatus':
        return mms;
      case 'part':
        partsAsked.add((a['id'] as num).toInt());
        return parts[(a['id'] as num).toInt()];
      case 'e2e':
        return {'address': a['address'], 'state': 'none'};
      case 'conversationsPage':
        return {'items': const <Object?>[], 'next': null};
      case 'archivedCount':
        return 0;
      case 'status':
        return const {'isDefault': true, 'contacts': true, 'notifications': true, 'phone': true};
      case 'prefs':
        return <String, String>{};
      default:
        return null;
    }
  }
}

class _NoPort extends Fake implements FriendsPort {}

/// Friends with no route behind them: what is sent to one goes by [sends], and nobody is told of typing.
class _Friends extends Friends {
  _Friends() : super(_NoPort());
  Future<bool> Function(String address, String words) sends = (_, _) async => false;
  @override
  bool get available => false;
  @override
  Future<void> look() async {}
  @override
  Future<void> sendTyping(String address, bool on) async {}
  @override
  Future<bool> sendText(String address, String words) => sends(address, words);
  @override
  bool isFriend(String address) => address.startsWith('@');
  @override
  String? idOf(String address) => address.startsWith('@') ? _friendId : null;
}

/// A plugin that shows what others write in capitals, with a switch of its own, as a network's is: it moves with no
/// choice written and nobody told.
class _Loud extends UplinkPlugin implements OwnSwitch {
  _Loud() : super(id: 'perfloud', name: 'Loud');
  @override
  bool on = true;
  @override
  Future<void> turn(bool to) async => on = to;
  @override
  String get description => 'Shows what others write in capitals.';
  @override
  List<TextRule> get text => [(facts, prefs, host) async => ShownText(text: facts.text.toUpperCase(), original: facts.text, note: 'Louder')];
}

/// A network beside, whose people are known by their numbers: who of them is on. What it says of itself goes to its own
/// listeners, which a conversation's page is not one of.
class _Beside extends InboxNetwork {
  final on = <String>{};
  @override
  InboxState state = InboxState.ready;
  @override
  InboxPresence? presenceOfNumber(String digits) => on.contains(digits) ? const InboxPresence(network: 'Beside', online: true) : null;
  @override
  String get id => 'beside';
  @override
  String get name => 'Beside';
  @override
  String? get error => null;
  @override
  String? get account => null;
  @override
  List<InboxChat> get chats => const [];
  @override
  List<InboxMessage> messagesOf(String chatId) => const [];
  @override
  Future<void> load(String chatId, {bool older = false}) async {}
  @override
  Future<void> send(String chatId, String text) async {}
  @override
  Future<void> markRead(String chatId) async {}
  @override
  set watching(String? chatId) {}
  @override
  Future<void> start(AppState app) async {}
  @override
  Future<void> signOut() async {
    state = InboxState.signedOut;
    notifyListeners();
  }
}

/// What was built inside the conversation's page while something happened to it.
class _Cost {
  /// Every widget built in it, itself among them; how often it was; and what of it was painted.
  int all = 0, pages = 0, painted = 0;

  /// The bubbles built, by their message: in which frame after the change each was.
  final bubbles = <String, List<int>>{};
  int get drawn => bubbles.values.fold(0, (n, frames) => n + frames.length);
}

int _mark(Uint8List bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return h;
}

String _picture(String base64) => 'picture ${_mark(pictureBytes(base64)!)}';
bool _isBubble(Widget w) => '${w.runtimeType}' == '_Bubble';
Message _of(Widget bubble) => (bubble as dynamic).message as Message;

/// The conversation's page as it is drawn, and what happens to it.
class _Page {
  _Page(this.tester, this.app, this.chat);
  final WidgetTester tester;
  final AppState app;
  final String chat;
  static const seen = ValueKey('the page');

  /// Whatever was not as it should be, said all at once as the test ends ([ends]).
  final wrong = <String>[];
  int _anew = 0;

  void holds(String what, bool so) {
    if (!so) wrong.add('$chat: $what');
  }

  void ends() => expect(wrong, isEmpty, reason: wrong.join('\n'));

  Iterable<Element> get _rows => find.byType(SendBubble, skipOffstage: false).evaluate();
  static String _keyOf(Element row) => (row.widget.key! as ValueKey<String>).value;

  /// Its rows, all there is in each: a line a widget (colours, sizes, what can be pressed, as each widget says of
  /// itself), without the hash codes and what is still to be built, laid out or painted off the screen.
  Map<String, String> whole() => {for (final row in _rows) _keyOf(row): '${row.toStringDeep().replaceAll(_passing, '')}\n${_said(row).join('\n')}'};
  static final _passing = RegExp(r'#[0-9a-f]{5}|dirty, | NEEDS-[A-Z-]+| relayoutBoundary=up\d+');

  /// What a person has of a row: its words in quotes, what a screen reader is told, its pictures' bytes, its keys, and
  /// what its hover bar offers, which shows only under a mouse.
  static List<String> _said(Element row) => [
        for (final e in collectAllElementsFrom(row, skipOffstage: false)) ...[
          if (e.widget.key case ValueKey<String>(:final value)) 'key: $value',
          ...switch (e.widget) {
            final RichText w => ['"${w.text.toPlainText()}"'],
            final Semantics w when w.properties.label != null => ['label: "${w.properties.label}"'],
            final MessageHoverBar b => ['bar ${b.enabled}, offers ${b.quick}, react ${b.onReact != null}, more ${b.onMoreReactions != null}, reply ${b.onReply != null}, edit ${b.onEdit != null}'],
            Image(image: ResizeImage(imageProvider: MemoryImage(:final bytes)) || MemoryImage(:final bytes)) => ['picture ${_mark(bytes)}'],
            _ => const <String>[],
          },
        ],
      ];
  List<String> said() => [for (final row in _rows) ..._said(row)];
  bool says(String what) => said().any((s) => s.contains(what));

  /// The messages with a bubble in a row now.
  Set<String> get bubbles => {
        for (final row in _rows)
          for (final e in collectAllElementsFrom(row, skipOffstage: false))
            if (_isBubble(e.widget)) _of(e.widget).key,
      };

  /// The list of messages as it looks: its pixels.
  Future<Uint8List> look() async {
    final page = tester.renderObject<RenderRepaintBoundary>(find.byKey(seen)), list = tester.getRect(find.byType(ChatListView));
    return (await tester.runAsync(() async {
      final image = await page.toImage();
      final data = (await image.toByteData())!, line = image.width * 4;
      image.dispose();
      return Uint8List.sublistView(data, list.top.ceil() * line, list.bottom.floor() * line);
    }))!;
  }

  /// What [act] and the frames after it build and paint of the page.
  Future<_Cost> cost(FutureOr<void> Function() act, {String? film, int frames = 12}) async {
    final c = _Cost(), under = tester.renderObject(find.byType(ThreadScreen)), had = bubbles;
    var left = const <String>{};
    var frame = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      var inside = ThreadScreen.debugIsContent(e.widget), row = false;
      if (inside) {
        c.pages++;
      } else {
        e.visitAncestorElements((a) {
          row |= a.widget is SendBubble;
          return !(inside = ThreadScreen.debugIsContent(a.widget));
        });
      }
      if (!inside) return;
      c.all++;
      // A stand-in for one still being read is a bubble too, and no message's row.
      if (row && _isBubble(e.widget)) (c.bubbles[_of(e.widget).key] ??= []).add(frame);
    };
    debugOnProfilePaint = (o) {
      for (RenderObject? p = o; p != null; p = p.parent) {
        if (!identical(p, under)) continue;
        c.painted++;
        return;
      }
    };
    try {
      await act();
      while (frame < frames) {
        frame++;
        await tester.pump(const Duration(milliseconds: 50));
        if (frame == 1) left = had.difference(bubbles);
        // ignore: avoid_print
        if (_film && film != null) print('FILM|$chat|$film|$frame|${_mark(await look())}');
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
      debugOnProfilePaint = null;
    }
    // The answers offered over the box close up behind it once something is written: a row let go at the top as the message
    // came in is near the screen again a few frames later, and made as any row scrolled to. One that stayed counts.
    c.bubbles.removeWhere((key, _) => left.contains(key));
    return c;
  }

  /// [what] happens ([act]), and the page draws what it draws of it: after which every row holds, and looks, just what it
  /// does when all of them are drawn anew (a choice nobody reads, written: the page and each bubble hear of it). [shows]
  /// and [hides]: what the rows say with it, and no longer do. [still]: its pixels are looked at too; [film]: they are the
  /// same at any time of day. [most]: how many of the messages that were there it may draw again, those that say something
  /// else with it.
  Future<_Cost> happens(String what, FutureOr<void> Function() act, {List<String> shows = const [], List<String> hides = const [], int? most, bool still = true, bool film = true}) async {
    await settle(tester);
    final had = bubbles;
    _Cost c;
    try {
      c = await cost(act, film: film ? what : null);
    } catch (e) {
      holds('$what: $e', false);
      return _Cost();
    }
    final thrown = tester.takeException();
    holds('$what: $thrown', thrown == null);
    final again = [for (final k in c.bubbles.keys) if (had.contains(k)) k];
    if (most != null) holds('$what: $again were drawn again, $most of them at most', again.length <= most);
    // A picture is unpacked in real time.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    for (var i = 0; i < 3; i++) {
      await settle(tester);
    }
    final held = whole(), looks = still ? await look() : null;
    for (final s in shows) {
      holds('$what: no row says $s', says(s));
    }
    for (final s in hides) {
      holds('$what: a row still says $s', !says(s));
    }
    final anew = await cost(() => app.set('perf_audit_probe', '${++_anew}'), frames: 1);
    holds('$what: not every bubble was drawn anew to compare with: ${bubbles.difference(anew.bubbles.keys.toSet())}', anew.bubbles.keys.toSet().containsAll(bubbles));
    // A picture that is not there is asked for again as its row is built.
    await settle(tester);
    final now = whole();
    holds('$what: other rows, ${held.keys} and drawn anew ${now.keys}', held.keys.join(' ') == now.keys.join(' '));
    final stale = [for (final k in now.keys) if (held[k] != null && held[k] != now[k]) k];
    for (final k in stale) {
      final a = held[k]!.split('\n'), b = now[k]!.split('\n');
      var i = 0;
      while (i < a.length && i < b.length && a[i] == b[i]) {
        i++;
      }
      holds('$what: $k was out of date from line $i\n  held:  ${i < a.length ? a[i] : 'nothing'}\n  anew:  ${i < b.length ? b[i] : 'nothing'}', false);
    }
    final alike = looks == null || _alike(looks, await look());
    holds('$what: drawn anew, the messages look otherwise', alike);
    // ignore: avoid_print
    print('DREW|$chat|$what|${c.pages} pages|${c.all} widgets|${c.drawn} bubbles|${c.bubbles}|${bubbles.length} rows|${stale.isEmpty && alike ? 'all as they are' : 'OUT OF DATE'}');
    return c;
  }

  /// The day turns with nobody told, and with it what a time is written as ("3:59 AM", then "Dec 2 · 3:59 AM"): each
  /// time a bubble shows is among what its row is compared by, so that the first build in the new day draws it.
  void times() {
    var shown = 0;
    for (final row in _rows) {
      for (final held in collectAllElementsFrom(row, skipOffstage: false).where((e) => e.widget is DrawnFor).toList()) {
        final inside = collectAllElementsFrom(held, skipOffstage: false).map((e) => e.widget).toList();
        final when = messageWhen(_of(inside.firstWhere(_isBubble)).date);
        for (final said in inside.whereType<RichText>().map((w) => w.text.toPlainText()).where((s) => s.contains(when))) {
          shown++;
          holds('${_keyOf(row)} says "$said", which it is not compared by', (held.widget as DrawnFor).of.contains(said));
        }
      }
    }
    holds('no bubble shows a time', shown > 2);
  }

  /// The bar over the message that says [words], what each of its buttons does.
  MessageHoverBar barOf(String words) => tester.widget(find.ancestor(of: _wrote(words), matching: find.byType(MessageHoverBar)));
}

bool _alike(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  final x = Uint32List.sublistView(a), y = Uint32List.sublistView(b);
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return false;
  }
  return true;
}

/// A bubble's words on the page.
Finder _wrote(String words) => find.byWidgetPredicate((w) => w is LinkedText && w.text == words);

/// The button called [label].
Finder _button(String label) => find.byWidgetPredicate((w) => w is IconTap && w.label == label);

Finder _inPage(Finder what) => find.descendant(of: find.byType(ThreadScreen), matching: what);

/// The mark on the message [key] that says how its sending stands.
Finder _ticks(String key, String state) =>
    find.descendant(of: find.byWidgetPredicate((w) => _isBubble(w) && _of(w).key == key), matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.label == state));

/// Now, as the page has it. A test's clock runs ahead of the real one, by over a minute on a fast machine, and what is
/// kept of a message sent from the box would then be older than the box's own copy of it, which would stay.
int _now() => time.clock.now().millisecondsSinceEpoch;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Friends friends;
  late ProfileFriends buddies;

  setUpAll(() async {
    final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
    await loader.load();
  });

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async => null);
    final was = (calls: Sms.calls, alone: Sms.standalone, fetch: Embeds.fetch, hub: Net.homeHub);
    // Nothing here may leave this machine.
    Net.homeHub = 'ws://127.0.0.1:1/hub';
    Friends.instance = friends = _Friends();
    Embeds.forget();
    Embeds.fetch = (url) async => (status: 404, body: '');
    addTearDown(() {
      Sms.calls = was.calls;
      Sms.standalone = was.alone;
      Net.homeHub = was.hub;
      Friends.instance = null;
      Embeds.fetch = was.fetch;
      Embeds.forget();
    });
  });

  /// A computer of its own with one friend, Maya, and [count] messages with her.
  Future<({_Own own, int thread})> computer(int count) async {
    buddies = ProfileFriends()..all = [const Buddy(username: 'maya', id: _friendId, key: '', name: 'Maya', picture: _red)];
    await startProfile(buddies);
    final own = _Own(() => buddies.all);
    final kept = {
      'threads': [
        {
          'id': 1, 'a': '@maya', 'm': _at(0).millisecondsSinceEpoch, 'u': false, //
          'rows': [for (var n = 0; n < count; n++) {'i': 1000 + n, 'b': _said(n), 't': _at(n).millisecondsSinceEpoch, 'o': _mine(n), 's': _mine(n) ? 'delivered' : 'received'}],
        },
      ],
      'next': 5000,
    };
    await own.chats.open(record: utf8.encode(jsonEncode(kept)));
    Sms.calls = own;
    Sms.standalone = true;
    return (own: own, thread: 1);
  }

  /// A phone with [count] texts with one number, or a group's ([from]: who wrote message n).
  _Phone phone(int count, {String Function(int n)? from}) {
    final p = _Phone();
    for (var n = count - 1; n >= 0; n--) {
      p.rows.add({
        'id': 1000 + n, 'kind': 'sms', 'address': from?.call(n) ?? _number.address, 'body': _said(n), 'date': _at(n).millisecondsSinceEpoch, 'outgoing': _mine(n), //
        'state': _mine(n) ? 'delivered' : 'received', 'read': true,
      });
    }
    return Sms.calls = p;
  }

  Future<_Page> open(WidgetTester tester, String chat, ThreadScreen screen) async {
    final app = AppState();
    await pumpScreen(tester, await loadSheet(tester), RepaintBoundary(key: _Page.seen, child: screen), app, size: const Size(1000, 900), platform: 'desktop');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await settle(tester);
    return _Page(tester, app, chat);
  }

  Future<void> writes(WidgetTester tester, String words) async {
    await tester.showKeyboard(_inPage(find.byType(EditableText)));
    tester.testTextInput.updateEditingValue(TextEditingValue(text: words, selection: TextSelection.collapsed(offset: words.length)));
    await settle(tester);
  }

  Future<void> sends(WidgetTester tester) => tester.tap(_inPage(find.byKey(const ValueKey('composer-send'))));

  group('dm1: what of the page is drawn again, in the app\'s own window, a conversation of 400', () {
    for (final byName in [true, false]) {
      final chat = byName ? 'a chat by username' : 'a chat by number';
      testWidgets(chat, (tester) async {
        final (:own, :thread) = byName ? await computer(400) : (own: null, thread: _Phone.thread);
        final texts = byName ? null : phone(400);
        final app = AppState();
        await pumpScreen(tester, await loadSheet(tester), const AppShell(), app, size: const Size(1400, 900), platform: 'desktop');
        AppShellState.live!.openThread(thread, [byName ? _maya : _number]);
        await settle(tester);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await settle(tester);
        final page = _Page(tester, app, chat);
        expect(find.byType(ThreadScreen), findsOneWidget);
        final rows = page.bubbles.length;
        expect(rows, greaterThan(8));
        _perf('$chat: messages with a row now, near the screen', rows, 'rows');

        final costs = <String, _Cost>{};
        Future<_Cost> event(String what, FutureOr<void> Function() act) async {
          await settle(tester);
          final c = costs[what] = await page.cost(act);
          expect(tester.takeException(), isNull);
          _perf('$chat: $what, bubbles drawn', c.drawn, 'builds');
          _perf('$chat: $what, widgets built in the page', c.all, 'builds');
          _perf('$chat: $what, times the page was built', c.pages, 'builds');
          _perf('$chat: $what, render objects painted in the page', c.painted, 'paints');
          return c;
        }

        /// In which frame after a change the bubble of the message [key] was drawn with it.
        void sees(String what, _Cost c, String key) => _perf('$chat: $what, frames until its bubble is drawn', c.bubbles[key]!.first, 'frames');

        String keyOf(int id) => 'sms:$id';
        final come = await event('a message comes', () => byName ? own!.chats.textIn('@maya', 'Are you there?', _at(405).millisecondsSinceEpoch) : texts!.adds('Are you there?', _at(405)));
        expect(_wrote('Are you there?'), findsOneWidget);
        sees('a message comes', come, keyOf(5000));
        late int id;
        await event('ours is kept, on its way', () async => id = byName ? await own!.chats.textOut('@maya', 'On my way', at: _at(408).millisecondsSinceEpoch) : texts!.adds('On my way', _at(408), mine: true));
        Future<void> state(String to) async => byName ? await own!.chats.textState(id, ChatState.values.byName(to)) : texts!.becomes(id, {'state': to});
        for (final (to, said) in const [('sent', 'Sent'), ('delivered', 'Delivered')]) {
          final c = await event('ours is $to', () => state(to));
          sees('ours is $to', c, keyOf(id));
          expect(_ticks(keyOf(id), byName ? 'Sent over the internet, $said' : said), findsOneWidget);
        }
        // From the box: drawn at once, kept, handed on.
        friends.sends = (address, words) async {
          if (!byName) return false;
          id = await own!.chats.textOut(address, words, at: _now());
          await Future<void>.delayed(const Duration(milliseconds: 120));
          await own.chats.textState(id, ChatState.sent);
          return true;
        };
        await writes(tester, 'Written in the box');
        await event('ours is sent from the box, all its steps', () async {
          await sends(tester);
          if (byName) return;
          for (var i = 0; i < 3; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          id = texts!.rows.first['id']! as int;
          await state('sent');
        });
        expect(_wrote('Written in the box'), findsOneWidget);
        expect(_ticks(keyOf(id), byName ? 'Sent over the internet, Sent' : 'Sent'), findsOneWidget);
        await event('read again with nothing new in it', () => Sms.instance.changes.add(thread));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await event('back at the window with nothing new', () => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));

        // The message's own row, and of the others only those that say something else with it: the one whose run it goes
        // on with, the one that was the last of yours. Every row near the screen was drawn for each of these.
        final over = [
          for (final (what, most) in const [
            ('a message comes', 1),
            ('ours is kept, on its way', 2),
            ('ours is sent', 1),
            ('ours is delivered', 1),
            // Drawn as it is kept and as it is sent, and the one that was the last of yours.
            ('ours is sent from the box, all its steps', 3),
            ('read again with nothing new in it', 0),
            ('back at the window with nothing new', 0),
          ])
            if (costs[what]!.drawn > most) '$what: ${costs[what]!.drawn} bubbles drawn, $most at most: ${costs[what]!.bubbles}',
        ];
        expect(over, isEmpty, reason: over.join('\n'));
      });
    }
  });

  group('dm1: what a message is compared by', () {
    test('every field of a message, of what came with it, and of how picture messages stand, is compared', () {
      final source = File('lib/sms.dart').readAsStringSync();
      for (final (name, least) in const [('Attachment', 3), ('Message', 17), ('MmsStatus', 8), ('MmsAttempt', 3)]) {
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

    test('a message is the same while all it says is, and another as soon as one thing is', () {
      const part = {'id': 7, 'type': 'image/png', 'name': 'a.png'};
      const said = <String, Object?>{
        'id': 1, 'kind': 'mms', 'address': '+1', 'body': 'a', 'date': 1000, 'outgoing': true, 'state': 'sent', 'parts': [part], //
        'edited': false, 'original': 'b', 'encrypted': false, 'notice': 'key', 'why': 'c', 'missing': 'Picture', 'via': 'net', 'read': true, 'reactions': ['🦊'],
      };
      final m = Message.from(said);
      expect(m.same(Message.from({...said, 'parts': [{...part}], 'reactions': [...said['reactions']! as List]})), isTrue);
      final others = <String, List<Object?>>{
        'id': [2], 'kind': ['sms'], 'address': ['+2'], 'body': ['b'], 'date': [2000], 'outgoing': [false], 'state': ['delivered'], //
        'parts': [<Object>[], [part, part], [{...part, 'id': 8}], [{...part, 'type': 'image/gif'}], [{...part, 'name': null}]],
        'edited': [true], 'original': [null], 'encrypted': [true], 'notice': [null], 'why': [null, 'd'], 'missing': [null], 'via': [null], 'read': [false], 'reactions': [<Object>[], ['🦆']],
      };
      expect(others.keys, said.keys);
      for (final MapEntry(:key, :value) in others.entries) {
        for (final other in value) {
          expect(m.same(Message.from({...said, key: other})), isFalse, reason: '$key: $other');
          expect(Message.from({...said, key: other}).same(m), isFalse, reason: '$key: $other');
        }
      }
    });

    test('how picture messages stand is the same while all of it is', () {
      const tried = {'at': 1000, 'ok': true, 'detail': 'a'};
      const said = <String, Object?>{'dataOn': true, 'carrier': 'A', 'sim': true, 'allowed': true, 'maxBytes': 1, 'lastSend': tried, 'lastDownload': tried, 'waiting': 0};
      final s = MmsStatus.from(said);
      expect(s.same(MmsStatus.from({...said, 'lastSend': {...tried}, 'lastDownload': {...tried}})), isTrue);
      expect(MmsStatus.from(const {}).same(MmsStatus.from(const {})), isTrue);
      final attempts = [null, {...tried, 'at': 2000}, {...tried, 'ok': false}, {...tried, 'detail': 'b'}];
      final others = <String, List<Object?>>{
        'dataOn': [false, null], 'carrier': ['B', null], 'sim': [false], 'allowed': [false, null], 'maxBytes': [2, null], 'lastSend': attempts, 'lastDownload': attempts, 'waiting': [1],
      };
      expect(others.keys, said.keys);
      for (final MapEntry(:key, :value) in others.entries) {
        for (final other in value) {
          expect(s.same(MmsStatus.from({...said, key: other})), isFalse, reason: '$key: $other');
          expect(MmsStatus.from({...said, key: other}).same(s), isFalse, reason: '$key: $other');
        }
      }
    });
  });

  group('dm1: whatever changes, no row is left as it was', () {
    testWidgets('in a chat by username', (tester) async {
      final (:own, :thread) = await computer(400);
      final page = await open(tester, 'by username', ThreadScreen(thread: thread, people: const [_maya]));
      final chats = own.chats;
      var clock = _at(399);
      int later(int minutes) => (clock = clock.add(Duration(minutes: minutes))).millisecondsSinceEpoch;
      void again() => Sms.instance.changes.add(thread);
      late int id, theirs, lost;

      await page.happens('a message comes', () => chats.textIn('@maya', 'Are you there?', later(8)), shows: ['"Are you there?"'], most: 0);
      await page.happens('another comes a minute after', () => chats.textIn('@maya', 'Hello again', later(1)), shows: ['"Hello again"'], most: 1);
      theirs = chats[thread]!.last!.id;
      await page.happens('ours is kept, on its way', () async => id = await chats.textOut('@maya', 'On my way', at: later(8)), shows: ['"On my way"', 'label: "Sent over the internet, Sending"'], most: 1);
      await page.happens('it is sent', () => chats.textState(id, ChatState.sent), shows: ['label: "Sent over the internet, Sent"'], hides: ['label: "Sent over the internet, Sending"'], most: 1);
      await page.happens('it is delivered', () => chats.textState(id, ChatState.delivered), shows: ['label: "Sent over the internet, Delivered"'], hides: ['label: "Sent over the internet, Sent"'], most: 1);
      page.times();
      await page.happens('she reacts to it', () => chats.textIn('@maya', 'Loved “On my way”', later(1)), shows: ['"❤️"'], most: 1);
      await page.happens('she takes it back', () => chats.textIn('@maya', 'Removed a heart from “On my way”', later(1)), hides: ['"❤️"', 'Loved'], most: 1);
      await page.happens('we react to hers', () => chats.textOut('@maya', 'Liked “Hello again”', at: later(1), state: ChatState.sent), shows: ['"👍"'], most: 1);
      await page.happens('one of ours does not go', () async => chats.textState(lost = await chats.textOut('@maya', 'This is lost', at: later(8)), ChatState.failed), shows: ['"Not sent. Tap to try again."'], most: 1);
      await page.happens('what can be done from here is less', () {
        own.caps = const {};
        Sms.instance.changes.add(-1);
      }, shows: ['"Not sent"', 'edit false'], hides: ['Tap to try again', 'edit true']);
      await page.happens('and is more again', () {
        own.caps = const {'editMessage', 'deleteMessage'};
        Sms.instance.changes.add(-1);
      }, shows: ['Tap to try again', 'edit true']);
      await page.happens('the lost one is deleted', () => chats.deleteRow(lost), hides: ['This is lost'], most: 1);
      page.holds('her face is not her picture', page.says(_picture(_red)));
      await page.happens('her picture is another, and nobody says', () {
        buddies.all = [for (final b in buddies.all) b.copyWith(picture: _clear)];
        again();
      }, shows: [_picture(_clear)], hides: [_picture(_red)]);
      await page.happens('her name is another, and nobody says', () {
        buddies.all = [for (final b in buddies.all) b.copyWith(name: 'Maya Chen')];
        again();
      }, shows: ['label: "Maya Chen"'], hides: ['label: "Maya"']);
      await page.happens('our picture is another, and nobody says', () async {
        await Me.instance.setPicture(const ProfilePicture(sharp: _red, small: _red));
        again();
      }, shows: [_picture(_red)]);
      await page.happens('the reactions offered first are others', () => ReactionUsage.note(page.app, '🦆'), shows: ['offers [🦆']);
      await page.happens('an answer to hers is begun', () => page.barOf('Hello again').onReply!(), most: 0);
      page.holds('no answer is begun', find.byKey(const ValueKey('thread-replying')).evaluate().isNotEmpty);
      await page.happens('and is given up', () => tester.tap(find.byKey(const ValueKey('thread-replying-stop'))), most: 0);
      page.holds('the answer is not given up', find.byKey(const ValueKey('thread-replying')).evaluate().isEmpty);
      friends.sends = (address, words) async {
        id = await chats.textOut(address, words, at: _now());
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await chats.textState(id, ChatState.sent);
        return true;
      };
      await writes(tester, 'Written in the box');
      await page.happens('ours is sent from the box', () => sends(tester), shows: ['"Written in the box"', 'label: "Sent over the internet, Sent"'], film: false, most: 1);
      friends.sends = (_, _) async => false;
      await writes(tester, 'Not to be');
      await page.happens('one from the box does not go, and is taken back', () => sends(tester), hides: ['Not to be'], still: false, film: false);
      await tester.pump(const Duration(seconds: 20));
      await writes(tester, '');
      await page.happens('read again with nothing new in it', again, film: false, most: 0);
      await page.happens('the window is made narrower', () => tester.view.physicalSize = const Size(700, 900) * 2, film: false);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await page.happens('back at the window with nothing new', () => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed), film: false, most: 0);
      final list = tester.state<ScrollableState>(find.descendant(of: find.byType(ChatListView), matching: find.byType(Scrollable)).first).position;
      await page.happens('read back to the oldest held, and more are read', () => list.jumpTo(list.maxScrollExtent - 300), still: false, film: false);
      await page.happens('a message comes meanwhile', () => chats.textIn('@maya', 'While you read back', DateTime.now().millisecondsSinceEpoch), still: false, film: false);
      await page.happens('and back at the newest', () => list.jumpTo(0), shows: ['While you read back'], still: false, film: false);
      await page.happens('hers is deleted', () => chats.deleteRow(theirs), hides: ['"Hello again"'], film: false, most: 1);
      page.ends();
    });

    testWidgets('in a chat by number', (tester) async {
      final texts = phone(400);
      final page = await open(tester, 'by number', const ThreadScreen(thread: _Phone.thread, people: [_number]));
      var clock = _at(399);
      DateTime later(int minutes) => clock = clock.add(Duration(minutes: minutes));
      late int id;

      await page.happens('a message comes', () => texts.adds('Are you there?', later(8)), shows: ['"Are you there?"'], most: 0);
      await page.happens('another comes a minute after', () => texts.adds('Hello again', later(1)), shows: ['"Hello again"'], most: 1);
      await page.happens('ours is kept, on its way', () => id = texts.adds('On my way', later(8), mine: true), shows: ['label: "Sending"'], most: 1);
      await page.happens('it is sent', () => texts.becomes(id, {'state': 'sent'}), shows: ['label: "Sent"'], hides: ['label: "Sending"'], most: 1);
      await page.happens('it is delivered', () => texts.becomes(id, {'state': 'delivered'}), shows: ['label: "Delivered"'], hides: ['label: "Sent"'], most: 1);
      page.times();
      await page.happens('she reacts to it', () => texts.adds('Loved “On my way”', later(1)), shows: ['"❤️"'], most: 1);
      await page.happens('she takes it back', () => texts.adds('Removed a heart from “On my way”', later(1)), hides: ['"❤️"', 'Loved'], most: 1);
      await page.happens('it is changed on this phone', () => texts.becomes(id, {'body': 'On my way now', 'edited': true, 'original': 'On my way'}), shows: ['"On my way now"', '"Edited"'], most: 1);
      await page.happens('and the change is sent', () => texts.adds('Correction: On my way now', later(1), mine: true, state: 'sent'), shows: ['"Edited · correction sent"'], most: 1);
      await page.happens('it is being changed in the box', () => page.barOf('On my way now').onEdit!());
      page.holds('it is not being changed', find.text('Editing message').evaluate().isNotEmpty);
      await page.happens('and that is given up', () => tester.tap(_button('Stop editing')));
      page.holds('it is still being changed', find.text('Editing message').evaluate().isEmpty);
      await page.happens('one of ours does not go', () => id = texts.adds('This is lost', later(8), mine: true, state: 'failed'), shows: ['"Not sent. Tap to try again."'], most: 1);
      await page.happens('and it is said why', () => texts.becomes(id, {'why': 'No service'}), shows: ['"Not sent: No service. Tap to try again."'], most: 1);
      await page.happens('hidden words come', () => texts.adds('Meet at nine (sent with Invisible Ink)', later(8)), shows: ['"Tap to reveal"'], most: 0);
      await page.happens('and are tapped open', () => tester.tap(find.text('Tap to reveal')), shows: ['"Meet at nine"'], hides: ['Tap to reveal']);
      await page.happens('words that slam come', () => texts.adds('Loudly (sent with Slam)', later(8)), shows: ['"Loudly"'], most: 1);
      await page.happens('emoji alone come', () => texts.adds('🦊🦊', later(8)), shows: ['"🦊🦊"'], most: 1);
      await page.happens('words that can\'t be opened come', () => texts.adds('ghost:e1:abc', later(8), also: {'notice': 'undecryptable', 'encrypted': true}), shows: ['can\'t be opened on this phone'], most: 0);
      await page.happens('a key comes a minute after', () => texts.adds('ghost:k1:abc', later(1), also: {'notice': 'key'}), shows: ['sent an encryption key'], most: 0);
      // A picture announced, brought down, and not there yet when it is first asked for.
      await page.happens('a picture can\'t be brought down', () => id = texts.adds('', later(8), state: 'pending_download', also: {'kind': 'mms'}), shows: ['"Try again"'], most: 0);
      await page.happens('it is being brought down', () => texts.becomes(id, {'state': 'downloading'}), shows: ['key: picture-downloading'], hides: ['"Try again"'], still: false, film: false, most: 1);
      await page.happens('it is here, its bytes are not', () => texts.becomes(id, {'state': 'received', 'parts': [{'id': 77, 'type': 'image/png', 'name': 'a.png'}]}), hides: ['key: picture-downloading'], still: false, film: false, most: 1);
      final asked = texts.partsAsked.length;
      texts.parts[77] = pictureBytes(_red)!;
      await page.happens('read again with nothing new in it', () => Sms.instance.changes.add(_Phone.thread), shows: [_picture(_red)], still: false, film: false, most: 1);
      page.holds('a picture that was not there is not asked for again as the page is built', texts.partsAsked.length > asked);
      page.ends();
    });

    testWidgets('in a group text, and on a phone that can\'t send it pictures', (tester) async {
      final texts = phone(120, from: (n) => (n ~/ 6).isEven ? _ann.address : _ben.address);
      // The last of theirs: the first new one as the chat is opened.
      texts.rows[3]['read'] = false;
      final beside = _Beside()..on.add('15551230001');
      Inbox.instance = Inbox.of([beside]);
      addTearDown(() => Inbox.instance = null);
      final page = await open(tester, 'group', const ThreadScreen(thread: _Phone.thread, people: [_ann, _ben]));
      page.holds('no line over the first new one', page.says('key: new-messages'));
      const on = 'label: "Online on Beside"';
      page.holds('Ann is not shown to be on', page.says(on));
      var clock = _at(119);
      DateTime later(int minutes) => clock = clock.add(Duration(minutes: minutes));
      await page.happens('Ann writes', () => texts.adds('Shall we?', later(8), from: _ann.address), shows: ['"Shall we?"', '"Ann Lee"'], most: 0);
      await page.happens('and again', () => texts.adds('Tonight', later(1), from: _ann.address), shows: ['"Tonight"'], most: 1);
      await page.happens('Ben writes right after', () => texts.adds('I can', later(1), from: _ben.address), shows: ['"Ben Ito"'], most: 0);
      await page.happens('someone new writes', () => texts.adds('Who is this?', later(1), from: '+15559990000'), shows: ['"+15559990000"'], most: 0);
      await page.happens('Ben reacts to Ann', () => texts.adds('Loved “Tonight”', later(1), from: _ben.address), shows: ['"❤️"'], most: 1);
      await page.happens('Ann is no longer on', () {
        beside.on.clear();
        beside.presenceChanges.changed();
      }, hides: [on], most: 0);
      await page.happens('and is again', () {
        beside.on.add('15551230001');
        beside.presenceChanges.changed();
      }, shows: [on], most: 0);
      await page.happens('the network she is on is signed out of', () {
        beside.signOut();
        Sms.instance.changes.add(_Phone.thread);
      }, hides: [on]);
      page.holds('its pictures can\'t be sent already', find.textContaining('Mobile data is off').evaluate().isEmpty);
      texts.mms = const {'dataOn': false};
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await page.happens('back at the app, its mobile data off', () => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed), most: 0);
      page.holds('it does not say why pictures can\'t be sent', find.textContaining('Mobile data is off').evaluate().isNotEmpty);
      page.ends();
    });

    testWidgets('as a plugin shows words otherwise, and is switched where nobody is told', (tester) async {
      final loud = _Loud(), was = (registry: PluginRegistry.instance, shown: ShownStore.instance);
      PluginRegistry.instance = PluginRegistry([loud]);
      ShownStore.instance = ShownStore();
      addTearDown(() {
        PluginRegistry.instance = was.registry;
        ShownStore.instance = was.shown;
      });
      final texts = phone(30);
      final page = await open(tester, 'plugin', const ThreadScreen(thread: _Phone.thread, people: [_number]));
      void again() => Sms.instance.changes.add(_Phone.thread);
      await page.happens('a message comes', () => texts.adds('Hello there', _at(33)), shows: ['HELLO THERE'], hides: ['Hello there']);
      await page.happens('and another', () => texts.adds('Hello again', _at(36)), shows: ['HELLO AGAIN'], hides: ['Hello again'], most: 1);
      await page.happens('the plugin is switched off', () {
        loud.on = false;
        again();
      }, shows: ['Hello there'], hides: ['HELLO THERE']);
      await page.happens('and on again', () {
        loud.on = true;
        again();
      }, shows: ['HELLO THERE']);
      page.ends();
    });

    testWidgets('as a message is lit for the snooze that brought it back', (tester) async {
      phone(120);
      final app = AppState();
      await pumpScreen(tester, await loadSheet(tester), RepaintBoundary(key: _Page.seen, child: const ThreadScreen(thread: _Phone.thread, people: [_number], showMessage: 'sms:1110')), app, size: const Size(1000, 900), platform: 'desktop');
      final page = _Page(tester, app, 'snooze');
      final lit = find.descendant(
        of: find.byKey(const ValueKey('row-sms:1110')),
        // One that is lit where it is found; the words of every message have one, for when they change.
        matching: find.byWidgetPredicate((w) => w is LightPass && w.onInsert),
      );
      page.holds('it is not lit', lit.evaluate().isNotEmpty);
      await page.happens('it is no longer lit', () => tester.pump(const Duration(seconds: 2)));
      page.holds('it is still lit', find.byKey(const ValueKey('row-sms:1110')).evaluate().isNotEmpty && lit.evaluate().isEmpty);
      page.ends();
    });

    testWidgets('as what was written is tipped', (tester) async {
      // The flame beside a tip flickers when it likes.
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final was = (tips: TipBook.instance, dust: StardustV2.instance);
      final relay = StardustRelay();
      TipBook.instance = TipBook();
      StardustV2.instance = TipsPaid(relay, me: _myId);
      addTearDown(() {
        TipBook.instance = was.tips;
        StardustV2.instance = was.dust;
      });
      final (:own, :thread) = await computer(40);
      final page = await open(tester, 'tips', ThreadScreen(thread: thread, people: const [_maya]));
      final chats = own.chats, one = 'a1' * 16, other = 'b2' * 16;
      var clock = _at(39);
      int later(int minutes) => (clock = clock.add(Duration(minutes: minutes))).millisecondsSinceEpoch;
      void paid(String id, String from, String to, int n) => relay.paid(id, from: from, to: to, n: n, of: tipHashInChat(_myId, _friendId, id));
      await chats.textOut('@maya', 'On my way', at: later(8), state: ChatState.sent);
      await chats.textIn('@maya', 'See you there', later(8));
      // One's own is known to be paid before its line is written.
      paid(one, _myId, _friendId, 25);
      TipBook.instance.tally([TipSaid(id: one, by: _myId, n: 25)], author: _friendId, hashOf: (tip) => tipHashInChat(_myId, _friendId, tip));
      await page.happens('we tip hers', () => chats.textOut('@maya', 'Tipped ✦25 to “See you there” · tip $one', at: later(1), state: ChatState.sent), shows: ['"25"'], hides: ['Tipped'], most: 0);
      await page.happens('she tips ours', () => chats.textIn('@maya', 'Tipped ✦5 to “On my way” · tip $other', later(1)), hides: ['Tipped', '"5"'], most: 0);
      await page.happens('and the relay says it was paid', () {
        paid(other, _friendId, _myId, 5);
        return tester.pump(const Duration(minutes: 1));
      }, shows: ['"5"', '"25"']);
      page.ends();
    });
  });
}
