import 'dart:async';
import 'dart:io';

import 'package:ghost_messaging/relay_host/handover.dart';
import 'package:ghost_messaging/relay_host/manage.dart';
import 'package:ghost_relay/federation.dart' show FedDial;
import 'package:qr/qr.dart';

import 'headless_relay.dart';
import 'one_copy.dart';
import 'prefs.dart';
import 'private_file.dart';
import 'service.dart';

/// `uplink-relay`: Uplink Relay with no window (docs/CIRCLE_RELAYS.md, section 9), for a server with no screen.
const usage = '''
Uplink Relay, headless: a circle relay for a computer with no screen.

  uplink-relay run            run the relay here (what the service runs)
  uplink-relay pair           a new code to pair Uplink on another device with this relay
  uplink-relay managers       the devices paired with it
  uplink-relay unpair <id>    unpair a device (the first 6 or more letters of its id)
  uplink-relay status         whether it runs here, its name and its limits
  uplink-relay take           run it here, where Uplink on this computer ran it
  uplink-relay install        start it with the computer (systemd on Linux, launchd on the Mac)
  uplink-relay uninstall      stop starting it with the computer

  --store <folder>   the folder Uplink keeps everything in (the relay is its relay/ folder)
  --own <folder>     Uplink Relay's own folder (its choices, its one-copy lock)
  --via <address>    the official relay it stays linked to
  --system           install for the whole computer, run as this user (needs root), not only this user
  --print            install: print the unit and the commands, change nothing
''';

/// Notice logged when `uplink-relay run` starts with no paired devices yet (no pairing code or link is ever logged).
const unpairedNotice = 'No device is paired yet. Run `uplink-relay pair` in a local terminal to show a pairing code.';

/// Runs the headless CLI and returns its process exit code.
Future<int> runHeadlessCli(
  List<String> argv, {
  void Function(String line)? out,
  void Function(String line)? err,
  Map<String, String>? environment,
  PrivateFileWriter privateFiles = const PrivateFileWriter(),
  FedDial? viaDial,
  Future<void>? stopSignal,
  String? executablePath,
}) async {
  final void Function(String) writeOut = out ?? (String line) => stdout.writeln(line);
  final void Function(String) writeErr = err ?? (String line) => stderr.writeln(line);
  final env = environment ?? Platform.environment;
  final args = _Args(argv);
  final store = args.option('store') ?? env['GHOST_DESK_DIR'] ?? defaultStore(env);
  final own = args.option('own') ?? env['UPLINK_RELAY_DIR'] ?? '${Directory(store).parent.path}${Platform.pathSeparator}Uplink Relay';
  final relayDir = Directory('$store${Platform.pathSeparator}relay');
  switch (args.command) {
    case 'run':
      return _run(
        relayDir,
        Directory(own),
        args.option('via'),
        out: writeOut,
        err: writeErr,
        environment: env,
        privateFiles: privateFiles,
        viaDial: viaDial,
        stopSignal: stopSignal,
      );
    case 'pair':
      final relayName = _name(relayDir);
      if (relayName == null) {
        writeErr('The relay hasn\'t run here yet: start it first (uplink-relay run, or the service).');
        return 1;
      }
      final prefs = await RelayPrefs.open(Directory(own), writer: privateFiles);
      final via = args.option('via') ?? (prefs.read(HeadlessRelay.viaKey).isNotEmpty ? prefs.read(HeadlessRelay.viaKey) : HeadlessRelay.defaultVia);
      showPairing(relayName, await PairingSlot(relayDir).open(), via: via, out: writeOut);
      return 0;
    case 'managers':
      final all = await ManagersBook(relayDir).all();
      if (all.isEmpty) writeOut('No device is paired. uplink-relay pair makes a code.');
      for (final m in all) {
        writeOut('${m.id}  ${m.name.isEmpty ? '(no name)' : m.name}  since ${m.since.toLocal()}');
      }
      return 0;
    case 'unpair':
      final id = args.rest.isEmpty ? '' : args.rest.first;
      final n = await ManagersBook(relayDir).remove(id);
      writeOut(n == 0 ? 'No paired device\'s id starts with "$id" (give 6 letters or more).' : 'Unpaired.');
      return 0;
    case 'status':
      final h = RelayHandover(folder: () async => relayDir, side: RelaySide.window);
      final runner = await h.runner();
      writeOut('Relay: ${_name(relayDir) ?? '(not run yet)'}');
      writeOut('Folder: ${relayDir.path}');
      writeOut('Runs in: ${runner == null ? 'nothing now' : runner == RelaySide.window ? 'Uplink Relay' : 'Uplink'}; chosen: ${(await h.home()).words}');
      final limits = File('${relayDir.path}${Platform.pathSeparator}limits.json');
      writeOut('Limits: ${limits.existsSync() ? limits.readAsStringSync() : 'none (the small limits Uplink starts with)'}');
      writeOut('Paired devices: ${(await ManagersBook(relayDir).all()).length}');
      return 0;
    case 'take':
      await RelayHandover(folder: () async => relayDir, side: RelaySide.window).setHome(RelaySide.window);
      writeOut('Uplink Relay runs it from now on: Uplink, if it runs it, hands it over within a few seconds.');
      return 0;
    case 'install' || 'uninstall':
      return _install(
        args,
        store: store,
        own: own,
        remove: args.command == 'uninstall',
        out: writeOut,
        err: writeErr,
        env: env,
        executablePath: executablePath,
      );
    default:
      writeOut(usage.trimRight());
      return args.command != 'help' && args.command.isNotEmpty ? 64 : 0;
  }
}

