// The sixth performance audit, batch "web": what the app in a browser reads as it starts, and the effects' pictures
// every copy of the app carries, counted.
//
// Each measurement prints one line, `PERF|<finding>|<what>|<number>|<unit>`. The counts are exact.
//
// The other half of this batch is outside Dart: what a deploy has a browser download again
// (tool/ci/site_delta.test.mjs), what the build packs (tool/ci/release_pipeline.test.mjs), and the Orbit scene's
// pictures on each platform (UplinkMessenger/admin's test/pubspec_test.dart).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/effects.dart';
import 'package:ghost_messaging/standalone/chats.dart' show UsernameChats;
import 'package:ghost_messaging/standalone/standalone.dart';
import 'package:ghost_messaging/web/browser.dart';
import 'package:ghost_messaging/web/store.dart';

void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('web8: the page reads what it keeps', () {
    const state = WebStandaloneStore.stateName;

    /// What a page keeps after a while: choices, and conversations of [messages] messages in all.
    String kept({int messages = 4000}) {
      final chats = UsernameChats(save: () {}, buddies: () => const []);
      for (var i = 0; i < messages; i++) {
        chats.textOut('@friend${i % 40}', 'Message $i, about as long as a message is: see you at the station at seven?', state: 'sent');
      }
      return jsonEncode({'prefs': {'theme': 'dark'}, 'buddies': '[]', ...chats.toJson()});
    }

    /// A page starting on [store]: how often it read the record of its choices and conversations.
    Future<(StandaloneCalls, int)> start(MemoryBrowserStore store) async {
      store.reads.clear();
      final calls = StandaloneCalls.on(WebStandaloneStore(store));
      await calls.load();
      return (calls, store.reads.where((name) => name == state).length);
    }

    test('its choices and conversations, as it starts', () async {
      final text = kept();
      final store = MemoryBrowserStore();
      // The first visit: nothing kept yet, and the page's own key made.
      final (_, none) = await start(store);
      perf('web8', 'times a first visit reads the record of choices and conversations', none, 'reads');
      expect(none, 1);

      // A build from before every record was sealed kept it plain: sealed in the same place, at once.
      store.plain[state] = text;
      final (fromPlain, plain) = await start(store);
      perf('web8', 'times a start reads the record an old build kept plain', plain, 'reads');
      expect(plain, 1);
      expect(store.plain, isEmpty);
      expect(await store.readSealed(state), text);
      expect((await fromPlain.invokeMethod<Map>('prefs'))!['theme'], 'dark');

      final (again, sealed) = await start(store);
      perf('web8', 'times a start reads the record of choices and conversations', sealed, 'reads');
      perf('web8', 'characters of it handed over by the browser for one start', sealed * text.length, 'characters');
      expect(sealed, 1);
      expect(jsonEncode(again.chats.toJson()), jsonEncode(fromPlain.chats.toJson()));
      expect(again.chats.threads, hasLength(40));
      expect((await again.invokeMethod<Map>('prefs'))!['theme'], 'dark');
    });

    test('a store that is busy, or a record that will not open, is still said', () async {
      final store = MemoryBrowserStore();
      await start(store);
      await store.writeSealed(state, kept(messages: 3));
      store.failReads = true;
      await expectLater(start(store), throwsStateError);
      store.failReads = false;
      final asLost = <String>[];
      store.onLost = asLost.add;
      store.sealed[state] = 'under another key';
      await expectLater(start(store), throwsA(predicate((e) => '$e'.contains(state))));
      expect(asLost, [state]);
    });
  });

  group('web7: the effects\' pictures', () {
    /// Each effect's four characters, in the order they fly: the drawings in a row where there are any, else the still.
    List<String> characters(ScreenEffect effect) => [
          for (var n = 1; n <= 4; n++)
            '${effect.name}-${(effect, n) == (ScreenEffect.balloons, 1) || (effect, n) == (ScreenEffect.confetti, 2) ? 'h' : 'a'}$n',
        ];

    Future<ui.Image> picture(String name) async {
      final codec = await ui.instantiateImageCodec(File('assets/effects/$name.webp').readAsBytesSync());
      return (await codec.getNextFrame()).image;
    }

    Future<Uint8List> pixels(ui.Image image) async => (await image.toByteData())!.buffer.asUint8List();

    test('every effect draws the same characters, in the same order', () async {
      for (final effect in ScreenEffect.values) {
        final sprites = (await EffectSprites.of(effect))!;
        final names = characters(effect);
        expect(sprites.heroes, hasLength(names.length), reason: effect.name);
        for (final (i, name) in names.indexed) {
          final drawn = sprites.heroes[i], file = await picture(name);
          expect(drawn.frames, name.contains('-a') ? EffectSprite.drawings : 1, reason: name);
          expect((drawn.image.width, drawn.image.height), (file.width, file.height), reason: name);
          expect(listEquals(await pixels(drawn.image), await pixels(file)), isTrue, reason: '$name is not character ${i + 1}');
          file.dispose();
        }
        expect(sprites.props, hasLength(8), reason: effect.name);
      }
    }, timeout: const Timeout(Duration(minutes: 4)));

    test('what every copy of the app carries of them', () {
      final files = {
        for (final f in Directory('assets/effects').listSync().whereType<File>()) f.uri.pathSegments.last: f.lengthSync(),
      };
      final drawn = {for (final effect in ScreenEffect.values) ...characters(effect).map((name) => '$name.webp')};
      expect(files.keys, containsAll(drawn));
      final unread = files.keys.where((name) => RegExp(r'-[ha]\d+\.webp$').hasMatch(name) && !drawn.contains(name)).toList();
      perf('web7', 'the effects\' folder', files.values.fold(0, (a, b) => a + b), 'bytes');
      perf('web7', 'pictures of a character nothing draws', unread.length, 'files');
      perf('web7', 'those pictures', unread.fold(0, (sum, name) => sum + files[name]!), 'bytes');
      expect(unread, isEmpty);
    });
  });
}
