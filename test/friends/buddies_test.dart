import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';
import 'package:ghost_messaging/analytics/analytics.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/games/game_activity.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show NetSigner;
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/friends/presence.dart';
import 'package:ghost_messaging/standalone/friend_directory.dart';
import 'package:ghost_messaging/ui/people/add_friend_drawer.dart';
import 'package:ghost_messaging/ui/people/username_friends.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/l10n/words.dart';
import 'package:ghost_messaging/stardust/pay_to_dm.dart';
import 'package:ghost_messaging/stardust/stardust_bridge_api.dart';
import 'package:ghost_messaging/ui/wallet/tips_ui.dart' show PayToDmPane;
import '../support/list_harness.dart' show loadSheet, pumpScreen;
import '../support/still_clock.dart';

/// Friends by username (lib/friends/buddies.dart). Matt, 2026-11-14: "create a profile and username under "me" to
/// register a username and add friends on the platform".
///
/// Two installs, each with its own key pair, a directory that maps usernames to them, and routes that pass what one
/// sends to the other: sealed only once the sender holds a key for them (it has them in its list), in the clear only
/// as a greeting, as the switchboard does.
class _World {
  final Map<String, _Port> byName = {};
  final Map<String, _Port> byId = {};
}

class _Port implements BuddiesPort {
  _Port(this.world, this.name, {this.display = '', this.line = ''}) : keys = NetKeys.generate() {
    world.byName[name] = this;
    world.byId[keys.id] = this;
  }

  final _World world;
  final String name;
  final NetKeys keys;
  String display, line;
  String list = '[]';
  final _in = StreamController<({String from, Envelope envelope})>.broadcast();
  final _hellos = StreamController<({String from, Envelope envelope})>.broadcast();

  /// Whether a key is held for [id]: only for those the routes reach (FriendDirectory.peers, android Buddies.peers),
  /// friends and those asked or asking. Nobody once let go of, and nobody blocked.
  bool _holds(String id) => (jsonDecode(list) as List).any((b) => (b as Map)['i'] == id && const {'yes', 'asked', 'invited'}.contains(b['s']));

  @override
  Future<({String id, String key})> me() async => (id: keys.id, key: base64Encode(keys.public));
  @override
  String? get username => name;
  @override
  String get displayName => display;
  @override
  String get bio => line;
  /// The relay can't be asked: the directory answers nothing (Me.whois throws).
  bool directoryDown = false;

  /// Told of each lookup asked of the directory.
  void Function()? onWhois;

  /// What each lookup waits for before the directory answers it, where a test holds lookups on their way.
  Future<void> Function()? beforeWhois;

  @override
  Future<({String id, String key})?> whois(String username) async {
    onWhois?.call();
    await beforeWhois?.call();
    if (directoryDown) throw MeError('The relay server can\'t be reached right now.');
    final p = world.byName[username];
    return p == null ? null : (id: p.keys.id, key: base64Encode(p.keys.public));
  }

  /// What each keeping of the list waits for, where a test holds one, and how many there were.
  Future<void> Function()? beforeKeep;
  int keeps = 0;

  @override
  Future<void> keep(String json) async {
    keeps++;
    await beforeKeep?.call();
    list = json;
  }
  @override
  Future<String> kept() async => list;

  /// Lost on the way, as the hub loses what it was holding when the relay restarts: the next ones sent go nowhere.
  int drop = 0;

  /// How many requests, and answers to them, were sent in the clear.
  int hellos = 0;

  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    if (envelope.kind == 'hello') hellos++;
    if (drop > 0) {
      drop--;
      return true;
    }
    final to = world.byId[id];
    if (to == null) return false;
    // Sealed needs a key on both sides: each must have the other in its list.
    if (sealed && (!_holds(id) || !to._holds(keys.id))) return false;
    scheduleMicrotask(() => (sealed ? to._in : to._hellos).add((from: keys.id, envelope: envelope)));
    return true;
  }

  @override
  Stream<({String from, Envelope envelope})> get received => _in.stream;
  @override
  Stream<({String from, Envelope envelope})> get greetings => _hellos.stream;
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));

/// How often what was not answered is said again.
const _again = Duration(minutes: 5);

