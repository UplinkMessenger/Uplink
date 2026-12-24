// Keeps moderation in busy spaces cheap, mostly by counting work: signatures are checked only when needed, saves are
// batched, and the word list is cached with the same results as without the cache.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/automod/automod.dart';
import 'package:ghost_messaging/automod/automod_ai.dart';
import 'package:ghost_messaging/automod/automod_signed.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_moderation.dart';
import 'package:ghost_messaging/voice/voice.dart';

import '../support/open_space_fakes.dart' show FakeHub, FakeRoute;

void _perf(String id, String what, Object value, String unit) {
  // ignore: avoid_print
  print('PERF|$id|$what|$value|$unit');
}

class _DirectHttpOverrides extends HttpOverrides {}

class _CountingHangoutStore extends MemoryHangoutStore {
  final Map<String, int> automodWrites = {};

  @override
  void keepAutomod(String room, String part, String words) {
    automodWrites[part] = (automodWrites[part] ?? 0) + 1;
    super.keepAutomod(room, part, words);
  }
}

AutomodApproval _tamperSig(AutomodApproval a) {
  final last = a.sig.substring(a.sig.length - 1);
  final flipped = last == '0' ? '1' : '0';
  return AutomodApproval(
    id: a.id,
    edited: a.edited,
    by: a.by,
    byKey: a.byKey,
    words: a.words,
    sig: '${a.sig.substring(0, a.sig.length - 1)}$flipped',
  );
}

