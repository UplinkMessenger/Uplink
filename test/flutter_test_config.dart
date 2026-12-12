// Every test file in test/ runs through here. With FIGMA_DUMP set, the pictures the tests take (run with
// --update-goldens) are written as dumps for Figma instead (test/support/figma_dump.dart, tool/figma/), and
// test/shots is left as it is. Without it, nothing changes, but off a Mac (below).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/net.dart' show Net;
// ignore: depend_on_referenced_packages
import 'package:leak_tracker_flutter_testing/leak_tracker_flutter_testing.dart' show LeakTesting;
import 'package:ghost_messaging/wallet/chains.dart' show OwnChain;

import 'support/figma_dump.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (figmaDumpDir != null) {
    goldenFileComparator = FigmaDumpComparator();
  } else if (goldenFileComparator case final LocalFileComparator mac when !Platform.isMacOS) {
    goldenFileComparator = _OffTheMac(mac.basedir.resolve('flutter_test_config.dart'));
  }
  // Direct's default is the device's kind (on a computer, off on a phone): under a test it is a phone's, whatever machine
  // runs the tests, unless a test says it is a computer (test/p2p_net_test.dart).
  Net.debugDirectByDefault = false;
  // Usernames on Monad (lib/me/name_chain.dart) are off under a test, so no lookup reads the real chain: a test of
  // them names its own contract (test/name_chain_test.dart).
  OwnChain.names = null;
  // With PERF_LEAKS=1 every testWidgets test fails where it leaves something made and never disposed (a notifier, a
  // controller, a ticker, a picture), saying where it was made (docs/performance-audit-2.md). Off otherwise.
  if (Platform.environment['PERF_LEAKS'] == '1') {
    LeakTesting.enable();
    LeakTesting.settings = LeakTesting.settings.withCreationStackTrace().withIgnored(createdByTestHelpers: true);
  }
  await testMain();
}

/// The pictures in test/shots are taken on a Mac, and another platform draws the edges of text's letters its own way:
/// on Linux (tool/ci/messaging-tests.yml, Ubuntu's runners) the same screen differed from the Mac's picture by 0.09% to
/// 2.98% of its pixels, all of it in the letters (2026-12-11). Off a Mac a picture passes within [most] of the Mac's;
/// past that something moved, went or came, and it fails as on the Mac, with the same pictures of the difference in
/// test/failures. On a Mac, as exact as ever.
class _OffTheMac extends LocalFileComparator {
  _OffTheMac(super.testFile);

  /// The share of a picture's pixels that may differ from the Mac's.
  static const most = 0.05;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(imageBytes, await getGoldenBytes(golden));
    if (result.passed || result.diffPercent <= most) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}
