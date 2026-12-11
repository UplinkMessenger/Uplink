import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/kit/settings_css.dart';
import 'package:ghost_messaging/looks.dart';
import 'package:ghost_messaging/main.dart' show InkOverrides, ghostTypography;
import 'package:ghost_messaging/ui/automod_screens.dart';
import 'package:ghost_messaging/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_ai.dart';
import 'package:ghost_messaging/automod/automod_signed.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:glacier/glacier.dart';

/// The automod (lib/automod/; Matt, 2026-12-11: "building in an Automod into our circles and the SDK to prevent hate
/// speech, racism, bad usernames ... avoid flagging every message but it should be trusted to block most").
///
/// Its engine is the SDK's Dart one, copied (uplink-sdk dart/lib/src/automod.dart), and answers the SDK's shared
/// cases (test/automod_vectors.json, a copy of uplink-sdk vectors/automod.json) as every Uplink library must; the
/// relay's copy is the same file. The hub is stood in for as in hangout_test, keeping what the relay keeps.
class _Hub {
  final Map<String, Map<String, _Route>> rooms = {};

  /// Kept as the relay keeps them for whoever joins later (relay/lib/hub.dart keptFor), each from who sent it: what a
  /// room says to be kept (a message, an edit, a deletion, a vote, the roster, the description, the pin), told apart
  /// here by opening it with [keeps], the space's key. A device's history passes on only what it wrote itself.
  final Map<String, List<({String from, Uint8List bytes})>> kept = {};
  Uint8List? keeps;
  static const keptKinds = {'msg', 'edit', 'del', 'vote', 'roster', 'about', 'pin', 'automod', 'amok'};

  void keep(String room, String from, Uint8List bytes) {
    final k = keeps, clear = k == null ? null : NetCrypto.open(k, bytes);
    if (clear == null) return;
    try {
      if (keptKinds.contains((jsonDecode(utf8.decode(clear)) as Map)['t'])) (kept[room] ??= []).add((from: from, bytes: bytes));
    } catch (_) {}
  }
}

class _Route implements VoiceRoute {
  _Route(this.hub, this.me);
  final _Hub hub;
  @override
  final String me;
  final _events = StreamController<RoomEvent>.broadcast();
  final _packets = StreamController<({String room, String from, Uint8List bytes})>.broadcast();
  final _looks = StreamController<({String room, List<String> members})>.broadcast();

  /// Everything this install sent, to see a forged packet go in.
  @override
  Future<List<String>> join(String room, String token) async {
    final r = hub.rooms[room] ??= {};
    final others = r.keys.toList();
    r[me] = this;
    for (final o in r.values) {
      if (o != this) scheduleMicrotask(() => o._events.add(RoomEvent(room, came: me)));
    }
    for (final k in [...?hub.kept[room]]) {
      scheduleMicrotask(() => _packets.add((room: room, from: k.from, bytes: k.bytes)));
    }
    return others;
  }

  @override
  void leave(String room) {
    final r = hub.rooms[room];
    r?.remove(me);
    for (final o in r?.values ?? const <_Route>[]) {
      scheduleMicrotask(() => o._events.add(RoomEvent(room, went: me)));
    }
  }

  /// Whether the relay can't be reached: what is sent throws, as HubCarrier.sendRoom does between connections.
  bool down = false;

  /// Tells this install's room it dropped out, then that it is back in with whoever is there.
  void dropAndComeBack(String room) {
    _events.add(RoomEvent(room, closed: true));
    _events.add(RoomEvent(room, members: [for (final id in hub.rooms[room]?.keys ?? const <String>[]) if (id != me) id]));
  }

  @override
  void send(String room, Uint8List bytes) {
    if (down) throw StateError('not in that room');
    hub.keep(room, me, bytes);
    for (final o in hub.rooms[room]?.values ?? const <_Route>[]) {
      if (o != this) scheduleMicrotask(() => o._packets.add((room: room, from: me, bytes: bytes)));
    }
  }

  @override
  void look(String room, String token) {}
  @override
  void unlook(String room) {}
  @override
  Stream<RoomEvent> get events => _events.stream;
  @override
  Stream<({String room, String from, Uint8List bytes})> get packets => _packets.stream;
  @override
  Stream<({String room, List<String> members})> get looks => _looks.stream;
}

