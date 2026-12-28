import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:uplink_core/uplink_core.dart' as core;

import '../../platform_info.dart';
import '../../store_build.dart';

/// Which circle controls this device can offer. The visual platform in the
/// theme can differ from the device that would send a text or make a payment.
class CircleDevice {
  const CircleDevice();

  bool get canHostSms => !kIsWeb && PlatformInfo.isAndroid;
  bool get restrictPayments => PlatformInfo.isIOS;

  /// Whether the device and the active network can offer paid circle access.
  bool get paidCircles => core.passAvailable(StoreBuild.on, restrictPayments);
}
