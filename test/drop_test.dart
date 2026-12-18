import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

import 'support/list_harness.dart';

bool yes() => true;

void main() {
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
    final bytes = File('plugins/$id/$id.uplinkplugin').readAsBytesSync();
    test(
      '$label is versioned, requires review and cannot select the other feature',
      () {
        expect(parsePack(bytes, appVersion: '0.14.5').pack, isNull);
        final manifest = parsePack(
          bytes,
          appVersion: '0.14.6',
          submission: true,
        ).pack!;
        expect(manifest.name, label);
        expect(
          manifest.core,
          pin ? CoreFeature.sharelocation : CoreFeature.drop,
        );
        expect(manifest.rules.sections, isEmpty);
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
