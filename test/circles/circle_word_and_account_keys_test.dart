// A loaded machine takes its time over a stretch; a test cut short would go on counting under the ones after it.
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/account/account.dart';
import 'package:uplink_crypto/account_crypto.dart';
import 'package:ghost_messaging/circles/circles.dart';
import 'package:ghost_messaging/circles/invite_word.dart';
import 'package:ghost_messaging/files/drive.dart';
import 'package:ghost_messaging/invites/invite_relay.dart' show InviteRelayError;
import 'package:ghost_messaging/me/me.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart';
import 'package:ghost_messaging/sms.dart' show Sms;
import 'package:ghost_relay/accounts.dart';
import 'package:ghost_relay/handles.dart';

import '../account/account_flow_test.dart' show Device, FakeTexts;
import '../support/relay_words.dart';

// The account's keys, made of its words, and a circle's invite word: what happens meanwhile (a sign-out, another choice of
// word) is tried here. A word is stretched in the core, apart from this isolate, so the app goes on while it is.

/// Long enough for what was just asked for to be under way on the core's threads, and far too short for it to be done.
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

  /// The answers wait for this, where it is set; and it says no to the word [taken].
  Completer<void>? answers;
  String? taken;
  InviteWords get words => InviteWords(ask: (what) async {
        final h = what['h'] as String;
        asked.add('${what['dir']}');
        await answers?.future;
        if (taken != null && h == inviteWordHash(taken!)) throw const InviteRelayError('Taken');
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

  group('the account\'s words', () {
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

    test('a new password chosen while the day\'s backup is being sealed: it is sealed under the new one', () async {
      await signedIn();
      final next = await PasswordKey.make('a newer horse battery');
      final sealing = install.account.refresh(force: true);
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

    test('a device listed under another hub name is listed again', () async {
      await signedIn();
      install.otherHub = true;
      install.asked.clear();
      await install.account.check();
      expect(install.asked.take(2), ['acct-hello', 'acct-devices']);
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
      // As Account.finish keeps them, before the address is the other's.
      install.secrets['account_words'] = another.join(' ');
      install.secrets['account_pwkey'] = next.toJson();
      final asked = [...install.asked];
      expect(await sealing, isFalse);
      expect(install.asked, asked);
    });
  });

  group('a circle\'s invite word', () {
    // Sealed by Node's WebCrypto as the site's page opens them (PBKDF2-SHA256, 60,000 rounds, AES-256-GCM): not by this app.
    const link = 'https://uplinkmessenger.com/join/#c.7777777777777777777777777777777777777777777777777777777777777777.Qm9vayBDbHVi';
    const sealed = 'AAECAwQFBgcICQoLcKLV2OrJGqmcm5G3CdmiOIR/fZ/dGlU/wyEMu+cfabAqWmETjwRSZkAiJuFENxpEbCEcKLVCdTYD9JiT2JJ5msCkBqlMvnwgXQaf/oLYWOrYQmFgOHjRchblTfDFkhuyNPMK5KHi55YhNDnsGv2buAmbsADMaWo/4/jn49JH1WFj';

    test('what is sealed aside opens as before, and nothing opens that did not', () async {
      expect(NetCrypto.hex(await inviteWordKey('bookclub')), '0aa7ae5eae49a2ae971ba68330212808612cd076acd7d8a8a9ea34f4153c5585');
      expect(await openInviteWord('bookclub', sealed), link);
      final relay = _Words(), circles = Circles.forTest();
      Future<String?> resolve(String word) => relay.words.resolve(word, circles: circles);
      relay.held[inviteWordHash('bookclub')] = sealed;
      expect(await resolve('bookclub'), link);
      relay.held[inviteWordHash('book-club')] = await sealInviteWord('book-club', link);
      expect(await resolve('book-club'), link);
      // Another word's, one cut short, one that is no blob, no circle's link, and none at all.
      relay.held[inviteWordHash('other-club')] = sealed;
      expect(await resolve('other-club'), isNull);
      for (final bad in [sealed.substring(0, 60), 'not a blob!', await sealInviteWord('bookclub', 'https://example.com/')]) {
        relay.held[inviteWordHash('bookclub')] = bad;
        expect(await resolve('bookclub'), isNull, reason: bad);
      }
      relay.held.clear();
      expect(await resolve('bookclub'), isNull);
      // What the relay says no to is thrown as it was.
      relay.taken = 'bookclub';
      await expectLater(resolve('bookclub'), throwsA(isA<InviteRelayError>()));
    });

    test('a word taken away while it is being claimed again is let go of after, and one whose circle is left meanwhile not claimed', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final club = (await circles.make(name: 'Club', extra: {'iw': 'club'}))!, other = (await circles.make(name: 'Other', extra: {'iw': 'other'}))!;
      final relay = _Words()..answers = Completer();
      await circles.renewInviteWords(words: relay.words);
      await _begun();
      expect(relay.asked, ['word-set']);
      final taking = circles.setInviteWord(club, null, words: relay.words);
      await circles.leave(other);
      relay.answers!.complete();
      await taking;
      expect(relay.asked, ['word-set', 'word-drop']);
      expect(relay.held, isEmpty);
      expect(circles.all.map((c) => c.inviteWord), everyElement(isNull));
    });

    test('of two words chosen one after the other the last stays, and the first is let go', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final club = (await circles.make(name: 'Club'))!;
      final relay = _Words();
      await Future.wait([for (final word in ['first', 'second']) circles.setInviteWord(club, word, words: relay.words)]);
      expect(relay.asked, ['word-set', 'word-set', 'word-drop']);
      expect(relay.held.keys, [inviteWordHash('second')]);
      expect(circles.bySeed(club.seed)!.inviteWord, 'second');
      expect(await openInviteWord('second', relay.held.values.single), circles.bySeed(club.seed)!.link);
    });

    test('a word that is refused holds nothing up after it', () async {
      final circles = Circles.forTest(signer: KeysSigner(NetKeys.generate()));
      final club = (await circles.make(name: 'Club'))!;
      final relay = _Words()..taken = 'taken';
      final refused = expectLater(circles.setInviteWord(club, 'taken', words: relay.words), throwsA(isA<InviteRelayError>()));
      await circles.setInviteWord(club, 'free', words: relay.words);
      await refused;
      expect(circles.bySeed(club.seed)!.inviteWord, 'free');
    });
  });

  group('My files, the command palette and folder sync', () {
    test('forgotten while they are read: nothing is made of them, and the next account\'s are its own', () async {
      final before = AccountCrypto.wordsOf(List.filled(16, 7)), after = AccountCrypto.wordsOf(List.filled(16, 9));
      secrets['account_words'] = before.join(' ');
      final me = Me.forTest();
      await me.start(MemoryMeStore(), ValueNotifier(0), unreached);
      final mine = me.mineKey(), ready = me.curlReady();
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
      // 3 before.
      expect(made, 1);
      // Each account's own, as its seed makes it.
      expect(opened.first.owner, NetCrypto.hex(Drive.keysOf(opened.first.seed).public));
      final another = Drive.channelOf(Me.mineKeyOf(AccountCrypto.wordsOf(List.filled(16, 10))));
      expect(another.owner, NetCrypto.hex(Drive.keysOf(another.seed).public));
      expect(another.owner, isNot(opened.first.owner));
      expect(opened.every(Drive.isDrive) && Drive.isDrive(another), isTrue);
    });
  });
}
