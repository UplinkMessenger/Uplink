@DefaultAsset('package:ghost_messaging/compute/native_search_io.dart')
library;

import 'dart:ffi';
import 'dart:io' show File, FileMode, RandomAccessFile;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart' show visibleForTesting;

import '../platform_info.dart';
import 'history_types.dart';
import 'native_missing.dart';
import 'thumbnails_types.dart';

export 'history_types.dart';
export 'native_missing.dart';
export 'thumbnails_types.dart';

part 'history_bindings.dart';
part 'images_bindings.dart';
part 'transfers_bindings.dart';
part 'text_bindings.dart';
part 'recording_bindings.dart';

/// Keep in sync with the target dependencies in native/uplink_compute.
/// Use the actual OS even when a test overrides Flutter's target platform.
@pragma('vm:platform-const')
bool get useNativeCompute => PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isAndroid;

/// What [run], one call into the Rust library, answers. Null where that function can't be found (the library is
/// missing, held back by the system, or another version's), so the caller does the work in Dart instead.
@visibleForTesting
T? ifFound<T extends Object>(T Function() run) {
  try {
    return run();
  } on ArgumentError {
    return null;
  }
}
