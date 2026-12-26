import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/desktop/desk_stamp.dart';
import 'package:ghost_messaging/desktop/link/link.dart' show PhoneLink;
import 'package:ghost_messaging/desktop/main.dart' show watchDeskHandover;
import 'package:ghost_messaging/desktop/own_calls.dart';
import 'package:ghost_messaging/desktop/remote.dart';
import 'package:ghost_messaging/desktop/store.dart';
import 'package:ghost_messaging/desktop/wake_watch.dart';
import 'package:ghost_messaging/friends/buddies.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/friends/handover.dart';
import 'package:ghost_messaging/me/me.dart';
import 'package:ghost_messaging/net/added_relays.dart';
import 'package:uplink_routes/carrier.dart';
import 'package:ghost_messaging/net/circle_fallback.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/official_relays.dart';
import 'package:uplink_crypto/packet.dart';
import 'package:ghost_messaging/net/relay_choice.dart';
import 'package:ghost_messaging/net/tunnel/tunnel.dart';
import 'package:ghost_messaging/sms.dart';
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/standalone/store.dart';
import 'package:ghost_messaging/ui/chat/conversations.dart';
import 'package:ghost_messaging/ui/network/relay_pill.dart';
import 'package:ghost_messaging/voice/channels.dart';
import 'package:ghost_messaging/voice/voice.dart';

import 'support/chat_words.dart';
import 'support/hub_pair.dart';
import 'support/list_harness.dart';
import 'support/relay_actions.dart';
import 'support/relay_app.dart';
import 'support/relay_net.dart';

/// The sixth performance audit's "background" batch: what is asked and told in the background, counted.
///
/// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// Uplink's relays, each asked counted. The real [forSelection] gives a round back for eight seconds by the device's
/// clock, which no test's time moves: here each look is ten seconds after the last, so each is a round of its own.
class _Relays extends OfficialRelays {
  _Relays._(this.probes, {super.outOfSight})
      : super(ask: (r) async {
          probes.add(r.code);
          return (ms: 20, mesh: null);
        }) {
    current = () => officialRelays.first;
  }
  factory _Relays({bool Function()? outOfSight}) => _Relays._([], outOfSight: outOfSight);

  /// The relays asked, in order.
  final List<String> probes;
  int rounds = 0;

  @override
  Future<void> forSelection() {
    rounds++;
    return refresh();
  }
}

/// Friends by username kept in memory: each save counted, and what is sent answered as the relay would answer it.
class _Port implements BuddiesPort, BuddiesHeld {
  _Port(this.name) : keys = NetKeys.generate();
  final String name;
  final NetKeys keys;
  final hellos = StreamController<({String from, Envelope envelope})>.broadcast();
  final sealed = StreamController<({String from, Envelope envelope})>.broadcast();

  /// The relay's directory, how often it was asked, and whether it can't be.
  final directory = <String, ({String id, String key})>{};
  int lookups = 0;
  bool directoryDown = false;

  String list = '[]';
  int keeps = 0;

  /// What was sent; and whether the routes take it.
  final sent = <({String to, Envelope envelope})>[];
  bool takes = true;

  /// Whether the relay says it keeps what it is given for someone who isn't there; which relay it is, started when.
  bool holds = false;
  @override
  ({String relay, int since}) holder = (relay: 'wss://relay.test/hub', since: 1000000);
  @override
  bool heldFor(String id) => takes && holds;
  @override
  bool hereNow(String id) => false;

  @override
  Future<({String id, String key})> me() async => (id: keys.id, key: base64Encode(keys.public));
  @override
  String? get username => name;
  @override
  String get displayName => name;
  @override
  String bio = '';
  @override
  Future<({String id, String key})?> whois(String username) async {
    lookups++;
    if (directoryDown) throw MeError('The relay server can\'t be reached right now.');
    return directory[username];
  }

  @override
  Future<void> keep(String json) async {
    keeps++;
    list = json;
  }

  @override
  Future<String> kept() async => list;
  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    sent.add((to: id, envelope: envelope));
    return takes;
  }

  @override
  Stream<({String from, Envelope envelope})> get received => sealed.stream;
  @override
  Stream<({String from, Envelope envelope})> get greetings => hellos.stream;
}

/// An install over real relays in memory (test/support/relay_app.dart) that says what the relay did with what it was
/// given, as the app's own port does.
class _HeldApp extends RelayApp implements BuddiesHeld {
  _HeldApp(super.net, super.name, super.relay);
  final _held = <String>{};

  @override
  Future<bool> send(String id, Envelope envelope, {bool sealed = true}) async {
    final d = await board!.send(byId(id) ?? Peer(id: id), envelope, sealed: sealed, only: const {'hub'});
    d.handed == Handed.held ? _held.add(id) : _held.remove(id);
    if (envelope.body['buddy'] == 'ask') asks++;
    return d.sent;
  }

  /// How often it asked somebody to be friends.
  int asks = 0;

  @override
  bool heldFor(String id) => _held.contains(id);
  @override
  bool hereNow(String id) => hub.here.value.contains(id);
  @override
  ({String relay, int since}) get holder => (relay: hub.url, since: hub.relayStartedAt);
}

/// This device's address hidden or not, as the pill reads it.
class _Tunnel extends Fake with ChangeNotifier implements Tunnel {
  @override
  bool on = false;
  @override
  TunnelWay get way => on ? TunnelWay.hop : TunnelWay.off;
  @override
  String get hop => 'hop.example.com';
  @override
  bool get torOffered => false;
  @override
  bool get ready => on;
  @override
  String? get trouble => null;

  void turned(bool hidden) {
    on = hidden;
    notifyListeners();
  }
}

/// Writes to the files a paired computer keeps beside its identity, counted by their names.
final class _Disk extends IOOverrides {
  final writes = <String, int>{};

  @override
  File createFile(String path) {
    final real = super.createFile(path), name = path.split(Platform.pathSeparator).last;
    return const {'buddies.json', 'phone_account.json'}.contains(name) ? _Watched(real, () => writes[name] = (writes[name] ?? 0) + 1) : real;
  }
}

class _Watched extends Fake implements File {
  _Watched(this.real, this.written);
  final File real;
  final void Function() written;
  @override
  String get path => real.path;
  @override
  bool existsSync() => real.existsSync();
  @override
  void deleteSync({bool recursive = false}) => real.deleteSync(recursive: recursive);
  @override
  Future<String> readAsString({Encoding encoding = utf8}) => real.readAsString(encoding: encoding);
  @override
  String readAsStringSync({Encoding encoding = utf8}) => real.readAsStringSync(encoding: encoding);
  @override
  void writeAsStringSync(String contents, {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) {
    written();
    real.writeAsStringSync(contents, mode: mode, encoding: encoding, flush: flush);
  }
}

/// A paired computer's own calls, with its key store in memory and each thing asked of it counted by its name.
class _Own extends DeskOwnCalls {
  _Own(super.link, super.dir) : super(keychain: false);
  final asked = <String, int>{};
  final secrets = <String, String>{};

  @override
  Future<Object?> answerOwn(String method, Map a) async {
    asked[method] = (asked[method] ?? 0) + 1;
    switch (method) {
      case 'secretKeep':
        secrets['${a['name']}'] = '${a['value'] ?? ''}';
        return null;
      case 'secretRead':
        final kept = secrets['${a['name']}'] ?? '';
        return kept.isEmpty ? null : kept;
    }
    return super.answerOwn(method, a);
  }
}

class _Link extends PhoneLink {
  _Link(DeskStore store) : super(store: store, name: 'Desktop');

