import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/dev/test_status.dart';
import 'package:ghost_messaging/emoji/emoji_sets.dart';
import 'package:ghost_messaging/kit/settings_kit.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/packet.dart';
import 'package:ghost_messaging/ui/settings.dart';

import 'support/direct_world.dart' show PlainCarrier;
import 'support/fake_p2p.dart';
import 'support/list_harness.dart';
import 'support/settings_actions.dart' show drawSettings, keyed;

/// What Settings costs (the sixth performance audit, batch "settings"): what a letter typed in its search reads, splits
/// and fetches, and what a message to or from a friend builds again while Settings is open. Each number is printed as
/// `PERF|<finding>|<what>|<number>|<unit>`.
void _perf(String finding, String what, num n, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$n|$unit');
}

/// A section from outside (SettingsSources) that counts what is asked of it: how often the list of sections is made,
/// its row in the list drawn, and its page read.
class _Probe {
  int made = 0, rows = 0, pages = 0;

  /// What its page says, as it stands.
  String words = 'Notice board';

  List<SettingsSection> source() {
    made++;
    return [
      SettingsSection(
        id: 'probe',
        label: 'Probe',
        icon: const SizedBox(),
        hue: 'graphite',
        group: 'preferences',
        entry: (context, model, open, selected) {
          rows++;
          return const SizedBox(height: 40);
        },
        page: (context, model) {
          pages++;
          return [
            PaneSection(title: 'Kept here', children: [SettingRow(label: words)]),
          ];
        },
      ),
    ];
  }

  void zero() => made = rows = pages = 0;
}

/// A probe among Settings' sections until the test is over.
_Probe _probe() {
  final probe = _Probe();
  SettingsSources.add(probe.source);
  addTearDown(() => SettingsSources.remove(probe.source));
  return probe;
}

/// [text] in the search over Settings' list, as it stands after a key pressed, and the frame that shows what it finds.
Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(EditableText).first, text);
  await tester.pump();
}

/// The rows the search shows, by name.
List<String> _hits(WidgetTester tester) => [for (final r in tester.widgetList<SettingsSectionRow>(find.byType(SettingsSectionRow))) r.label];

/// How many widgets were built while [during] ran.
Future<int> _built(Future<void> Function() during) async {
  var built = 0;
  debugOnRebuildDirtyWidget = (_, _) => built++;
  try {
    await during();
  } finally {
    debugOnRebuildDirtyWidget = null;
  }
  return built;
}

