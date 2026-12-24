import 'package:flutter/foundation.dart' show kIsWeb;

import '../../platform_info.dart';

/// Which circle controls this device can offer. The visual platform in the
/// theme can differ from the device that would send a text or make a payment.
class CircleDevice {
  const CircleDevice();

  bool get canHostSms => !kIsWeb && PlatformInfo.isAndroid;
  bool get restrictPayments => PlatformInfo.isIOS;
}
