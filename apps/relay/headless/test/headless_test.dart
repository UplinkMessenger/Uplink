import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:ghost_messaging/net/crypto.dart';
import 'package:ghost_messaging/relay_host/handover.dart';
import 'package:ghost_messaging/relay_host/manage.dart';
import 'package:ghost_messaging/relay_host/relay_stats.dart';
import 'package:ghost_relay/fed_dial.dart' show DialRefused;
import 'package:test/test.dart';
import 'package:uplink_relay_headless/cli.dart';
import 'package:uplink_relay_headless/headless_relay.dart';
import 'package:uplink_relay_headless/prefs.dart';
import 'package:uplink_relay_headless/private_file.dart';
import 'package:uplink_relay_headless/service.dart';

/// Uplink Relay with no window (docs/CIRCLE_RELAYS.md, section 9): the relay run as a service on a server, paired with a
/// device by a code, and managed by that device's signed requests over the link, answered with the dashboard's stats and
/// signed by the relay. Nothing here listens; the official relay is never dialled.

class _Link implements ManageLink {
  final _in = StreamController<Map<String, Object?>>.broadcast();
  final sent = <Map<String, Object?>>[];
  @override
  Stream<Map<String, Object?>> get heard => _in.stream;
  @override
  void send(Map<String, Object?> frame) => sent.add(frame);
  void hear(Map<String, Object?> f) => _in.add(f);
}

Future<void> waitFor(bool Function() ok, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (!ok() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue, reason: what);
}

final _log = <String>[];

