// A loaded machine takes its time over a stretch; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/files/folder_sync.dart';
import 'package:ghost_messaging/invites/invite_relay.dart' show InviteRelayError;
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_relay/accounts.dart';
import 'package:ghost_relay/handles.dart';

import '../account/account_flow_test.dart' show Device, FakeTexts;
import '../files/folder_sync_test.dart' show FakeDrive;

// The sixth performance audit, batch "keys": key stretching on the screens' isolate.
//
// - keys1 (a): the account's words were stretched into their seed (PBKDF2, 2,048 rounds) in place, four or five times
//   at each start, on every platform but a Mac; (b) a circle's invite word (60,000 rounds) in place on every platform,
//   half a minute after every start for each circle with one, and at each look-up.
// - keys2: the same words again for My files, the command palette and folder sync, on every platform but a Mac.
// Both are made aside now, everywhere but in a browser, which has no isolates (packages/uplink_crypto/lib/aside.dart). So the app goes on while
// they are, and what happens meanwhile (a sign-out, another choice of word) is tried here too.
//
// The counters are statics, and statics are an isolate's own: read here, they count what the screens' isolate did.
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`. Counts are exact; the "ms" lines are timings on a
// busy machine, in a debug build, and only say roughly.

void _perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// How many times the words were stretched on this isolate while [work] ran.
Future<int> _stretches(Future<void> Function() work) async {
  final before = AccountCrypto.stretches;
  await work();
  return AccountCrypto.stretches - before;
}

/// How many invite words were.
Future<int> _wordKeys(Future<void> Function() work) async {
  final before = inviteWordKeys;
  await work();
  return inviteWordKeys - before;
}

/// The longest this isolate stood still while [work] ran, in milliseconds: what a person sees as the app not answering.
Future<int> _stall(Future<void> Function() work) async {
  final clock = Stopwatch()..start();
  var last = 0, worst = 0;
  final tick = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final now = clock.elapsedMilliseconds;
    worst = math.max(worst, now - last);
    last = now;
  });
  await Future<void>.delayed(const Duration(milliseconds: 20));
  worst = 0;
  await work();
  await Future<void>.delayed(const Duration(milliseconds: 20));
  tick.cancel();
  return worst;
}

int _median(List<int> of) => ([...of]..sort())[of.length ~/ 2];

/// Long enough for what was just asked for to be under way on another isolate, and far too short for it to be done.
Future<void> _begun() => Future<void>.delayed(Duration.zero);

/// An install that takes in what the account's kept copy has (Account.takeIn).
class _Install extends Device implements AccountTakesIn {
  _Install(super.relayAccounts, super.handles, {super.keys}) : super(hasFriends: true);
  @override
  Future<void> takeIn(AccountBackup kept) async {}

  /// What was asked of the relay, by `dir`; and what of that gets no answer.
  final asked = <Object?>[];
  String? unanswered;

  /// Whether the relay says it lists this device under another name on the hub (Account.check lists it again).
  bool otherHub = false;
  @override
  Future<Map<String, dynamic>> ask(Map<String, Object?> what) async {
    asked.add(what['dir']);
    if (what['dir'] == unanswered) throw AccountUnanswered();
    if (otherHub && what['dir'] == 'acct-hello') return {'dir': 'acct-hello', 'known': true, 'account': true, 'hm': false};
    return super.ask(what);
  }
}

/// An install that leaves its account while it is at something, its relay and its vault each answering a turn later, as a
/// socket and a channel do: the work stands still at its [k]th answer until the relay has been told, and is done before
/// this device goes on from the relay's answer.
class _Leaving extends _Install {
  _Leaving(super.relayAccounts, super.handles, this.k, {super.keys});
  final int k;

  /// How many answers the work has had.
  int had = 0;
  final _there = Completer<void>(), _told = Completer<void>(), _done = Completer<void>();

  Future<void> cross(Future<void> Function() work, Future<Object?> Function() leave) async {
    final working = work().whenComplete(() {
      _done.complete();
      if (!_there.isCompleted) _there.complete();
    });
    await _there.future;
    await Future.wait([working, runZoned(leave, zoneValues: {#leaving: true})]);
  }

  Future<T> _late<T>(Future<T> given, {bool relay = false}) async {
    final got = await given;
    await Future<void>.delayed(Duration.zero);
    if (Zone.current[#leaving] != true) {
      if (++had == k) {
        _there.complete();
        await _told.future;
      }
    } else if (relay && !_told.isCompleted) {
      _told.complete();
      await _done.future;
    }
    return got;
  }

  @override
  Future<Map<String, dynamic>> ask(Map<String, Object?> what) => _late(super.ask(what), relay: true);
  @override
  Future<void> secretKeep(String name, String value) => _late(super.secretKeep(name, value));
  @override
  Future<String?> secretRead(String name) => _late(super.secretRead(name));
  @override
  Future<Uint8List> identityExport() => _late(super.identityExport());
}

/// The relay's accounts, where the answer to [dir] waits for [answer].
class _Slow implements Accounts {
  _Slow(this.real, this.dir);
  final Accounts real;
  final String dir;
  final asked = Completer<void>(), answer = Completer<void>();
  @override
  Future<void> said(String id, Map said, void Function(Map<String, Object?>) tell, {String device = '', String place = ''}) async {
    if (said['dir'] == dir && !asked.isCompleted) {
      asked.complete();
      await answer.future;
    }
    return real.said(id, said, tell, device: device, place: place);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// The relay's words for one install: kept by hash, as services/relay/lib/invite_words.dart does.
class _Words {
  final held = <String, String>{};
  final asked = <String>[];
  InviteWords get words => InviteWords(ask: (what) async {
        final h = what['h'] as String;
        asked.add('${what['dir']}');
        switch (what['dir']) {
          case 'word-set':
            held[h] = what['b'] as String;
          case 'word-drop':
            held.remove(h);
          case 'word':
            return {'dir': 'word', 'h': h, 'b': held[h]};
        }
        return {'dir': what['dir'], 'h': h, 'ok': true};
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sms = MethodChannel('ghost_messaging/sms');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What this install keeps securely.
  var secrets = <String, String>{};
  setUp(() {
    secrets = {};
    messenger.setMockMethodCallHandler(sms, (call) async => call.method == 'secretRead' ? secrets['${(call.arguments as Map)['name']}'] : null);
  });
  tearDown(() => messenger.setMockMethodCallHandler(sms, null));

  HubCarrier unreached() => HubCarrier(url: 'ws://127.0.0.1:9/hub', signer: KeysSigner(NetKeys.generate()));

  group('keys1: the account\'s words', () {
    late Directory tmp;
    late _Install install;

    /// An install signed in to an account it made, with Me reading its secrets; the relay's accounts in [relay], where given.
    Future<void> signedIn({Directory? relay}) async {
      final handles = Handles(texts: FakeTexts())..load();
      install = _Install(Accounts(dataDir: relay, handles: handles), handles);
      await install.claim('maya');
      await install.account.create(install.account.draft(), 'correct horse battery');
      secrets = install.secrets;
      await Me.instance.start(MemoryMeStore(), ValueNotifier(0), unreached);
      addTearDown(() async {
        await Me.instance.start(MemoryMeStore(), ValueNotifier(0), () => null);
        Me.instance.forgetCurlKey();
      });
    }

    setUp(() => tmp = Directory(Directory.systemTemp.createTempSync('uplink-keys').resolveSymbolicLinksSync()));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('who asks for them at a start, and in one pass of a synced folder', () async {
      await signedIn();
      final root = Directory('${tmp.path}/Synced')..createSync();
      final folder = FolderSync(
        data: () => Directory('${tmp.path}/app/folder-sync'),
        drive: () async => await Drive.mine() == null ? null : FakeDrive(tmp),
        home: () => '${tmp.path}/home',
        own: () => ['${tmp.path}/app'],
      );
      final each = <String, int>{
        'My files\' key three times (the routes, the store, the palette)': await _stretches(() async {
          for (var i = 0; i < 3; i++) {
            expect(await Me.instance.mineKey(), hasLength(32));
          }
        }),
        'the synced list\'s key': await _stretches(() async => expect(await Me.instance.curlReady(), isTrue)),
        'the account\'s kept copy read': await _stretches(() async => expect(await install.account.takeIn(force: true), isTrue)),
        'the day\'s backup sealed': await _stretches(() async => expect(await install.account.refresh(force: true), isTrue)),
        'one pass of a synced folder': await _stretches(() async {
          expect(folder.choose(root.path), isNull);
          while (folder.running) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          expect(folder.line, 'In step.');
        }),
      };
      for (final e in each.entries) {
        _perf('keys1', 'words stretched on the screens\' isolate off a Mac: ${e.key}', e.value, 'times');
      }
      _perf('keys1', 'words stretched on the screens\' isolate off a Mac: all of those', each.values.fold<int>(0, (n, x) => n + x), 'times');
      final listed = await _stretches(() async => expect((await install.account.devices()).single.here, isTrue));
      _perf('keys1', 'words stretched on the screens\' isolate, a Mac too: the day\'s backup sealed and the devices listed', each['the day\'s backup sealed']! + listed, 'times');
      // 3, 1, 1, 1 and 1 off a Mac before, and the devices 1 on every platform.
      expect(each.values, everyElement(0));
      expect(listed, 0);
    });

    // On a Mac the counts above were all but nothing before too: whoever makes these keys in place again for the other
    // platforms is found out here.
    test('no platform is told apart where they are made', () {
      String body(String file, String from) {
        final source = File(file).readAsStringSync(), at = source.indexOf(from);
        expect(at, isNonNegative, reason: '$from in $file');
        return source.substring(at, source.indexOf('\n  }\n', at));
      }

      for (final (file, from) in [
        ('lib/me/me.dart', 'Future<Uint8List?> _curlKey() async {'),
        ('lib/me/me.dart', 'Future<Uint8List?> mineKey() async {'),
        ('lib/account/account.dart', 'Future<bool> takeIn({bool force = false}) async {'),
        ('lib/account/account.dart', 'Future<bool> refresh({bool force = false}) async {'),
        ('lib/account/account.dart', 'Future<({Uint8List seed, Uint8List key, String address})> _keys() async {'),
      ]) {
        final made = body(file, from);
        expect(made, matches(RegExp(r'await (_accountSeed|_readSyncKeys)\(words\)')), reason: from);
        expect(made, isNot(contains('PlatformInfo')), reason: from);
      }
    });

    // The app goes on while they are made, so the person may sign out before they are there.
    test('signed out while the day\'s backup is being sealed: nothing is sealed, said or kept as the account', () async {
      await signedIn();
      final sealing = install.account.refresh(force: true);
      await _begun();
      await install.account.signOut();
      final asked = [...install.asked];
      expect(await sealing, isFalse);
      expect(install.asked, asked);
      expect(install.account.signedIn, isFalse);
      expect(install.store.choice('acct_sealed', ''), isEmpty);
      expect(install.store.choice('acct_refreshed', ''), isEmpty);
    });

    test('a new password chosen while the day\'s backup is being sealed: it is sealed under the new one', () async {
      await signedIn();
      final next = await PasswordKey.make('a newer horse battery');
      final sealing = install.account.refresh(force: true);
      await _begun();
      // As Account.changePassword keeps it.
      install.secrets['account_pwkey'] = next.toJson();
      expect(await sealing, isTrue);
      expect(AccountCrypto.openWithPasswordKey(install.store.choice('acct_sealed', ''), next, install.account.address!), isNotNull);
    });

    test('signed out while the relay answers about the backup: the old account\'s copy is not kept here again', () async {
      await signedIn();
      final relay = install.relayAccounts;
      install.relayAccounts = _Slow(relay, 'acct-put');
      final sealing = install.account.refresh(force: true);
      await (install.relayAccounts as _Slow).asked.future;
      await install.account.signOut();
      (install.relayAccounts as _Slow).answer.complete();
      expect(await sealing, isFalse);
      expect(install.store.choice('acct_sealed', ''), isEmpty);
      expect(install.store.choice('acct_refreshed', ''), isEmpty);
    });

    test('signed out while the kept copy is about to be read, or the devices listed: neither is asked', () async {
      await signedIn();
      final reading = install.account.takeIn(force: true);
      final listing = expectLater(install.account.devices(), throwsA(isA<AccountError>()));
      await _begun();
      await install.account.signOut();
      final asked = [...install.asked];
      expect(await reading, isFalse);
      await listing;
      expect(install.asked, asked);
    });

    test('a device listed under another hub name is listed again, and not once it is signed out', () async {
      await signedIn();
      install.otherHub = true;
      install.asked.clear();
      await install.account.check();
      expect(install.asked.take(2), ['acct-hello', 'acct-devices']);

      install.asked.clear();
      final checking = install.account.check();
      await _begun();
      expect(install.asked, ['acct-hello']);
      await install.account.signOut();
      final asked = [...install.asked];
      await checking;
      expect(install.asked, asked);
    });

    // The relay is told first, and this device forgets the account once it has answered: until then its address is here
    // still, and what was begun before, waiting for its keys or for the relay, went on as the account. Tried at each
    // answer a look at the list waits for (with the kept copy read and the day's backup sealed after it).
    test('signed out, or the account deleted, wherever a look at the list stands: not listed again, nor made again', () async {
      Sms.standalone = true;
      addTearDown(() => Sms.standalone = false);
      await signedIn(relay: tmp);
      final file = File('${tmp.path}/accounts.json'), address = install.account.address, number = install.account.device;
      install.relayAccounts.save();
      final kept = file.readAsStringSync();
      for (final (deleted, leave) in [(false, (Account a) => a.signOut()), (true, (Account a) => a.deleteAccount())]) {
        for (var k = 1, more = true; more; k++) {
          file.writeAsStringSync(kept);
          final it = _Leaving(Accounts(dataDir: tmp, handles: install.handles)..load(), install.handles, k, keys: install.keys)..otherHub = true;
          it.secrets.addAll(install.secrets);
          it.store.kept
            ..addAll(install.store.kept)
            ..remove('acct_refreshed');
          await it.cross(it.account.check, () => leave(it.account));
          final at = '${deleted ? 'deleted' : 'signed out'} at the look\'s answer $k of ${it.had}: ${it.asked}';
          late Map<String, Object?> now;
          await it.relayAccounts.said('another', {'dir': 'acct-hello', 'a': address, 'd': number}, (m) => now = m);
          it.relayAccounts.save();
          expect(now['known'], isFalse, reason: at);
          expect(now['account'], !deleted, reason: at);
          expect([it.account.address, it.secrets['account_words'], it.store.kept['acct_sealed']], everyElement(anyOf(isNull, '')), reason: at);
          more = it.had >= k;
          if (!more) expect(it.asked.toSet(), containsAll(['acct-hello', 'acct-devices', 'acct-seed', 'acct-put']), reason: 'all of it is tried');
        }
      }
    });

    test('a deletion that gets no answer: in the account still, and its backup sealed and its devices listed as before', () async {
      await signedIn();
      install.unanswered = 'acct-delete';
      expect(await install.account.deleteAccount(), isNull);
      expect(await install.account.refresh(force: true), isTrue);
      expect((await install.account.devices()).single.here, isTrue);
    });

    test('a password\'s key that is another account\'s by then: this one\'s backup is not sealed under it', () async {
      await signedIn();
      final another = AccountCrypto.newWords(), next = await PasswordKey.make('another horse battery');
      final sealing = install.account.refresh(force: true);
      await _begun();
      // As Account.finish keeps them, before the address is the other's.
      install.secrets['account_words'] = another.join(' ');
      install.secrets['account_pwkey'] = next.toJson();
      final asked = [...install.asked];
      expect(await sealing, isFalse);
      expect(install.asked, asked);
    });
  });

  group('keys1: a circle\'s invite word', () {
    test('three circles\' words renewed after a start, and one looked up', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      for (var i = 0; i < 3; i++) {
        expect((await circles.make(name: 'Club $i', extra: {'iw': 'club-$i'}))!.inviteWord, 'club-$i');
      }
      final relay = _Words();
      final renewed = await _wordKeys(() => circles.renewInviteWords(words: relay.words));
      expect(relay.asked, ['word-set', 'word-set', 'word-set']);
      _perf('keys1', 'invite words stretched on the screens\' isolate: three circles\' renewed', renewed, 'times');

      String? found;
      final looked = await _wordKeys(() async => found = await relay.words.resolve('club-1'));
      expect(found, circles.all[1].link);
      _perf('keys1', 'invite words stretched on the screens\' isolate: one looked up', looked, 'times');

      _perf('keys1', 'longest the screens\' isolate stood still while one word was looked up (rough)', await _stall(() => relay.words.resolve('club-2')), 'ms');
      // 3 and 1 before.
      expect(renewed, 0);
      expect(looked, 0);
    });

    // Sealed by Node's WebCrypto as the site's page opens them (PBKDF2-SHA256, 60,000 rounds, AES-256-GCM): not by this app.
    const link = 'https://uplinkmessenger.com/join/#c.7777777777777777777777777777777777777777777777777777777777777777.Qm9vayBDbHVi';
    const sealed = 'AAECAwQFBgcICQoLcKLV2OrJGqmcm5G3CdmiOIR/fZ/dGlU/wyEMu+cfabAqWmETjwRSZkAiJuFENxpEbCEcKLVCdTYD9JiT2JJ5msCkBqlMvnwgXQaf/oLYWOrYQmFgOHjRchblTfDFkhuyNPMK5KHi55YhNDnsGv2buAmbsADMaWo/4/jn49JH1WFj';

    test('what is sealed aside opens as before, and nothing opens that did not', () async {
      expect(NetCrypto.hex(inviteWordKey('bookclub')), '0aa7ae5eae49a2ae971ba68330212808612cd076acd7d8a8a9ea34f4153c5585');
      expect(openInviteWord('bookclub', sealed), link);
      final relay = _Words();
      relay.held[inviteWordHash('bookclub')] = sealed;
      expect(await relay.words.resolve('bookclub'), link);
      // Claimed by this app: opened in place, and the other way about.
      await relay.words.claim('book-club', link);
      expect(openInviteWord('book-club', relay.held[inviteWordHash('book-club')]!), link);
      relay.held[inviteWordHash('book-club')] = sealInviteWord('book-club', link);
      expect(await relay.words.resolve('book-club'), link);
      // Another word's, one cut short, one that is no blob, no circle's link, and none at all.
      relay.held[inviteWordHash('other-club')] = sealed;
      expect(await relay.words.resolve('other-club'), isNull);
      for (final bad in [sealed.substring(0, 60), 'not a blob!', sealInviteWord('bookclub', 'https://example.com/')]) {
        relay.held[inviteWordHash('bookclub')] = bad;
        expect(await relay.words.resolve('bookclub'), isNull, reason: bad);
      }
      relay.held.clear();
      expect(await relay.words.resolve('bookclub'), isNull);
      // What the relay says no to is thrown as it was.
      final refused = InviteWords(ask: (_) async => throw const InviteRelayError('Taken'));
      await expectLater(refused.claim('bookclub', link), throwsA(isA<InviteRelayError>()));
      await expectLater(refused.resolve('bookclub'), throwsA(isA<InviteRelayError>()));
    });

    // Its key is made aside, so the person goes on meanwhile.
    test('a word taken away while it is being claimed again is not claimed after', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final club = (await circles.make(name: 'Club', extra: {'iw': 'club'}))!, other = (await circles.make(name: 'Other', extra: {'iw': 'other'}))!;
      final relay = _Words();
      final renewing = circles.renewInviteWords(words: relay.words);
      await _begun();
      expect(relay.asked, isEmpty, reason: 'its key is still being made');
      // The one under way is claimed, then dropped; the other, taken away before its turn, is never claimed.
      await Future.wait([circles.setInviteWord(club, null, words: relay.words), circles.setInviteWord(other, null, words: relay.words)]);
      await renewing;
      expect(relay.asked, ['word-set', 'word-drop', 'word-drop']);
      expect(relay.held, isEmpty);
      expect(circles.all.map((c) => c.inviteWord), everyElement(isNull));
    });

    // What comes from elsewhere does not wait its turn.
    test('a word taken away on another device, or its circle left, while its key is being made is not claimed again', () async {
      final signer = KeysSigner(NetKeys.generate()), circles = Circles.forTest(signer: signer);
      final club = (await circles.make(name: 'Club', extra: {'iw': 'club'}))!, other = (await circles.make(name: 'Other', extra: {'iw': 'other'}))!;
      final without = await club.manifest.next(extra: {...club.manifest.extra}..remove('iw')).signedBy(signer.id, signer.publicKey, signer.sign);
      final relay = _Words();
      var renewing = circles.renewInviteWords(words: relay.words);
      await _begun();
      expect(relay.asked, isEmpty, reason: 'its key is still being made');
      circles.join(Circle(seed: club.seed, owner: club.owner, manifest: without));
      await renewing;
      expect(relay.asked, ['word-set']);
      expect(relay.held.keys, [inviteWordHash('other')]);

      relay.asked.clear();
      renewing = circles.renewInviteWords(words: relay.words);
      await _begun();
      await circles.leave(other);
      await renewing;
      expect(relay.asked, isEmpty);
    });

    test('a word chosen for a circle that is left, or another\'s to change, while its key is being made: not claimed, and the one it had stays', () async {
      final maya = KeysSigner(NetKeys.generate());
      final circles = Circles.forTest(signer: maya), owner = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final mine = (await circles.make(name: 'Mine', extra: {'iw': 'mine'}))!, other = (await circles.make(name: 'Other', extra: {'iw': 'other'}))!;
      final theirs = (await owner.make(name: 'Theirs', extra: {'iw': 'theirs'}))!;
      Future<Circle> admin(bool on) async {
        expect(await owner.grantAdmin(theirs, maya.id, on: on), isTrue);
        return circles.join(Circle.fromJson(owner.bySeed(theirs.seed)!.toJson())!);
      }

      final asAdmin = await admin(true);
      final relay = _Words();
      await circles.renewInviteWords(words: relay.words);
      expect(relay.held, hasLength(3));
      relay.asked.clear();
      var choosing = expectLater(circles.setInviteWord(mine, 'next', words: relay.words), throwsStateError);
      // Taken away behind it, and that circle left too: it is let go all the same.
      final taking = expectLater(circles.setInviteWord(other, null, words: relay.words), throwsStateError);
      await _begun();
      expect(relay.asked, isEmpty, reason: 'its key is still being made');
      await circles.leave(mine);
      await circles.leave(other);
      await choosing;
      await taking;
      expect(relay.asked, ['word-drop']);

      choosing = expectLater(circles.setInviteWord(asAdmin, 'next', words: relay.words), throwsStateError);
      await _begun();
      await admin(false);
      await choosing;
      expect(relay.asked, ['word-drop']);
      expect(relay.held.keys, unorderedEquals([inviteWordHash('mine'), inviteWordHash('theirs')]));
    });

    test('of two words chosen one after the other the last stays, and the first is let go', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final club = (await circles.make(name: 'Club'))!;
      final relay = _Words();
      await Future.wait([for (final word in ['first', 'second']) circles.setInviteWord(club, word, words: relay.words)]);
      expect(relay.asked, ['word-set', 'word-set', 'word-drop']);
      expect(relay.held.keys, [inviteWordHash('second')]);
      expect(circles.bySeed(club.seed)!.inviteWord, 'second');
      expect(openInviteWord('second', relay.held.values.single), circles.bySeed(club.seed)!.link);
    });

    test('a word that is refused holds nothing up after it', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final club = (await circles.make(name: 'Club'))!;
      final relay = _Words();
      final taken = InviteWords(ask: (_) async => throw const InviteRelayError('Taken'));
      final refused = expectLater(circles.setInviteWord(club, 'taken', words: taken), throwsA(isA<InviteRelayError>()));
      await circles.setInviteWord(club, 'free', words: relay.words);
      await refused;
      expect(circles.bySeed(club.seed)!.inviteWord, 'free');
    });
  });

  group('keys2: My files, the command palette and folder sync', () {
    test('My files\' key three times in a row, and the synced list\'s key asked for three times at once', () async {
      final words = AccountCrypto.wordsOf(List.filled(16, 7));
      secrets['account_words'] = words.join(' ');
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ValueNotifier(0), unreached);
      final n = await _stretches(() async {
        for (var i = 0; i < 3; i++) {
          expect(await me.mineKey(), hasLength(32));
        }
        expect(await Future.wait([me.curlReady(), me.curlReady(), me.curlReady()]), everyElement(isTrue));
      });
      _perf('keys2', 'words stretched on the screens\' isolate off a Mac: My files\' key three times and three askers of the synced list\'s at once', n, 'times');
      // 6 before.
      expect(n, 0);

      final stood = [for (var i = 0; i < 5; i++) await _stall(me.mineKey)];
      _perf('keys2', 'longest the screens\' isolate stood still while My files\' key was made, off a Mac (rough, the middle of five)', _median(stood), 'ms');
    });

    test('forgotten while they are stretched: nothing is made of them, and the next account\'s are its own', () async {
      final before = AccountCrypto.wordsOf(List.filled(16, 7)), after = AccountCrypto.wordsOf(List.filled(16, 9));
      secrets['account_words'] = before.join(' ');
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ValueNotifier(0), unreached);
      final mine = me.mineKey(), ready = me.curlReady();
      await _begun();
      // Signed out (Account._forgetHere), and in to another account at once.
      me.forgetCurlKey();
      secrets['account_words'] = after.join(' ');
      final next = me.mineKey(), nextReady = me.curlReady();
      expect(await mine, isNull);
      expect(await ready, isFalse);
      expect(await next, Me.mineKeyOf(after));
      expect(await nextReady, isTrue);
      // Out of it, with no word kept.
      me.forgetCurlKey();
      secrets.clear();
      expect(await me.mineKey(), isNull);
      expect(await me.curlReady(), isFalse);
    });

    test('My files opened three times: the key pair that owns it', () async {
      final key = Me.mineKeyOf(AccountCrypto.wordsOf(List.filled(16, 8)));
      final before = Drive.pairs;
      final opened = [for (var i = 0; i < 3; i++) Drive.channelOf(key)];
      expect({for (final c in opened) c.owner}, hasLength(1));
      final made = Drive.pairs - before;
      _perf('keys2', 'key pairs made to open My files three times', made, 'times');
      // 3 before.
      expect(made, 1);
      // Each account's own, as its seed makes it.
      expect(opened.first.owner, NetCrypto.hex(Drive.keysOf(opened.first.seed).public));
      final another = Drive.channelOf(Me.mineKeyOf(AccountCrypto.wordsOf(List.filled(16, 10))));
      expect(another.owner, NetCrypto.hex(Drive.keysOf(another.seed).public));
      expect(another.owner, isNot(opened.first.owner));
      expect(opened.every(Drive.isDrive) && Drive.isDrive(another), isTrue);
      final clock = Stopwatch()..start();
      for (var i = 0; i < 20; i++) {
        Drive.keysOf(opened.first.seed);
      }
      _perf('keys2', 'one such key pair (rough, of twenty)', clock.elapsedMicroseconds ~/ 20, 'us');
    });
  });
}
