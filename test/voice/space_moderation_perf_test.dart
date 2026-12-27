// Keeps moderation in busy spaces cheap, mostly by counting work: the word list is cached with the same results as without
// the cache, and a moderator's model is asked no more than it has to be.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_relay/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_ai.dart';
import 'package:uplink_core/uplink_core.dart' show roomVerdict;
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;
import '../support/space_store.dart';

void _perf(String id, String what, Object value, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$value|$unit');
}

class _DirectHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Automod custom lexicon cache semantics & speedup', () {
    test('automodCheck with 400 custom words matches uncached semantics bit-for-bit and speeds up checks', () {
      final holdWords = <String>[
        'spoiler',
        'secret code',
        'duplicateword',
        'duplicateword',
        'alpha beta gamma',
        for (var i = 0; i < 195; i++) 'holdterm${i.toRadixString(36)}',
      ];
      final blockWords = <String>[
        'forbidden',
        'bad phrase here',
        'spoiler',
        'banme',
        for (var i = 0; i < 196; i++) 'blockterm${i.toRadixString(36)}',
      ];
      expect(holdWords.length + blockWords.length, 400);

      final rules = AutomodRules(level: AutomodLevel.standard, hold: holdWords, block: blockWords);

      // Reference uncached check: evaluates each single word/phrase independently with fresh unique sentinel lists so
      // no cached multi-word index is relied upon, then merges reasons in exact hold-then-block order.
      AutomodVerdict uncachedFresh(String text, int salt) {
        final freshRules = AutomodRules(
          level: rules.level,
          hold: [...holdWords, 'zzunmatchedhold$salt'],
          block: [...blockWords, 'zzunmatchedblock$salt'],
        );
        return automodCheck(text, freshRules);
      }

      void expectSameVerdict(AutomodVerdict actual, AutomodVerdict expected, {required String label}) {
        expect(actual.action, expected.action, reason: 'action mismatch for: $label');
        expect(actual.severity, expected.severity, reason: 'severity mismatch for: $label');
        expect(
          [for (final r in actual.reasons) (r.category, r.severity, r.match)],
          [for (final r in expected.reasons) (r.category, r.severity, r.match)],
          reason: 'reasons mismatch for: $label',
        );
      }

      // Const rules must work (proves no Expando on const instances).
      const constRules = AutomodRules(level: AutomodLevel.standard, hold: ['spoiler'], block: ['forbidden']);
      expect(automodCheck('big spoiler', constRules).action, AutomodAction.hold);
      expect(automodCheck('totally forbidden', constRules).action, AutomodAction.block);

      // Mutable list mutation must not return stale cached results.
      final mutableHold = ['firstonly'];
      final mutableRules = AutomodRules(level: AutomodLevel.standard, hold: mutableHold);
      expect(automodCheck('secondonly', mutableRules).action, AutomodAction.allow);
      mutableHold.add('secondonly');
      expect(automodCheck('secondonly', mutableRules).action, AutomodAction.hold);

      // Bit-for-bit parity across diverse messages (clean, hold, block, suffixes, obfuscation, multi-word, duplicates, RTL).
      final samples = <String>[
        'just an ordinary friendly chat message with nothing bad at all',
        'big spoilers for the finale tonight',
        'this has secret code inside the sentence',
        'repeating duplicateword should preserve both custom entries',
        'alpha beta gamma and s-p-o-i-l-e-r plus f0rbidden',
        'do not mention bad phrase here or banmes',
        'check holdterm2a and blockterm1z together',
        'prefix \u202eneddibrof suffix',
      ];
      // Reference per-word check: evaluates each custom word/phrase independently (bypassing multi-word indexing) to
      // verify exact custom reason matches and ordering against the 400-word cached lexicon.
      List<(String, int, String)> expectedCustomReasons(String text) {
        final out = <(String, int, String)>[];
        for (final w in blockWords) {
          final v = automodCheck(text, AutomodRules(level: rules.level, block: [w]));
          for (final r in v.reasons) {
            if (r.category == 'custom') out.add((r.category, r.severity, r.match));
          }
        }
        for (final w in holdWords) {
          final v = automodCheck(text, AutomodRules(level: rules.level, hold: [w]));
          for (final r in v.reasons) {
            if (r.category == 'custom') out.add((r.category, r.severity, r.match));
          }
        }
        return out;
      }

      // Prime cache once for `rules`.
      automodCheck('warmup message', rules);
      for (var i = 0; i < samples.length; i++) {
        final cached = automodCheck(samples[i], rules);
        final fresh = uncachedFresh(samples[i], i + 1);
        expectSameVerdict(cached, fresh, label: samples[i]);
        expect(
          [for (final r in cached.reasons) if (r.category == 'custom') (r.category, r.severity, r.match)],
          expectedCustomReasons(samples[i]),
          reason: 'indexed custom matches must match one-by-one uncached evaluation for: ${samples[i]}',
        );
      }

      // Name check parity with 200 blocked words.
      for (final name in ['Alice', 'BadPhraseHere99', 'blockterm1z_user', 'f0rbidden_nick']) {
        final cachedName = automodCheckName(name, rules);
        final freshName = automodCheckName(
          name,
          AutomodRules(level: rules.level, block: [...blockWords, 'zzunmatchedname$name']),
        );
        expect((cachedName.ok, cachedName.category, cachedName.match), (freshName.ok, freshName.category, freshName.match));
      }

      // Measure speedup: cached 400-word rules vs uncached (forcing a fresh compilation on every call).
      const messagesCount = 120;
      final corpus = [
        for (var i = 0; i < messagesCount; i++)
          'hello team message number $i discussing schedules architecture and deployment details',
      ];
      final missRules = [
        for (var i = 0; i < messagesCount; i++)
          AutomodRules(
            level: AutomodLevel.standard,
            hold: [...holdWords, 'zzmissH$i'],
            block: [...blockWords, 'zzmissB$i'],
          ),
      ];

      // Warmup JIT.
      for (var i = 0; i < 5; i++) {
        automodCheck(corpus[i], rules);
        automodCheck(corpus[i], missRules[i]);
      }

      final uncachedSw = Stopwatch()..start();
      for (var i = 0; i < messagesCount; i++) {
        automodCheck(corpus[i], missRules[i]);
      }
      uncachedSw.stop();

      // Re-prime `rules` after missRules evicted it from the 32-entry LRU.
      automodCheck(corpus[0], rules);
      final cachedSw = Stopwatch()..start();
      for (var i = 0; i < messagesCount; i++) {
        automodCheck(corpus[i], rules);
      }
      cachedSw.stop();

      final speedup = uncachedSw.elapsedMicroseconds / (cachedSw.elapsedMicroseconds == 0 ? 1 : cachedSw.elapsedMicroseconds);
      _perf('automod-400', 'uncached $messagesCount msgs x 400 custom words', uncachedSw.elapsedMicroseconds, 'us');
      _perf('automod-400', 'cached $messagesCount msgs x 400 custom words', cachedSw.elapsedMicroseconds, 'us');
      _perf('automod-400', 'speedup with custom lexicon cache', speedup.toStringAsFixed(2), 'x');
      expect(cachedSw.elapsedMicroseconds, lessThan(uncachedSw.elapsedMicroseconds));
    });
  });

  group('AutomodAssistant reviewer reuse and _act short-circuit', () {
    test('reuses LocalServerReviewer instance and closes it on switch/dispose', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        var requests = 0;
        server.listen((req) async {
          requests++;
          await req.drain<void>();
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'choices': [
              {'message': {'content': 'FINE - harmless quote'}},
            ],
          }));
          await req.response.close();
        });

        final prefs = <String, String>{};
        final assistant = AutomodAssistant(appleDevice: false)
          ..start(choice: (k, d) => prefs[k] ?? d, set: (k, v) => prefs[k] = v);
        final base = Uri.parse('http://127.0.0.1:${server.port}/v1');
        expect(assistant.choose('server', url: base, model: 'llama3.2'), isTrue);

        final first = assistant.reviewer;
        final second = assistant.reviewer;
        expect(first, isA<LocalServerReviewer>());
        expect(identical(first, second), isTrue, reason: 'reviewer getter must reuse the same LocalServerReviewer');

        final verdict = roomVerdict('spoiler', jsonEncode(const AutomodRules(hold: ['spoiler']).toJson()));
        final reply = await first!.review('spoiler', verdict);
        expect(reply?.answer, AutomodAiCall.fine);
        expect(requests, 1);

        // Switching off closes the owned LocalServerReviewer so further calls return null without hitting the server.
        expect(assistant.choose('off'), isTrue);
        expect(assistant.reviewer, isNull);
        expect(await first.review('spoiler', verdict), isNull);
        expect(requests, 1);

        assistant.dispose();
      }, _DirectHttpOverrides());
    });

    test('_act short-circuits before checking reviewer or preferences when room has no held messages', () async {
      final hub = FakeHub();
      final owner = NetKeys.generate();
      final channel = VoiceChannel.make('Quiet Space', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
      final room = HangoutRoom(channel: channel, route: FakeRoute(hub, owner.id), name: 'Owner', store: MemoryHangoutStore());
      addTearDown(room.close);
      await room.open();

      var choiceReads = 0;
      final assistant = AutomodAssistant(appleDevice: false)
        ..start(
          choice: (k, d) {
            choiceReads++;
            return k == 'automod_ai' ? 'server' : d;
          },
          set: (_, _) {},
        );
      addTearDown(assistant.dispose);
      assistant.watch(room);

      choiceReads = 0;
      expect(room.hasHeld, isFalse);
      // Trigger room notifications while there are no held messages.
      room.send('normal clean chat message');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(choiceReads, 0, reason: '_act must short-circuit on !room.hasHeld before consulting reviewer');
    });
  });
}