Future<void> _until(bool Function() ok, String what, {int seconds = 15}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('waited too long: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SpaceModeration startup & lazy approval verification', () {
    test('load(200 approvals) performs 0 P-256 verifications, lazily verifies on demand, and drops tampered approvals', () async {
      final owner = NetKeys.generate();
      final member = NetKeys.generate();
      final ownerSigner = KeysSigner(owner);
      final roster = Roster.first(NetCrypto.hex(owner.public));
      const room = 'room-perf-load';

      // Build 200 signed approvals; tamper entry 0 and entry 199.
      const total = 200;
      final msgs = [
        for (var i = 0; i < total; i++)
          HangoutMessage(id: 'm-$i', from: member.id, name: 'Member', text: 'spoiler item $i', at: 1000 + i),
      ];
      final signed = <AutomodApproval>[];
      for (final m in msgs) {
        signed.add(await AutomodApproval.sign(room, m.id, 0, automodTextOf(m), owner.id, owner.public, ownerSigner.sign));
      }
      final persisted = [
        for (var i = 0; i < total; i++) (i == 0 || i == total - 1 ? _tamperSig(signed[i]) : signed[i]).toJson(),
      ];

      final parts = <String, String>{'a': jsonEncode(persisted)};
      final mod = SpaceModeration(
        room: room,
        readPart: (p) => parts[p],
        writePart: (p, v) => parts[p] = v,
      );

      final beforeLoad = NetCrypto.verifications;
      final sw = Stopwatch()..start();
      mod.load(
        roster: roster,
        existingMessageIds: const {},
        circleRules: null,
        verdictOf: (_) => null,
      );
      sw.stop();
      final loadVerifs = NetCrypto.verifications - beforeLoad;
      _perf('mod-load', 'P-256 verifications during SpaceModeration.load($total approvals)', loadVerifs, 'verifications');
      _perf('mod-load', 'SpaceModeration.load($total approvals) elapsed', sw.elapsedMicroseconds, 'us');
      expect(loadVerifs, 0, reason: 'persisted approvals must be verified lazily, not during startup load()');

      // Consulting a tampered approval verifies once, rejects it, and drops it so a second lookup does 0 work.
      var before = NetCrypto.verifications;
      expect(mod.isApproved(msgs[0], canApprove: (by, _) => by == owner.id), isFalse);
      expect(NetCrypto.verifications - before, 1);

      before = NetCrypto.verifications;
      expect(mod.isApproved(msgs[0], canApprove: (by, _) => by == owner.id), isFalse);
      expect(NetCrypto.verifications - before, 0, reason: 'tampered approval must be dropped after failing verification');

      // A tampered persisted entry with higher edited must NOT mask a valid live approval from the same signer.
      final tamperedHigher = AutomodApproval(
        id: 'm-mask',
        edited: 99,
        by: owner.id,
        byKey: signed[0].byKey,
        words: signed[0].words,
        sig: _tamperSig(signed[0]).sig,
      );
      final maskParts = <String, String>{'a': jsonEncode([tamperedHigher.toJson()])};
      final maskMod = SpaceModeration(room: room, readPart: (p) => maskParts[p], writePart: (p, v) => maskParts[p] = v);
      maskMod.load(roster: roster, existingMessageIds: const {}, circleRules: null, verdictOf: (_) => null);
      final liveMsg = HangoutMessage(id: 'm-mask', from: member.id, name: 'Member', text: 'spoiler mask', at: 2000);
      final liveValid = await AutomodApproval.sign(room, liveMsg.id, 0, automodTextOf(liveMsg), owner.id, owner.public, ownerSigner.sign);
      expect(maskMod.wantsApproval(liveValid, existing: liveMsg, canApprove: (by, _) => by == owner.id), isTrue);
      maskMod.takeApproval(liveValid, existing: liveMsg, canApprove: (by, _) => by == owner.id, verdictOf: (_) => null);
      expect(maskMod.isApproved(liveMsg, canApprove: (by, _) => by == owner.id), isTrue);

      // Consulting a valid approval verifies once, caches verified=true, and does 0 work on repeat checks.
      before = NetCrypto.verifications;
      expect(mod.isApproved(msgs[1], canApprove: (by, _) => by == owner.id), isTrue);
      expect(NetCrypto.verifications - before, 1);

      before = NetCrypto.verifications;
      expect(mod.isApproved(msgs[1], canApprove: (by, _) => by == owner.id), isTrue);
      expect(NetCrypto.verifications - before, 0);

      // Exporting sync batches verifies remaining entries lazily, excludes tampered entry 199, and keeps 198 valid ones.
      before = NetCrypto.verifications;
      final batches = mod.approvalSyncBatches();
      final exportedCount = batches.fold<int>(0, (sum, b) => sum + b.length);
      expect(exportedCount, total - 2);
      expect(NetCrypto.verifications - before, total - 2, reason: 'm-0 was already dropped and m-1 was already verified');

      final exportedIds = {for (final b in batches) for (final item in b) item['m'] as String};
      expect(exportedIds, isNot(contains('m-0')));
      expect(exportedIds, isNot(contains('m-${total - 1}')));
      expect(exportedIds, contains('m-1'));

      // Re-exporting batches after all entries are verified does 0 verifications.
      before = NetCrypto.verifications;
      expect(mod.approvalSyncBatches().fold<int>(0, (sum, b) => sum + b.length), total - 2);
      expect(NetCrypto.verifications - before, 0);

      // A persisted store containing ONLY tampered approvals reports hasApprovals == false and drops them all.
      final badParts = <String, String>{
        'a': jsonEncode([_tamperSig(signed[1]).toJson(), _tamperSig(signed[2]).toJson()]),
      };
      final badMod = SpaceModeration(
        room: room,
        readPart: (p) => badParts[p],
        writePart: (p, v) => badParts[p] = v,
      );
      before = NetCrypto.verifications;
      badMod.load(roster: roster, existingMessageIds: const {}, circleRules: null, verdictOf: (_) => null);
      expect(NetCrypto.verifications - before, 0);
      expect(badMod.hasApprovals, isFalse);
      expect(badMod.approvalSyncBatches(), isEmpty);
    });

    test('load() enforces signersMost and approvalsKept bounds without verifying signatures', () async {
      final owner = NetKeys.generate();
      final ownerSigner = KeysSigner(owner);
      final roster = Roster.first(NetCrypto.hex(owner.public));
      const room = 'room-bounds';

      // Create > signersMost valid signers for one message id.
      final extraSigners = SpaceModeration.signersMost + 4;
      final signerKeys = [for (var i = 0; i < extraSigners; i++) NetKeys.generate()];
      final perMsg = <Map<String, Object>>[];
      for (final k in signerKeys) {
        final a = await AutomodApproval.sign(room, 'crowded', 0, 'hello', k.id, k.public, KeysSigner(k).sign);
        perMsg.add(a.toJson());
      }

      // Create > approvalsKept distinct messages using syntactically valid payloads to verify cap enforcement fast.
      final sample = await AutomodApproval.sign(room, 'keep-0', 0, 'body', owner.id, owner.public, ownerSigner.sign);
      const overflowMsgs = SpaceModeration.approvalsKept + 25;
      final keptPayloads = <Map<String, Object>>[
        ...perMsg,
        for (var i = 0; i < overflowMsgs; i++)
          AutomodApproval(
            id: 'msg-$i',
            edited: 0,
            by: sample.by,
            byKey: sample.byKey,
            words: sample.words,
            sig: sample.sig,
          ).toJson(),
      ];

      final parts = <String, String>{'a': jsonEncode(keptPayloads)};
      final mod = SpaceModeration(
        room: room,
        readPart: (p) => parts[p],
        writePart: (p, v) => parts[p] = v,
      );

      final before = NetCrypto.verifications;
      mod.load(roster: roster, existingMessageIds: const {}, circleRules: null, verdictOf: (_) => null);
      expect(NetCrypto.verifications - before, 0);

      // Persist via one new live approval and verify persisted length respects approvalsKept.
      final live = await AutomodApproval.sign(room, 'live-msg', 0, 'ok', owner.id, owner.public, ownerSigner.sign);
      mod.takeApproval(
        live,
        existing: null,
        canApprove: (_, _) => true,
        verdictOf: (_) => null,
      );
      final savedList = jsonDecode(parts['a']!) as List;
      expect(savedList.length, SpaceModeration.approvalsKept);
      // Oldest entries (including 'crowded' and 'msg-0'..'msg-25') were evicted; newest entries survived.
      final savedIds = {for (final e in savedList) (e as Map)['m'] as String};
      expect(savedIds, isNot(contains('crowded')));
      expect(savedIds, isNot(contains('msg-0')));
      expect(savedIds, contains('live-msg'));

      // Separately verify signersMost cap on a single message id.
      final signerParts = <String, String>{'a': jsonEncode(perMsg)};
      final signerMod = SpaceModeration(
        room: room,
        readPart: (p) => signerParts[p],
        writePart: (p, v) => signerParts[p] = v,
      );
      final beforeSignerLoad = NetCrypto.verifications;
      signerMod.load(roster: roster, existingMessageIds: const {}, circleRules: null, verdictOf: (_) => null);
      expect(NetCrypto.verifications - beforeSignerLoad, 0);

      final exported = [for (final b in signerMod.approvalSyncBatches()) ...b];
      expect(exported.length, SpaceModeration.signersMost);
      // Keeps the most recent signersMost signers in insertion order.
      expect(
        exported.map((e) => e['by']),
        signerKeys.sublist(extraSigners - SpaceModeration.signersMost).map((k) => k.id),
      );
    });
  });

  group('HangoutRoom amoks deduplication and batched persistence', () {
    test('duplicate amoks batch performs 0 extra verifications and batches persistence saves', () async {
      final hub = FakeHub();
      final owner = NetKeys.generate();
      final member = NetKeys.generate();
      final peer = NetKeys.generate();
      final ownerSigner = KeysSigner(owner);
      final channel = VoiceChannel.make('Moderation Perf', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
      final store = _CountingHangoutStore();
      final memberRoute = FakeRoute(hub, member.id);
      final peerRoute = FakeRoute(hub, peer.id);
      final room = HangoutRoom(channel: channel, route: memberRoute, name: 'Member', store: store);
      addTearDown(room.close);

      await room.open();
      await peerRoute.join(channel.chatRoom, channel.token);

      // Prepare a batch of 60 distinct valid approvals.
      const batchSize = 60;
      final approvals = <Map<String, Object>>[];
      for (var i = 0; i < batchSize; i++) {
        final a = await AutomodApproval.sign(channel.chatRoom, 'batch-m-$i', 0, 'text $i', owner.id, owner.public, ownerSigner.sign);
        approvals.add(a.toJson());
      }

      void sendAmoks(List<Map<String, Object>> list) {
        peerRoute.send(channel.chatRoom, NetCrypto.seal(channel.key, utf8.encode(jsonEncode({'t': 'amoks', 'a': list}))));
      }

      // First delivery: verifies all 60 once, and writes 'a' exactly ONCE (batched save).
      final v1Before = NetCrypto.verifications;
      final w1Before = store.automodWrites['a'] ?? 0;
      sendAmoks(approvals);
      await _until(() => (store.automodWrites['a'] ?? 0) > w1Before, 'first amoks batch persisted');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final v1Delta = NetCrypto.verifications - v1Before;
      final w1Delta = (store.automodWrites['a'] ?? 0) - w1Before;
      _perf('amoks-first', 'verifications for $batchSize fresh approvals', v1Delta, 'verifications');
      _perf('amoks-first', 'persistence writes for $batchSize fresh approvals', w1Delta, 'writes');
      expect(v1Delta, batchSize);
      expect(w1Delta, 1, reason: 'amoks batch must save once at the end of the batch, not once per approval');

      // Duplicate delivery of the exact same batch: 0 extra verifications and 0 extra saves.
      final v2Before = NetCrypto.verifications;
      final w2Before = store.automodWrites['a'] ?? 0;
      sendAmoks(approvals);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final v2Delta = NetCrypto.verifications - v2Before;
      final w2Delta = (store.automodWrites['a'] ?? 0) - w2Before;
      _perf('amoks-dup', 'verifications for $batchSize duplicate approvals', v2Delta, 'verifications');
      _perf('amoks-dup', 'persistence writes for $batchSize duplicate approvals', w2Delta, 'writes');
      expect(v2Delta, 0, reason: 'duplicate amoks must be skipped before calling signedIn()');
      expect(w2Delta, 0, reason: 'duplicate amoks must not rewrite persistence');

      // Reopening a room from the persisted store loads lazily (0 verifications) and ignores duplicate amoks too.
      final room2 = HangoutRoom(channel: channel, route: FakeRoute(hub, NetKeys.generate().id), name: 'Member2', store: store);
      addTearDown(room2.close);
      final vLoadBefore = NetCrypto.verifications;
      await room2.open();
      expect(NetCrypto.verifications - vLoadBefore, 0, reason: 'reopening room with persisted approvals does 0 verifications');

      final vDupDiskBefore = NetCrypto.verifications;
      final wDupDiskBefore = store.automodWrites['a'] ?? 0;
      sendAmoks(approvals);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(NetCrypto.verifications - vDupDiskBefore, 0, reason: 'exact duplicate of persisted unverified approval skips signedIn()');
      expect((store.automodWrites['a'] ?? 0) - wDupDiskBefore, 0);
    });
  });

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

        final verdict = automodCheck('spoiler', const AutomodRules(hold: ['spoiler']));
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
