// Setup for every test that does not run in a browser, called from test/flutter_test_config.dart.
// It chooses how screenshots are compared, and PERF_LEAKS=1 turns leak tracking on. test_config_web.dart is its twin.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart' show LeakTesting;

import 'figma_dump.dart';
import 'off_the_mac.dart';

void configurePlatformTests() {
  if (figmaDumpDir != null) {
    goldenFileComparator = FigmaDumpComparator();
  } else if (goldenFileComparator is LocalFileComparator) {
    // A picture is named from test/ (shots/x.png), whichever folder its test is in.
    final here = Directory.current.uri.resolve('test/flutter_test_config.dart');
    goldenFileComparator = Platform.isMacOS ? LocalFileComparator(here) : OffTheMac(here);
  }
  // Opt in to creation stacks for undisposed objects (docs/performance-audit-2.md).
  if (Platform.environment['PERF_LEAKS'] == '1') {
    LeakTesting.enable();
    LeakTesting.settings = LeakTesting.settings.withCreationStackTrace().withIgnored(createdByTestHelpers: true);
  }
}
