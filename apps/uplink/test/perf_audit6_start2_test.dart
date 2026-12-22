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
import 'package:ghost_messaging/aside.dart';
import 'package:ghost_messaging/desktop/update_native.dart';
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/market/team_protocol.dart';
import 'package:ghost_messaging/market/team_uplink.dart';
import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/settings_panes.dart' show appVersion;
import 'package:ghost_messaging/voice/channels.dart' show Voice;
import 'package:ghost_messaging/voice/hangout.dart';
import 'package:ghost_messaging/voice/space_history.dart';
import 'package:ghost_messaging/voice/space_seals.dart';
import 'package:ghost_messaging/voice/voice.dart';
import 'package:ghost_messaging/wallet/own_wallet.dart';

import 'support/market_fakes.dart';
import 'support/open_space_fakes.dart';

// The sixth performance audit, batch "start2": what a start of the app does in one go on the isolate that draws, what
// its first page waits for, and what it holds in memory meanwhile.
//
// - start21: every space's kept messages were read from the disk and made into messages in the one turn that joins the
//   spaces as the relay comes up, and the signatures of their descriptions and pins checked in it (lib/voice/).
// - start22: with one withdrawal signed by a wallet kept, the first page waited for an answer from the chain at every
//   start, on a device with no plugin from the Marketplace too (lib/plugins/pack/installed.dart).
// - start23: on Windows and Linux each linked network's helper went through Dart's own SHA-256 before every start of it
//   (lib/inbox/helper_store.dart). Needs the library the desktop's updates come with, as
//   test/desk_update_chunks_test.dart does: `--dart-define=UPLINK_UPDATE_TEST_LIBRARY=<native/uplink-update's>`.
// - start24: the Mac's and the iPhone's loops that read a file piece by piece kept every piece until they were done.
//   What that held is measured by tool/perf/read_memory.sh, which runs them.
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
    Future<void> started() async {}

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
      await turns();
      perf('start21', 'those signatures checked once every space is joined', NetCrypto.verifications - before, 'signatures');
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
      for (final c in all) {
        expect(voice.readMarks[c.seed], from + (each - 1) * 60000);
        expect(voice.unreadIn(c), 0);
      }
    });

    test('how long that turn is', () async {
      final all = await kept(with_: 0);
      read(all);
      final took = <int>[];
      for (var round = 0; round < 12; round++) {
        final clock = Stopwatch()..start();
        join(all);
        clock.stop();
        // The first few are the compiler's.
        if (round >= 3) took.add(clock.elapsedMicroseconds);
        await turns();
        voice.setCircled(const []);
        await turns();
        voice.clearHangouts();
      }
      perf('start21', 'the turn that joins 40 spaces of 250 kept messages, median of ${took.length} (noisy, not a release build)', median(took), 'ms');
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

    InstalledPlugins on(_Chain chain) => InstalledPlugins(root: root, registry: PluginRegistry([]), team: TeamRoster(read: chain.read));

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
      chain.answers();
      await turns();
      // The update has been looked for. What is asked from here on is waited for.
      chain.holds();
      final (waits, loading) = await start(plugins);
      perf('start22', 'a computer with a plugin approved by a wallet: lookups on the chain waited for after the update was looked for', waits ? 1 : 0, 'lookups');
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
  });
}

/// As HelperStore reads one off the thread that draws, where nothing of the computer's does it.
Future<String> _inDart(String path) => runAside(() async => '${await sha256.bind(File(path).openRead()).first}');

/// The chain, as a device asks it who is on Team Uplink: how often it was asked, and an answer when it is told to.
class _Chain {
  _Chain(this.answer);
  final String answer;
  int asked = 0;
  Completer<void> _may = Completer();

  void answers() => _may.isCompleted ? null : _may.complete();
  void holds() => _may = Completer();

  Future<String> read() async {
    asked++;
    await _may.future;
    return answer;
  }
}