class _Install {
  _Install(this.hub, this.name) : keys = NetKeys.generate();
  final _Hub hub;
  final String name;
  final NetKeys keys;
  final store = MemoryHangoutStore();
  late final route = _Route(hub, keys.id);
  String get id => keys.id;
  String get key => NetCrypto.hex(keys.public);

  HangoutRoom room(VoiceChannel c, {bool bare = false}) => HangoutRoom(channel: c, route: route, name: name, signer: KeysSigner(keys), store: store, bare: bare);
}

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}



void main() {
  final v = jsonDecode(File('test/automod_vectors.json').readAsStringSync()) as Map;

  group('the engine answers the SDK\'s cases', () {
    test('messages', () {
      for (final c in v['messages'] as List) {
        final got = automodCheck(c['text'] as String, AutomodRules.fromJson(c['rules'] ?? const {}));
        final cats = {for (final r in got.reasons) r.category}.toList()..sort();
        expect({'action': got.action.name, 'severity': got.severity, 'categories': cats}, {'action': c['action'], 'severity': c['severity'], 'categories': c['categories']}, reason: jsonEncode(c['text']));
      }
    });

    test('names', () {
      for (final c in v['names'] as List) {
        final got = automodCheckName(c['name'] as String, AutomodRules.fromJson(c['rules'] ?? const {}));
        expect(got.ok, c['ok'], reason: jsonEncode(c['name']));
        if (c['ok'] == false) expect(got.category, c['category'], reason: jsonEncode(c['name']));
      }
    });

    test('the signed rules and approval, byte for byte as the SDK writes them', () {
      final s = v['signed'] as Map, room = s['room'] as String;
      final a = SpaceAutomod.fromJson(s['rules']['packet'])!;
      expect(utf8.decode(SpaceAutomod.signedBytes(room, a.rules, a.version, a.by, a.byKey)), s['rules']['bytes']);
      expect(a.toJson(), s['rules']['packet']);
      final roster = Roster.first(a.byKey);
      expect(a.trustedFor(room, roster), isTrue);
      expect(a.trustedFor('another-room', roster), isFalse);
      expect(a.trustedFor(room, Roster.first(NetCrypto.hex(NetKeys.generate().public))), isFalse, reason: 'not the owner\'s');
      final ok = AutomodApproval.fromJson(s['approval']['packet'])!;
      expect(utf8.decode(AutomodApproval.signedBytes(room, ok.id, ok.edited, ok.by, ok.byKey)), s['approval']['bytes']);
      expect(ok.toJson(), s['approval']['packet']);
      expect(ok.signedIn(room), isTrue);
      expect(ok.signedIn('another-room'), isFalse);
    });

    test('the relay\'s copy is this one', () {
      for (final f in ['automod.dart', 'automod_lexicon.dart']) {
        expect(File('relay/lib/automod/$f').readAsStringSync(), File('lib/automod/$f').readAsStringSync(), reason: f);
      }
    });
  });

  group('in a space', () {
    late _Hub hub;
    late _Install owner, ann, bob, cat;
    late VoiceChannel channel;

    setUp(() {
      hub = _Hub();
      owner = _Install(hub, 'Matt');
      ann = _Install(hub, 'Ann');
      bob = _Install(hub, 'Bob');
      cat = _Install(hub, 'Cat');
      channel = VoiceChannel.make('Friday hang', owner: owner.key);
      hub.keeps = Uint8List.fromList(channel.key);
    });

    List<String> texts(HangoutRoom r) => [for (final m in r.messages) m.text];

    test('blocked is never sent; held waits for the owner, who lets it through for everyone, a latecomer too', () async {
      final o = owner.room(channel), a = ann.room(channel), b = bob.room(channel);
      for (final r in [o, a, b]) {
        await r.open();
      }
      await _settle();

      expect(a.automodRefuses('n1gg3r')?.reasons.first.category, 'slur');
      expect(a.send('n1gg3r'), isFalse, reason: 'blocked: not sent');
      await _settle();
      expect(texts(b), isNot(contains('n1gg3r')));
      expect(o.reviewable, isEmpty, reason: 'nothing went to be held');

      expect(a.send('you are a stupid bitch'), isTrue, reason: 'held: sent, and waits');
      await _settle();
      expect(texts(a), contains('you are a stupid bitch'), reason: 'its writer sees it');
      expect(a.heldOwn, hasLength(1));
      expect(texts(b), isNot(contains('you are a stupid bitch')), reason: 'another member isn\'t shown it');
      expect(b.mayReview, isFalse);
      expect(b.reviewable, isEmpty);
      expect(o.mayReview, isTrue);
      expect(o.reviewable.single.verdict.reasons.first.category, 'harassment');

      expect(await o.approve(o.reviewable.single), isTrue);
      await _settle();
      expect(texts(b), contains('you are a stupid bitch'), reason: 'let through for everyone');
      expect(o.reviewable, isEmpty);
      expect(a.heldOwn, isEmpty, reason: 'no longer marked held for its writer');

      // Someone who comes later is handed the message and its approval, as the relay kept them.
      final c = cat.room(channel);
      await c.open();
      await _settle();
      expect(texts(c), contains('you are a stupid bitch'));
      expect(c.heldMessages, isEmpty);
    });

    test('a member\'s own approval stands in nobody\'s way: the owner\'s counts all the same', () async {
      final o = owner.room(channel), a = ann.room(channel), b = bob.room(channel);
      for (final r in [o, a, b]) {
        await r.open();
      }
      await _settle();
      expect(a.send('you are a stupid bitch'), isTrue);
      await _settle();
      final id = b.heldMessages.single.message.id;

      // Ann signs one for her own message, edited far in the future, and says it as the app would.
      final forged = await AutomodApproval.sign(channel.chatRoom, id, 1 << 52, ann.id, ann.keys.public, KeysSigner(ann.keys).sign);
      ann.route.send(channel.chatRoom, NetCrypto.seal(channel.key, utf8.encode(jsonEncode({'t': 'amok', 'a': forged.toJson()}))));
      await _settle();
      expect(b.heldMessages, hasLength(1), reason: 'hers doesn\'t count');

      expect(await o.approve(o.reviewable.single), isTrue);
      await _settle();
      expect(texts(b), contains('you are a stupid bitch'), reason: 'the owner\'s does');
    });

    test('an admin\'s rules heard before the roster that makes them one are taken with it; a member\'s own never', () async {
      final o = owner.room(channel), a = ann.room(channel), b = bob.room(channel);
      for (final r in [o, a, b]) {
        await r.open();
      }
      await _settle();
      Future<void> say(_Install who, AutomodRules rules, int version) async {
        final signed = await SpaceAutomod.sign(channel.chatRoom, rules, version, who.id, who.keys.public, KeysSigner(who.keys).sign);
        who.route.send(channel.chatRoom, NetCrypto.seal(channel.key, utf8.encode(jsonEncode({'t': 'automod', 'a': signed.toJson()}))));
        await _settle();
      }

      // Bob's own, far ahead; then Cat's, before she is an admin.
      await say(bob, const AutomodRules(level: AutomodLevel.off), 1000000);
      await say(cat, const AutomodRules(level: AutomodLevel.strict), 1);
      expect(a.automod.level, AutomodLevel.standard, reason: 'neither trusted yet');
      expect(await o.setRole(cat.id, Role.admin), isTrue);
      await _settle();
      expect(a.automod.level, AutomodLevel.strict, reason: 'Cat\'s, now she is an admin');
    });

    test('a message changed into one the automod holds is taken out of sight; a held one changed into a fine one is shown', () async {
      final o = owner.room(channel), a = ann.room(channel), b = bob.room(channel);
      for (final r in [o, a, b]) {
        await r.open();
      }
      await _settle();
      expect(a.send('see you friday'), isTrue);
      await _settle();
      final sent = a.messages.last;
      expect(a.edit(sent, 'i know where you live'), isTrue, reason: 'held, not blocked: changed');
      await _settle();
      expect(texts(b), isNot(contains('i know where you live')));
      expect(texts(b), isNot(contains('see you friday')), reason: 'not left as it was either');
      expect(o.reviewable.single.message.text, 'i know where you live');
      expect(a.edit(a.messages.last, 'see you saturday'), isTrue);
      await _settle();
      expect(texts(b), contains('see you saturday'));
      expect(o.reviewable, isEmpty);
      // Changed into what is blocked (a death threat is): not changed at all.
      expect(a.edit(a.messages.last, 'kys'), isFalse);
      expect(a.edit(a.messages.last, 'i will kill you'), isFalse);
    });

    test('the owner removes a held message: gone for everyone; a moderator lets through only those below them', () async {
      final o = owner.room(channel), a = ann.room(channel), b = bob.room(channel);
      for (final r in [o, a, b]) {
        await r.open();
      }
      await _settle();
      expect(await o.setRole(bob.id, Role.moderator), isTrue);
      await _settle();
      expect(b.mayReview, isTrue);
      expect(a.send('i know where you live'), isTrue);
      await _settle();
      expect(b.reviewable, hasLength(1), reason: 'a moderator reviews a member\'s');
      expect(o.dismiss(o.reviewable.single), isTrue);
      await _settle();
      expect(b.heldMessages, isEmpty, reason: 'removed everywhere');
      expect(texts(b), isNot(contains('i know where you live')));
      // A moderator's own words are never looked at.
      expect(b.send('you are a stupid bitch'), isTrue);
      await _settle();
      expect(texts(a), contains('you are a stupid bitch'));
    });

    test('an unfit name is shown as a stand-in; the owner sets the space\'s rules, signed, and only they can', () async {
      final o = owner.room(channel), a = ann.room(channel), b = bob.room(channel);
      b.name = 'xX_n1gger_Xx';
      for (final r in [o, a, b]) {
        await r.open();
      }
      await _settle();
      expect(a.present[bob.id]?.name, 'Member ${bob.id.substring(0, 4)}');
      expect(b.send('hello'), isTrue);
      await _settle();
      expect(a.messages.last.name, 'Member ${bob.id.substring(0, 4)}');

      expect(await a.setAutomod(const AutomodRules(level: AutomodLevel.off)), isFalse, reason: 'a member can\'t');
      expect(await o.setAutomod(const AutomodRules(level: AutomodLevel.strict, block: ['mixtape'])), isTrue);
      await _settle();
      expect(a.automod.level, AutomodLevel.strict);
      expect(a.automodRefuses('buy my MIXTAPES'), isNotNull, reason: 'the space\'s own word');
      expect(a.send('this is fucking great'), isTrue, reason: 'held at strict');
      await _settle();
      expect(texts(b), isNot(contains('this is fucking great')));
      // Back to standard: what it held that standard lets through is shown.
      expect(await o.setAutomod(const AutomodRules()), isTrue);
      await _settle();
      expect(texts(b), contains('this is fucking great'));
      // A latecomer is handed the rules.
      final c = cat.room(channel);
      await c.open();
      await _settle();
      expect(c.automod, const AutomodRules());
    });

    test('in a circle\'s space the circle says the rules and who moderates', () async {
      var rules = const AutomodRules();
      final o = owner.room(channel), a = ann.room(channel), b = bob.room(channel);
      for (final r in [o, a, b]) {
        r.circleAutomod = () => rules;
        r.moderates = (id) => id == cat.id;
      }
      for (final r in [o, a, b]) {
        await r.open();
      }
      await _settle();
      expect(await o.setAutomod(const AutomodRules(level: AutomodLevel.off)), isFalse, reason: 'the circle\'s list says it');
      expect(a.send('you are a stupid bitch'), isTrue);
      await _settle();
      expect(texts(b), isNot(contains('you are a stupid bitch')));
      rules = const AutomodRules(level: AutomodLevel.relaxed);
      b.automodChanged();
      expect(texts(b), contains('you are a stupid bitch'), reason: 'relaxed holds nothing');
    });

    test('a held message is kept for review across a restart', () async {
      final o = owner.room(channel), a = ann.room(channel);
      await o.open();
      await a.open();
      await _settle();
      expect(a.send('show me your tits'), isTrue);
      await _settle();
      expect(o.reviewable, hasLength(1));
      await o.close();
      final again = HangoutRoom(channel: channel, route: owner.route, name: 'Matt', signer: KeysSigner(owner.keys), store: owner.store);
      expect(again.reviewable.single.message.text, 'show me your tits');
    });
  });

  group('its screens', () {
    late TokenSheet sheet;

    setUpAll(() async {
      final loader = FontLoader('Inter Variable')..addFont(File('assets/fonts/InterVariable-latin.ttf').readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
      await loader.load();
      sheet = await loadTokenSheet(more: const ['assets/css/ink.css', 'assets/css/app.css']);
      installSettingsStyles(sheet);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    });

    /// [child] as a page of the app, with a navigator under it and somewhere for its toasts.
    Future<void> page(WidgetTester tester, Widget child, {String theme = 'light'}) async {
      tester.view.physicalSize = const Size(390, 800) * 2.0;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final app = AppState()
        ..setTheme(theme)
        ..setLook(Look.ghost);
      await tester.pumpWidget(AppScope(
        state: app,
        child: WidgetsApp(
          key: ValueKey('page-$theme-${identityHashCode(child)}'),
          color: const Color(0xFF4F5BD5),
          debugShowCheckedModeBanner: false,
          builder: (context, nav) => GlacierTheme(
            sheet: sheet,
            attrs: ghostAttrs(app, 'mobile'),
            typography: ghostTypography('noto'),
            child: InkOverrides(child: GlacierToastProvider(child: Builder(builder: (context) => ColoredBox(color: context.tokens.color('glacier-bg'), child: nav!)))),
          ),
          onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (context, _, _) => child),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('a space\'s automod: what it held, let through from the list for everyone; its level set by the owner', (tester) async {
      final hub = _Hub(), owner = _Install(hub, 'Matt'), ann = _Install(hub, 'Ann');
      final channel = VoiceChannel.make('Friday hang', owner: owner.key);
      hub.keeps = Uint8List.fromList(channel.key);
      late HangoutRoom o, a;
      await tester.runAsync(() async {
        o = owner.room(channel);
        a = ann.room(channel);
        await o.open();
        await a.open();
        await _settle();
        a.send('you are a stupid bitch');
        await _settle();
      });

      for (final theme in ['dark', 'light']) {
        await page(tester, SpaceAutomodScreen(room: o), theme: theme);
        expect(tester.takeException(), isNull, reason: theme);
        expect(find.text('1 HELD FOR REVIEW'), findsOneWidget);
        expect(find.text('you are a stupid bitch'), findsOneWidget);
        expect(find.text('Held · Abuse'), findsOneWidget, reason: 'why it is held');
      }

      await tester.tap(find.text('you are a stupid bitch'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.tap(find.text('Let it through').last);
      // The sheet goes, then its choice is made: signed, said, and heard back.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await _settle();
        });
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(o.reviewable, isEmpty);
      expect(a.heldOwn, isEmpty, reason: 'let through for its writer too');
      expect(find.text('Nothing is waiting'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('automod-level-strict')));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await _settle();
      });
      await tester.pump(const Duration(milliseconds: 100));
      expect(o.automod.level, AutomodLevel.strict);
      expect(a.automod.level, AutomodLevel.strict, reason: 'signed, and taken by everyone in the space');

      // Swearing blocked whatever the level does, chosen by kind: signed, and taken by everyone.
      await tester.ensureVisible(find.byKey(const ValueKey('automod-kind-profanity')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const ValueKey('automod-kind-profanity')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.tap(find.text('Blocked').last);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await _settle();
        });
      }
      expect(o.automod.kinds, {'profanity': AutomodAction.block});
      expect(a.automod.kinds, {'profanity': AutomodAction.block});
      expect(automodCheck('this is fucking great', a.automod).action, AutomodAction.block);
      expect(a.send('this is fucking great'), isFalse, reason: 'refused on the writer\'s own device');

      // A member sees the rules, and can't change them.
      await page(tester, SpaceAutomodScreen(room: a));
      expect(find.text('1 HELD FOR REVIEW'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('automod-level-off')));
      await tester.runAsync(_settle);
      expect(a.automod.level, AutomodLevel.strict);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('a moderator\'s model', () {
    test('its answer is read alike from any model', () {
      expect(automodAiRead('FINE - it quotes the word')?.call, AutomodAiCall.fine);
      expect(automodAiRead('Breaks — a slur at someone')?.why, 'a slur at someone');
      expect(automodAiRead('**UNSURE**: no context')?.call, AutomodAiCall.unsure);
      expect(automodAiRead('I think it is fine'), isNull);
      expect(LocalServerReviewer.local(Uri.parse('http://127.0.0.1:11434/v1')), isTrue);
      expect(LocalServerReviewer.local(Uri.parse('https://api.example.com/v1')), isFalse, reason: 'nothing leaves the computer');
    });
  });
}
