// CI supplies this same entry point to both checkouts. Each process owns
// its fixture list. Keep the first block in normal order, then change which
// mounts precede each screen so pauses don't land on the same fixtures.
import 'dart:io';
import 'dart:math';

import '../release_ui_test.dart' as suite;
import '../themes_test.dart' show themeScreens;

void main() {
  final block = int.parse(Platform.environment['UPLINK_BENCH_BLOCK']!);
  RangeError.checkValueInInterval(block, 1, 3, 'UPLINK_BENCH_BLOCK');
  if (block > 1) themeScreens.shuffle(Random(block));
  suite.main();
}
