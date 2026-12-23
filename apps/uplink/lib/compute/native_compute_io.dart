@DefaultAsset('package:ghost_messaging/compute/native_search_io.dart')
library;

import 'dart:ffi';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../platform_info.dart';
import 'history_types.dart';
import 'thumbnails_types.dart';

export 'history_types.dart';
export 'thumbnails_types.dart';

part 'history_bindings.dart';
part 'assistant_picture_bindings.dart';
part 'profile_image_bindings.dart';
part 'sticker_bindings.dart';
part 'thumbnails_bindings.dart';
part 'topics_bindings.dart';

/// Keep in sync with the target dependencies in native/uplink_compute.
/// Use the actual OS even when a test overrides Flutter's target platform.
@pragma('vm:platform-const')
bool get useNativeCompute => PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isAndroid;
