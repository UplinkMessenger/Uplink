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
import 'package:ghost_messaging/inbox/helper_store.dart';
import 'package:ghost_messaging/market/market_models.dart' show CatalogEntry;
import 'package:ghost_relay/market_team_protocol.dart';
import 'package:ghost_messaging/market/team_uplink.dart';
import 'package:ghost_messaging/plugins/pack/pack.dart';
import 'package:ghost_messaging/plugins/registry.dart';
import 'package:ghost_messaging/ui/settings/settings_panes.dart' show appVersion;
import 'package:ghost_messaging/wallet/own_wallet.dart';

import '../support/market_fakes.dart';

// The sixth performance audit, batch "start2": what a start of the app does in one go on the isolate that draws, what
// its first page waits for, and what it holds in memory meanwhile.
//
// - start22: with one withdrawal signed by a wallet kept, the first page waited for an answer from the chain at every
//   start, on a device with no plugin from the Marketplace too (lib/plugins/pack/installed.dart). Now only a device with
//   one waits, and a computer asks for the answer while it looks for its update.
// - start23: on Windows and Linux each linked network's helper went through Dart's own SHA-256 before every start of it
//   (lib/inbox/helper_store.dart). Now through the core (native/core).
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
    final path = (await store.ensure('discord'))!;
    expect(await store.ensure('discord'), path);
    expect(fetched, 1);

    // One byte of it changed, it isn't run: thrown away, and fetched again.
    File(path).writeAsBytesSync(Uint8List.fromList(helper)..[12 << 20] ^= 1);
    expect(await store.ensure('discord'), path);
    expect(fetched, 2);
    expect(File(path).readAsBytesSync(), helper);
  });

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