void main() {
  tearDown(() {
    if (_log.isNotEmpty) print(_log.join("\n"));
    _log.clear();
  });
  late Directory root, relayDir;
  setUp(() {
    root = Directory.systemTemp.createTempSync('uplink-relay-headless-');
    relayDir = Directory('${root.path}/Ghost Messaging/relay');
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<(HeadlessRelay, _Link)> start({List<String>? log, Map<String, String> environment = const {}}) async {
    final link = _Link();
    final relay = HeadlessRelay(
      relayDir: relayDir,
      prefs: await RelayPrefs.open(Directory('${root.path}/Uplink Relay')),
      linkOf: (_) => link,
      viaDial: (_) => Future.error(const DialRefused('a test dials no relay')),
      log: log?.add ?? (_) {},
      environment: environment,
    );
    addTearDown(relay.shutdown);
    await relay.start();
    return (relay, link);
  }

  group('the protocol', () {
    final device = NetKeys.generate(), relayKeys = NetKeys.generate(), now = DateTime.now();

    test('a request is signed by the device for one relay, fresh, and checked whole', () {
      final r = ManageRequest.make(device, relay: relayKeys.id, op: ManageOp.stats, now: now);
      expect(ManageRequest.check(r, relay: relayKeys.id, now: now), isNull);
      expect(ManageRequest.check(r, relay: 'ab' * 16, now: now), 'for another relay');
      expect(ManageRequest.check(r, relay: relayKeys.id, now: now.add(const Duration(minutes: 6))), 'stale');
      expect(
        ManageRequest.check({...r, 'op': ManageOp.pause}, relay: relayKeys.id, now: now),
        'bad signature',
        reason: 'the official relay can change nothing',
      );
      final other = NetKeys.generate();
      expect(ManageRequest.check({...r, 'by': other.id}, relay: relayKeys.id, now: now), 'key is not by');
      expect(ManageRequest.check({...r, 'op': 'shell'}, relay: relayKeys.id, now: now), 'unknown op');
    });

    test('an answer is signed by the relay\'s own key, whose name is the relay\'s', () {
      final r = ManageRequest.make(device, relay: relayKeys.id, op: ManageOp.stats, now: now);
      final a = ManageAnswer.make(relayKeys, r, body: {'x': 1});
      expect(ManageAnswer.check(a, relay: relayKeys.id, nonce: r['n'] as String), isNull);
      expect(
        ManageAnswer.check(
          {
            ...a,
            'body': {'x': 2},
          },
          relay: relayKeys.id,
          nonce: r['n'] as String,
        ),
        'bad signature',
      );
      expect(ManageAnswer.check(ManageAnswer.make(NetKeys.generate(), r), relay: relayKeys.id, nonce: r['n'] as String), 'not this answer');
    });

    test('the code and the link: Crockford letters, read forgivingly', () {
      final code = RelayPairing.newCode();
      expect(code, matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}$')));
      final link = RelayPairing.link(relayKeys.id, code);
      expect(RelayPairing.parse(link), (relayKeys.id, RelayPairing.normal(code)));
      expect(RelayPairing.parse('${relayKeys.id} ${code.toLowerCase()}'), (relayKeys.id, RelayPairing.normal(code)));
      expect(RelayPairing.normal('o1il-ABCD'), '0111ABCD');
      expect(RelayPairing.parse('ghostmsg://relay-pair?r=nothex&c=$code'), isNull);
    });

    test('a pairing code is spent once, and gone after five wrong tries or its time', () async {
      final slot = PairingSlot(relayDir);
      final code = await slot.open();
      expect(File('${relayDir.path}/pairing.json').readAsStringSync(), isNot(contains(RelayPairing.normal(code))), reason: 'only its salted hash is written');
      expect(await slot.take(code.toLowerCase()), isTrue);
      expect(await slot.take(code), isFalse, reason: 'spent');
      final again = await slot.open();
      for (var i = 0; i < 5; i++) {
        expect(await slot.take('0000-0000-0000'), isFalse);
      }
      expect(await slot.take(again), isFalse, reason: 'five wrong tries end it');
      final late = PairingSlot(relayDir, now: () => DateTime.now().add(const Duration(minutes: 31)));
      await PairingSlot(relayDir).open();
      expect(await late.waiting(), isFalse);
    });

    test('managers.json holds eight devices at most, each key its id\'s', () async {
      final book = ManagersBook(relayDir);
      for (var i = 0; i < 8; i++) {
        final k = NetKeys.generate();
        expect(await book.add(RelayManager(id: k.id, key: NetCrypto.hex(k.public), since: now)), isTrue);
      }
      final ninth = NetKeys.generate();
      expect(await book.add(RelayManager(id: ninth.id, key: NetCrypto.hex(ninth.public), since: now)), isFalse);
      final first = (await book.all()).first;
      expect(await book.remove(first.id.substring(0, 6)), 1);
      expect(await book.remove('ab'), 0, reason: 'six letters at least');
      expect((await book.all()).length, 7);
    });

    test('stats go as JSON and come back the same', () {
      final s = RelayStats(
        up: 5,
        down: 6,
        minute: const [(1, 2), (3, 4)],
        month: '2026-12',
        monthUp: 10,
        monthCap: 100,
        resets: DateTime.fromMillisecondsSinceEpoch(1796000000000),
        given: 8000000000000,
        diskByRoom: const {'aa': 3},
        driveFree: 7,
        diskLow: true,
        connections: 2,
      );
      final back = RelayStats.fromJson(s.toJson());
      expect(back.toJson(), s.toJson());
      expect(RelayStats.fromJson('not stats').toJson(), RelayStats.none.toJson());
    });
  });

  group('the relay on a server', () {
    test('missing credentials after a protected start block restart, and recovery restores service', () async {
      final own = Directory('${root.path}/Uplink Relay');
      await (await RelayPrefs.open(own)).secretKeep(HeadlessRelay.passKey, 'saved phrase');
      final (first, _) = await start();
      expect(first.running, isTrue);
      await first.shutdown();
      File('${own.path}/secrets.json').deleteSync();
      final log = <String>[];
      final (again, _) = await start(log: log);
      expect(again.running, isFalse);
      expect(again.handover.holding, isFalse);
      expect(log.join(), contains('pass phrase unavailable'));
      await again.shutdown();
      await (await RelayPrefs.open(own)).secretKeep(HeadlessRelay.passKey, 'saved phrase');
      final (restored, _) = await start();
      expect(restored.running, isTrue);
    });

    test('malformed credential stores never mean no pass phrase', () async {
      final own = Directory('${root.path}/Uplink Relay')..createSync();
      for (final bad in ['{', '[]', '{"relay_host_pass":42}']) {
        File('${own.path}/secrets.json').writeAsStringSync(bad);
        final (relay, _) = await start();
        expect(relay.running, isFalse);
        await relay.shutdown();
      }
    });

    test('a failed handover stays available until the receiving store commits', () async {
      final app = RelayHandover(folder: () async => relayDir, side: RelaySide.app);
      await app.give({}, 'transfer phrase');
      final own = Directory('${root.path}/Uplink Relay')..createSync();
      final file = File('${own.path}/secrets.json')..writeAsStringSync('bad');
      final (blocked, _) = await start();
      expect(blocked.running, isFalse);
      expect(blocked.handover.holding, isFalse);
      final pending = File('${relayDir.path}/handover.json');
      expect(pending.existsSync(), isTrue);
      await blocked.shutdown();
      file.deleteSync();
      final (again, _) = await start();
      expect(again.running, isTrue);
      expect(await (await RelayPrefs.open(own)).secretRead(HeadlessRelay.passKey), 'transfer phrase');
      expect(pending.existsSync(), isFalse);
    });

    test('runs on its own on a server with no Uplink, with the same key across restarts, and nothing listening', () async {
      final log = <String>[];
      final (relay, _) = await start(log: log);
      expect(relay.running, isTrue);
      final name = relay.relayId!;
      expect(await RelayHandover(folder: () async => relayDir, side: RelaySide.app).runner(), RelaySide.window);
      expect(
        await RelayHandover(folder: () async => relayDir, side: RelaySide.app).home(),
        RelaySide.window,
        reason: 'a server with no Uplink: it is this one\'s',
      );
      await relay.shutdown();
      final (again, _) = await start();
      expect(again.relayId, name);
      expect(log.first, contains('Relay $name running'));
      expect(relay.place, isNull, reason: 'its keeper said nowhere');
    });

    test('where its keeper says it is (GHOST_PLACE, GHOST_PLACE_AT), it says so as it starts', () async {
      final log = <String>[];
      final (relay, _) = await start(log: log, environment: const {'GHOST_PLACE': 'Charlotte, NC', 'GHOST_PLACE_AT': '35.2271,-80.8431'});
      expect([relay.place?.city, relay.place?.lat, relay.place?.lon], ['Charlotte, NC', 35.2271, -80.8431]);
      expect(log.first, endsWith(', saying it is in Charlotte, NC.'));
    });

    test('paired by its code, then managed over the link: limits, stats, pause and resume, every answer the relay\'s', () async {
      final (relay, link) = await start(log: _log);
      final name = relay.relayId!;
      final device = NetKeys.generate();
      final code = await PairingSlot(relayDir).open();
      var h = 0;
      Future<Map<String, Object?>> ask(String op, [Map<String, Object?> body = const {}]) async {
        final r = ManageRequest.make(device, relay: name, op: op, body: body);
        final mine = ++h;
        link.hear({'t': 'manage', 'h': mine, 'm': r});
        await waitFor(() => link.sent.any((f) => f['h'] == mine), 'answered');
        final a = (link.sent.firstWhere((f) => f['h'] == mine)['m'] as Map).cast<String, Object?>();
        expect(ManageAnswer.check(a, relay: name, nonce: r['n'] as String), isNull);
        return a;
      }

      expect((await ask(ManageOp.stats))['err'], 'not paired');
      expect((await ask(ManageOp.pair, {'code': '0000-0000-0000'}))['err'], 'wrong code');
      final paired = await ask(ManageOp.pair, {'code': code, 'name': 'Matt\'s phone'});
      expect(paired['ok'], isTrue);
      expect((await ManagersBook(relayDir).all()).single.name, 'Matt\'s phone');

      final limits = await ask(ManageOp.getLimits);
      expect((limits['body'] as Map)['limits'], isNull, reason: 'none set: the small ones');

      // An 8 TB drive, as Matt's home server has.
      const eightTb = 8000000000000;
      int runs() => _log.where((l) => l.contains('running, linked')).length;
      final before = runs();
      final set = await ask(ManageOp.setLimits, {
        'limits': {
          'v': 1,
          'disk': eightTb,
          'up': 0,
          'down': 0,
          'month': 0,
          'resetDay': 1,
          'wifiOnly': false,
          'drive': relayDir.path,
          'directWhenDown': false,
          'public': false,
        },
      });
      expect(set['ok'], isTrue, reason: '${set['err']}');
      expect(((set['body'] as Map)['limits'] as Map)['disk'], eightTb);
      // Started again a moment after its answer went out, with its new disk.
      await waitFor(() => runs() > before && relay.running, 'started again with its disk');

      final statsBody = (await ask(ManageOp.stats))['body'] as Map;
      final stats = RelayStats.fromJson(statsBody['stats']);
      expect(stats.given, eightTb, reason: 'the dashboard\'s stats, from the relay\'s own counts');
      // The drives it may keep its files on, for the device to choose from (Matt, 2026-12-07: "it's only letting me set
      // up to 100gb"): its own folder's first.
      final drives = statsBody['drives'] as List;
      expect(drives, isNotEmpty);
      expect((drives.first as Map)['own'], isTrue);
      expect((drives.first as Map)['total'], greaterThan(0));
      expect(stats.month, isNotEmpty);

      expect(
        (await ask(ManageOp.setLimits, {
          'limits': {'v': 1, 'disk': 5},
        }))['err'],
        contains('aren\'t limits'),
      );

      final paused = await ask(ManageOp.pause);
      expect((paused['body'] as Map)['paused'], isTrue);
      await waitFor(() => _log.last.contains('paused: linked'), 'paused, carrying nothing, its link kept');
      expect(relay.running, isTrue, reason: 'linked still, so the device can resume it');
      final resumed = await ask(ManageOp.resume);
      expect((resumed['body'] as Map)['paused'], isFalse);
      await waitFor(() => _log.last.contains('running, linked'), 'resumed');

      // Its circles' grants, sent by the paired device (stage 4): kept in grants.json, which the relay shows the
      // official relay it stays linked to.
      final grant = {'t': 'relay-grant', 'v': 1, 'relay': name, 'room': '1' * 64};
      final given = await ask(ManageOp.setGrants, {
        'grants': [grant],
      });
      expect(given['ok'], isTrue, reason: '${given['err']}');
      final kept = jsonDecode(File('${relayDir.path}/grants.json').readAsStringSync()) as Map;
      expect(kept['grants'], [grant]);
      expect(kept.containsKey('keeper'), isFalse);
      final keeper = {'t': 'relay-keeper', 'v': 1, 'relay': name};
      expect((await ask(ManageOp.setGrants, {'grants': [grant], 'keeper': keeper}))['ok'], isTrue);
      final updated = jsonDecode(File('${relayDir.path}/grants.json').readAsStringSync()) as Map;
      expect(updated['keeper'], keeper);
      expect(_log.last, contains('Holds 1 circle grant'));
      expect((await ask(ManageOp.setGrants, {'grants': 'none'}))['err'], 'no grants');
    });

    test('a request said twice is answered once, and an unpaired device\'s never', () async {
      final (relay, _) = await start();
      final device = NetKeys.generate();
      final code = await PairingSlot(relayDir).open();
      expect((await relay.manage(ManageRequest.make(device, relay: relay.relayId!, op: ManageOp.pair, body: {'code': code})))!['ok'], isTrue);
      final r = ManageRequest.make(device, relay: relay.relayId!, op: ManageOp.pause);
      expect((await relay.manage(r))!['ok'], isTrue);
      expect((await relay.manage(r))!['err'], 'replayed');
      final stranger = NetKeys.generate();
      expect((await relay.manage(ManageRequest.make(stranger, relay: relay.relayId!, op: ManageOp.resume)))!['err'], 'not paired');
      expect(relay.paused, isTrue);
    });

    test('the app\'s own signer (its key kept by the phone) pairs and reads the dashboard; the link\'s door hands each request whole', () async {
      final (relay, _) = await start();
      final device = NetKeys.generate();
      final code = await PairingSlot(relayDir).open();
      Future<Map<String, Object?>> ask(String op, [Map<String, Object?> body = const {}]) async {
        final r = await ManageRequest.makeSigned((m) async => NetCrypto.sign(device, m), id: device.id, publicKey: device.public, relay: relay.relayId!, op: op, body: body);
        return relay.overLink!(r);
      }
      expect((await ask(ManageOp.pair, {'code': code, 'name': 'Uplink'}))['ok'], isTrue);
      final stats = await ask(ManageOp.stats);
      expect([stats['ok'], (stats['body'] as Map)['state']], [true, 'up']);
      expect(ManageAnswer.check(stats, relay: relay.relayId!, nonce: '${stats['n']}'), isNull, reason: 'signed by the relay');
    });

    test('waits while Uplink on the same computer runs it, and takes it once moved here', () async {
      final app = RelayHandover(folder: () async => relayDir, side: RelaySide.app);
      await app.setHome(RelaySide.app);
      expect(await app.take(), isTrue);
      final log = <String>[];
      final (relay, _) = await start(log: log);
      expect(relay.running, isFalse);
      expect(log.last, contains('Uplink on this computer runs the relay'));
      await RelayHandover(folder: () async => relayDir, side: RelaySide.window).setHome(RelaySide.window);
      await app.give({'relay_host_port': '7790'}, 'phrase');
      await app.release();
      await waitFor(() => relay.running, 'took it over at its next look');
      expect(relay.prefs.read('relay_host_port'), '7790');
      expect(await relay.prefs.secretRead('relay_host_pass'), 'phrase');
    });
  });

  group('as a service', () {
    test('a user unit for systemd and a LaunchAgent, each running `run` with the folders given', () {
      final linux = RelayService(exe: '/opt/uplink relay/uplink_relay', args: ['--store', '/srv/uplink'], user: 'matt', home: '/home/matt', mac: false);
      expect(linux.path, '/home/matt/.config/systemd/user/uplink-relay.service');
      expect(linux.text, contains('ExecStart="/opt/uplink relay/uplink_relay" run --store /srv/uplink'));
      expect(linux.text, contains('WantedBy=default.target'));
      expect(linux.text, isNot(contains('User=')));
      expect(linux.startCommands.last, ['systemctl', '--user', 'enable', '--now', 'uplink-relay']);
      expect(linux.note, contains('enable-linger matt'));

      final system = RelayService(exe: '/usr/local/bin/uplink-relay', args: const [], user: 'matt', home: '/home/matt', system: true, mac: false);
      expect(system.path, '/etc/systemd/system/uplink-relay.service');
      expect(system.text, contains('User=matt'));
      expect(system.text, contains('WantedBy=multi-user.target'));

      final mac = RelayService(exe: '/Applications/uplink-relay', args: const [], user: 'matt', home: '/Users/matt', mac: true);
      expect(mac.path, '/Users/matt/Library/LaunchAgents/im.satellite.uplinkrelay.plist');
      expect(mac.text, contains('<string>run</string>'));
      expect(mac.text, contains('<key>KeepAlive</key>'));
      expect(RelayService(exe: 'x', args: const [], user: 'matt', home: '/Users/matt', system: true, mac: true).text, contains('<key>UserName</key>'));
    });
  });

  group('headless CLI pairing & log hygiene', () {
    final codePattern = RegExp(r'[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}');

    test('run never emits pairing codes, links, QR or passphrases to stdout/stderr, and pair emits them explicitly', () async {
      final storeDir = Directory('${root.path}/Ghost Messaging');
      final ownDir = Directory('${root.path}/Uplink Relay');
      const sentinelPass = 'SENTINEL-PASS-9f4e2a1c';
      final initialPrefs = await RelayPrefs.open(ownDir);
      await initialPrefs.secretKeep(HeadlessRelay.passKey, sentinelPass);
      await initialPrefs.flush();

      final out = <String>[], err = <String>[];
      final stop = Completer<void>();
      final runFuture = runHeadlessCli(
        ['run', '--store', storeDir.path, '--own', ownDir.path],
        out: out.add,
        err: err.add,
        viaDial: (_) => Future.error(const DialRefused('a test dials no relay')),
        stopSignal: stop.future,
      );
      await waitFor(() => out.any((l) => l.contains(unpairedNotice)), 'logs unpaired setup notice');
      stop.complete();
      expect(await runFuture, 0);

      final allOut = out.join('\n'), allErr = err.join('\n');
      expect(allErr, isEmpty);
      expect(allOut, contains(unpairedNotice));
      expect(allOut, isNot(contains('ghostmsg://relay-pair')));
      expect(allOut, isNot(contains('Link')));
      expect(allOut, isNot(contains('█')));
      expect(codePattern.hasMatch(allOut), isFalse, reason: 'no automatic pairing code in run stdout');
      expect(codePattern.hasMatch(allErr), isFalse, reason: 'no automatic pairing code in run stderr');
      expect(allOut, isNot(contains(sentinelPass)));
      expect(allErr, isNot(contains(sentinelPass)));
      expect(File('${relayDir.path}/pairing.json').existsSync(), isFalse, reason: 'run does not open a pairing slot automatically');

      if (!Platform.isWindows) {
        expect((await storeDir.stat()).mode & 0x1FF, 0x1C0);
        expect((await relayDir.stat()).mode & 0x1FF, 0x1C0);
        expect((await ownDir.stat()).mode & 0x1FF, 0x1C0);
        expect((await File('${ownDir.path}/secrets.json').stat()).mode & 0x1FF, 0x180);
        expect((await File('${ownDir.path}/choices.json').stat()).mode & 0x1FF, 0x180);
      }

      // Explicit local `pair` generates and displays a valid one-time pairing code.
      final pairOut = <String>[], pairErr = <String>[];
      final pairCode = await runHeadlessCli(
        ['pair', '--store', storeDir.path, '--own', ownDir.path],
        out: pairOut.add,
        err: pairErr.add,
      );
      expect(pairCode, 0);
      expect(pairErr, isEmpty);
      final pairText = pairOut.join('\n');
      expect(pairText, contains('ghostmsg://relay-pair?r='));
      expect(pairText, contains('  Relay  '));
      expect(pairText, contains('  Code   '));
      expect(pairText, contains('  Link   '));
      final match = RegExp(r'  Code   ([0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4})').firstMatch(pairText);
      expect(match, isNotNull);
      final printedCode = match!.group(1)!;
      expect(File('${relayDir.path}/pairing.json').readAsStringSync(), isNot(contains(RelayPairing.normal(printedCode))));
      expect(await PairingSlot(relayDir).take(printedCode), isTrue);
      expect(await PairingSlot(relayDir).take(printedCode), isFalse);
    });

    test('run stays quiet about pairing once a manager is already paired', () async {
      final storeDir = Directory('${root.path}/Ghost Messaging');
      final ownDir = Directory('${root.path}/Uplink Relay');
      final device = NetKeys.generate();
      await ManagersBook(relayDir).add(RelayManager(id: device.id, key: NetCrypto.hex(device.public), name: 'Phone', since: DateTime.now()));

      final out = <String>[], err = <String>[];
      final stop = Completer<void>();
      final runFuture = runHeadlessCli(
        ['run', '--store', storeDir.path, '--own', ownDir.path],
        out: out.add,
        err: err.add,
        viaDial: (_) => Future.error(const DialRefused('a test dials no relay')),
        stopSignal: stop.future,
      );
      await waitFor(() => out.any((l) => l.contains('running, linked')), 'started');
      stop.complete();
      expect(await runFuture, 0);

      expect(err, isEmpty);
      expect(out.join('\n'), isNot(contains(unpairedNotice)));
      expect(out.join('\n'), isNot(contains('ghostmsg://relay-pair')));
    });

    test('pair fails clearly before the relay has ever started', () async {
      final storeDir = Directory('${root.path}/NeverStarted');
      final ownDir = Directory('${root.path}/OwnNever');
      final out = <String>[], err = <String>[];
      final code = await runHeadlessCli(['pair', '--store', storeDir.path, '--own', ownDir.path], out: out.add, err: err.add);
      expect(code, 1);
      expect(out, isEmpty);
      expect(err.join('\n'), contains('hasn\'t run here yet'));
    });

    test('run refuses to start when secret directories cannot be secured', () async {
      final storeDir = Directory('${root.path}/Unsecured');
      final ownDir = Directory('${root.path}/UnsecuredOwn');
      final out = <String>[], err = <String>[];
      final failingWriter = PrivateFileWriter(
        isWindows: false,
        runProcess: (_, _) async => ProcessResult(0, 1, '', 'operation not permitted'),
      );
      final code = await runHeadlessCli(
        ['run', '--store', storeDir.path, '--own', ownDir.path],
        out: out.add,
        err: err.add,
        privateFiles: failingWriter,
        viaDial: (_) => Future.error(const DialRefused('a test dials no relay')),
      );
      expect(code, 1);
      expect(out, isEmpty);
      expect(err.join('\n'), contains('Could not secure Uplink Relay folders'));
    });
  });

  group('private prefs file enforcement', () {
    test('preserves previous secrets on disk and in memory when chmod fails', () async {
      final ownDir = Directory('${root.path}/PrivateOwn');
      final good = await RelayPrefs.open(ownDir);
      await good.secretKeep(HeadlessRelay.passKey, 'initial-secret');
      await good.flush();
      final secretsFile = File('${ownDir.path}/secrets.json');
      final beforeDisk = secretsFile.readAsStringSync();
      if (!Platform.isWindows) {
        expect((await ownDir.stat()).mode & 0x1FF, 0x1C0);
        expect((await secretsFile.stat()).mode & 0x1FF, 0x180);
      }

      final badChmod = PrivateFileWriter(
        isWindows: false,
        runProcess: (_, args) async {
          if (args.first == '600') return ProcessResult(0, 1, '', 'chmod denied');
          return Process.run('chmod', args);
        },
      );
      final prefs = await RelayPrefs.open(ownDir, writer: badChmod);
      await expectLater(prefs.secretKeep(HeadlessRelay.passKey, 'NEVER-WRITE-THIS'), throwsA(isA<FileSystemException>()));
      expect(await prefs.secretRead(HeadlessRelay.passKey), 'initial-secret');
      expect(secretsFile.readAsStringSync(), beforeDisk);
      expect(secretsFile.readAsStringSync(), isNot(contains('NEVER-WRITE-THIS')));
      expect(ownDir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    });

    test('preserves previous secrets when verified stat mode is too permissive', () async {
      final ownDir = Directory('${root.path}/BroadStatOwn');
      final good = await RelayPrefs.open(ownDir);
      await good.secretKeep(HeadlessRelay.passKey, 'kept-secret');
      await good.flush();
      final secretsFile = File('${ownDir.path}/secrets.json');
      final beforeDisk = secretsFile.readAsStringSync();

      // Simulate a filesystem where chmod exits 0 but leaves 0644 on files (e.g. FAT/mounted share).
      final broadFile = File('${root.path}/mode-0644.txt')..writeAsStringSync('');
      if (!Platform.isWindows) Process.runSync('chmod', ['644', broadFile.path]);
      final broadStat = broadFile.statSync();

      final badVerify = PrivateFileWriter(
        isWindows: false,
        runProcess: (_, _) async => ProcessResult(0, 0, '', ''),
        stat: (path) async => path.endsWith('.tmp') ? broadStat : FileStat.statSync(path),
      );
      final prefs = await RelayPrefs.open(ownDir, writer: badVerify);
      await expectLater(prefs.secretKeep(HeadlessRelay.passKey, 'LEAK-SENTINEL'), throwsA(isA<FileSystemException>()));
      expect(await prefs.secretRead(HeadlessRelay.passKey), 'kept-secret');
      expect(secretsFile.readAsStringSync(), beforeDisk);
      expect(ownDir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    });

    test('enforces and verifies Windows ACL on Windows without calling chmod and fails closed on ACL error', () async {
      final ownDir = Directory('${root.path}/WindowsSimOwn');
      final secretsFile = File('${ownDir.path}/secrets.json');
      const account = r'RELAYWIN\svc';
      const sid = 'S-1-5-21-9-8-7-1001';
      final acls = <String, List<String>>{
        secretsFile.path: ['$account:(F)'],
      };
      var chmodCalls = 0;
      var icaclsCalls = 0;

      Future<ProcessResult> fakeWin(String exe, List<String> args, {String? leaveExtra}) async {
        if (exe.contains('chmod')) chmodCalls++;
        if (exe == 'whoami') return ProcessResult(0, 0, '"$account","$sid"\r\n', '');
        if (exe != 'icacls') return ProcessResult(0, 1, '', 'unexpected $exe');
        icaclsCalls++;
        final path = args.first;
        if (args.length == 1) {
          final entries = acls[path] ?? [r'BUILTIN\Users:(I)(R)'];
          final buf = StringBuffer('$path ${entries.first}\r\n');
          for (final e in entries.skip(1)) {
            buf.write('    $e\r\n');
          }
          buf.write('\r\nSuccessfully processed 1 files; Failed processing 0 files\r\n');
          return ProcessResult(0, 0, buf.toString(), '');
        }
        if (args.contains('/grant:r')) {
          final grant = args[args.indexOf('/grant:r') + 1];
          final rights = grant.substring(grant.indexOf(':') + 1);
          acls[path] = ['$account:$rights', ?leaveExtra];
          return ProcessResult(0, 0, 'processed file: $path\r\n', '');
        }
        if (args.contains('/remove')) {
          if (leaveExtra == null) {
            acls[path] = (acls[path] ?? const []).where((e) => e.startsWith('$account:')).toList();
          }
          return ProcessResult(0, 0, 'processed file: $path\r\n', '');
        }
        return ProcessResult(0, 1, '', 'unexpected icacls args $args');
      }

      final winWriter = PrivateFileWriter(isWindows: true, runProcess: fakeWin);
      final prefs = await RelayPrefs.open(ownDir, writer: winWriter);
      await prefs.secretKeep(HeadlessRelay.passKey, 'windows-secret');
      await prefs.flush();
      expect(chmodCalls, 0);
      expect(icaclsCalls, greaterThan(0));
      expect(await (await RelayPrefs.open(ownDir, writer: winWriter)).secretRead(HeadlessRelay.passKey), 'windows-secret');

      // When Windows ACL enforcement leaves Everyone:(F), fail closed and preserve prior secret.
      final leakyWriter = PrivateFileWriter(
        isWindows: true,
        runProcess: (exe, args) => fakeWin(exe, args, leaveExtra: 'Everyone:(F)'),
      );
      final leakyPrefs = await RelayPrefs.open(ownDir, writer: leakyWriter);
      await expectLater(leakyPrefs.secretKeep(HeadlessRelay.passKey, 'NEVER-WIN-LEAK'), throwsA(isA<PrivateFileException>()));
      expect(await leakyPrefs.secretRead(HeadlessRelay.passKey), 'windows-secret');
      expect(secretsFile.readAsStringSync(), isNot(contains('NEVER-WIN-LEAK')));
      expect(ownDir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
    });

    test('rejects symlink secrets.json target without modifying link target', () async {
      if (Platform.isWindows) return;
      final ownDir = Directory('${root.path}/SymlinkOwn')..createSync(recursive: true);
      final victim = File('${root.path}/victim.json')..writeAsStringSync('{"untouched":true}');
      Link('${ownDir.path}/secrets.json').createSync(victim.path);

      final prefs = await RelayPrefs.open(ownDir);
      await expectLater(prefs.secretKeep(HeadlessRelay.passKey, 'NEVER-FOLLOW'), throwsA(isA<PrivateFileException>()));
      await expectLater(prefs.secretRead(HeadlessRelay.passKey), throwsA(isA<PrivateFileException>()));
      expect(victim.readAsStringSync(), '{"untouched":true}');
      expect(ownDir.listSync(followLinks: false).where((e) => e.path.endsWith('.tmp')), isEmpty);
    });

    test('parallel secretKeep serializes mutations so a failed first call never leaks into or rolls back a second call', () async {
      final ownDir = Directory('${root.path}/RaceOwn');
      final initPrefs = await RelayPrefs.open(ownDir);
      await initPrefs.secretKeep(HeadlessRelay.passKey, 'initial-pass');
      await initPrefs.flush();

      // Case 1: different keys — first fails while second is queued; failed first secret must NOT be saved by second.
      final firstGate = Completer<void>();
      var chmod600Count = 0;
      final racingWriter1 = PrivateFileWriter(
        isWindows: false,
        runProcess: (exe, args) async {
          if (args.first == '600') {
            chmod600Count++;
            if (chmod600Count == 1) {
              await firstGate.future;
              return ProcessResult(0, 1, '', 'first write failed');
            }
          }
          return Process.run(File('/bin/chmod').existsSync() ? '/bin/chmod' : 'chmod', args);
        },
      );
      final prefs1 = await RelayPrefs.open(ownDir, writer: racingWriter1);
      final failFirst = prefs1.secretKeep('failed_key', 'MUST-NOT-PERSIST');
      final okSecond = prefs1.secretKeep('second_key', 'PERSISTED-OK');
      firstGate.complete();

      await expectLater(failFirst, throwsA(isA<FileSystemException>()));
      await okSecond;
      expect(await prefs1.secretRead('failed_key'), isNull);
      expect(await prefs1.secretRead('second_key'), 'PERSISTED-OK');
      expect(await prefs1.secretRead(HeadlessRelay.passKey), 'initial-pass');
      final reloaded1 = await RelayPrefs.open(ownDir);
      expect(await reloaded1.secretRead('failed_key'), isNull);
      expect(await reloaded1.secretRead('second_key'), 'PERSISTED-OK');
      expect(File('${ownDir.path}/secrets.json').readAsStringSync(), isNot(contains('MUST-NOT-PERSIST')));

      // Case 2: same key — first fails while second succeeds; first must NOT roll back second's committed value.
      final sameKeyGate = Completer<void>();
      var sameKeyAttempt = 0;
      final racingWriter2 = PrivateFileWriter(
        isWindows: false,
        runProcess: (exe, args) async {
          if (args.first == '600') {
            sameKeyAttempt++;
            if (sameKeyAttempt == 1) {
              await sameKeyGate.future;
              return ProcessResult(0, 1, '', 'first update failed');
            }
          }
          return Process.run(File('/bin/chmod').existsSync() ? '/bin/chmod' : 'chmod', args);
        },
      );
      final prefs2 = await RelayPrefs.open(ownDir, writer: racingWriter2);
      final failSame1 = prefs2.secretKeep(HeadlessRelay.passKey, 'failed-v1');
      final okSame2 = prefs2.secretKeep(HeadlessRelay.passKey, 'committed-v2');
      sameKeyGate.complete();

      await expectLater(failSame1, throwsA(isA<FileSystemException>()));
      await okSame2;
      expect(await prefs2.secretRead(HeadlessRelay.passKey), 'committed-v2');
      expect(await (await RelayPrefs.open(ownDir)).secretRead(HeadlessRelay.passKey), 'committed-v2');

      // Case 3: same key — both fail; memory and disk must keep 'committed-v2' (never commit 'bad-v1').
      final bothFailGate = Completer<void>();
      var bothFailAttempt = 0;
      final racingWriter3 = PrivateFileWriter(
        isWindows: false,
        runProcess: (exe, args) async {
          if (args.first == '600') {
            bothFailAttempt++;
            if (bothFailAttempt == 1) await bothFailGate.future;
            return ProcessResult(0, 1, '', 'denied');
          }
          return Process.run(File('/bin/chmod').existsSync() ? '/bin/chmod' : 'chmod', args);
        },
      );
      final prefs3 = await RelayPrefs.open(ownDir, writer: racingWriter3);
      final failA = prefs3.secretKeep(HeadlessRelay.passKey, 'bad-v1');
      final failB = prefs3.secretKeep(HeadlessRelay.passKey, 'bad-v2');
      bothFailGate.complete();

      await expectLater(failA, throwsA(isA<FileSystemException>()));
      await expectLater(failB, throwsA(isA<FileSystemException>()));
      expect(await prefs3.secretRead(HeadlessRelay.passKey), 'committed-v2');
      expect(await (await RelayPrefs.open(ownDir)).secretRead(HeadlessRelay.passKey), 'committed-v2');
    });
  });
}
