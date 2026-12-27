// Drop and Share Location from end to end (lib/drop/): the panel, the sealed parcel and its receipt, and the plugin
// packages that switch each on. Forged, late, replayed and oversized parcels are refused.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/drop/host.dart';
import 'package:ghost_messaging/drop/screen.dart';
import 'package:ghost_messaging/drop/street_map.dart';
import 'package:ghost_messaging/drop/wire.dart';
import 'package:ghost_messaging/files/files_store.dart';
import 'package:ghost_messaging/friends/file_card.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/plugin.dart';
import 'package:ghost_messaging/plugins/registry.dart';

import '../support/plugin_modules.dart';
import '../support/list_harness.dart';

bool yes() => true;

// No user account or real clipboard participates in these panel tests.
class _Parcel extends Parcel {
  _Parcel(Json data, bool location) : super('fixture', data, location, yes);
  @override
  String get from => 'Demo recipient';
}

class _PanelHost extends Fake with ChangeNotifier implements Transfers {
  @override
  String get me => 'fixture';
  @override
  Future<String?> Function()? armed;
  final recent = <Parcel>[];
  final offers = <Json?>[];
  bool verified = false, delivered = false;
  @override
  bool allowed(String peer, bool pin) => verified && peer == me && !pin;
  @override
  Future<bool> offer(
    String peer,
    Json? data,
    Permit current, {
    bool pin = false,
  }) async {
    expect(current(), isTrue);
    offers.add(data);
    return delivered;
  }

  @override
  Iterable<Parcel> inbox(bool pin) =>
      recent.where((p) => p.location == pin && p.active);
  @override
  void forget(Parcel item) {
    recent.remove(item);
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'Drop retains drafts on refusal and clears them only after the recipient confirms',
    (tester) async {
      ListPhone(const []).install();
      final host = _PanelHost();
      addTearDown(host.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      var clipboard = 'x' * 17000;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      });
      await pumpScreen(
        tester,
        await loadSheet(tester),
        TransferPanel(host: host, pin: false, permit: yes),
        AppState(),
        size: const Size(560, 900),
      );
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pump();
        await tester.pump();
      }