/// Settings as a window with room has it: the list, and the page of [id] beside it, over the one model they share.
Widget _beside(String id) => Row(children: [
      const SizedBox(width: 320, child: SettingsScreen()),
      Expanded(child: SettingsSectionScreen(id)),
    ]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('settings1: a letter typed in Settings\' search', () {
    setUp(() => ListPhone([]).install());

    testWidgets('the emoji fonts it asks for, and their bytes', (tester) async {
      final prior = ensureEmojiFont;
      final asked = <String>[];
      ensureEmojiFont = (family) async => asked.add(family);
      addTearDown(() => ensureEmojiFont = prior);
      int bytes(Iterable<String> families) => families.fold(0, (n, f) => n + File(emojiFontAssets[f]!).lengthSync());

      await drawSettings(tester, const SettingsScreen());
      expect(asked, isEmpty, reason: 'the list alone asks for none');
      await _type(tester, 'n');
      _perf('settings1', 'emoji fonts asked for by the first letter typed', asked.length, 'fonts');
      _perf('settings1', 'bytes of the emoji fonts asked for by the first letter typed', bytes(asked.toSet()), 'bytes');
      _perf('settings1', 'of those, beyond the set a browser has fetched as it started', bytes(asked.toSet()..remove(browserEmojiFamily)), 'bytes');

      // The page itself asks for every set it shows a sample of, as it is opened.
      asked.clear();
      await tester.pumpWidget(const SizedBox());
      await drawSettings(tester, const SettingsSectionScreen('emoji'));
      expect(asked.toSet(), emojiFontAssets.keys.toSet());
    });

    testWidgets('the times it asks CI for test results, in developer mode', (tester) async {
      var asked = 0;
      TestStatusStore.instance.seed(TestStatus.none);
      TestStatusStore.fetch = (url, limit) async {
        asked++;
        return null;
      };
      addTearDown(() {
        TestStatusStore.fetch = TestStatusStore.fetchUnlessTesting;
        TestStatusStore.instance.seed(null);
      });
      final app = AppState()..setFlag('dev_mode', true);

      await drawSettings(tester, const SettingsScreen(), app: app);
      expect(asked, 0, reason: 'the list alone asks nothing');
      await _type(tester, 'n');
      await settle(tester);
      expect(_hits(tester), isNotEmpty);
      _perf('settings1', 'CI fetches started by the first letter typed, in developer mode', asked, 'fetches');

      // The page asks once, as it is opened, and not again as it is drawn again.
      TestStatusStore.instance.seed(TestStatus.none);
      asked = 0;
      await tester.pumpWidget(const SizedBox());
      await drawSettings(tester, const SettingsSectionScreen('tests'), app: app);
      expect(asked, 1);
      app.set('anything', 'x');
      await settle(tester);
      expect(asked, 1);
    });

    testWidgets('the pages read and the words split, for five letters', (tester) async {
      final probe = _probe();
      await drawSettings(tester, const SettingsScreen());
      probe.zero();
      final splits = <int>[];
      for (final q in ['n', 'no', 'not', 'noti', 'notif']) {
        final before = settingsWordSplits;
        await _type(tester, q);
        splits.add(settingsWordSplits - before);
        expect(_hits(tester), isNotEmpty);
      }
      expect(_hits(tester), contains('Notifications'));
      _perf('settings1', 'times each page is read to type a five-letter word', probe.pages, 'reads');
      _perf('settings1', 'times words are split for the first letter typed', splits.first, 'splits');
      _perf('settings1', 'times words are split for the fifth letter typed', splits.last, 'splits');
    });

    testWidgets('how long a further letter takes (noisy)', (tester) async {
      await drawSettings(tester, const SettingsScreen());
      await _type(tester, 'noti');
      final took = <int>[];
      for (var i = 0; i < 60; i++) {
        final watch = Stopwatch()..start();
        await _type(tester, i.isEven ? 'notif' : 'noti');
        took.add(watch.elapsedMicroseconds);
      }
      took.sort();
      _perf('settings1', 'a further letter typed, and the frame that shows what it finds (median of 60, noisy)', took[30], 'us');
    });
  });

  group('settings2: a message to or from a friend while Settings is open', () {
    testWidgets('what a hundred of them build again', (tester) async {
      ListPhone([]).install();
      final probe = _probe();
      await drawSettings(tester, _beside('probe'), desktop: true, size: const Size(1200, 900));
      expect(find.text('Notice board'), findsOneWidget);
      probe.zero();
      final built = await _built(() async {
        for (var i = 0; i < 100; i++) {
          Net.instance.routesUsed.value++;
          await tester.pump();
        }
      });
      _perf('settings2', 'times the open page is made for 100 packets to or from friends', probe.pages, 'builds');
      _perf('settings2', 'times Settings\' list is made for 100 packets to or from friends', probe.rows, 'builds');
      _perf('settings2', 'times the list of sections is put together for 100 packets to or from friends', probe.made, 'lists');
      _perf('settings2', 'widgets built for 100 packets to or from friends, a page of one row open', built, 'widgets');
    });

    testWidgets('what one builds again beside a page of the app\'s own', (tester) async {
      ListPhone([]).install();
      final probe = _probe();
      await drawSettings(tester, _beside('appearance'), desktop: true, size: const Size(1200, 900));
      probe.zero();
      final built = await _built(() async {
        Net.instance.routesUsed.value++;
        await tester.pump();
      });
      _perf('settings2', 'widgets built for one packet to or from a friend, with Appearance open', built, 'widgets');
      probe.zero();
      Net.instance.direct.value++;
      await tester.pump();
      _perf('settings2', 'times the list of sections is put together each time Settings is told to draw again, with Appearance open', probe.made, 'lists');
    });

    group('over routes set up as the app sets them up', () {
      final me = NetKeys.generate(), sam = NetKeys.generate();
      final key = NetCrypto.netKey(NetCrypto.conversationKey(me, sam.public)!);
      late Map<String, String> secrets;

      setUp(() {
        secrets = {};
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
          final a = call.arguments is Map ? call.arguments as Map : const {};
          switch (call.method) {
            case 'netIdentity':
              return {'id': me.id, 'key': base64Encode(me.public)};
            case 'netSign':
              return NetCrypto.sign(me, (a['message'] as List).cast<int>());
            case 'netPeers':
              return [
                {'id': sam.id, 'address': '@sam', 'key': key},
              ];
            case 'buddiesKept':
              return jsonEncode([
                {'u': 'sam', 'i': sam.id, 'k': base64Encode(sam.public), 's': 'yes'},
              ]);
            case 'netSmsDrain':
              return const <Object>[];
            case 'secretKeep':
              final value = '${a['value'] ?? ''}';
              value.isEmpty ? secrets.remove('${a['name']}') : secrets['${a['name']}'] = value;
              return null;
            case 'secretRead':
              return secrets['${a['name']}'];
          }
          return null;
        });
      });
      tearDown(() async {
        await Net.instance.shutdown();
        Net.p2pNode = null;
      });

      /// How often a model tells its pages to draw again while [texts] texts go to Sam by the relay.
      Future<int> told(AppState app, int texts) async {
        final model = SettingsModel(app)..start(readPhone: false);
        addTearDown(model.dispose);
        await pumpEventQueue();
        var told = 0;
        model.addListener(() => told++);
        for (var i = 0; i < texts; i++) {
          await Net.instance.send(Net.instance.byId(sam.id)!, Envelope(kind: 'text', body: {'t': 'hello $i'}), only: {'hub'});
        }
        await pumpEventQueue();
        return told;
      }

      test('how often texts to a friend tell Settings to draw again', () async {
        final app = AppState();
        await Net.instance.start(app, carriers: [PlainCarrier('hub')]);
        await Net.instance.send(Net.instance.byId(sam.id)!, Envelope(kind: 'text'), only: {'hub'});
        expect(Net.instance.board!.used, isNotEmpty);
        _perf('settings2', 'times 50 texts to a friend tell Settings to draw again', await told(app, 50), 'times');
      });

      test('how often they do with Direct on, whose ledger is told of each too', () async {
        Net.p2pNode = FakeP2pMesh().node;
        final app = AppState()..set(Net.directName, 'on');
        await Net.instance.start(app, carriers: [PlainCarrier('hub')]);
        for (var i = 0; i < 400 && !(Net.instance.p2p!.loaded && Net.instance.p2p!.card != null && Net.instance.ledger!.loaded); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await Net.instance.send(Net.instance.byId(sam.id)!, Envelope(kind: 'text'), only: {'hub'});
        final before = Net.instance.direct.value;
        final all = await told(app, 50);
        expect(Net.instance.ledger!.sentTo(sam.id), hasLength(51));
        _perf('settings2', 'times 50 texts to a friend tell Settings to draw again, with Direct on', all, 'times');
        _perf('settings2', 'of those, by way of Direct\'s own news (the ledger)', Net.instance.direct.value - before, 'times');
      });

      testWidgets('Lately shows the route a packet came by as it comes', (tester) async {
        final app = AppState();
        await tester.runAsync(() async {
          await Net.instance.start(app, carriers: [PlainCarrier('hub'), PlainCarrier('sms')]);
          await Net.instance.send(Net.instance.byId(sam.id)!, Envelope(kind: 'text', ack: false), only: {'hub'});
        });
        await drawSettings(tester, const SettingsSectionScreen('routes-lately'), app: app, size: const Size(412, 1400));
        String said() => tester.widgetList<Text>(find.descendant(of: keyed('used-${sam.id}'), matching: find.byType(Text))).last.data!;
        expect(said(), 'Last sent by Relay server, just now; nothing has come lately.');
        for (final route in ['sms', 'hub']) {
          await tester.runAsync(() async {
            (Net.instance.board!.carrier(route)! as PlainCarrier).take(Packet.wrap(from: sam.id, sealed: true, payload: NetCrypto.seal(key, Envelope(kind: 'text', ack: false).encode())));
            for (var i = 0; i < 400 && Net.instance.board!.used[sam.id]?.cameBy != route; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
            }
          });
          await tester.pump();
          expect(said(), 'Last sent by Relay server, just now; last came by ${route == 'sms' ? 'SMS' : 'Relay server'}, just now.');
        }
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('Routes has its Lately row from the first message on, and no longer once what was used is forgotten', (tester) async {
        final app = AppState();
        await tester.runAsync(() => Net.instance.start(app, carriers: [PlainCarrier('hub')]));
        await drawSettings(tester, const SettingsSectionScreen('network'), app: app, size: const Size(412, 2000));
        expect(keyed('routes-people'), findsOneWidget);
        expect(keyed('routes-lately'), findsNothing);
        await tester.runAsync(() => Net.instance.send(Net.instance.byId(sam.id)!, Envelope(kind: 'text', ack: false), only: {'hub'}));
        await tester.pump();
        expect(keyed('routes-lately'), findsOneWidget);
        await tester.runAsync(() => Net.instance.forgetRoutesUsed());
        await tester.pump();
        expect(keyed('routes-lately'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    });
  });
}