/// The folder Uplink keeps everything in, as lib/desktop/store.dart's DeskStore.defaultDir makes it.
String defaultStore([Map<String, String>? env]) {
  final e = env ?? Platform.environment;
  if (Platform.isWindows && e['APPDATA'] != null) return '${e['APPDATA']}\\Ghost Messaging';
  return '${e['HOME'] ?? Directory.systemTemp.path}/Library/Application Support/Ghost Messaging';
}

Future<int> _run(
  Directory relayDir,
  Directory own,
  String? via, {
  required void Function(String line) out,
  required void Function(String line) err,
  required Map<String, String> environment,
  required PrivateFileWriter privateFiles,
  FedDial? viaDial,
  Future<void>? stopSignal,
}) async {
  try {
    await privateFiles.ensurePrivateDir(relayDir.parent);
    await privateFiles.ensurePrivateDir(relayDir);
    await privateFiles.ensurePrivateDir(own);
  } catch (e) {
    err('Could not secure Uplink Relay folders: $e');
    return 1;
  }
  final one = OneCopy(own);
  if (!await one.claim()) {
    err('Uplink Relay is already running on this computer (its window, or the service).');
    return 1;
  }
  final prefs = await RelayPrefs.open(own, writer: privateFiles);
  final relay = HeadlessRelay(
    relayDir: relayDir,
    prefs: prefs,
    via: via,
    viaDial: viaDial,
    environment: environment,
    log: (l) => out('${DateTime.now().toIso8601String().substring(0, 19)}  $l'),
  );
  await relay.start();
  // Never emit pairing secrets into service logs or stdout on startup; only log a setup hint.
  final name = relay.relayId;
  if (name != null && (await ManagersBook(relayDir).all()).isEmpty) {
    out(unpairedNotice);
  }
  if (stopSignal != null) {
    await stopSignal;
  } else {
    final done = Completer<void>();
    final subs = <StreamSubscription<ProcessSignal>>[];
    for (final s in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm]) {
      subs.add(s.watch().listen((_) {
        if (!done.isCompleted) done.complete();
      }));
    }
    await done.future;
    for (final sub in subs) {
      await sub.cancel();
    }
  }
  out('Stopping.');
  await relay.shutdown();
  await one.release();
  return 0;
}

String? _name(Directory relayDir) {
  final f = File('${relayDir.path}${Platform.pathSeparator}relay-key.json');
  if (!f.existsSync()) return null;
  final m = RegExp(r'"id"\s*:\s*"([0-9a-f]{32})"').firstMatch(f.readAsStringSync());
  return m?.group(1);
}

/// Prints an explicit local pairing code, link and QR code for [relay].
void showPairing(String relay, String code, {String via = '', void Function(String line)? out}) {
  final void Function(String) writeOut = out ?? (String line) => stdout.writeln(line);
  final link = RelayPairing.link(relay, code, via: via);
  writeOut('');
  writeOut('To manage this relay from Uplink on another device: Settings › Host Relay › Manage a relay on another device,');
  writeOut('then scan this, or paste the Link line below (or type the Relay and Code lines, with a space between).');
  writeOut('Good for 30 minutes and once; uplink-relay pair makes another.');
  writeOut('');
  writeOut(_qr(link));
  writeOut('  Relay  $relay');
  writeOut('  Code   $code');
  writeOut('  Link   $link');
  writeOut('');
}