void main() {
  // A paired computer asks for
  // the friends every twenty seconds, and was sent them all each time (lib/desktop/desk_stamp.dart).
  test('a computer that asks for the friends again is answered in a word while nothing has changed', () async {
    final world = _World();
    final maya = _Port(world, 'maya', display: 'Maya Chen');
    final sam = _Port(world, 'sam', display: 'Sam');
    final a = Buddies(maya), b = Buddies(sam);
    await a.start();
    await b.start();
    final first = await a.forComputer({'op': 'list'}) as Map;
    expect(first['list'], isEmpty);
    final stamp = first['stamp'] as String;
    expect(await a.forComputer({'op': 'list', 'have': stamp}), {'same': 1, 'stamp': stamp});
    await a.add('@Sam');
    await _settle();
    final after = await a.forComputer({'op': 'list', 'have': stamp}) as Map;
    expect(after['list'], hasLength(1));
    expect(after['stamp'], isNot(stamp));
    // A computer from before says no mark, and anything else it asks is answered with the list, as ever.
    expect((await a.forComputer({'op': 'list'}) as Map)['list'], hasLength(1));
    expect((await a.forComputer({'op': 'share', 'have': after['stamp']}) as Map)['list'], hasLength(1));
  });

  test('ask by username, the other says yes, and both are friends with each other\'s name', () async {
    final events = <String>[];
    Analytics.heard = events.add;
    addTearDown(() => Analytics.heard = null);
    final world = _World();
    final maya = _Port(world, 'maya', display: 'Maya Chen', line: 'climbing most days');
    final sam = _Port(world, 'sam', display: 'Sam');
    final a = Buddies(maya), b = Buddies(sam);
    await a.start();
    await b.start();

    final asked = await a.add('@Sam');
    expect(asked.state, 'asked');
    await _settle();
    // Sam sees who asked, with what Maya says about herself.
    expect(b.requests.single.username, 'maya');
    expect(b.requests.single.name, 'Maya Chen');
    expect(b.requests.single.bio, 'climbing most days');

    await b.accept(b.requests.single);
    await _settle();
    expect(events.where((e) => e == UsageEvent.friendRequested), hasLength(1));
    expect(events.where((e) => e == UsageEvent.friendAccepted), hasLength(1));
    expect(events.where((e) => e == UsageEvent.friendEstablished), hasLength(2));
    expect(a.friends.single.username, 'sam');
    expect(a.friends.single.name, 'Sam');
    expect(b.friends.single.username, 'maya');
    // Kept for the phone to make the sealing keys from.
    expect(jsonDecode(maya.list), [containsPair('s', 'yes')]);

    // A new name reaches friends.
    maya.display = 'Maya C.';
    await a.shareProfile();
    await _settle();
    expect(b.friends.single.name, 'Maya C.');

    // Removed: gone on both.
    await b.remove(b.friends.single);
    await _settle();
    expect(a.all, isEmpty);
    expect(b.all, isEmpty);
  });

  // The number they wear (Buddies.waiting): requests asked of this person, as they come and go.
  test('the requests waiting are those asked of this person, counted as they come, and gone when answered or withdrawn', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final a = Buddies(maya), b = Buddies(sam);
    await a.start();
    await b.start();
    var told = 0;
    b.addListener(() => told++);
    expect(b.waiting, 0);

    await a.add('@sam');
    await _settle();
    expect(b.waiting, 1, reason: 'Maya\'s request, waiting for Sam');
    expect(a.waiting, 0, reason: 'a request sent is not one waiting for an answer here');
    expect(told, greaterThan(0), reason: 'Sam\'s list told it came');

    // Declined: no longer waiting.
    await b.decline(b.requests.single);
    await _settle();
    expect(b.waiting, 0);

    // Asked again, then withdrawn by Maya: gone from Sam's too.
    await a.add('@sam');
    await _settle();
    expect(b.waiting, 1);
    await a.remove(a.asked.single);
    await _settle();
    expect(b.waiting, 0, reason: 'withdrawn');

    // Asked again and accepted: a friend, nothing waiting.
    await a.add('@sam');
    await _settle();
    expect(b.waiting, 1);
    await b.accept(b.requests.single);
    await _settle();
    expect(b.waiting, 0);
    expect(b.friends.single.username, 'maya');

    // On start: what was kept waiting is counted at once.
    final c = Buddies(_Port(world, 'theo')..list = jsonEncode([
      Buddy(username: 'maya', id: maya.keys.id, key: base64Encode(maya.keys.public), state: 'invited', at: 1).toJson(),
      Buddy(username: 'sam', id: sam.keys.id, key: base64Encode(sam.keys.public), state: 'asked', at: 2).toJson(),
    ]));
    await c.start();
    expect(c.waiting, 1);
    for (final x in [a, b, c]) {
      x.dispose();
    }
  });

  // GMFB-40: "Reporting a person also offers to block them".
  test('a blocked person is no longer a friend, their requests are dropped, and asking them again takes the block away', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam'), theo = _Port(world, 'theo');
    final clock = StillClock();
    final a = Buddies(maya, seat: clock.core()), b = Buddies(sam, seat: clock.core()), c = Buddies(theo, seat: clock.core());
    await a.start();
    await b.start();
    await c.start();
    await a.add('sam');
    await _settle();
    await b.accept(b.requests.single);
    await _settle();
    expect(a.friends.single.username, 'sam');

    // Maya blocks Sam, her friend: Sam is told, as a removal tells him; she keeps him as blocked, with no friends.
    await a.block(sam.keys.id, username: 'sam');
    await _settle();
    expect(a.friends, isEmpty);
    expect(a.blocked.single.username, 'sam');
    expect(a.isBlocked(sam.keys.id), isTrue);
    expect(b.all, isEmpty, reason: 'Sam was told they are no longer friends');
    // Kept with the list, as 'blocked', which the phone gives no sealing key.
    expect(jsonDecode(maya.list), [allOf(containsPair('s', 'blocked'), containsPair('i', sam.keys.id))]);

    // Sam asks again: nothing reaches Maya.
    await b.add('maya');
    await _settle();
    expect(a.requests, isEmpty);
    expect(a.blocked.single.state, 'blocked');

    // Someone met in a space, never a friend, blocked by id alone; their request goes nowhere either.
    await a.block(theo.keys.id, username: 'theo');
    await c.add('maya');
    await _settle();
    expect(a.requests, isEmpty);
    expect(a.blocked.map((x) => x.username).toSet(), {'sam', 'theo'});

    // Unblocked: forgotten, and Theo's next request is a request.
    await a.unblock(a.blocked.firstWhere((x) => x.username == 'theo'));
    expect(a.isBlocked(theo.keys.id), isFalse);
    await clock.pass(_again);
    expect(a.requests.single.username, 'theo');

    // Maya asks Sam to be friends again: the block is gone, and he is asked.
    final asked = await a.add('sam');
    expect(asked.state, 'asked');
    expect(a.isBlocked(sam.keys.id), isFalse);
  });

  // Matt, 2026-11-20: "what about game presence sensing like discord has?" (lib/games/game_activity.dart).
  test('however often a friend says something while the list is being kept, it is kept once more with all of it', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final a = Buddies(maya), b = Buddies(sam);
    await a.start();
    await b.start();
    await a.add('@sam');
    await _settle();
    await b.accept(b.requests.single);
    await _settle();
    final hold = Completer<void>();
    sam
      ..keeps = 0
      ..beforeKeep = () => hold.future;
    for (var i = 1; i <= 5; i++) {
      await maya.send(sam.keys.id, Envelope(kind: 'buddy', body: {'s': 'me', 'n': 'Maya $i', 'b': ''}));
      await _settle();
    }
    expect([b.friends.single.name, sam.keeps], ['Maya 5', 1]);
    hold.complete();
    await _settle();
    expect(sam.keeps, 2);
    expect(((jsonDecode(sam.list) as List).single as Map)['n'], 'Maya 5');
  });

  test('nothing is said to somebody before their key is kept, which it is sealed with', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final a = Buddies(maya), b = Buddies(sam);
    await a.start();
    await b.start();
    final hold = Completer<void>();
    sam.beforeKeep = () => hold.future;
    await a.add('@sam');
    await _settle();
    unawaited(b.accept(b.requests.single));
    await _settle();
    expect([sam.list, b.friends.length, a.friends.length], ['[]', 1, 0]);
    hold.complete();
    await _settle();
    expect(a.friends.single.username, 'sam');
  });

  test('a friend is told what you are playing, and that you stopped; someone who is not a friend is told nothing', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam'), theo = _Port(world, 'theo');
    final a = Buddies(maya), b = Buddies(sam), c = Buddies(theo);
    await a.start();
    await b.start();
    await c.start();
    await a.add('@sam');
    await _settle();
    await b.accept(b.requests.single);
    await _settle();
    // Theo asked Maya and she has not answered: not a friend.
    await c.add('@maya');
    await _settle();
    final heard = GameActivities.instance = GameActivities();
    addTearDown(() => GameActivities.instance = GameActivities());
    final since = DateTime.now().subtract(const Duration(minutes: 25));
    await a.sayActivity(GameActivity('Hades', since));
    await _settle();
    expect(heard.of(maya.keys.id)?.name, 'Hades', reason: 'Sam, her friend, was told');
    expect(heard.of(maya.keys.id)!.words(), 'Playing Hades · 25 min');
    expect(b.friends.single.status, '', reason: 'nothing of it is kept with the list');
    await a.sayActivity(null);
    await _settle();
    expect(heard.of(maya.keys.id), isNull, reason: 'and told she stopped');
    // What someone who is not a friend says is not taken.
    await sam.send(theo.keys.id, Envelope(kind: 'buddy', body: {'s': 'ga', 'ga': {'n': 'Doom', 's': 1}}), sealed: false);
    await _settle();
    expect(heard.of(sam.keys.id), isNull);
  });

  test('a request lost on its way, and then the yes, are asked again until both are friends', () async {
    // The hub drops what it holds when the relay restarts; nothing asked again.
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final clock = StillClock();
    final a = Buddies(maya, seat: clock.core()), b = Buddies(sam, seat: clock.core());
    await a.start();
    await b.start();
    maya.drop = 1;
    await a.add('sam');
    await _settle();
    expect(b.requests, isEmpty);
    // Asked again: Sam has it now, once.
    await clock.pass(_again);
    expect(b.requests.single.username, 'maya');
    await clock.pass(_again);
    expect(b.requests, hasLength(1));
    // Sam's yes is lost too: Maya is still waiting, and asks again; Sam, a friend already, says yes again.
    sam.drop = 1;
    await b.accept(b.requests.single);
    await _settle();
    expect(a.friends, isEmpty);
    await clock.pass(_again);
    expect(a.friends.single.username, 'sam');
    expect(b.friends.single.username, 'maya');
    // Answered: nothing left to ask.
    maya.hellos = 0;
    await clock.pass(_again);
    expect(maya.hellos, 0);
    a.dispose();
    b.dispose();
  });

  // Found on Uplink's own relays (test/live/friends_dm_live_test.dart, 2026-12-11): the no was sent after the asker was
  // let go of, with the key that went with them, so it went nowhere, and the asker asked again for two weeks.
  test('a request declined: the asker is told, and asks no more', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final clock = StillClock();
    final a = Buddies(maya, seat: clock.core()), b = Buddies(sam, seat: clock.core());
    await a.start();
    await b.start();
    await a.add('sam');
    await _settle();
    await b.decline(b.requests.single);
    await _settle();
    expect(b.all, isEmpty);
    expect(a.all, isEmpty, reason: 'Maya heard the no');
    await clock.pass(_again);
    expect(b.requests, isEmpty, reason: 'the request never comes back by itself');
    a.dispose();
    b.dispose();
  });

  // Found on Uplink's own relays (2026-12-11): two who add each other at once. Maya's request came to Sam's app while it
  // looked her up; Sam asked her meanwhile, and his request was lost on its way. Looked up, hers was left to stand as
  // "asked from here", and both stayed asked for good.
  test('two who ask each other at once, one request crossing the other as it is looked up, are friends', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final a = Buddies(maya), b = Buddies(sam);
    await a.start();
    await b.start();
    // Sam's lookups wait, each until it is let go.
    final held = <Completer<void>>[];
    sam.beforeWhois = () {
      final c = Completer<void>();
      held.add(c);
      return c.future;
    };
    await a.add('sam');
    await _settle();
    expect(held, hasLength(1), reason: 'Sam\'s app looks up who asked');
    sam.drop = 1;
    final asking = b.add('maya');
    await _settle();
    expect(held, hasLength(2));
    held[1].complete();
    await asking;
    expect(b.asked.single.username, 'maya', reason: 'Sam asked, before the request that came to him was looked up');
    held[0].complete();
    await _settle();
    expect(a.friends.map((f) => f.username), ['sam']);
    expect(b.friends.map((f) => f.username), ['maya']);
    a.dispose();
    b.dispose();
  });

  test('two who ask each other are friends at once; nobody, yourself, or no username of your own is refused', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final a = Buddies(maya), b = Buddies(sam);
    await a.start();
    await b.start();
    await a.add('sam');
    await _settle();
    await b.add('maya');
    await _settle();
    expect(a.friends.map((f) => f.username), ['sam']);
    expect(b.friends.map((f) => f.username), ['maya']);
    await expectLater(a.add('nobody'), throwsA(isA<MeError>()));
    await expectLater(a.add('maya'), throwsA(isA<MeError>()));
  });

  // From the independent review of the who-sent fix (2026-11-23), its probe 4: a request names its own username, and
  // anyone can send one. Accepted, one that named itself "maya" stood for @maya (the newest install under a username
  // does), and took what was written to her.
  test('a request is not kept where the directory gives its username to someone else; one whose username it doesn\'t know waits, saying so', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam'), eve = _Port(world, 'eve');
    final b = Buddies(sam);
    await b.start();
    await Buddies(maya).start();
    // Eve asks Sam calling herself "maya", with her own key; then as a username nobody has here (a friend's username
    // can be another relay's: the review's follow-up S3); then as herself.
    void ask(_Port from, String calling) => sam._hellos.add((from: from.keys.id, envelope: Envelope(kind: 'hello', body: {'buddy': 'ask', 'u': calling, 'n': 'Maya', 'k': base64Encode(from.keys.public)})));
    ask(eve, 'maya');
    await _settle();
    expect(b.requests, isEmpty, reason: 'not who it says');
    ask(eve, 'nobody.here');
    await _settle();
    expect(b.requests.map((r) => (r.username, r.check)).toList(), [('nobody.here', 'nobody')]);
    expect(requestLine(b.requests.single), contains('this relay doesn\'t know'));
    ask(eve, 'eve');
    await _settle();
    expect(b.requests.map((r) => (r.username, r.check)).toList(), [('eve', 'ok')]);
    // Maya herself, after: checked.
    ask(maya, 'maya');
    await _settle();
    expect(b.requests.map((r) => (r.username, r.check)).toSet(), {('eve', 'ok'), ('maya', 'ok')});
  });

  test('where the relay can\'t be asked, a request waits unchecked and can\'t be accepted; asked again, what the directory says is kept with each', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam'), eve = _Port(world, 'eve');
    final clock = StillClock();
    final a = Buddies(maya, seat: clock.core()), b = Buddies(sam, seat: clock.core());
    await a.start();
    await b.start();
    sam.directoryDown = true;
    await a.add('sam');
    sam._hellos.add((from: eve.keys.id, envelope: Envelope(kind: 'hello', body: {'buddy': 'ask', 'u': 'maya.c', 'k': base64Encode(eve.keys.public)})));
    await _settle();
    expect(b.requests.map((r) => (r.username, r.check)).toList(), [('maya', ''), ('maya.c', '')]);
    await expectLater(b.accept(b.requests.first), throwsA(isA<MeError>().having((e) => e.message, 'says why', contains('can\'t be checked'))));
    expect(b.friends, isEmpty);
    // The relay answers again: Maya's is checked, and Eve's, under a username it doesn't know, waits, saying so.
    sam.directoryDown = false;
    await clock.pass(_again);
    expect(b.requests.map((r) => (r.username, r.check)).toList(), [('maya', 'ok'), ('maya.c', 'nobody')]);
    await b.accept(b.requests.first);
    await _settle();
    expect(a.friends.single.username, 'sam');
    expect(b.friends.single.username, 'maya');
  });

  test('a request not checked yet, accepted once the relay answers, is refused where its username is someone else\'s, and stays, shown so: never forgotten on one answer', () async {
    final world = _World();
    final sam = _Port(world, 'sam'), eve = _Port(world, 'eve');
    _Port(world, 'maya');
    final clock = StillClock();
    final b = Buddies(sam, seat: clock.core());
    await b.start();
    sam.directoryDown = true;
    sam._hellos.add((from: eve.keys.id, envelope: Envelope(kind: 'hello', body: {'buddy': 'ask', 'u': 'maya', 'k': base64Encode(eve.keys.public)})));
    await _settle();
    expect(b.requests.single.checked, isFalse);
    sam.directoryDown = false;
    await expectLater(b.accept(b.requests.single), throwsA(isA<MeError>().having((e) => e.message, 'says why', contains('someone else'))));
    expect(b.requests.map((r) => (r.username, r.check)).toList(), [('maya', 'other')]);
    expect(requestLine(b.requests.single), contains('gives to someone else'));
    // Asked about again, and the same: it stays.
    await clock.pass(const Duration(hours: 2));
    expect(b.requests, hasLength(1));
    expect(b.friends, isEmpty);
  });

  // The review's follow-up S2 (2026-11-23): the relay answers an account 120 lookups an hour, all its devices together,
  // and strangers' requests, each looked up as it came, could use them up: then nothing could be accepted or added for an
  // hour. They are held to the account's budget of lookups made of the app's own accord, which the name watch shares
  // (test/net/name_watch_test.dart has the two together, and the account's devices).
  test('requests are looked up of this phone\'s own accord within the account\'s budget, each once; past that, only when Accept is pressed', () async {
    final world = _World();
    final sam = _Port(world, 'sam');
    var asked = 0;
    sam.onWhois = () => asked++;
    final clock = StillClock();
    final b = Buddies(sam, seat: clock.core());
    await b.start();
    // The app looks up thirty names an hour by itself, and a third of those is left to the watch on names.
    const cap = 20;
    final strangers = [for (var i = 0; i < cap + 10; i++) NetKeys.generate()];
    void ask(NetKeys from, int i) => sam._hellos.add((from: from.id, envelope: Envelope(kind: 'hello', body: {'buddy': 'ask', 'u': 'stranger.$i', 'k': base64Encode(from.public)})));
    for (final (i, s) in strangers.indexed) {
      ask(s, i);
    }
    await _settle();
    expect(b.requests, hasLength(strangers.length), reason: 'every one is kept');
    expect(asked, cap);
    // The same requests again (their apps ask again every few minutes): none is looked up again, nor asked about again.
    for (final (i, s) in strangers.indexed) {
      ask(s, i);
    }
    await _settle();
    await clock.pass(_again);
    expect(asked, cap);
    // Accept, pressed on one never looked up: it is looked up then.
    final last = b.requests.firstWhere((r) => r.username == 'stranger.${strangers.length - 1}');
    await expectLater(b.accept(last), throwsA(isA<MeError>().having((e) => e.message, 'says why', contains('doesn\'t know'))));
    expect(asked, cap + 1);
  });

  test('the friend by username a conversation and a face stand for is one who said yes, never a request or someone blocked under the same username', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam'), eve = _Port(world, 'eve');
    final b = Buddies(sam);
    // Listed first: Eve, asking as "maya" (kept by a build from before requests were checked), and someone blocked under it.
    sam.list = jsonEncode([
      Buddy(username: 'maya', id: eve.keys.id, key: base64Encode(eve.keys.public), name: 'Not Maya', state: 'invited', at: 9).toJson(),
      Buddy(username: 'maya', id: 'f' * 32, key: 'x', name: 'Blocked', state: 'blocked', at: 8).toJson(),
      Buddy(username: 'maya', id: maya.keys.id, key: base64Encode(maya.keys.public), name: 'Maya', at: 1).toJson(),
    ]);
    await b.start();
    final was = Buddies.instance;
    Buddies.instance = b;
    addTearDown(() => Buddies.instance = was);
    expect(b.standingFor('@maya')?.id, maya.keys.id);
    expect(Presence.ghostIdOf('@maya'), maya.keys.id);
    expect(Presence.ghostIdOf('@nobody'), isNull);
    // And the conversation's name, as the overlay gives it (FriendDirectory.person).
    expect(FriendDirectory(() => b.all).person('@maya')['name'], 'Maya');
  });

  // An iPhone or iPad of its own has no contacts' photos: a friend's own picture is their face in a conversation, named
  // by their id and drawn from the friend kept there (lib/ui/common/common.dart). A phone's overlay leaves photos to the phone.
  test('a friend\'s own picture is their face in a conversation on an iPhone, and not on a phone\'s overlay', () {
    final maya = Buddy(username: 'maya', id: 'a' * 32, key: 'x', name: 'Maya', picture: '/9j/AAAA');
    final sam = Buddy(username: 'sam', id: 'b' * 32, key: 'x', name: 'Sam');
    final iphone = FriendDirectory(() => [maya, sam], photos: true);
    expect(iphone.person('@maya')['photo'], '${FriendDirectory.photoPrefix}${'a' * 32}');
    expect(iphone.person('@sam').containsKey('photo'), isFalse, reason: 'no picture of their own');
    expect(FriendDirectory(() => [maya]).person('@maya').containsKey('photo'), isFalse);
  });

  test('a request in someone else\'s name is not taken: its key must be the sender\'s', () async {
    final world = _World();
    final maya = _Port(world, 'maya'), sam = _Port(world, 'sam');
    final b = Buddies(sam);
    await b.start();
    final other = NetKeys.generate();
    sam._hellos.add((from: maya.keys.id, envelope: Envelope(kind: 'hello', body: {'buddy': 'ask', 'u': 'maya', 'k': base64Encode(other.public)})));
    await _settle();
    expect(b.requests, isEmpty);
    expect(Me.goodUsername('ab'), isFalse);
    expect(Me.goodUsername('Maya_C'), isTrue);
  });

  group('on Contacts (UsernameFriends)', () {
    Future<Me> me(String? username) async {
      final store = MemoryMeStore();
      if (username != null) store.set('me_username', username);
      final m = Me.forTest();
      await m.start(store, ValueNotifier(0), () => null);
      return m;
    }

    Future<void> show(WidgetTester tester, Buddies b, Me m) async {
      final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      await tester.pumpWidget(WidgetsApp(
        color: const Color(0xFF4F5BD5),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder w) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => w(c)),
        builder: (context, child) => GlacierTheme(sheet: sheet, attrs: const {'platform': 'mobile'}, child: GlacierToastProvider(child: child!)),
        home: ListView(children: [UsernameFriends(buddies: b, me: m)]),
      ));
      await tester.pump();
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(_settle);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('a request shows with Accept and Decline, and Accept makes friends of both', (tester) async {
      final world = _World();
      final a = Buddies(_Port(world, 'maya', display: 'Maya Chen')), b = Buddies(_Port(world, 'sam'));
      await tester.runAsync(() async {
        await a.start();
        await b.start();
        await a.add('sam');
        await _settle();
      });
      await show(tester, b, await tester.runAsync(() => me('sam')) as Me);
      expect(find.text('Friend request'), findsOneWidget);
      expect(find.text('Maya Chen'), findsOneWidget);
      expect(find.byKey(const ValueKey('decline-maya')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('accept-maya')));
      await settle(tester);
      expect(find.text('Friend request'), findsNothing);
      // A friend now: listed On Uplink in Contacts with the friends by number, not here (2026-11-19).
      expect(find.text('Friends by username'), findsNothing);
      expect(find.text('Maya Chen'), findsNothing);
      expect(b.friends.single.username, 'maya');
      await settle(tester);
      expect(a.friends.single.username, 'sam', reason: 'Maya hears the yes');
    });

    testWidgets('a request the relay couldn\'t check says so, and Accept says why it can\'t be yet', (tester) async {
      final world = _World();
      final sam = _Port(world, 'sam');
      final a = Buddies(_Port(world, 'maya', display: 'Maya Chen')), b = Buddies(sam);
      sam.directoryDown = true;
      await tester.runAsync(() async {
        await a.start();
        await b.start();
        await a.add('sam');
        await _settle();
      });
      await show(tester, b, await tester.runAsync(() => me('sam')) as Me);
      expect(find.text('@maya, not checked with the relay yet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('accept-maya')));
      await settle(tester);
      expect(find.textContaining('can\'t be checked with the relay server right now'), findsOneWidget);
      expect(b.friends, isEmpty);
      await tester.pump(const Duration(seconds: 7));
    });

    Future<void> drawer(WidgetTester tester, Buddies b, Me m) async {
      final sheet = (await tester.runAsync(() => loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css'])))!;
      await tester.pumpWidget(WidgetsApp(
        color: const Color(0xFF4F5BD5),
        pageRouteBuilder: <T>(RouteSettings s, WidgetBuilder w) => PageRouteBuilder<T>(settings: s, pageBuilder: (c, _, _) => w(c)),
        builder: (context, child) => GlacierTheme(sheet: sheet, attrs: const {'platform': 'mobile'}, child: GlacierToastProvider(child: child!)),
        home: AddFriendDrawer(buddies: b, me: m),
      ));
      await tester.pump();
    }

    /// Types [words] into the drawer and lets the look-up (a short wait, then the server) answer.
    Future<void> type(WidgetTester tester, String words) async {
      await tester.enterText(find.byType(EditableText), words);
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
    }

    testWidgets('the drawer looks a username up as it is typed, and Add asks them', (tester) async {
      final world = _World();
      final a = Buddies(_Port(world, 'maya')), b = Buddies(_Port(world, 'sam'));
      await tester.runAsync(() async {
        await a.start();
        await b.start();
      });
      await drawer(tester, a, await tester.runAsync(() => me('maya')) as Me);
      expect(find.text('Add a friend'), findsOneWidget);
      await type(tester, '@nobody');
      expect(find.text('Nobody has this username'), findsOneWidget);
      expect(find.byKey(const ValueKey('add-found')), findsNothing);
      await type(tester, '@maya');
      expect(find.text('That\'s you'), findsOneWidget);
      await type(tester, '@sam');
      expect(find.text('On Uplink'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('add-found')));
      await settle(tester);
      expect(find.text('Friend request sent'), findsOneWidget);
      await settle(tester);
      expect(b.requests.single.username, 'maya', reason: 'Sam sees the request');
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('without a username of your own the drawer has one chosen first', (tester) async {
      final b = Buddies(_Port(_World(), 'maya'));
      await tester.runAsync(b.start);
      await drawer(tester, b, await tester.runAsync(() => me(null)) as Me);
      expect(find.text('Choose your username'), findsOneWidget);
      expect(find.byKey(const ValueKey('username-field')), findsOneWidget);
      expect(find.text('Add a friend'), findsNothing);
      await tester.enterText(find.byType(EditableText), 'x');
      await tester.tap(find.byKey(const ValueKey('claim-username')));
      await tester.pump();
      expect(find.textContaining('3 to 20 letters'), findsOneWidget);
    });

    testWidgets('the list keeps the requests and friends, and no field of its own', (tester) async {
      final b = Buddies(_Port(_World(), 'maya'));
      await tester.runAsync(b.start);
      await show(tester, b, await tester.runAsync(() => me(null)) as Me);
      expect(find.byType(EditableText), findsNothing);
    });
  });

  // Pay to DM me (GMFB-161; lib/stardust/pay_to_dm.dart): a request paid to reach someone carries the payment's id;
  // answering it gives the Stardust back, blocking keeps it; only a payment the relay holds, from them to this account,
  // lifts it into Messages.
  group('paid to reach you', () {
    final pay1 = 'e5' * 16;
    setUpAll(() async {
      final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
      await loader.load();
    });
    tearDown(() {
      Buddies.onPaidAnswer = null;
      Words.instance.setForTest('en', const {});
    });

    test('the request carries the payment, and accepting, declining or blocking says which way it goes', () async {
      final heard = <(String, bool)>[];
      final world = _World();
      Buddies.onPaidAnswer = (id, pay, keep) => heard.add((world.byId[id]!.name, keep));
      final sam = Buddies(_Port(world, 'sam'));
      await sam.start();
      for (final (name, answer) in [('maya', 'accept'), ('lee', 'decline'), ('kim', 'block'), ('ana', 'free')]) {
        final them = Buddies(_Port(world, name));
        await them.start();
        await them.add('sam', pay: name == 'ana' ? '' : pay1);
        await _settle();
        final r = sam.requests.firstWhere((b) => b.username == name);
        expect(r.pay, name == 'ana' ? '' : pay1);
        switch (answer) {
          case 'accept' || 'free':
            await sam.accept(r);
          case 'decline':
            await sam.decline(r);
          case 'block':
            await sam.block(r.id, username: r.username, key: r.key);
        }
        await _settle();
      }
      expect(heard, [('maya', false), ('lee', false), ('kim', true)], reason: 'an unpaid request says nothing');
      // Kept with the friend, read back the same.
      final kept = Buddy.fromJson(jsonDecode(jsonEncode(Buddy(id: 'x', username: 'x', key: 'k', state: 'invited', pay: pay1).toJson())) as Map);
      expect(kept?.pay, pay1);
    });

    test('a payment counts only from the one who asked, to this account, while held', () async {
      final world = _World();
      final sam = Buddies(_Port(world, 'sam'));
      final maya = Buddies(_Port(world, 'maya'));
      await sam.start();
      await maya.start();
      await maya.add('sam', pay: pay1);
      await _settle();
      final r = sam.requests.single;
      final me = (await world.byName['sam']!.me()).id;
      StardustDm dm({String? from, String? to, String state = 'held'}) => StardustDm(id: pay1, from: from ?? r.id, to: to ?? me, n: 25, state: state, until: 0);
      for (final (d, shown) in [(dm(), true), (dm(state: 'back'), false)]) {
        final p = PayToDm(api: () => _payRelay(me, d));
        expect(p.paidFor(r), isNull, reason: 'not asked yet');
        await Future<void>.delayed(Duration.zero);
        await _settle();
        expect(p.paidFor(r) != null, shown);
      }
      for (final d in [dm(from: 'f' * 64), dm(to: 'f' * 64)]) {
        final p = PayToDm(api: () => _payRelay(me, d));
        p.paidFor(r);
        await _settle();
        expect(p.paidFor(r), isNull, reason: 'another\'s payment named in a request');
      }
    });

    for (final way in TextDirection.values) {
      testWidgets('drawn at the top of Messages, Accept at the end of its line (${way.name})', (tester) async {
        final world = _World();
        final sam = Buddies(_Port(world, 'sam')), maya = Buddies(_Port(world, 'maya', display: 'Maya Chen'));
        late StardustDm d;
        await tester.runAsync(() async {
          await sam.start();
          await maya.start();
          await maya.add('sam', pay: pay1);
          await _settle();
          d = StardustDm(id: pay1, from: sam.requests.single.id, to: 'me', n: 25, state: 'held', until: 0);
        });
        final p = PayToDm()..seed(sam.requests.single.id, d);
        final sheet = await loadSheet(tester);
        if (way == TextDirection.rtl) Words.instance.setForTest('ar', _wordsOf('ar'));
        await pumpScreen(tester, sheet, Align(alignment: Alignment.topCenter, child: PaidRequests(buddies: sam, pay: p)), AppState(), direction: way);
        expect(find.byKey(const ValueKey('paid-requests')), findsOneWidget);
        expect(find.byKey(const ValueKey('paid-maya')), findsOneWidget);
        if (way == TextDirection.ltr) expect(find.text('Paid 25 stardust to reach you'), findsOneWidget);
        final block = tester.getCenter(find.byKey(const ValueKey('block-maya'))).dx, accept = tester.getCenter(find.byKey(const ValueKey('accept-paid-maya'))).dx;
        expect(way == TextDirection.ltr ? block < accept : block > accept, isTrue, reason: 'Accept last in the reading order');
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/tips/paid-requests-${way.name}.png'));
      });

      testWidgets('Settings › Privacy › Pay to DM me: the prices, and choosing one (${way.name})', (tester) async {
        final set = <int>[];
        final p = PayToDm(api: () => _payRelay('me', null, price: 0, setTo: set));
        final sheet = await loadSheet(tester);
        if (way == TextDirection.rtl) Words.instance.setForTest('ar', _wordsOf('ar'));
        await pumpScreen(tester, sheet, ListView(children: [PayToDmPane(pay: p)]), AppState(), direction: way);
        await tester.runAsync(_settle);
        await tester.pump();
        expect(find.byKey(const ValueKey('pay-to-dm-price')), findsOneWidget);
        if (way == TextDirection.ltr) {
          await tester.tap(find.text('25'));
          await tester.runAsync(_settle);
          await tester.pump();
          expect(set, [25]);
          expect(p.price, 25);
        }
        await tester.pump(const Duration(seconds: 1));
        if (autoUpdateGoldenFiles) await expectLater(find.byType(WidgetsApp), matchesGoldenFile('../build/tips/pay-to-dm-setting-${way.name}.png'));
      });
    }
  });
}

Map<String, String> _wordsOf(String lang) {
  final en = Words.parseArb(File('assets/l10n/app_en.arb').readAsStringSync());
  final there = Words.parseArb(File('assets/l10n/app_$lang.arb').readAsStringSync());
  return {
    for (final e in there.entries)
      if (e.value.trim().isNotEmpty) ?en[e.key]: e.value,
  };
}

class _PaySigner implements NetSigner {
  _PaySigner(this.id);
  @override
  final String id;
  @override
  Uint8List get publicKey => Uint8List(33)..[0] = 2;
  @override
  Future<Uint8List> sign(List<int> message) async => Uint8List(64);
}

/// The relay's `/stardust/dm` and `/stardust/dm-price`, as far as Pay to DM me goes: [d] for any payment looked at.
StardustBridgeApi _payRelay(String me, StardustDm? d, {int price = 0, List<int>? setTo}) {
  var n = price;
  ({int status, Map<String, String> headers, Uint8List body}) json(Object j) => (status: 200, headers: const <String, String>{}, body: Uint8List.fromList(utf8.encode(jsonEncode(j))));
  return StardustBridgeApi(
    hubUrl: 'wss://satellite.im/hub',
    signer: _PaySigner(me),
    transport: (method, url, headers, body, {required most}) async {
      final last = url.pathSegments.last;
      if (method == 'POST' && last == 'dm-price') {
        n = (jsonDecode(utf8.decode(body)) as Map)['n'] as int;
        setTo?.add(n);
        return json({'ok': true, 'n': n});
      }
      if (url.pathSegments.contains('dm-price')) return json({'ok': true, 'n': n});
      if (last == 'dm' && d != null) return json({'ok': true, 'id': d.id, 'from': d.from, 'to': d.to, 'n': d.n, 'state': d.state, 'until': d.until});
      return json({'ok': false, 'error': 'not_found'});
    },
  );
}
