// Each worker is a headless Flutter test process. Only rendezvous, public
// identifiers and observations belong here. App data travels via the hub.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Loopback extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..findProxy = (_) {
        return 'DIRECT';
      }
      ..connectionFactory = (url, proxyHost, proxyPort) async {
        if (url.host != '127.0.0.1' || proxyHost != null) {
          throw StateError('Only the local relay is available');
        }
        return Socket.startConnect(InternetAddress.loopbackIPv4, url.port);
      };
  }
}

class Peer {
  Peer(this.role, this._root, this.url, this.restarted, this.toRestart, this._roles)
    : home = Directory('$_root/device-$role')..createSync(recursive: true);

  final String role, _root, url, _roles;
  final Directory home;
  final bool restarted, toRestart;
  final _seen = <String, Object?>{};
  bool _again = false;

  File _event(String name) {
    final key = base64Url.encode(utf8.encode(name));
    return File('$_root/event-$key');
  }

  void _write(File file, Object? value) {
    final temp = File('${file.path}.$pid.tmp')..writeAsStringSync(jsonEncode(value));
    temp.renameSync(file.path);
  }

  Future<void> put(String name, [Object? value = true]) async {
    final file = _event(name);
    if (file.existsSync()) throw StateError('Repeated rendezvous $name');
    _write(file, value);
  }

  Future<dynamic> get(String name) async {
    final file = _event(name);
    final timer = Stopwatch()..start();
    while (!file.existsSync()) {
      if (timer.elapsed > const Duration(minutes: 4)) throw StateError('Waiting for $name on $role');
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    return jsonDecode(file.readAsStringSync());
  }

  Future<void> barrier(String name) async {
    await put('barrier-$name-$role');
    for (final other in _roles.split('')) {
      await get('barrier-$name-$other');
    }
  }

  void record(String name, Object? value) {
    if (_seen.containsKey(name)) throw StateError('Duplicate observation $name');
    _seen[name] = value;
    stdout.writeln('Verified $role $name');
  }

  Future<void> restart() async {
    if (restarted) throw StateError('Already restarted $role');
    _again = true;
  }

  void _finish() {
    _write(File('$_root/result-$role-${restarted ? 1 : 0}.json'), {'restart': _again, 'observed': _seen});
  }
}

void runPeer(Future<void> Function(Peer) scenario) {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  test('local relay exchange', () async {
    final root = env['UPLINK_ROUND']!;
    final port = int.parse(File('$root/port').readAsStringSync());
    final peer = Peer(
      env['UPLINK_ROLE']!,
      root,
      'ws://127.0.0.1:$port/hub',
      env['UPLINK_AGAIN'] == '1',
      env['UPLINK_RESTART'] == env['UPLINK_ROLE'],
      env['UPLINK_ROLES']!,
    );
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['ghost_desktop/system', 'ghost_messaging/sms']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    await HttpOverrides.runWithHttpOverrides(() async {
      if (!peer.restarted) {
        File('$root/ready-${peer.role}').createSync();
        await peer.barrier('workers-ready');
      }
      await scenario(peer);
      peer._finish();
    }, _Loopback());
  }, timeout: const Timeout(Duration(minutes: 12)));
}
