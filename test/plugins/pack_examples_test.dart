// The example plugins in docs/plugins, a submodule, checked against the hashes in tool/ci/plugin-examples.json. Where
// one replaces an older package in test/fixtures/packs, its rules and settings must be the same.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:uplink_plugin_kit/sdk.dart' show starterBoard, starterMusic, starterTool, migratePack;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async => null,
    );
  });
  final examples = Directory('docs/plugins/examples');
  PackParse parse(String path) => parsePack(File(path).readAsBytesSync(), appVersion: '0.14.4');

  group('SDK examples', () {
    setUpAll(() {
      expect(examples.existsSync(), isTrue, reason: 'Run make examples at the repository root to fetch the pinned plugin examples.');
    });

    test('all example files load and round trip with the same signature payload', () {
      final files = examples.listSync().whereType<File>().where((f) => f.path.endsWith('.uplinkplugin'));
      final expected = (jsonDecode(File('tool/ci/plugin-examples.json').readAsStringSync()) as Map).cast<String, String>();
      expect(expected, isNotEmpty);
      final ids = <String>{};
      for (final file in files) {
        final checked = parse(file.path);
        expect(checked.errors, isEmpty, reason: file.path);
        final pack = checked.pack!;
        expect(pack.portable, isTrue);
        expect(ids.add(pack.id), isTrue);
        expect(file.uri.pathSegments.last, '${pack.id}.uplinkplugin');
        expect(checked.sha256, expected[file.uri.pathSegments.last], reason: file.path);
        expect(parsePack(checked.canonical!, appVersion: '0.14.4').sha256, checked.sha256);
        if (pack.id == 'stagecues') expect(pack.json, starterBoard(pack.id));
        if (pack.id == 'listeningroom') expect(pack.json, starterMusic(pack.id));
        if (pack.id == 'roundtable') expect(pack.json, starterTool('roundtable'));
      }
      expect(ids.map((id) => '$id.uplinkplugin'), unorderedEquals(expected.keys));
    });

    for (final name in ['bills', 'parcels', 'myturn']) {
      test('$name preserves every legacy rule and setting, and adds a computed card', () {
        final file = '$name.uplinkplugin';
        final legacy = parse('test/fixtures/packs/$file').pack!;
        final upgraded = parse('docs/plugins/examples/$file').pack!;
        final expected = migratePack(legacy);
        final messages = (upgraded.json['rules'] as Map)['messages'] as Map;
        expect(upgraded.json, {
          ...expected,
          'permissions': [...expected['permissions'] as List, 'ui.card'],
          'rules': {
            'messages': {...legacy.json['rules'] as Map, 'compute': messages['compute'], 'card': 'summary'},
          },
        });
        for (final sample in packSamples) {
          final old = tryPack(legacy, text: sample.text, switchesOn: true);
          final now = tryPack(upgraded, text: sample.text, switchesOn: true);
          expect({...now.tags}..remove('summary'), old.tags);
          expect(now.section, old.section);
          expect(now.incoming, old.incoming);
          expect(now.actions, old.actions);
          expect(now.row?.value, old.row?.value);
        }
      });
    }
    test('cards run code on message details, separately from filing', () {
      String? card(String id, String text) => tryPack(parse('docs/plugins/examples/$id.uplinkplugin').pack!, text: text).card;
      expect(card('parcels', 'Your parcel has shipped! Tracking number: abcd12345678'), 'Tracking · ABCD12345678');
      expect(card('bills', r'Your bill is ready. Amount due: $45.20'), r'Amount due · $45.20');
      expect(card('myturn', 'Your table is ready. Return within 10 minutes.'), 'Hold time · 10 min');
      expect(card('myturn', 'Your table is ready. Return within 10 minutes. Login code 482913.'), isNull);
      expect(card('parcels', 'A question about tomorrow'), isNull);
    });
  });
}
