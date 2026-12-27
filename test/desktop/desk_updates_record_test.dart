import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/updates.dart';

void main() {
  test('desktop update choices match the platform hosts', () async {
    final rows = <Object>[];
    for (final path in ['/tmp/x.deb', '/tmp/a (2).deb', "/tmp/it's.deb", 'x-_.72', '']) {
      rows.add([path, LinuxUpdateHost.aptCommand(path), LinuxUpdateHost.installAsRoot('/usr/bin/pkexec',path)]);
    }
    for (final root in ['', r'C:\Users\One', r'C:\Users\Two']) {
      for (final build in [0, 17]) {
        final host = WindowsUpdateHost(env: {'LOCALAPPDATA':root}, exe:r'c:\users\one\Programs\Ghost Messaging\uplink.exe', build:build);
        rows.add([root, build, (await host.installed())?.dir]);
      }
    }
    for (final cache in ['', '/tmp/cache']) {
      final host = LinuxUpdateHost(env:{'XDG_CACHE_HOME':cache, 'HOME':'/tmp/home'},exe:'/opt/ghost-messaging/ghost-messaging',build:2);
      rows.add([cache, host.kind.name, host.part, (await host.installed())?.dir]);
    }
    for (final said in ['  off ', '', 'bad feed', 'https://example.com/a', 'http://127.0.0.1/release.json']) {
      final updates = MacUpdates.fromEnvironment({'GHOST_DESK_UPDATES':said, 'GHOST_DESK_UPDATE_RESTART':'now'}, windows:true);
      rows.add([said, updates?.feed.toString(), updates?.restartWhenReady]);
      updates?.dispose();
    }
    final file = File('native/core/vectors/desktop_install_v1.json');
    expect(rows, jsonDecode(file.readAsStringSync()));
  });
}
