// A loaded machine takes its time over 10,000 messages a round, and over a helper's 26 MB.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:uplink_crypto/aside.dart';
import 'package:ghost_messaging/desktop/update_native.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/market/market_models.dart' show CatalogEntry;
import 'package:ghost_messaging/market/team_protocol.dart';
import 'package:ghost_messaging/market/team_uplink.dart';
import 'package:uplink_crypto/crypto.dart';
import 'package:ghost_messaging/net/hub_carrier.dart' show KeysSigner;
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart' show appVersion;
import 'package:ghost_messaging/voice/channels.dart' show AppHangoutStore, Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/roles.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/space_seals.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';

import '../support/market_fakes.dart';
import '../support/open_space_fakes.dart';

// The sixth performance audit, batch "start2": what a start of the app does in one go on the isolate that draws, what
// its first page waits for, and what it holds in memory meanwhile.
//
// - start21: every space's kept messages were read from the disk and made into messages in the one turn that joins the
//   spaces as the relay comes up, and the signatures of their descriptions and pins checked in it (lib/voice/). Now they
//   are read and made on another isolate as the app starts, and a signature is checked when something first asks.
// - start22: with one withdrawal signed by a wallet kept, the first page waited for an answer from the chain at every
//   start, on a device with no plugin from the Marketplace too (lib/plugins/pack/installed.dart). Now only a device with
//   one waits, and a computer asks for the answer while it looks for its update.
// - start23: on Windows and Linux each linked network's helper went through Dart's own SHA-256 before every start of it
//   (lib/inbox/helper_store.dart). Now through the updates' library. Needs that library, as
//   test/desktop/desk_update_chunks_test.dart does: `--dart-define=UPLINK_UPDATE_TEST_LIBRARY=<native/uplink-update's>`.
// - start24: the Mac's and the iPhone's loops that read a file piece by piece kept every piece until they were done.
//   What that held, and holds, is measured by tool/perf/read_memory.sh, which runs them.
//
// Each measurement prints `PERF|<finding>|<what>|<number>|<unit>`: exact counts, but for those in milliseconds, which
// nothing is held to.
void perf(String finding, String what, num number, String unit) {
  // ignore: avoid_print
  print('PERF|$finding|$what|$number|$unit');
}

