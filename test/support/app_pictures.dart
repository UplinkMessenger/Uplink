// Where the pictures the tests take are kept. Both comparators of test/support/test_config_io.dart use it.
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter_test/flutter_test.dart';

/// Two kinds of picture, told apart by the folder their name starts with:
///
/// - `expected/<name>.png`: in git, in test/expected. Every run compares the screen with it.
/// - `shots/<name>.png`: not in git. A run with `--update-goldens` draws it into build/shots, to look at or to use
///   elsewhere (the website, Figma). No run compares it, so its test asks only where `autoUpdateGoldenFiles` is true.
mixin AppPictures on LocalFileComparator {
  static bool _drawnOnRequest(Uri golden) => golden.path.startsWith('shots/');

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) =>
      super.update(_drawnOnRequest(golden) ? Uri.parse('../build/${golden.path}') : golden, imageBytes);

  /// Fails a test that compares a picture nobody keeps.
  static void mustBeExpected(Uri golden) {
    if (!_drawnOnRequest(golden)) return;
    throw FlutterError('${golden.path} is only drawn on request, never compared. '
        'Name it expected/${golden.pathSegments.last} for every run to compare it.');
  }

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    mustBeExpected(golden);
    return super.compare(imageBytes, golden);
  }
}

/// The comparator on a Mac, where the expected pictures are taken.
class MacPictures extends LocalFileComparator with AppPictures {
  MacPictures(super.testFile);
}
