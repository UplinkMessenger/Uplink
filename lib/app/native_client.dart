import 'package:flutter/foundation.dart' show visibleForTesting;

import '../platform_info.dart';

/// Native services follow the host running Uplink, independent of the
/// window size or the platform whose controls Flutter is drawing.
enum NativeClient {
  desktop,
  iphone,
  android,
  browser,
  other;

  @visibleForTesting
  static NativeClient? overrideForTest;

  static NativeClient get current {
    final host = overrideForTest;
    if (host != null) return host;
    if (PlatformInfo.isWeb) return browser;
    if (PlatformInfo.isMacOS || PlatformInfo.isWindows || PlatformInfo.isLinux) return desktop;
    if (PlatformInfo.isIOS) return iphone;
    if (PlatformInfo.isAndroid) return android;
    return other;
  }

  /// The host provides both an arbitrary-file picker and local file export.
  bool get nativeFiles => this == desktop || this == android;
}
