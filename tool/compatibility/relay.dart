// The release and current clients both talk to this same, disposable relay.
// Nothing is configured for federation, push, external accounts or payment.
import 'dart:convert';
import 'dart:io';

import 'package:ghost_relay/accounts.dart';
import 'package:ghost_relay/files.dart';
import 'package:ghost_relay/handles.dart';
import 'package:ghost_relay/hub.dart';
import 'package:ghost_relay/invite_words.dart';
import 'package:ghost_relay/relay.dart';

import 'extras_relay.dart';

Future<void> main(List<String> args) async {
  final root = Directory(args.first);
  final dir = Directory('${root.path}/relay')..createSync();
  final handles = Handles(
    dataDir: dir,
    config: const HandlesConfig(publicUrl: 'http://127.0.0.1'),
    welcome: 1000,
  );
  final hub = Hub(
    dataDir: dir,
    handles: handles,
    accounts: Accounts(dataDir: dir, handles: handles),
    words: InviteWords(dataDir: dir),
  );
  final relay = Relay(
    dataDir: dir,
    hub: hub,
    stardust: args.last == 'extras' ? localPrices() : null,
    files: Files(dir: Directory('${dir.path}/files')),
  );
  try {
    final port = await relay.start(host: '127.0.0.1', port: 0);
    final temp = File('${root.path}/port.new')..writeAsStringSync('$port');
    temp.renameSync('${root.path}/port');
    await stdin.transform(utf8.decoder).transform(const LineSplitter()).first;
  } finally {
    await relay.stop();
  }
}
