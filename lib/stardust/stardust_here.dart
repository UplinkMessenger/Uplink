/// Where Stardust can be spent from: not on an iPhone, as Withdraw already
/// isn't, for the App Store's rules on in-app currency (docs/payments/stardust-token.md). There the shop's buying, VPN data
/// bought with Stardust and sending Stardust to a friend are left out; earning it and the balance still show.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:uplink_core/uplink_core.dart' as core;

import '../platform_info.dart';

abstract final class StardustHere {
  /// Whether Stardust is spent and sent from this device: everywhere but an iPhone, unless a test says.
  static bool get spends => core.stardustSpendsHere(_iPhone ?? PlatformInfo.isIOS);
  static bool? _iPhone;

  /// A test drawn as an iPhone (true), as any other device (false), or as it runs (null).
  @visibleForTesting
  static void testAsIPhone(bool? on) => _iPhone = on;
}