  void connectedBy(String? via) {
    shownVia = via;
    notifyListeners();
  }
}

/// The account a phone is signed in to, as far as its answer to a handover reads it.
class _Account extends Fake implements Account {
  @override
  String? get address => 'local-fixture';
}

/// The phone at the other end of the link, answering a handover with the phone's own code (lib/friends/handover.dart)
/// over the phone's own friends. What crosses is counted as the JSON it crosses as.
class _PhoneEnd extends LinkCalls {
  _PhoneEnd(super.link, super.store, this.friends);
  final Buddies friends;
  Map<String, Object?> account = {'a': 'local-fixture', 'u': 'maya', 'm': 'ab' * 32};
  final asks = <Map<String, Object?>>[];
  int bytes = 0;

  /// Whether it gives marks (lib/desktop/desk_stamp.dart), as one from before does not.
  bool marks = true;

  /// Done while the answer is on its way back.
  Future<void> Function()? onTheWay;

  /// The account the phone's own code finds it in, whose key it reads as it answers; and what comes to it meanwhile.
  Account? signedIn;
  VoidCallback? meanwhile;

  @override
  Set<String> get caps => const {'handover'};

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'handover') return null;
    final sent = jsonEncode((arguments as Map)['what']);
    final what = (jsonDecode(sent) as Map).cast<String, Object?>();
    asks.add(what);
    // Both ends are in this one process: the phone's friends stand as the app's while its answer begins.
    final computers = Buddies.instance;
    Buddies.instance = friends;
    if (signedIn != null) Account.instance = signedIn;
    final Future<Object?> answering;
    try {
      answering = answerHandover(what);
    } finally {
      Buddies.instance = computers;
      if (signedIn != null) Account.instance = null;
    }
    meanwhile?.call();
    final answer = {...await answering as Map, 'account': account};
    if (!marks) answer.remove('stamp');
    final said = jsonEncode(answer);
    bytes += sent.length + said.length;
    await onTheWay?.call();
    return jsonDecode(said) as T;
  }
}

class _Conversations extends Fake implements Friends {
  @override
  void nowOfAccount() {}
  @override
  void catchUpAgain() {}
}

const _clubs = {'Book club', 'Night owls', 'Climbers', 'Choir'};

/// A phone answering its computer's asking for its spaces and circles (Voice.answerDesk) every eight seconds.
class VoicePhone implements SmsCalls, OwnNetworkCalls {
  List<Map<String, Object?>> channels = [], circles = [];
  List<String> gone = [];

  /// Whether it gives marks (lib/desktop/desk_stamp.dart), as one from before does not; and whether it is out of reach.
  bool marks = true, away = false;

  /// How often it was asked for its list, how often it gave the whole of it, and what it said in all; and how often it
  /// was asked in vain, out of reach.
  int lists = 0, whole = 0, bytes = 0, missed = 0;

  /// What the computer told it besides asking for the list, by what it was.
  final told = <Map>[];
  List<Map> toldOf(String op) => [for (final t in told) if (t['op'] == op) t];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    if (method != 'voice') return null;
    final what = jsonDecode(jsonEncode((arguments as Map)['what'])) as Map;
    if (away) {
      if (what['op'] == 'list') missed++;
      throw StateError('out of reach');
    }
    if (what['op'] != 'list') {
      told.add(what);
      return {'ok': true} as T;
    }
    lists++;
    final answer = <String, Object?>{'channels': channels, 'circles': circles, 'circles_gone': const <String>[], 'gone': gone, 'name': 'Maya', 'u': 'maya'};
    final said = marks ? stampedFor(what['have'], answer) : answer;
    if (said['same'] != 1) whole++;
    final text = jsonEncode(said);
    bytes += text.length;
    return jsonDecode(text) as T;
  }
}

/// An iPhone of its own, as far as a test on a computer can be one (Sms.computer).
class _Phone extends StandaloneCalls implements PhoneSide {
  _Phone(super.store) : super.on();
}

/// What a device of its own keeps, in memory: a widget's test moves the time itself, and a file's never comes back in it.
class _Memory extends Fake implements StandaloneStore {
  String? _state, _identity;
  @override
  Future<void> open() async {}
  @override
  Future<String?> readState() async => _state;
  @override
  Future<void> writeState(String text) async => _state = text;
  @override
  Future<String?> readIdentity() async => _identity;
  @override
  Future<void> writeIdentity(String hex, {bool imported = false}) async => _identity = hex;
  @override
  Future<String?> readSecret(String name) async => null;
  @override
  String? get chatsFile => null;
  @override
  String? get oldChatsFile => null;
  @override
  Future<Map<String, Uint8List>> readBlocks({required bool old}) async => {};
  @override
  Future<void> writeBlock(String name, Uint8List? bytes) async {}
  @override
  void close() {}
}

Buddy _friend(int i, {String state = 'yes', String picture = '', int? at}) => Buddy(username: 'friend$i', id: '$i'.padLeft(32, '0'), key: 'key$i', name: 'Friend $i', state: state, at: at ?? 1000 + i, picture: picture);

