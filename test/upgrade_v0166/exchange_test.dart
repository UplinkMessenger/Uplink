import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_core/uplink_core.dart' show Turns;

import 'exchange.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('open the released device journal twice and reply from another device', () async {
    const sending = String.fromEnvironment('UPLINK_0166_STAGE') == 'send';
    final dir = sending ? Directory(reply) : Directory.systemTemp.createTempSync('uplink-relay-0166');
    if (sending) {
      expect(dir.existsSync(), isFalse, reason: 'Use a fresh reply directory');
      dir.createSync(recursive: true);
    } else {
      addTearDown(() => dir.deleteSync(recursive: true));
    }
    for (final file in Directory('$recorded/exchange').listSync().whereType<File>()) {
      file.copySync('${dir.path}/${file.uri.pathSegments.last}');
    }
    for (final send in [false, true]) {
      await connect(dir, 'b' * 16, (me) async {
        try {
          await readAccount(me, replied: false);
          // The core numbers the two special records before portable slot 0.
          final portable = await me.seat.forAccount((core, work) => core.keptRead(work, 2));
          expect(jsonDecode(portable!), first);
          if (!send) return;
          await me.keep(second);
          final base = (await me.curlKept(strict: true))!;
          await me.curlKeep({
            ...base,
            'entries': {...base['entries'] as Map, 'discord': mobile.toJson(from: 'Maya phone')},
          }, fromRead: true);
          await readAccount(me, replied: true);
        } finally {
          await me.seat.running.end();
        }
      });
    }
  });
}
