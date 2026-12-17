/// Android installs native components through its package manager. The app
/// never runs an executable from writable storage. Only this release's
/// explicitly listed, separately signed packages may be offered.
library;

import 'package:flutter/services.dart';
import '../platform_info.dart';
import '../site.dart' show backendUrl;

abstract final class AndroidAdapter {
  static const _shipped = String.fromEnvironment('UPLINK_ANDROID_ADAPTERS');
  static const _version = int.fromEnvironment('GHOST_BUILD');
  static bool offers(String? name) => PlatformInfo.isAndroid && name != null && _version > 0 && _shipped.split(',').contains(name);
  static String url(String name) {
    if (!offers(name)) throw ArgumentError.value(name);
    return '$backendUrl/helpers/android/$_version/$name.apk';
  }

  static Future<String?> path(String name) async {
    if (!offers(name)) return null;
    try {
      return await const MethodChannel(
        'ghost_messaging/sms',
      ).invokeMethod<String>('helperPath', {'name': name == 'tdjson' ? name : '${name}sidecar'});
    } on PlatformException {
      return null;
    }
  }
}