/// [text] as a QR code in the terminal: two rows to a line, in half blocks, with a quiet margin.
String _qr(String text) {
  final qr = QrImage(QrCode(payload: QrPayload.fromString(text), errorCorrectLevel: QrErrorCorrectLevel.low));
  final n = qr.moduleCount;
  bool dark(int x, int y) => x >= 0 && y >= 0 && x < n && y < n && qr.isDark(y, x);
  final out = StringBuffer();
  for (var y = -2; y < n + 2; y += 2) {
    out.write('  ');
    for (var x = -2; x < n + 2; x++) {
      final top = dark(x, y), bottom = dark(x, y + 1);
      // Light on dark terminals and dark on light ones alike: the code's dark modules drawn as spaces on a white ground.
      out.write(top && bottom ? ' ' : top ? '▄' : bottom ? '▀' : '█');
    }
    out.writeln();
  }
  return out.toString();
}

Future<int> _install(
  _Args args, {
  required String store,
  required String own,
  required bool remove,
  required void Function(String line) out,
  required void Function(String line) err,
  required Map<String, String> env,
  String? executablePath,
}) async {
  final exe = executablePath ?? Platform.resolvedExecutable;
  if (!remove && RegExp(r'(^|/)dart(\.exe)?$').hasMatch(exe)) {
    err('Install the compiled program, not dart: dart build cli -t bin/uplink_relay.dart -o build/cli, then ./build/cli/bundle/bin/uplink_relay install.');
    return 1;
  }
  if (Platform.isWindows) {
    err('On Windows, Uplink Relay\'s window starts with the computer (its "Start with this computer" switch).');
    return 1;
  }
  final service = RelayService(
    exe: exe,
    args: [if (args.option('store') != null) ...['--store', store], if (args.option('own') != null) ...['--own', own], if (args.option('via') != null) ...['--via', args.option('via')!]],
    user: env['USER'] ?? env['LOGNAME'] ?? '',
    home: env['HOME'] ?? '',
    system: args.flag('system'),
  );
  final commands = remove ? service.stopCommands : service.startCommands;
  if (args.flag('print')) {
    if (!remove) {
      out('# ${service.path}');
      out(service.text);
    }
    for (final c in commands) {
      out(c.join(' '));
    }
    if (remove) out('rm ${service.path}');
    return 0;
  }
  final file = File(service.path);
  if (remove) {
    for (final c in commands) {
      await Process.run(c.first, c.skip(1).toList());
    }
    if (await file.exists()) await file.delete();
    out('Uplink Relay no longer starts with this computer.');
    return 0;
  }
  try {
    await file.parent.create(recursive: true);
    await file.writeAsString(service.text);
  } on FileSystemException {
    err('Couldn\'t write ${service.path}${service.system ? ': run it with sudo, or leave out --system to install for this user' : ''}.');
    return 1;
  }
  for (final c in commands) {
    final r = await Process.run(c.first, c.skip(1).toList());
    // launchctl bootout of a job not loaded says so and fails: nothing to stop.
    if (r.exitCode != 0 && !c.contains('bootout')) {
      err('${c.join(' ')}: ${'${r.stderr}'.trim()}');
      return 1;
    }
  }
  out('Uplink Relay starts with this computer, and is running (${service.path}).');
  final note = service.note;
  if (note != null) out(note);
  out('Its log: ${Platform.isMacOS ? '~/Library/Logs/Uplink Relay.log' : 'journalctl ${service.system ? '' : '--user '}-u ${RelayService.name}'}.');
  out('Run `uplink-relay pair` in a local terminal to pair a device.');
  return 0;
}

class _Args {
  _Args(List<String> argv) {
    for (var i = 0; i < argv.length; i++) {
      final a = argv[i];
      if (a.startsWith('--')) {
        final k = a.substring(2);
        if (const {'system', 'print'}.contains(k)) {
          _flags.add(k);
        } else if (i + 1 < argv.length) {
          _options[k] = argv[++i];
        }
      } else if (command.isEmpty) {
        command = a;
      } else {
        rest.add(a);
      }
    }
  }

  String command = '';
  final rest = <String>[];
  final _options = <String, String>{};
  final _flags = <String>{};

  String? option(String k) => _options[k];
  bool flag(String k) => _flags.contains(k);
}