Future<void> _until(bool Function() ok, String what) async {
  for (var i = 0; i < 800 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ok(), isTrue, reason: what);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The title bar's relay pill, drawn as the strip draws it.
  Future<void> pill(WidgetTester tester, OfficialRelays relays, {AppState? app, AddedRelays? added, RelayChoices? net, _Tunnel? tunnel}) async {
    ListPhone([]).install();
    final state = app ?? AppState(), choices = net ?? RelayChoices();
    await pumpScreen(
      tester,
      await loadSheet(tester),
      Align(
        alignment: AlignmentDirectional.topEnd,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            // The strip above it is made again by a changed choice, and by the window's size (lib/desktop/main.dart,
            // lib/desktop/ui/desk_title_bar.dart).
            MediaQuery.sizeOf(context);
            return RelayPill(under: () => null, relays: relays, added: added, app: state, net: choices, tunnel: tunnel);
          },
        ),
      ),
      state,
      size: const Size(900, 700),
      platform: 'desktop',
    );
  }

  group('background1: every relay asked while the relay connection is down', () {
    final circle = Circle(seed: 'c1' * 32, owner: '', manifest: CircleManifest(owner: '', name: 'Book club'));
    final theirs = CircleRelayRoute(name: 'a' * 32, address: 'ghost-relay://${'a' * 32}?via=${Uri.encodeQueryComponent(Net.defaultHub)}', host: 'ana-id', hostName: 'Ana', direct: 'd' * 64);

    testWidgets('ten minutes of it, no circle here having a relay of its own', (tester) async {
      var hidden = false;
      for (final (where, shown, away) in [('the relay pill in sight', true, false), ('the window hidden', true, true), ('nothing showing a relay', false, false)]) {
        hidden = false;
        final relays = _Relays(outOfSight: () => hidden);
        if (shown) await pill(tester, relays);
        hidden = away;
        final f = CircleFallback(relays: relays, circles: () => [circle], relaysFor: (_) => const [], hubUrl: () => Net.defaultHub, isOfficial: (_) => true, busy: () => false);
        relays.probes.clear();
        for (var i = 0; i < 60; i++) {
          expect(await f.look(), isNull, reason: 'nowhere to move to');
          await tester.pump(const Duration(seconds: 10));
        }
        _perf('background1', 'relays asked in ten minutes with the relay connection down, $where', relays.probes.length, 'asks');
        _perf('background1', 'rounds of all twenty relays in those ten minutes, $where', relays.rounds, 'rounds');
        expect(relays.rounds, 0);
        // The relay in use alone, at each look and by the pill's own two minutes, and only while the pill can be seen.
        expect(relays.probes.toSet(), shown && !away ? {officialRelays.first.code} : isEmpty);
        expect(relays.probes.length, shown && !away ? inInclusiveRange(60, 66) : 0);
        expect(f.downSince, isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });

    test('where every relay is shown they are all asked, as ever', () async {
      var hidden = false;
      final relays = _Relays(outOfSight: () => hidden);
      final f = CircleFallback(relays: relays, circles: () => [circle], relaysFor: (_) => const [], hubUrl: () => Net.defaultHub, isOfficial: (_) => true, busy: () => false);
      void heard() {}
      // The pill beside the map, the pill's card or the VPN's places.
      relays.glance.addListener(heard);
      relays.addListener(heard);
      expect(relays.showsAll, isTrue);
      for (var i = 0; i < 6; i++) {
        await f.look();
      }
      expect(relays.rounds, 6);
      hidden = true;
      await f.look();
      expect(relays.rounds, 6, reason: 'nobody sees them');
      hidden = false;
      relays.removeListener(heard);
      expect(relays.showsAll, isFalse);
      await f.look();
      expect(relays.rounds, 6, reason: 'the closed pill shows the one in use');
      relays.glance.removeListener(heard);
      relays.dispose();
    });

    test('the relay in use asked alone: only while something in sight shows it, and once at a time', () async {
      var hidden = false;
      final relays = _Relays(outOfSight: () => hidden);
      relays.askInUse();
      expect(relays.probes, isEmpty, reason: 'nothing shows it');
      void heard() {}
      relays.glance.addListener(heard);
      await pumpEventQueue();
      expect(relays.probes, [officialRelays.first.code], reason: 'asked as something begins to show it');
      relays.askInUse();
      relays.askInUse();
      expect(relays.probes, hasLength(2), reason: 'the second is the one under way');
      await pumpEventQueue();
      hidden = true;
      relays.askInUse();
      hidden = false;
      relays.current = null;
      relays.askInUse();
      expect(relays.probes, hasLength(2), reason: 'out of sight, or none of Uplink\'s in use: nobody, and never all of them');
      relays.glance.removeListener(heard);
      relays.dispose();
    });

    test('a relay given to a circle while Uplink\'s are down already: moved to once they have all been asked for 30 s', () async {
      var clock = DateTime(2026, 12, 21, 12), here = Net.defaultHub, rounds = 0;
      var given = const <CircleRelayRoute>[];
      final f = CircleFallback(
        relays: _Down(() {}, () => rounds++)..current = () => officialRelays.first,
        circles: () => [circle],
        relaysFor: (_) => given,
        answers: (_) async => true,
        hubUrl: () => here,
        isOfficial: (u) => u == Net.defaultHub,
        busy: () => false,
        now: () => clock,
        me: () => 'me',
        move: (url, {via}) async => here = url,
      )..confirm = (_) async => true;
      Future<List<int>> looks(int times) async {
        final moved = <int>[];
        for (var i = 0; i < times; i++) {
          if (await f.look() != null) moved.add(i);
          clock = clock.add(const Duration(seconds: 10));
        }
        return moved;
      }

      expect(await looks(12), isEmpty);
      expect((rounds, f.downSince), (0, null));
      given = [theirs];
      expect(await looks(6), [3]);
      expect(rounds, 6, reason: 'on the circle\'s relay they go on being asked, to come back');
    });

    test('where a circle has a relay of its own, asked and moved to as ever', () async {
      var clock = DateTime(2026, 12, 21, 12), here = Net.defaultHub;
      var asks = 0, rounds = 0;
      // None of Uplink's answers.
      final relays = _Down(() => asks++, () => rounds++)..current = () => officialRelays.first;
      final f = CircleFallback(
        relays: relays,
        circles: () => [circle],
        relaysFor: (_) => [theirs],
        answers: (_) async => true,
        hubUrl: () => here,
        isOfficial: (u) => u == Net.defaultHub,
        busy: () => false,
        now: () => clock,
        me: () => 'me',
        move: (url, {via}) async => here = url,
      )..confirm = (_) async => true;
      final moved = <int>[];
      for (var i = 0; i < 60; i++) {
        if (await f.look() != null) moved.add(i);
        clock = clock.add(const Duration(seconds: 10));
      }
      _perf('background1', 'rounds of all twenty relays in ten minutes, a circle here having a relay of its own', rounds, 'rounds');
      expect((rounds, asks), (60, 60 * officialRelays.length));
      expect(moved, [3], reason: 'onto the circle\'s relay once none of Uplink\'s has answered for 30 s');
    });
  });

  group('background2: a paired computer and phone exchanging their friends', () {
    late Directory dir;
    late _Link link;
    late _PhoneEnd phone;
    late _Port phonePort;
    late _Own own;
    late Buddies mac;
    late SmsCalls before;
    late _Disk disk;
    late int events, told, phoneTold;
    VoidCallback? stop;

    setUp(() async {
      final previous = IOOverrides.current;
      IOOverrides.global = disk = _Disk();
      dir = Directory.systemTemp.createTempSync('uplink-test-background-');
      final store = DeskStore(dir, keychain: false);
      final list = [for (var i = 0; i < 20; i++) _friend(i, picture: 'A' * 6000)];
      phonePort = _Port('maya');
      final phoneFriends = Buddies(phonePort)..all = [...list];
      link = _Link(store);
      phone = _PhoneEnd(link, store, phoneFriends);
      before = Sms.calls;
      own = _Own(phone, Directory('${dir.path}/own')..createSync());
      File('${dir.path}/own/buddies.json').writeAsStringSync(jsonEncode([for (final b in list) b.toJson()]));
      await own.load();
      Sms.calls = own;
      final net = Net.instance, was = net.id;
      net.id = 'fixture-phone';
      Friends.instance = _Conversations();
      Buddies.instance = null;
      mac = Buddies.instance;
      await mac.join(own.buddyJson);
      await phoneFriends.join('[]');
      events = told = phoneTold = 0;
      final heard = Sms.instance.prefsChanged.stream.listen((_) => events++);
      mac.addListener(() => told++);
      phoneFriends.addListener(() => phoneTold++);
      disk.writes.clear();
      own.asked.clear();
      phonePort.keeps = 0;
      addTearDown(() async {
        stop?.call();
        stop = null;
        await heard.cancel();
        link.dispose();
        net.forgetMine();
        net.id = was;
        Friends.instance = null;
        Buddies.instance = null;
        Sms.calls = before;
        IOOverrides.global = previous;
        dir.deleteSync(recursive: true);
      });
    });

    /// The two linked, and the exchange that starts with it done.
    Future<void> linked() async {
      stop = watchDeskHandover(link, phone, own, own.dir, false, AppState());
      link.connectedBy('local');
      await pumpEventQueue();
    }

    /// The exchange that comes round every few minutes.
    Future<void> again() async {
      DeskHandover.retry!();
      await pumpEventQueue();
    }

    test('an hour and more of exchanges, nothing changed on either side', () async {
      await linked();
      expect(phone.asks, hasLength(1));
      phone.asks.clear();
      phone.bytes = 0;
      events = told = phoneTold = phonePort.keeps = 0;
      disk.writes.clear();
      own.asked.clear();
      for (var i = 0; i < 12; i++) {
        await again();
      }
      _perf('background2', 'crossing the link in twelve exchanges with nothing changed, twenty friends with pictures of 6 KB', phone.bytes, 'bytes');
      _perf('background2', 'asks carrying the computer\'s whole list, in those twelve exchanges', phone.asks.where((a) => a.containsKey('buddies')).length, 'asks');
      _perf('background2', 'whole writes of the computer\'s list, in those twelve exchanges', disk.writes['buddies.json'] ?? 0, 'writes');
      _perf('background2', 'the computer\'s choices said to have changed, in those twelve exchanges', events, 'events');
      _perf('background2', 'the computer\'s friends told their listeners, in those twelve exchanges', told, 'notifies');
      _perf('background2', 'writes of the phone\'s account on the computer, in those twelve exchanges', disk.writes['phone_account.json'] ?? 0, 'writes');
      _perf('background2', 'the account\'s key kept again on the computer, in those twelve exchanges', own.asked['secretKeep'] ?? 0, 'writes');
      _perf('background2', 'whole saves of the phone\'s list, in those twelve exchanges', phonePort.keeps, 'writes');
      _perf('background2', 'the phone\'s friends told their listeners, in those twelve exchanges', phoneTold, 'notifies');
      expect(phone.asks, hasLength(12), reason: 'asked as often as ever');
      expect(phone.asks.where((a) => a.containsKey('buddies')), isEmpty);
      expect(phone.bytes, lessThan(12000));
      expect(disk.writes, isEmpty);
      expect(own.asked['secretKeep'], isNull);
      expect((events, told, phonePort.keeps, phoneTold), (0, 0, 0, 0));
      expect(own.secrets[Me.mineSecret], 'ab' * 32);
      expect(own.phoneAccount?.username, 'maya');
      expect(jsonDecode(own.buddyJson), hasLength(20));
    });

    test('a friend made on either side reaches the other at the next exchange, and one taken away on one side alone comes back', () async {
      await linked();
      await again();
      // Made on the phone.
      phone.friends.all = [...phone.friends.all, _friend(50)];
      await again();
      expect(mac.byId(_friend(50).id)?.username, 'friend50');
      expect(own.buddyJson, contains('friend50'));
      // Made on the computer.
      await mac.join(jsonEncode([_friend(51).toJson()]));
      await again();
      expect(phone.friends.byId(_friend(51).id)?.username, 'friend51');
      expect(phonePort.list, contains('friend51'));
      // Further along on one: accepted there.
      phone.friends.all = [...phone.friends.all, _friend(52, state: 'asked')];
      await again();
      expect(mac.byId(_friend(52).id)?.state, 'asked');
      phone.friends.all = [for (final b in phone.friends.all) b.username == 'friend52' ? _friend(52) : b];
      await again();
      expect(mac.byId(_friend(52).id)?.state, 'yes');
      // Taken away on one side alone, without the other hearing: back from the other, as it always was.
      phone.friends.all = [for (final b in phone.friends.all) if (b.username != 'friend50') b];
      await again();
      expect(phone.friends.byId(_friend(50).id)?.username, 'friend50');
      mac.all = [for (final b in mac.all) if (b.username != 'friend51') b];
      await own.invokeMethod<Object>('buddiesKeep', {'json': mac.json, 'quiet': true});
      await again();
      expect(mac.byId(_friend(51).id)?.username, 'friend51');
      // Settled again: both hold the same people.
      await again();
      expect({for (final b in mac.all) b.id}, {for (final b in phone.friends.all) b.id});
    });

    test('one taken off the computer\'s list by its person, or known there to be, is off the phone\'s too, and from no other identity\'s computer', () async {
      // Where the computer keeps who it took off, and when.
      await Net.instance.start(AppState(), carriers: []);
      addTearDown(() {
        Net.instance.remember(Buddies.goneKey, '');
        return Net.instance.shutdown();
      });
      Net.instance.id = 'fixture-phone';
      await linked();
      await again();
      Future<void> gone(int i) async {
        await mac.join('[]', gone: {_friend(i).id: _friend(i).at + 1});
        expect(mac.byId(_friend(i).id), isNull);
        await again();
        await again();
      }

      await gone(3);
      expect(phone.friends.byId(_friend(3).id), isNull);
      expect(phonePort.list, isNot(contains('"friend3"')));
      expect(mac.byId(_friend(3).id), isNull, reason: 'and does not come back from it');
      expect(phone.friends.all, hasLength(19));
      // A phone from before still has them, and gives them back to nobody.
      phone.friends.all = [...phone.friends.all, _friend(3)];
      disk.writes.clear();
      await again();
      expect(mac.byId(_friend(3).id), isNull);
      expect(own.buddyJson, isNot(contains('"friend3"')));
      expect(disk.writes, isEmpty);
      // What another identity's computer says of it takes nobody away.
      Buddies.instance = phone.friends;
      try {
        await answerHandover({'only': 'buddies', 'buddies': '[]', 'gone': {_friend(4).id: _friend(4).at + 1}, 'id': 'someone else'});
      } finally {
        Buddies.instance = mac;
      }
      expect(phone.friends.byId(_friend(4).id)?.username, 'friend4');
    });

    test('a friend made on the computer while the lists cross goes with the next exchange', () async {
      await linked();
      await again();
      phone.friends.all = [...phone.friends.all, _friend(60)];
      phone.onTheWay = () async {
        phone.onTheWay = null;
        await mac.join(jsonEncode([_friend(61).toJson()]));
      };
      await again();
      expect([mac.byId(_friend(60).id)?.username, mac.byId(_friend(61).id)?.username], ['friend60', 'friend61']);
      await again();
      expect(phone.friends.byId(_friend(61).id)?.username, 'friend61');
    });

    test('a friend heard of while the phone reads its account\'s key as it answers reaches the computer', () async {
      phone.signedIn = _Account();
      phone.meanwhile = () {
        phone.meanwhile = null;
        phone.friends.all = [...phone.friends.all, _friend(62)];
      };
      await linked();
      expect(phone.meanwhile, isNull);
      await again();
      expect(mac.byId(_friend(62).id)?.username, 'friend62');
      // And nothing more is sent for it.
      await again();
      expect(phone.asks.last.containsKey('buddies'), isFalse);
    });

    test('the phone\'s account followed: another key kept, one taken back let go of', () async {
      await linked();
      await again();
      expect(own.secrets[Me.mineSecret], 'ab' * 32);
      phone.account = {'a': 'local-fixture', 'u': 'maya2', 'm': 'cd' * 32};
      await again();
      expect(own.secrets[Me.mineSecret], 'cd' * 32);
      expect(own.phoneAccount?.username, 'maya2');
      expect(Net.instance.byId('fixture-phone'), isNotNull);
      phone.account = {'a': '', 'u': ''};
      await again();
      expect(own.secrets[Me.mineSecret], isEmpty);
      expect(own.phoneAccount, isNull);
      expect(Net.instance.byId('fixture-phone'), isNull);
      // In an account again.
      phone.account = {'a': 'local-fixture', 'u': 'maya', 'm': 'ab' * 32};
      await again();
      expect(own.secrets[Me.mineSecret], 'ab' * 32);
      expect(Net.instance.byId('fixture-phone'), isNotNull);
      // Let go of on this computer alone: given again at the next exchange.
      Net.instance.forgetMine();
      expect(Net.instance.byId('fixture-phone'), isNull);
      await again();
      expect(Net.instance.byId('fixture-phone'), isNotNull);
    });

    test('a request told again on the phone, or its friends in another order, is no change', () async {
      await linked();
      phone.friends.all = [...phone.friends.all, _friend(70, state: 'invited')];
      await again();
      expect(mac.byId(_friend(70).id)?.state, 'invited');
      await again();
      phone.asks.clear();
      for (var i = 0; i < 3; i++) {
        phone.friends.all = [for (final b in phone.friends.all) b.username == 'friend70' ? _friend(70, state: 'invited', at: 5000 + i) : b];
        await again();
      }
      phone.friends.all = phone.friends.all.reversed.toList();
      await again();
      expect(phone.asks, hasLength(4));
      expect(phone.asks.where((a) => a.containsKey('buddies')), isEmpty);
      // Another picture is one, as it was: both lists whole, once.
      phone.friends.all = [for (final b in phone.friends.all) b.username == 'friend70' ? _friend(70, state: 'invited', picture: 'C' * 600) : b];
      await again();
      await again();
      expect(phone.asks.where((a) => a.containsKey('buddies')), hasLength(1));
    });

    test('the two connected again put their whole lists together', () async {
      await linked();
      await again();
      expect(phone.asks.last.containsKey('buddies'), isFalse);
      link.connectedBy(null);
      link.connectedBy('local');
      await again();
      expect(phone.asks.last.containsKey('buddies'), isTrue);
      await again();
      expect(phone.asks.last.containsKey('buddies'), isFalse);
    });

    test('a phone from before marks is sent the whole list each time and brings its friends, as it did', () async {
      phone.marks = false;
      await linked();
      phone.friends.all = [...phone.friends.all, _friend(71)];
      for (var i = 0; i < 3; i++) {
        await again();
      }
      expect(phone.asks, hasLength(4));
      expect(phone.asks.every((a) => a.containsKey('buddies') && !a.containsKey('have')), isTrue);
      expect(mac.byId(_friend(71).id)?.username, 'friend71');
      expect(disk.writes['buddies.json'], inInclusiveRange(1, 2), reason: 'the one friend it brought');
    });

    test('a computer from before marks is given the whole list each time, and what it brings is kept once', () async {
      final theirs = jsonEncode([_friend(72).toJson()]);
      for (var i = 0; i < 3; i++) {
        final r = (await phone.invokeMethod<Map>('handover', {'what': {'only': 'buddies', 'buddies': theirs}}))!;
        expect(jsonDecode('${r['buddies']}'), hasLength(21));
        expect((r['same'], r['me'] is Map, r['account'] is Map), (null, true, true));
      }
      expect((phonePort.keeps, phoneTold), (1, 1));
      // One that only reads (lib/desktop/desk_texts.dart, a phone linked for its texts) changes nothing.
      final read = (await phone.invokeMethod<Map>('handover', {'what': {'only': 'buddies'}}))!;
      expect(jsonDecode('${read['buddies']}'), hasLength(21));
      expect(phonePort.keeps, 1);
    });
  });

  group('background3: the phone\'s spaces and circles asked for by its computer', () {
    late VoicePhone phone;
    late SmsCalls before;
    late DateTime clock;
    final voice = Voice.instance, circles = Circles.instance;
    var hours = 0;

    setUp(() async {
      before = Sms.calls;
      Sms.calls = phone = VoicePhone();
      // Hours after whatever the test before this one asked last, so each starts by asking for the whole list.
      clock = DateTime(2026, 12, 21).add(Duration(hours: 5 * ++hours));
      voice.deskClock = () => clock;
      final made = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      // Four circles with pictures: 79 KB in all, as the owner's (a picture is at most 24,000 characters).
      for (final name in _clubs) {
        phone.circles.add((await made.make(name: name, picture: 'A' * 19000))!.toJson());
      }
      phone.told.clear();
      phone.channels.add({'s': 'e1' * 32, 'n': 'Studio', 'm': 1});
      addTearDown(() async {
        voice.own = [];
        await made.clear();
        await circles.clear();
        voice.deskClock = DateTime.now;
        Sms.calls = before;
      });
    });

    /// The ask that comes every eight seconds.
    Future<void> ask([int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await voice.syncNow();
        clock = clock.add(const Duration(seconds: 8));
      }
    }

    test('an hour of asking, nothing changed', () async {
      await ask(450);
      expect(phone.lists, 450);
      _perf('background3', 'whole answers from the phone in an hour with nothing changed', phone.whole, 'answers');
      _perf('background3', 'answered by the phone in that hour, 79 KB of circles', phone.bytes, 'bytes');
      expect(phone.whole, 1);
      expect(phone.bytes, lessThan(120000));
      expect(circles.all.map((c) => c.name).toSet(), _clubs);
      expect(voice.channels.map((c) => c.name), contains('Studio'));
      // And whole again once an hour, whatever the marks say.
      await ask(10);
      expect(phone.whole, 2);
    });

    test('what is made or taken away here is told the phone again within two minutes, and a change there is taken at the next ask', () async {
      await ask(20);
      phone.told.clear();
      // A space made here, a circle made here, one taken away here, none of which the phone took.
      voice.own = [VoiceChannel(seed: 'e2' * 32, name: 'Made here', mine: true)];
      final mine = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final here = (await mine.make(name: 'Made here'))!;
      addTearDown(mine.clear);
      phone.told.clear();
      circles.all = [...circles.all, here];
      await ask(16);
      expect(phone.toldOf('add').map((t) => t['s']).toSet(), {'e2' * 32});
      expect(phone.toldOf('circle').map((t) => (t['c'] as Map)['s']).toSet(), {here.seed});
      _perf('background3', 'a space made on the computer told to a phone without it, in the next 128 seconds', phone.toldOf('add').length, 'times');
      // Told again while the phone lacks it, as often as ever.
      phone.told.clear();
      await ask(150);
      _perf('background3', 'and in the twenty minutes after, the phone not taking it', phone.toldOf('add').length, 'times');
      expect(phone.toldOf('add').length, inInclusiveRange(9, 11));
      // Changed on the phone: here at the next ask.
      phone.channels.add({'s': 'e3' * 32, 'n': 'Made there', 'm': 1});
      await ask();
      expect(voice.channels.map((c) => c.name), contains('Made there'));
      phone.channels.removeLast();
      phone.gone.add('e3' * 32);
      await ask();
      expect(voice.channels.map((c) => c.name), isNot(contains('Made there')));
    });

    test('a space removed here while the phone was away: gone here, and the phone told again within two minutes', () async {
      phone.channels.add({'s': 'e4' * 32, 'n': 'Attic', 'm': 1});
      await ask(20);
      final attic = voice.channels.firstWhere((c) => c.name == 'Attic');
      phone.away = true;
      await voice.forget(attic);
      await pumpEventQueue();
      expect(phone.toldOf('forget'), isEmpty);
      await ask(3);
      phone.away = false;
      await ask(16);
      expect(voice.channels.map((c) => c.name), isNot(contains('Attic')));
      expect(phone.toldOf('forget').map((t) => t['s']).toSet(), {attic.seed});
      // Heard at last: its list says so at the next ask.
      phone.channels.removeLast();
      phone.gone.add(attic.seed);
      final whole = phone.whole;
      await ask();
      phone.told.clear();
      await ask(40);
      expect((phone.whole, phone.told.length), (whole + 1, 0));
    });

    test('a phone from before marks is asked for the whole list each time, as it was', () async {
      phone.marks = false;
      await ask(30);
      expect((phone.lists, phone.whole), (30, 30));
    });
  });

  group('background4: a computer woken from sleep with its relay connection dead', () {
    late MemoryHub memory;
    late HubCarrier hub;
    late DateTime clock;
    late WakeWatch woken;
    var pings = 0;

    setUp(() async {
      memory = MemoryHub();
      HubCarrier.nudgeWait = const Duration(milliseconds: 150);
      hub = HubCarrier(url: memory.url, signer: KeysSigner(NetKeys.generate()), retry: const Duration(milliseconds: 20), dial: memory.dial);
      clock = DateTime(2026, 12, 21, 9);
      woken = WakeWatch(resume: (away) => hub.nudge(away: away), hub: () => hub.state.value, now: () => clock);
      pings = 0;
      await hub.start();
      await _until(() => hub.state.value == CarrierState.up, hub.problem ?? 'it never signed in');
      memory.pairs.single.dropToHub = (said) {
        if (said is String && said.contains('"ping"')) pings++;
        return false;
      };
    });
    tearDown(() async {
      HubCarrier.nudgeWait = const Duration(seconds: 3);
      await hub.stop();
    });

    /// What a computer does of its own at each look (every ten seconds: CircleFallback's), Net.resume standing for its
    /// part of the relay's connection.
    void look() => woken.look();

    test('an hour of looks on time', () async {
      for (var i = 0; i < 360; i++) {
        look();
        clock = clock.add(const Duration(seconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      _perf('background4', 'the relay asked whether it is there, in an hour of looks on time', pings, 'pings');
      expect((pings, memory.pairs.length), (0, 1));
    });

    test('the lid opened an hour later', () async {
      look();
      // The relay's end went while the computer slept: nothing it says comes any more, and nothing says so.
      memory.pairs.single.dropToApp = (_) => true;
      clock = clock.add(const Duration(hours: 1));
      look();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      _perf('background4', 'dead connections still held 0.7 s after the first look, the computer an hour asleep', memory.pairs.length == 1 ? 1 : 0, 'connections');
      expect((memory.pairs.length, hub.state.value), (2, CarrierState.up));
      // And no more of it once it is back.
      for (var i = 0; i < 10; i++) {
        clock = clock.add(const Duration(seconds: 10));
        look();
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(memory.pairs, hasLength(2));
    });

    test('a connection that still answers after the sleep is kept', () async {
      look();
      clock = clock.add(const Duration(hours: 1));
      look();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect((pings, memory.pairs.length, hub.state.value), (1, 1, CarrierState.up));
    });

    test('when it is that a computer slept, and what is done of it', () {
      var state = CarrierState.up;
      final came = <Duration>[];
      final w = WakeWatch(resume: came.add, hub: () => state, now: () => clock);
      void after(Duration d) {
        clock = clock.add(d);
        w.look();
      }

      const turn = Duration(seconds: 10);
      w.look();
      // On time, late by less than a sleep, and looked at between two turns as the window is shown.
      for (final seconds in [10, 10, 3, 7, 55, 10]) {
        after(Duration(seconds: seconds));
      }
      // A clock set back is passed over.
      after(const Duration(hours: -2));
      after(turn);
      expect(came, isEmpty);
      after(const Duration(seconds: 56));
      expect(came, [const Duration(seconds: 56)]);
      // Asleep with a dial under way: nothing beside it, and the app told once it has ended, however long it took.
      came.clear();
      state = CarrierState.connecting;
      after(const Duration(hours: 1));
      for (var i = 0; i < 8; i++) {
        after(turn);
      }
      expect(came, isEmpty);
      state = CarrierState.up;
      after(turn);
      after(turn);
      expect(came, [const Duration(hours: 1)]);
      // The network not back yet: dialled at each look for a minute, unless a dial is under way, then left to its own wait.
      came.clear();
      state = CarrierState.down;
      after(const Duration(hours: 8));
      after(turn);
      state = CarrierState.connecting;
      after(turn);
      state = CarrierState.down;
      for (var i = 0; i < 10; i++) {
        after(turn);
      }
      expect(came, [const Duration(hours: 8), for (var i = 0; i < 5; i++) Duration.zero]);
      // Down with no sleep before it: the connection's own.
      came.clear();
      after(turn);
      expect(came, isEmpty);
    });
  });

  group('background5: what the closed relay pill asks', () {
    testWidgets('fifty choices changed, and the window resized through sixty sizes', (tester) async {
      final app = AppState(), relays = _Relays();
      addTearDown(relays.dispose);
      await pill(tester, relays, app: app);
      expect(relays.probes, [officialRelays.first.code], reason: 'the relay in use, asked as the pill is first drawn');
      for (var i = 0; i < 50; i++) {
        app.set('a_choice', '$i');
        await tester.pump();
      }
      _perf('background5', 'the relay in use asked, the pill drawn and then fifty choices changed', relays.probes.length, 'asks');
      expect(relays.probes, hasLength(1));
      relays.probes.clear();
      for (var i = 0; i < 60; i++) {
        tester.view.physicalSize = Size(900.0 + i * 8, 700.0 + i * 4) * 2.0;
        await tester.pump();
      }
      _perf('background5', 'the relay in use asked while the window goes through sixty sizes', relays.probes.length, 'asks');
      expect(relays.probes, isEmpty);
      // At its own pace, as ever.
      await tester.pump(const Duration(minutes: 2));
      expect(relays.probes, hasLength(1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a relay just moved to, and another way out, are asked at once', (tester) async {
      final net = RelayChoices(), tunnel = _Tunnel(), relays = _Relays(), greeted = <String>[];
      final added = AddedRelays(
        read: () => jsonEncode(['wss://one.example.com/hub']),
        write: (_) {},
        check: (u) async {
          greeted.add(u);
          return const RelayCheck.answered(Duration(milliseconds: 20));
        },
      );
      addTearDown(relays.dispose);
      addTearDown(added.dispose);
      relays.current = () => officialRelayAt(net.hubUrl);
      await pill(tester, relays, net: net, tunnel: tunnel, added: added);
      relays.probes.clear();
      greeted.clear();
      final other = officialRelays[3];
      await net.useRelay(other.hub);
      await tester.pump();
      expect(relays.probes, [other.code]);
      await tester.pump();
      tunnel.turned(true);
      await tester.pump();
      expect(relays.probes, [other.code, other.code]);
      expect(greeted, isEmpty);
      // One added by hand, which the pill draws while it is the one in use.
      await tester.pump();
      await net.useRelay('wss://one.example.com/hub');
      await tester.pump();
      expect(greeted, ['wss://one.example.com/hub']);
      expect(relays.probes, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('what draws the relays goes on hearing them through its rebuilds, and follows another source', (tester) async {
      final first = _Relays(), second = _Relays();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      var drawn = 0;
      Future<void> draw(OfficialRelays r) => tester.pumpWidget(RelaySources(sources: [r], builder: (_, _) {
            drawn++;
            return const SizedBox();
          }));
      for (var i = 0; i < 10; i++) {
        await draw(first);
      }
      expect(first.probes, hasLength(1));
      await tester.pump();
      drawn = 0;
      first.askInUse();
      // Its answer comes after the first frame.
      await tester.pump();
      await tester.pump();
      expect(drawn, 1, reason: 'the answer heard');
      await draw(second);
      await tester.pump(const Duration(minutes: 2));
      expect((first.probes.length, second.probes.length), (2, 2), reason: 'the first let go of; the second asked at once, and two minutes later');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('three relays added by hand, the window hidden for ten minutes', (tester) async {
      final greeted = <String>[];
      var kept = jsonEncode(['wss://one.example.com/hub', 'wss://two.example.com/hub', 'wss://three.example.com/hub']);
      final added = AddedRelays(
        read: () => kept,
        write: (v) => kept = v,
        check: (u) async {
          greeted.add(u);
          return const RelayCheck.answered(Duration(milliseconds: 20));
        },
      );
      addTearDown(added.dispose);
      void heard() {}
      added.addListener(heard);
      await tester.pump();
      expect(greeted, hasLength(3), reason: 'all asked as something begins to show them');
      greeted.clear();
      void goes(List<AppLifecycleState> through) => through.forEach(tester.binding.handleAppLifecycleStateChanged);
      goes([AppLifecycleState.inactive, AppLifecycleState.hidden]);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 30));
      }
      _perf('background5', 'added relays greeted while the window is hidden for ten minutes, three added', greeted.length, 'greetings');
      expect(greeted, isEmpty);
      goes([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
      expect(greeted, hasLength(3), reason: 'all asked as the window is seen again');
      greeted.clear();
      // Out of sight for less than their half minute: nothing was missed.
      goes([AppLifecycleState.inactive, AppLifecycleState.hidden]);
      await tester.pump(const Duration(seconds: 5));
      goes([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await tester.pump();
      expect(greeted, isEmpty);
      // In sight they are asked as often as ever.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 30));
      }
      expect(greeted, hasLength(12));
      added.removeListener(heard);
    });
  });

  group('background6: a friend request nobody has answered', () {
    const day = Duration(hours: 24), turn = Duration(minutes: 5);

    /// Asks [port]'s friend once and lets the app run on; what the timer sent after that is what is left in `sent`.
    Future<void> asked(FakeAsync async, _Port port, void Function(Buddies b, String theirs) then) async {
      final them = NetKeys.generate();
      port.directory['sam'] = (id: them.id, key: base64Encode(them.public));
      final b = Buddies(port, seat: AppCore(now: async.getClock(DateTime(2026)).now));
      unawaited(b.start());
      async.flushMicrotasks();
      unawaited(b.add('sam'));
      async.elapse(const Duration(seconds: 1));
      expect(b.asked.single.username, 'sam');
      async.elapse(const Duration(seconds: 14));
      expect(port.sent.where((s) => s.envelope.body['buddy'] == 'ask'), hasLength(2), reason: 'as it was asked, and a little after the app started');
      port.sent.clear();
      then(b, them.id);
      b.dispose();
    }

    List<Envelope> asks(_Port port) => [for (final s in port.sent) if (s.envelope.kind == 'hello' && s.envelope.body['buddy'] == 'ask') s.envelope];

    test('sent again by the timer in a day, the relay holding it', () {
      fakeAsync((async) {
        final port = _Port('maya')..holds = true;
        // A profile with both its pictures as large as they go.
        final me = MemoryMeStore()
          ..set('me_picture', 'A' * 14000)
          ..set('me_picture_sharp', 'B' * 40000);
        unawaited(Me.instance.start(me, ValueNotifier(0), () => null));
        addTearDown(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
        unawaited(asked(async, port, (b, _) {
          async.elapse(day);
          _perf('background6', 'a friend request held by the relay, sent again in a day', asks(port).length, 'envelopes');
          _perf('background6', 'sent for it in that day, with both pictures', asks(port).fold<int>(0, (n, e) => n + jsonEncode(e.body).length), 'bytes');
          expect(asks(port), hasLength(26));
          expect(asks(port).last.body['pp'], 'B' * 40000, reason: 'whole each time it goes');
        }));
        async.flushMicrotasks();
      });
    });

    test('sent again by the timer in a day, the routes not taking it', () {
      fakeAsync((async) {
        final port = _Port('maya')..takes = false;
        unawaited(asked(async, port, (b, _) {
          async.elapse(day);
          _perf('background6', 'a friend request the routes do not take, sent again in a day', asks(port).length, 'envelopes');
          expect(asks(port), hasLength(288));
        }));
        async.flushMicrotasks();
      });
    });

    /// Lets [turns] of the timer go by: how many minutes in a request went.
    List<int> minutes(FakeAsync async, _Port port, int turns) {
      final at = <int>[];
      for (var i = 1; i <= turns; i++) {
        port.sent.clear();
        async.elapse(turn);
        if (asks(port).isNotEmpty) at.add(i * turn.inMinutes);
      }
      return at;
    }

    test('sent again after 10, 20 and 40 minutes, then hourly; and at the very next turn where the relay or its words are others', () {
      fakeAsync((async) {
        final port = _Port('maya')..holds = true;
        final me = MemoryMeStore();
        unawaited(Me.instance.start(me, ValueNotifier(0), () => null));
        addTearDown(() => Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null));
        unawaited(asked(async, port, (b, theirs) {
          // Has them look at this account and its relay, as a change of either does in the app.
          List<int> changed(int turns) {
            unawaited(b.join('[]'));
            async.flushMicrotasks();
            return minutes(async, port, turns);
          }

          expect(changed(41), [5, 15, 35, 75, 135, 195]);
          // The relay started again: what it kept went with it. From there it goes as it began.
          port.holder = (relay: port.holder.relay, since: port.holder.since + 3600000);
          expect(changed(4), [5, 15]);
          // Signed in again to the same one, whose start is worked out anew, a moment apart: nothing new.
          port.holder = (relay: port.holder.relay, since: port.holder.since + 900);
          expect(changed(3), [15]);
          // Another relay.
          port.holder = (relay: 'wss://other.test/hub', since: port.holder.since);
          expect(changed(2), [5]);
          // Another line about oneself, another status, another picture: what they see is the newest.
          port.bio = 'Back on Monday';
          expect(changed(2), [5]);
          me.set('me_status', 'Out');
          expect(changed(2), [5]);
          me.set('me_picture', 'C' * 9000);
          expect(changed(2), [5]);
          // A relay that doesn't say when it started, and a send it didn't have to keep: every five minutes, as it was.
          port.holder = (relay: port.holder.relay, since: 0);
          expect(changed(4), [5, 10, 15, 20]);
          port
            ..holder = (relay: port.holder.relay, since: 1000000)
            ..holds = false;
          expect(changed(4), [5, 10, 15, 20]);
          // Once answered, no more.
          port.sealed.add((from: theirs, envelope: Envelope(kind: 'buddy', body: const {'s': 'yes'})));
          async.flushMicrotasks();
          expect(b.friends.single.username, 'sam');
          expect(minutes(async, port, 30), isEmpty);
        }));
        async.flushMicrotasks();
      });
    });

    test('over real relays: someone away asked less and less, someone on another relay at every turn', () async {
      final net = RelayNet(), a = net.relay('a.test'), b = net.relay('b.test');
      final alex = _HeldApp(net, 'alex', a), maya = RelayApp(net, 'maya', a), sam = RelayApp(net, 'sam', b);
      for (final x in [alex, maya, sam]) {
        addTearDown(x.stop);
        await x.start();
      }
      await maya.hub.stop();
      await until(() => !(maya.pair?.isOpen ?? false), 'Maya never left');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await alex.buddies.add('maya');
      await alex.buddies.add('sam@b.test');
      expect(alex.buddies.asked, hasLength(2));
      await alex.time.pass(const Duration(seconds: 15));
      final turns = <int>[];
      for (var i = 0; i < 8; i++) {
        alex.asks = 0;
        await alex.time.pass(turn);
        turns.add(alex.asks);
      }
      expect(turns, [2, 1, 2, 1, 1, 1, 2, 1], reason: 'Maya at the first, third and seventh; Sam at each');
      // She has it as soon as she is back, however long it is until it is sent again.
      await maya.back();
      await until(() => maya.buddies.requests.isNotEmpty, 'the request never reached Maya');
    });
  });

  group('background7: the friends\' list written for word that changes nothing', () {
    late _Port port;
    late Buddies b;
    late NetKeys maya;
    late int told;

    setUp(() async {
      port = _Port('sam');
      maya = NetKeys.generate();
      port.directory['maya'] = (id: maya.id, key: base64Encode(maya.public));
      b = Buddies(port);
      await b.start();
      told = 0;
      b.addListener(() => told++);
    });
    tearDown(() => b.dispose());

    /// Maya's friend request comes, saying [more] of her.
    Future<void> comes([Map<String, Object?> more = const {}]) async {
      port.hellos.add((from: maya.id, envelope: Envelope(kind: 'hello', body: {'buddy': 'ask', 'k': base64Encode(maya.public), 'u': 'maya', 'n': 'Maya', 'b': '', 'p': 'A' * 6000, 'st': 'Out', 'l': const <String, String>{}, 'cx': const <String, Object>{}, ...more})));
      await pumpEventQueue();
    }

    test('a request waiting here, told again twelve times in the same words', () async {
      await comes();
      expect(b.requests.single.username, 'maya');
      port.keeps = told = 0;
      for (var i = 0; i < 12; i++) {
        await comes();
      }
      _perf('background7', 'whole saves of the list for twelve repeats of a request already held', port.keeps, 'writes');
      _perf('background7', 'listeners told for those twelve repeats', told, 'notifies');
      expect((port.keeps, told), (0, 0));
      expect(b.requests, hasLength(1));
      // Another status, and another picture: kept and shown.
      port.keeps = told = 0;
      await comes({'st': 'Back'});
      expect((port.keeps, told, b.requests.single.status), (1, 1, 'Back'));
      await comes({'st': 'Back', 'p': 'B' * 6000});
      expect((port.keeps, told, b.requests.single.picture), (2, 2, 'B' * 6000));
      expect(port.list, contains('B' * 6000));
      // Every other word a request says.
      final others = <Map<String, Object?>>[
        {'n': 'Maya Lin'},
        {'b': 'Painter'},
        {'l': {'github': 'maya'}},
        {'cx': {'np': 'galaxy'}},
        {'pay': 'ab' * 16},
      ];
      var says = <String, Object?>{'st': 'Back', 'p': 'B' * 6000};
      for (final (i, more) in others.indexed) {
        says = {...says, ...more};
        await comes(says);
        await comes(says);
        expect((port.keeps, told), (3 + i, 3 + i), reason: 'kept once for $more');
      }
    });

    test('a request whose username couldn\'t be checked: the directory asked at each repeat, as it was, and its word kept', () async {
      port.directoryDown = true;
      await comes();
      expect((port.lookups, port.keeps, b.requests.single.check), (1, 1, ''));
      await comes();
      await comes();
      expect((port.lookups, port.keeps), (3, 1));
      port.directoryDown = false;
      await comes();
      expect((port.lookups, port.keeps, b.requests.single.checked), (4, 2, true));
      await comes();
      expect((port.lookups, port.keeps), (4, 2), reason: 'checked: not asked again');
    });

    test('a friend saying again what they look like, unchanged', () async {
      await comes();
      await b.accept(b.requests.single);
      Future<void> says(Map<String, Object?> body) async {
        port.sealed.add((from: maya.id, envelope: Envelope(kind: 'buddy', body: {'n': 'Maya', 'b': '', 'p': 'A' * 6000, 'st': 'Out', 'l': const <String, String>{}, 'cx': const <String, Object>{}, ...body})));
        await pumpEventQueue();
      }

      await says({'s': 'me'});
      port.keeps = told = 0;
      for (var i = 0; i < 12; i++) {
        await says({'s': 'me'});
      }
      _perf('background7', 'whole saves of the list for a friend\'s profile said twelve times unchanged', port.keeps, 'writes');
      expect(port.keeps, 0);
      port.keeps = told = 0;
      await says({'s': 'me', 'st': 'Back'});
      expect((port.keeps, told, b.friends.single.status), (1, 1, 'Back'));
      await says({'s': 'end'});
      expect((port.keeps, told), (2, 2));
      expect(b.all, isEmpty);
    });

    test('a change of the friends\' list on a paired computer', () async {
      final dir = Directory.systemTemp.createTempSync('uplink-test-background-'), before = Sms.calls;
      final store = DeskStore(dir, keychain: false), link = _Link(store);
      final own = _Own(_PhoneEnd(link, store, b), Directory('${dir.path}/own')..createSync());
      Sms.calls = own;
      Buddies.instance = null;
      var events = 0;
      final heard = Sms.instance.prefsChanged.stream.listen((_) => events++);
      addTearDown(() async {
        await heard.cancel();
        link.dispose();
        Buddies.instance = null;
        Sms.calls = before;
        dir.deleteSync(recursive: true);
      });
      await Buddies.instance.join(jsonEncode([_friend(1).toJson()]));
      await pumpEventQueue();
      expect(own.buddyJson, contains('friend1'));
      _perf('background7', 'the choices said to have changed for one friend changed, besides the routes read again', events, 'events');
      expect(events, 0);
    });

    test('the list kept by Buddies itself, and by anyone else, where the app has its own routes', () async {
      final dir = Directory.systemTemp.createTempSync('uplink-test-background-'), before = Sms.calls;
      final calls = StandaloneCalls(dir, keychain: false);
      await calls.load();
      Sms.calls = calls;
      Sms.standalone = true;
      var events = 0;
      final heard = Sms.instance.prefsChanged.stream.listen((_) => events++);
      addTearDown(() async {
        await heard.cancel();
        await calls.flushed();
        Sms.standalone = false;
        Sms.calls = before;
        dir.deleteSync(recursive: true);
      });
      final list = jsonEncode([_friend(1).toJson()]);
      await Sms.instance.buddiesKeep(list, quiet: true);
      await pumpEventQueue();
      expect((events, await Sms.instance.buddiesKept()), (0, list));
      await Sms.instance.buddiesKeep(list);
      await pumpEventQueue();
      expect(events, 1);
    });

    testWidgets('a friend\'s new picture is drawn in an iPhone\'s list of conversations as it comes', (tester) async {
      // Two pictures, each one pixel.
      const first = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
      const second = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
      final calls = _Phone(_Memory()), before = Sms.calls;
      await calls.load();
      Sms.calls = calls;
      Sms.standalone = true;
      Buddies.instance = null;
      final state = classicListState();
      // As lib/main.dart has it.
      final heard = Sms.instance.prefsChanged.stream.listen((_) => state.reload());
      addTearDown(() {
        heard.cancel();
        calls.close();
        Buddies.instance = null;
        Sms.standalone = false;
        Sms.calls = before;
      });
      final seat = AppCore();
      Buddies.instance.sitIn(seat);
      Future<void> looks(String picture) async {
        await seat.running.personSaid(from: _friend(1).id, kind: 'buddy', body: jsonEncode({'s': 'me', 'p': picture}), sealed: true);
        await tester.pump();
      }

      List<String> drawn() => [
            for (final i in tester.widgetList<Image>(find.descendant(of: find.byType(ConversationRow), matching: find.byType(Image))))
              if (i.image case ResizeImage(imageProvider: MemoryImage(:final bytes)) || MemoryImage(:final bytes)) base64Encode(bytes),
          ];

      await Buddies.instance.join(jsonEncode([_friend(1, picture: first).toJson()]));
      await calls.chats.textIn('@friend1', 'Hello', DateTime.now().millisecondsSinceEpoch);
      await pumpScreen(tester, await loadSheet(tester), const ConversationsScreen(), state);
      expect(find.text('Friend 1'), findsOneWidget);
      expect(drawn(), [first]);
      await looks(second);
      await settle(tester);
      expect(drawn(), [second]);
    });
  });
}

/// Uplink's relays, none of them answering.
class _Down extends OfficialRelays {
  _Down(void Function() asked, this._round)
      : super(ask: (r) async {
          asked();
          return null;
        });
  final void Function() _round;

  @override
  Future<void> forSelection() {
    _round();
    return refresh();
  }
}
