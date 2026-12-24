// CI supplies this same entry point to both checkouts. Each process owns
// its fixture list. Keep the first block in normal order, then change which
// mounts precede each screen so pauses don't land on the same fixtures.
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

import '../release_ui_test.dart' as suite;
import '../themes_test.dart' show themeScreens;

void main() {
  final block = int.parse(Platform.environment['UPLINK_BENCH_BLOCK']!);
  RangeError.checkValueInInterval(block, 1, 3, 'UPLINK_BENCH_BLOCK');
  if (block > 1) themeScreens.shuffle(Random(block));
  suite.main();

  // Capture the compiled test fixtures after timing. Record only relative
  // paths, never the VM service address or the worker's checkout location.
  final output = Platform.environment['UPLINK_BENCH_OUT'];
  if (output != null) tearDownAll(() => _recordSources(output));
}

Future<void> _recordSources(String output) async {
  final uri = (await dev.Service.getInfo()).serverWebSocketUri;
  if (uri == null) return; // No inventory means no test-only exemption.
  final service = await vmServiceConnectUri(uri.toString());
  try {
    final scripts = await service.getScripts(dev.Service.getIsolateId(Isolate.current)!);
    final root = Directory.current.uri.resolve('test/').toString();
    final sources = [
      for (final script in scripts.scripts!)
        if (script.uri!.startsWith(root)) 'test/${Uri.decodeComponent(script.uri!.substring(root.length))}',
    ]..sort();
    File('$output.sources.json').writeAsStringSync(jsonEncode(sources));
  } finally {
    await service.dispose();
  }
}