      await tap('Paste');
      expect(find.text('Clipboard text exceeds 16 KB.'), findsOneWidget);
      clipboard = 'Share this sample';
      await tap('Paste');
      expect(find.text(clipboard), findsOneWidget);
      await tap('Send to My devices');
      expect(host.offers, isEmpty);
      expect(find.textContaining('verify the safety number'), findsOneWidget);
      host.verified = true;
      await tap('Send to My devices');
      expect(find.textContaining('No confirmation.'), findsOneWidget);
      expect(find.text(clipboard), findsOneWidget);
      host.delivered = true;
      await tap('Send to My devices');
      expect(host.offers, [
        {'text': clipboard},
        {'text': clipboard},
      ]);
      expect(find.text('Received by My devices'), findsOneWidget);
      expect(find.text(clipboard), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final pin in [true, false]) {
    testWidgets(
      'received ${pin ? 'area' : 'link'} is copied on request and forgotten on dismissal',
      (tester) async {
        ListPhone(const []).install();
        final host = _PanelHost();
        addTearDown(host.dispose);
        const point = Pin(41, 15, area: true);
        const url = 'https://example.org/test';
        final shown = pin ? point.label : url;
        host.recent.add(_Parcel(pin ? point.json : {'text': url}, pin));
        final copied = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
            }
            return null;
          },
        );
        await pumpScreen(
          tester,
          await loadSheet(tester),
          TransferPanel(host: host, pin: pin, permit: yes),
          AppState(),
          size: const Size(560, 1100),
        );
        expect(find.text(pin ? 'Shared area' : 'Link'), findsOneWidget);
        expect(find.text(shown), findsOneWidget);
        expect(find.byType(StreetMap), findsNothing);
        expect(copied, isEmpty);
        await tester.tap(find.text('Copy'));
        await tester.pump();
        expect(copied, [shown]);
        await tester.tap(find.bySemanticsLabel('Dismiss'));
        await tester.pump();
        expect(host.recent, isEmpty);
        expect(find.text(shown), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'a street map explains the polar limit and respects withdrawn permission',
    (tester) async {
      final sheet = await loadSheet(tester);
      final app = AppState();
      Pin? picked;
      Future<void> show(Pin pin) => pumpScreen(
        tester,
        sheet,
        StreetMap(pin: pin, current: () => false, onPick: (p) => picked = p),
        app,
      );
      await show(const Pin(-86, 12));
      expect(find.text('Street maps stop at 85° latitude.'), findsOneWidget);
      await show(const Pin(20, 10));
      expect(find.text('Street maps stop at 85° latitude.'), findsNothing);
      await tester.tapAt(
        tester.getCenter(find.byType(StreetMap)) + const Offset(40, 60),
      );
      await tester.pump(const Duration(milliseconds: 450));
      expect(picked, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  final a = randomId(), b = randomId(), phone = randomId(), pc = randomId();
  late TransferWire left, right;
  late List<Json> seen, got;
  late int now;
  late bool on;
  late int clipboardReads;
  const message = 'https://example.test/sample-private-text';
  void connect({
    bool pin = false,
    bool own = false,
    bool? otherPin,
    void Function(Json)? intercept,
  }) {
    seen = [];
    got = [];
    now = 100000;
    on = true;
    clipboardReads = 0;
    final receiver = own ? a : b;
    left = TransferWire(
      account: a,
      device: phone,
      location: pin,
      permit: () => on,
      now: () => now,
      send: (peer, p) async {
        seen.add(p);
        intercept?.call(p);
        await right.receive(a, p, yes);
        return true;
      },
      accept: (id, data, pulled) => got.add(data),
    );
    right = TransferWire(
      account: receiver,
      device: pc,
      location: otherPin ?? pin,
      permit: () => on,
      now: () => now,
      send: (peer, p) async {
        seen.add(p);
        await left.receive(receiver, p, yes);
        return true;
      },
      accept: (id, data, pulled) => got.add(data),
      clipboard: () async {
        clipboardReads++;
        return message;
      },
    );
    addTearDown(() {
      left.close();
      right.close();
    });
  }

  test(
    'encrypted text and file keys require fresh recipient challenge and authenticated receipt',
    () async {
      connect();
      expect(await left.offer(b, {'text': message}, yes), isTrue);
      expect(got.single['text'], message);
      expect(jsonEncode(seen), isNot(contains(message)));
      expect(seen.map((m) => m['op']), ['offer', 'ready', 'data', 'got']);
      for (final p in seen.toList()) {
        await right.receive(a, p, yes);
      }
      expect(got, hasLength(1));
      final file = SpaceFile(
        id: randomId(),
        name: 'sample-private-image.jpg',
        size: 123,
        mime: 'image/jpeg',
        sha: 'ab' * 32,
        key: Uint8List(32),
        prefix: Uint8List(8),
        by: a,
        byName: '',
        at: 0,
      );
      final card = FileCard(seed: 'ef' * 32, files: [file]);
      expect(await left.offer(b, {'files': card.toJson()}, yes), isTrue);
      expect(FileCard.fromJson(got.last['files'])!.files.first.name, file.name);
      expect(jsonEncode(seen), isNot(contains(file.name)));
      expect(jsonEncode(seen), isNot(contains(card.seed)));
    },
  );
  test('only the rounded center is in an area parcel', () async {
    connect(pin: true);
    final pin = const Pin(37.79549, -122.39370).rounded(true);
    expect(await left.offer(b, pin.json, yes), isTrue);
    expect(got.single, {'lat': 37.8, 'lon': -122.39, 'area': true});
    expect(jsonEncode(seen), isNot(contains('-122.39')));
    expect(await left.offer(a, pin.json, yes), isFalse);
    expect(await left.offer(b, {'text': message}, yes), isFalse);
    for (final invalid in [
      {'lat': 37.79549, 'lon': -122.39, 'area': true},
      {'lat': double.nan, 'lon': 3, 'area': false},
      {'lat': 0, 'lon': 181, 'area': false},
      {'lat': 0, 'lon': 1, 'area': true, 'url': 'https://example.test'},
    ]) {
      expect(Pin.parse(invalid), isNull);
    }
  });
  test(
    'clipboard requests stay on the account and cannot be replayed',
    () async {
      connect(own: true);
      expect(await left.offer(b, null, yes), isFalse);
      expect(await left.offer(a, null, yes), isTrue);
      expect(got.single, {'text': message});
      expect(jsonEncode(seen), isNot(contains(message)));
      await right.receive(a, seen.first, yes);
      await right.receive(b, {...seen.first, 'id': randomId()}, yes);
      expect(clipboardReads, 1);
    },
  );
  for (final attack in [
    'tamper',
    'retarget',
    'late',
    'disabled',
    'cross-feature',
  ]) {
    test('rejects $attack before delivery', () async {
      connect(
        otherPin: attack == 'cross-feature',
        intercept: (p) {
          if (p['op'] != 'data') return;
          switch (attack) {
            case 'tamper':
              p['box'] = base64Encode(Uint8List(48));
            case 'retarget':
              p['to'] = randomId();
            case 'late':
              now += 30000;
            case 'disabled':
              on = false;
          }
        },
      );
      final pending = left.offer(b, {'text': message}, yes);
      await Future<void>.delayed(Duration.zero);
      expect(seen.map((p) => p['op']), contains('data'));
      expect(got, isEmpty);
      left.close();
      expect(await pending, isFalse);
    });
  }
  test(
    'safety limits refuse malformed files, oversized text and disabled sends',
    () async {
      connect();
      expect(await left.offer(b, {'files': {}}, yes), isFalse);
      expect(await left.offer(b, {'text': 'é' * 9000}, yes), isFalse);
      expect(await left.offer(b, {'text': message}, () => false), isFalse);
      expect(seen, isEmpty);
    },
  );

  for (final pin in [true, false]) {
    final id = pin ? 'sharelocation' : 'drop';
    final label = pin ? 'Share Location' : 'Drop';
    final bytes = coreBytes(id);
    test(
      '$label is versioned, requires review and cannot select the other feature',
      () {
        expect(parsePack(bytes, appVersion: '0.14.5').pack, isNull);
        final result = parsePack(
          bytes,
          appVersion: '0.14.6',
          submission: true,
        );
        expect(result.errors.map((e) => e.message), isEmpty);
        final manifest = result.pack!;
        expect(manifest.name, label);
        expect(
          manifest.core,
          pin ? CoreFeature.sharelocation : CoreFeature.drop,
        );
        expect(manifest.rules.sections, isEmpty);
        expect(manifest.permissions, isEmpty);
        expect(manifest.json['permissions'], ['core.$id']);
        final other = pin ? 'drop' : 'sharelocation';
        final crossed = parsePackJson(
          {...manifest.json, 'permissions': ['core.$other']},
          appVersion: '0.14.6',
          submission: true,
        );
        expect(crossed.pack, isNull);
        expect(crossed.errors.map((e) => e.code), contains('bad_core'));
        final old = PluginRegistry.instance;
        addTearDown(() => PluginRegistry.instance = old);
        final p = PackPlugin(manifest, source: PluginSource.reviewed);
        PluginRegistry.instance = PluginRegistry([p]);
        expect(transferPlugin(AppState(), location: pin), isNull);
      },
    );
    testWidgets(
      '$label opens without GPS, map requests or clipboard reads at phone width',
      (tester) async {
        ListPhone(const []).install();
        final app = AppState();
        final sheet = await loadSheet(tester);
        final host = Transfers.bind(app, (_) {});
        addTearDown(host.dispose);
        await pumpScreen(
          tester,
          sheet,
          TransferPanel(host: host, pin: pin, permit: yes),
          app,
          size: const Size(350, 800),
          theme: 'dark',
        );
        expect(find.text(label), findsWidgets);
        expect(find.byType(StreetMap), findsNothing);
        expect(host.armed, isNull);
        if (pin) {
          await tester.enterText(find.byType(EditableText).first, '91, -122');
          await tester.tap(find.text('Set'));
          await tester.pump();
          expect(
            find.textContaining('Use latitude, longitude.'),
            findsOneWidget,
          );
          await tester.enterText(find.byType(EditableText).first, '86, 0');
          await tester.tap(find.text('Set'));
          await tester.pump();
          await tester.tap(find.text('Load street map'));
          await tester.pump();
          expect(
            find.text('Street maps stop at 85° latitude.'),
            findsOneWidget,
          );
          await tester.tap(find.text('Hide map'));
          await tester.pump();
          expect(find.byType(StreetMap), findsNothing);
          await tester.enterText(
            find.byType(EditableText).first,
            '37.79549, -122.39370',
          );
          await tester.tap(find.text('Set'));
          await tester.pump();
          await tester.tap(find.text('Area'));
          await tester.pump();
          expect(find.text('37.80, -122.39'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        host.dispose();
      },
    );
  }
}