/// Until all that needs nobody else's answer is done.
Future<void> turns() async {
  for (var i = 0; i < 50; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

double median(List<int> microseconds) => ((microseconds..sort())[microseconds.length ~/ 2] / 100).round() / 10;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('start21: the spaces kept here, joined as the relay comes up', () {
    const spaces = 40, each = 250, described = 5;
    final history = SpaceHistory.instance, voice = Voice.instance;
    final from = DateTime.now().millisecondsSinceEpoch - const Duration(days: 4).inMilliseconds;
    late Directory dir;
    late AppState app;
    late NetKeys ann;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('perf-start2');
      history.dirForTest = dir;
      voice.testApp = app = AppState();
      ann = NetKeys.generate();
      SpaceSeals.checker = (jobs) async => List.filled(jobs.length, true);
    });
    tearDown(() async {
      voice.setCircled(const []);
      await turns();
      voice
        ..clearHangouts()
        ..clearRead()
        ..testRoute = null
        ..testApp = null;
      SpaceSeals.checker = null;
      history.dirForTest = null;
      dir.deleteSync(recursive: true);
    });

    File file(VoiceChannel c) => File('${dir.path}/${c.chatRoom}.json');

    /// About 350 bytes as it is kept, with its writer's seal.
    HangoutMessage message(int space, int i) => HangoutMessage(
          id: (space * 100000 + i).toRadixString(16).padLeft(16, '0'),
          from: ann.id,
          name: 'Ann Example',
          text: 'Message $i of a conversation that went on for quite a while, as these ones will.',
          at: from + i * 60000,
          seal: SpaceSeals.pack(ann.public, Uint8List(64)..buffer.asByteData().setUint32(0, space * 100000 + i)),
        );

    /// Text spaces as an earlier run of the app left them, each with its messages in its file; the first [with_] with a
    /// description and a pin their owner signed.
    Future<List<VoiceChannel>> kept({int with_ = described}) async {
      final out = <VoiceChannel>[];
      for (var s = 0; s < spaces; s++) {
        final owner = NetKeys.generate();
        final c = VoiceChannel(seed: NetCrypto.hex(NetCrypto.randomBytes(32)), name: 'space $s', kind: SpaceKind.text, owner: NetCrypto.hex(owner.public));
        file(c).writeAsStringSync(jsonEncode([for (var i = 0; i < each; i++) message(s, i).toStored()]));
        if (s < with_) {
          Future<Uint8List> sign(List<int> m) async => NetCrypto.sign(owner, m);
          app
            ..keep('hangout_${c.chatRoom}_about', jsonEncode((await SpaceAbout.sign(c.chatRoom, 'What space $s is for', 1, owner.id, owner.public, sign)).toJson()))
            ..keep('hangout_${c.chatRoom}_pin', jsonEncode((await SpacePin.sign(c.chatRoom, message(s, 3).id, 1, owner.id, owner.public, sign)).toJson()));
        }
        out.add(c);
      }
      return out;
    }

    /// Each of [all] read to its end by that earlier run.
    void read(List<VoiceChannel> all) {
      voice.setCircled(all);
      for (final c in all) {
        expect(voice.readUpTo(c.seed, from + each * 60000), isTrue);
      }
      voice.setCircled(const []);
    }

    /// What the app's start does about them before the relay is up (lib/main.dart, lib/desktop/main.dart).
    Future<void> started() => AppHangoutStore.readAhead();

    /// The relay comes up, and the spaces are joined: what that one turn read, made and checked.
    ({int reads, int parsed, int checks}) join(List<VoiceChannel> all) {
      voice.testRoute = FakeRoute(FakeHub(), NetKeys.generate().id);
      final reads = SpaceHistory.reads, parsed = HangoutMessage.parsed, checks = NetCrypto.verifications;
      voice.setCircled(all);
      return (reads: SpaceHistory.reads - reads, parsed: HangoutMessage.parsed - parsed, checks: NetCrypto.verifications - checks);
    }

    test('40 spaces of 250 messages, 5 of them with a description and a pin', () async {
      final all = await kept();
      read(all);
      await started();
      final before = NetCrypto.verifications;
      final turn = join(all);
      perf('start21', 'the turn that joins 40 spaces of 250 kept messages: files read on the isolate that draws', turn.reads, 'files');
      perf('start21', 'the turn that joins 40 spaces of 250 kept messages: messages made from JSON on the isolate that draws', turn.parsed, 'messages');
      perf('start21', 'the turn that joins 40 spaces, 5 with a description and a pin: signatures checked in it', turn.checks, 'signatures');
      expect(turn, (reads: 0, parsed: 0, checks: 0));
      await turns();
      perf('start21', 'those signatures checked once every space is joined', NetCrypto.verifications - before, 'signatures');
      expect(NetCrypto.verifications - before, 2 * described);
      for (final (s, c) in all.indexed) {
        final room = voice.heldHangout(c)!;
        expect(room.reached, isTrue);
        expect(jsonEncode([for (final m in room.messages) m.toStored()]) == file(c).readAsStringSync(), isTrue, reason: 'space $s has its messages, one by one');
        expect(room.about, s < described ? 'What space $s is for' : isNull);
        expect(room.pinned, s < described ? message(s, 3).id : isNull);
      }
    });

    test('and joined for the first time, with no mark of what was read', () async {
      final all = await kept();
      await started();
      final turn = join(all);
      perf('start21', 'the turn that joins 40 spaces of 250 kept messages for the first time: files read on the isolate that draws', turn.reads, 'files');
      perf('start21', 'the turn that joins 40 spaces of 250 kept messages for the first time: messages made from JSON on the isolate that draws', turn.parsed, 'messages');
      expect((turn.reads, turn.parsed), (0, 0));
      for (final c in all) {
        expect(voice.readMarks[c.seed], from + (each - 1) * 60000);
        expect(voice.unreadIn(c), 0);
      }
    });

    test('how long that turn is', () async {
      final all = await kept(with_: 0);
      read(all);
      final took = <int>[], ahead = <int>[];
      for (var round = 0; round < 24; round++) {
        if (round.isOdd) await started();
        final clock = Stopwatch()..start();
        join(all);
        clock.stop();
        // The first few are the compiler's.
        if (round >= 6) (round.isOdd ? ahead : took).add(clock.elapsedMicroseconds);
        await turns();
        voice.setCircled(const []);
        await turns();
        voice.clearHangouts();
      }
      perf('start21', 'the turn that joins 40 spaces of 250 kept messages, none read ahead, median of ${took.length} (noisy, not a release build)', median(took), 'ms');
      perf('start21', 'the turn that joins 40 spaces of 250 kept messages, median of ${ahead.length} (noisy, not a release build)', median(ahead), 'ms');
    });

    String stored(List<HangoutMessage> messages) => jsonEncode([for (final m in messages) m.toStored()]);

    test('a space is read as it is now, whatever was read ahead of it', () async {
      final store = AppHangoutStore(app);
      final rooms = [for (var i = 0; i < 8; i++) '$i' * 32];
      File base(int i) => File('${dir.path}/${rooms[i]}.json');
      List<HangoutMessage> of(int space, int many) => [for (var i = 0; i < many; i++) message(space, i)];
      String now(int i) => stored(store.messages(rooms[i]));
      for (var i = 0; i < rooms.length; i++) {
        base(i).writeAsStringSync(i == 7 ? '{' : stored(of(i, 3)));
      }

      // Asked for before it has come, it is read as ever; what is said meanwhile is the newest.
      final coming = AppHangoutStore.readAhead();
      final reads = SpaceHistory.reads;
      expect(now(0), stored(of(0, 3)));
      expect(SpaceHistory.reads - reads, 1);
      store.keepMessages(rooms[1], of(1, 4));
      await coming;
      expect(now(0), stored(of(0, 3)));
      expect(SpaceHistory.reads - reads, 1);
      expect(identical(store.messages(rooms[0]), store.messages(rooms[0])), isTrue, reason: 'however often it is asked for');
      expect(now(1), stored(of(1, 4)));

      // Said here since, before it is written and after.
      store.keepChanges(rooms[2], of(2, 5), changed: of(2, 5).sublist(3));
      expect(now(2), stored(of(2, 5)));
      await history.flush();
      expect(File('${dir.path}/${rooms[2]}.tail').existsSync(), isTrue);
      expect([now(1), now(2)], [stored(of(1, 4)), stored(of(2, 5))]);

      // Written since by another (a conversation's bubble has an engine beside the app's): longer, just as long, more at
      // the end of its tail, and gone.
      base(3).writeAsStringSync(stored(of(3, 6)));
      expect(base(4).lengthSync(), stored(of(9, 3)).length);
      base(4).writeAsStringSync(stored(of(9, 3)));
      File('${dir.path}/${rooms[5]}.tail').writeAsStringSync('\n${jsonEncode({'on': base(5).lengthSync()})}\n${jsonEncode(message(5, 3).toStored())}\n');
      base(6).deleteSync();
      expect([now(3), now(4), now(5), now(6)], [stored(of(3, 6)), stored(of(9, 3)), stored(of(5, 4)), '[]']);
      expect(now(7), '[]', reason: 'one that can\'t be made out is nothing kept, as ever');

      // The spaces joined, it is let go of; and so is what comes only then.
      final kept = SpaceHistory.reads;
      history.dropAhead();
      expect(now(0), stored(of(0, 3)));
      final late = AppHangoutStore.readAhead();
      voice.setCircled(const []);
      await late;
      expect(now(0), stored(of(0, 3)));
      expect(SpaceHistory.reads - kept, 2);
    });

    test('none is read ahead that was left long ago, nor more than eight megabytes, the newest first', () async {
      final now = DateTime.now(), text = stored([HangoutMessage(id: 'one', from: ann.id, name: 'Ann', text: 'x' * 1500000, at: from)]);
      String room(int i) => '$i' * 32;
      void write(int i, String words, Duration ago) => File('${dir.path}/${room(i)}.json')
        ..writeAsStringSync(words)
        ..setLastModifiedSync(now.subtract(ago));
      for (var i = 0; i < 6; i++) {
        write(i, text, Duration(hours: i));
      }
      write(6, '[]', const Duration(days: 39));
      write(7, '[]', const Duration(days: 41));
      File('${dir.path}/notes.json').writeAsStringSync('[]');
      await AppHangoutStore.readAhead();
      expect([for (var i = 0; i < 8; i++) if (history.ahead<HangoutMessage>(room(i)) != null) i], [0, 1, 2, 3, 4, 6]);
      expect(AppHangoutStore(app).messages(room(5)).single.id, 'one');
    });

    test('it is let go of once all are joined, also where the circles had said their spaces before the relay was there', () async {
      final all = await kept(with_: 0);
      read(all);
      await started();
      bool ahead(VoiceChannel c) => history.ahead<HangoutMessage>(c.chatRoom) != null;
      // A computer that took on its phone's identity starts its circles beside its routes (lib/desktop/main.dart).
      voice.setCircled(all);
      expect(all.where(ahead), hasLength(spaces), reason: 'still to be joined');
      voice.testRoute = FakeRoute(FakeHub(), NetKeys.generate().id);
      final parsed = HangoutMessage.parsed, written = SpaceHistory.bytesWritten;
      // Has the spaces looked at again, as the relay does as it comes up.
      final own = await voice.make('Notes', kind: SpaceKind.text);
      expect([for (final c in all) voice.heldHangout(c)?.messages.length], everyElement(each));
      expect((HangoutMessage.parsed, SpaceHistory.bytesWritten), (parsed, written));
      expect(all.where(ahead), isEmpty);
      await voice.forget(own);
    });

    test('a description and a pin are checked when first asked for, by the roster they were kept under', () async {
      final hub = FakeHub(), owner = NetKeys.generate(), bob = NetKeys.generate();
      final c = VoiceChannel.make('Book club', owner: NetCrypto.hex(owner.public), kind: SpaceKind.text);
      HangoutRoom room(NetKeys by, HangoutStore store) => HangoutRoom(channel: c, route: FakeRoute(hub, by.id), name: 'x', signer: KeysSigner(by), store: store);
      final owners = room(owner, MemoryHangoutStore());
      await owners.open();
      expect(await owners.setRole(bob.id, Role.admin), isTrue);

      // As an earlier run of the app left them: Bob an admin, and his the description and the pin.
      final store = MemoryHangoutStore()..keepRoster(c.chatRoom, owners.roster);
      Future<Uint8List> sign(List<int> m) async => NetCrypto.sign(bob, m);
      store
        ..keepAbout(c.chatRoom, jsonEncode((await SpaceAbout.sign(c.chatRoom, 'Fiction on Fridays', 4, bob.id, bob.public, sign)).toJson()))
        ..keepPin(c.chatRoom, jsonEncode((await SpacePin.sign(c.chatRoom, 'the list', 2, bob.id, bob.public, sign)).toJson()));
      final before = NetCrypto.verifications;
      final asked = room(ann, store), unasked = room(owner, store);
      expect(NetCrypto.verifications - before, 0);
      expect(asked.about, 'Fiction on Fridays');
      expect(NetCrypto.verifications - before, 1);
      expect([asked.about, asked.pinned], ['Fiction on Fridays', 'the list']);
      expect(NetCrypto.verifications - before, 2);

      // He is no admin any more before anything asked: they go, and are back once he is one again.
      expect(await unasked.setRole(bob.id, Role.member), isTrue);
      expect([unasked.about, unasked.pinned], [isNull, isNull]);
      expect(await unasked.setRole(bob.id, Role.admin), isTrue);
      expect([unasked.about, unasked.pinned], ['Fiction on Fridays', 'the list']);
      await owners.close();
    });
  });

  group('start22: a withdrawal signed by a wallet, kept from an earlier start', () {
    final wallet = OwnWallet.fromSeed(List.filled(64, 6));
    final address = wallet.address.toLowerCase();
    final team = '0x${[TeamProtocol.chain, 64, 1].map((n) => n.toRadixString(16).padLeft(64, '0')).join()}${address.substring(2).padLeft(64, '0')}';
    final reviewer = TeamReviewer(address, TeamRoster(read: () async => team), current: () => address, sign: (s) async => wallet.signText(s));
    final pack = billsPack(), bytes = packBytes(pack), sha = sha256Hex(bytes);
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('perf-start2'));
    tearDown(() => root.deleteSync(recursive: true));

    InstalledPlugins on(_Chain chain, {List<String>? keys}) => InstalledPlugins(root: root, registry: PluginRegistry([]), reviewKeys: keys, team: TeamRoster(read: chain.read));

    void keep(List<PackRevocation> withdrawn) =>
        File('${root.path}/revoked.json').writeAsStringSync(jsonEncode({'v': 1, 'at': 0, 'revoked': [for (final r in withdrawn) r.toJson()], 'retired': const []}));

    /// [plugins] read as the app starts: whether its first page still waits once all is done that needs no answer from
    /// the chain, and when it has them.
    Future<(bool, Future<void>)> start(InstalledPlugins plugins) async {
      var up = false;
      final loading = plugins.load(AppState(), appVersion: appVersion, within: const Duration(minutes: 1)).then((_) => up = true);
      await turns();
      return (!up, loading);
    }

    test('on a device with no plugin from the Marketplace', () async {
      keep([await reviewer.revoke(pack.id, sha, 'Replaced')]);
      final chain = _Chain(team), plugins = on(chain);
      final (waits, loading) = await start(plugins);
      perf('start22', 'a start with no Marketplace plugin here and one withdrawal signed by a wallet kept: lookups on the chain the first page waits for', waits ? 1 : 0, 'lookups');
      expect(waits, isFalse);
      chain.answers();
      await loading;
      await turns();
      perf('start22', 'a start with no Marketplace plugin here and one withdrawal signed by a wallet kept: lookups made in all', chain.asked, 'lookups');
      expect(chain.asked, 1);
      expect(plugins.isRevoked(pack.id, sha), isTrue);
      expect((await plugins.installReviewed(bytes, await reviewer.approve(pack.id, pack.version, sha))).code, 'revoked');
    });

    test('on a computer, whose update is looked for first, with a plugin approved by a wallet', () async {
      final before = on(_Chain(team)..answers());
      await before.load(AppState(), appVersion: appVersion);
      final added = await before.installReviewed(bytes, await reviewer.approve(pack.id, pack.version, sha));
      expect(added.ok, isTrue, reason: added.message);
      keep([await reviewer.revoke(pack.id, '0' * 64, 'An older copy')]);

      final chain = _Chain(team), plugins = on(chain)..prepare(appVersion);
      await turns();
      perf('start22', 'a computer with a plugin approved by a wallet: lookups on the chain begun while the update is looked for', chain.asked, 'lookups');
      expect(chain.asked, 1);
      chain.answers();
      await turns();
      // The update has been looked for. What is asked from here on is waited for.
      chain.holds();
      final (waits, loading) = await start(plugins);
      perf('start22', 'a computer with a plugin approved by a wallet: lookups on the chain waited for after the update was looked for', waits ? 1 : 0, 'lookups');
      expect(waits, isFalse);
      chain.answers();
      await loading;
      perf('start22', 'a computer with a plugin approved by a wallet: lookups made in all', chain.asked, 'lookups');
      expect(chain.asked, 1);
      expect(plugins.store.single.running, isTrue);
      expect(plugins.isRevoked(pack.id, '0' * 64), isTrue);
    });

    test('on a phone with a plugin approved by a wallet, the answer says whether it may run, and is waited for', () async {
      final before = on(_Chain(team)..answers());
      await before.load(AppState(), appVersion: appVersion);
      expect((await before.installReviewed(bytes, await reviewer.approve(pack.id, pack.version, sha))).ok, isTrue);
      keep([await reviewer.revoke(pack.id, sha, 'Replaced')]);
      final chain = _Chain(team), plugins = on(chain);
      final (waits, loading) = await start(plugins);
      expect(waits, isTrue);
      chain.answers();
      await loading;
      expect(chain.asked, 1);
      expect(plugins.store.single.running, isFalse);
      expect(plugins.store.single.problem, 'revoked');
    });

    test('what is asked for right after a start with none here waits for it: an Add, and what the Marketplace offers', () async {
      final approval = await reviewer.approve(pack.id, pack.version, sha), withdrawal = await reviewer.revoke(pack.id, sha, 'Replaced');
      keep([withdrawal]);
      final chain = _Chain(team), plugins = on(chain);
      await plugins.load(AppState(), appVersion: appVersion);
      expect(plugins.loaded, isTrue);
      expect(plugins.isRevoked(pack.id, sha), isFalse);
      expect(plugins.withdrawalsDue, isNotNull);

      final relay = FakeRelay();
      await relay.list(pack, entry: CatalogEntry(id: pack.id, version: pack.version, sha256: sha, approval: approval));
      final market = marketOver(relay, Directory('${root.path}/market'), installed: plugins);
      final looked = market.refresh(force: true), adding = plugins.installReviewed(bytes, approval);
      final heard = plugins.takeRevocations({'revoked': [withdrawal.toJson()]});
      await turns();
      expect(market.listings, isEmpty);
      chain.answers();
      expect((await adding).code, 'revoked');
      await Future.wait([looked, heard]);
      expect(market.listings, isEmpty);
      expect(relay.paths.where((p) => p.contains('/packages/')), isEmpty, reason: 'nor fetched');
      expect(plugins.withdrawalsDue, isNull);
      expect(plugins.signaturesChecked, 1, reason: 'once, though it was handed over again');
      expect(chain.asked, 1);
    });

    test('a withdrawal by a review key that comes while those kept wait for the chain is taken before what is asked for after it', () async {
      keep([await reviewer.revoke(pack.id, '0' * 64, 'An older copy')]);
      final chain = _Chain(team), plugins = on(chain, keys: [reviewKey]), approval = await approvalOf(pack);
      await plugins.load(AppState(), appVersion: appVersion);
      expect(plugins.withdrawalsDue, isNotNull);
      final heard = withdraw(plugins, pack, 'Replaced');
      await turns();
      final adding = plugins.installReviewed(bytes, approval);
      chain.answers();
      expect((await adding).code, 'revoked');
      await heard;
      expect(Directory('${root.path}/store').existsSync(), isFalse);
    });

    test('with no answer from the chain nothing is held up for longer, and it is asked again as it always was', () async {
      final withdrawal = await reviewer.revoke(pack.id, sha, 'Replaced');
      keep([withdrawal]);
      final chain = _Chain(team, failing: 1)..answers(), plugins = on(chain);
      await plugins.load(AppState(), appVersion: appVersion);
      await turns();
      expect(plugins.withdrawalsDue, isNull);
      expect(plugins.isRevoked(pack.id, sha), isFalse);
      expect(await plugins.takeRevocations({'revoked': [withdrawal.toJson()]}), 0);
      expect(plugins.isRevoked(pack.id, sha), isTrue);
      expect(chain.asked, 2);
    });

    test('a plugin that was withdrawn doesn\'t run because the first of two lookups had no answer', () async {
      final before = on(_Chain(team)..answers());
      await before.load(AppState(), appVersion: appVersion);
      expect((await before.installReviewed(bytes, await reviewer.approve(pack.id, pack.version, sha))).ok, isTrue);
      keep([await reviewer.revoke(pack.id, sha, 'Replaced')]);
      final chain = _Chain(team, failing: 1)..answers(), plugins = on(chain);
      await plugins.load(AppState(), appVersion: appVersion);
      expect(chain.asked, 2);
      expect((plugins.store.single.problem, plugins.store.single.running, plugins.store.single.revoked?.why), ('revoked', false, 'Replaced'));
    });

    test('what a computer asks early, before it has a network, is nobody\'s answer: it is asked again', () async {
      /// A start with a plugin that has [approval], and [withdrawn] kept; [heard] comes from the relay while what was
      /// asked early has no answer. How often the chain was asked, and what became of the plugin.
      Future<(int, bool, String?)> started(PackApproval approval, {List<PackRevocation> withdrawn = const [], List<PackRevocation> heard = const []}) async {
        keep(const []);
        final before = on(_Chain(team)..answers(), keys: [reviewKey]);
        await before.load(AppState(), appVersion: appVersion);
        expect((await before.installReviewed(bytes, approval)).ok, isTrue);
        keep(withdrawn);
        final chain = _Chain(team, failing: 1), plugins = on(chain, keys: [reviewKey])..prepare(appVersion);
        await turns();
        expect(chain.asked, 1);
        // The update has been looked for, and this still has no answer. Then it comes to nothing.
        final (_, loading) = await start(plugins);
        final hearing = plugins.takeRevocations({'revoked': [for (final r in heard) r.toJson()]});
        chain.answers();
        await Future.wait([loading, hearing]);
        final p = plugins.store.single;
        return (chain.asked, p.running, p.problem);
      }

      final byKey = await approvalOf(pack), byWallet = await reviewer.approve(pack.id, pack.version, sha);
      final withdrawal = await reviewer.revoke(pack.id, sha, 'Replaced'), another = await reviewer.revoke(pack.id, '0' * 64, 'An older copy');
      expect(await started(byKey, withdrawn: [withdrawal]), (2, false, 'revoked'), reason: 'approved by a review key, withdrawn by a wallet');
      expect(await started(byWallet), (2, true, null), reason: 'approved by a wallet');
      expect(await started(byKey, withdrawn: [another], heard: [withdrawal]), (2, false, 'revoked'), reason: 'withdrawn since');
    });

    test('a computer asks early only where its start would wait for the answer', () async {
      final withdrawal = await reviewer.revoke(pack.id, '0' * 64, 'An older copy');
      Future<int> early() async {
        final chain = _Chain(team)..answers(), plugins = on(chain, keys: [reviewKey])..prepare(appVersion);
        await turns();
        final asked = chain.asked;
        await plugins.load(AppState(), appVersion: appVersion);
        await turns();
        expect(chain.asked, File('${root.path}/revoked.json').existsSync() ? 1 : 0);
        return asked;
      }

      expect(await early(), 0, reason: 'nothing here');
      keep([withdrawal]);
      expect(await early(), 0, reason: 'no plugin here');
      File('${root.path}/revoked.json').deleteSync();
      final before = on(_Chain(team), keys: [reviewKey]);
      await before.load(AppState(), appVersion: appVersion);
      expect((await before.installReviewed(bytes, await approvalOf(pack))).ok, isTrue);
      expect(await early(), 0, reason: 'one approved by a review key, and no withdrawal for the chain to say');
      keep([withdrawal]);
      expect(await early(), 1);
    });
  });

  test('start23: a network\'s helper on Windows and Linux, fetched once and started again', () async {
    final root = Directory.systemTemp.createTempSync('perf-start2');
    addTearDown(() => root.deleteSync(recursive: true));
    final random = Random(23), helper = Uint8List(26 << 20);
    for (var i = 0; i < helper.length; i++) {
      helper[i] = random.nextInt(256);
    }
    final pin = HelperPin(file: 'discord-sidecar', version: 'abc1234', sha256: '${sha256.convert(helper)}', bytes: helper.length);
    var fetched = 0;
    final store = HelperStore(
      pins: {'linux-x64/discord': pin},
      root: root,
      platform: 'linux-x64',
      fetch: (url, path, {most, required got, required stop}) async {
        fetched++;
        (File('$path.part')..parent.createSync(recursive: true)).writeAsBytesSync(helper);
      },
    );
    final before = HelperStore.hashedInDart;
    final path = (await store.ensure('discord'))!;
    expect(await store.ensure('discord'), path);
    perf('start23', 'a 26 MB helper fetched once and started again: times it is read through Dart\'s own SHA-256', HelperStore.hashedInDart - before, 'files');
    expect(HelperStore.hashedInDart, before);
    expect(fetched, 1);

    // One byte of it changed, it isn't run: thrown away, and fetched again.
    File(path).writeAsBytesSync(Uint8List.fromList(helper)..[12 << 20] ^= 1);
    expect(await store.ensure('discord'), path);
    expect(fetched, 2);
    expect(File(path).readAsBytesSync(), helper);

    final dart = <int>[], native = <int>[];
    for (var i = 0; i < 7; i++) {
      final clock = Stopwatch()..start();
      expect(await _inDart(path), pin.sha256);
      dart.add(clock.elapsedMicroseconds);
      clock.reset();
      expect(await nativeUpdateDigest(path), pin.sha256);
      native.add(clock.elapsedMicroseconds);
    }
    perf('start23', 'a 26 MB helper read through Dart\'s own SHA-256, median of ${dart.length} (noisy, not a release build)', median(dart), 'ms');
    perf('start23', 'a 26 MB helper read through the updates\' own SHA-256, median of ${native.length} (noisy, not a release build)', median(native), 'ms');
  }, skip: !const bool.hasEnvironment('UPLINK_UPDATE_TEST_LIBRARY'));

  test('start24: the loops that read a file piece by piece let go of each piece', () {
    final loose = [
      for (final folder in ['macos/Runner', 'ios/Runner'])
        for (final f in Directory(folder).listSync().whereType<File>())
          if (f.path.endsWith('.swift'))
            for (final (i, line) in f.readAsLinesSync().indexed)
              if ((line.contains('readData(ofLength:') || line.contains('read(upToCount:')) && !line.contains('autoreleasepool')) '${f.path}:${i + 1}',
    ];
    perf('start24', 'loops of the Mac\'s and the iPhone\'s own that hold every piece of a file they have read until they are done', loose.length, 'loops');
    expect(loose, isEmpty);
  });
}

/// As HelperStore reads one off the thread that draws, where nothing of the computer's does it.
Future<String> _inDart(String path) => runAside(() async => '${await sha256.bind(File(path).openRead()).first}');

/// The chain, as a device asks it who is on Team Uplink: how often it was asked, and an answer when it is told to.
class _Chain {
  _Chain(this.answer, {this.failing = 0});
  final String answer;

  /// How many of the first lookups come to nothing.
  final int failing;
  int asked = 0;
  Completer<void> _may = Completer();

  void answers() => _may.isCompleted ? null : _may.complete();
  void holds() => _may = Completer();

  Future<String> read() async {
    final at = ++asked;
    await _may.future;
    return at > failing ? answer : throw const SocketException('no way there');
  }
}
