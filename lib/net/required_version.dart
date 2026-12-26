/// The oldest version of Uplink still let on: each update feed (apk.json, mac.json, windows.json,
/// linux.json) may carry `minVersion`, set by tool/release/require-version.mjs and kept by each release after. A copy older than
/// it covers itself with [RequiredVersionGate] (lib/ui/shell/required_version_gate.dart) until the update is in.
///
/// A feed's minimum is taken only where that same feed offers a version that meets it: a platform whose release has
/// not gone out yet is never left with nothing to update to.
library;

import 'package:flutter/foundation.dart';
import 'package:uplink_core/uplink_core.dart';

import '../app_version.dart' show appVersion;

class RequiredVersion extends ChangeNotifier {
  RequiredVersion({this.installed = appVersion});
  static final instance = RequiredVersion();

  /// The version this copy is.
  final String installed;

  /// The least version the feed asks for, once one that can be met has been heard.
  String? get minimum => _minimum;
  String? _minimum;

  /// Whether this copy is older than [minimum]: it may not go on until it is updated.
  bool get behind => _minimum != null && versionBehind(installed, _minimum!);

  /// What a feed said: its least version [min] (null where it says none) and the version it [offers].
  void heard(String? min, {required String? offers}) {
    final next = min == null || offers == null ? null : versionRequired(min, offers);
    if (next == _minimum) return;
    _minimum = next;
    notifyListeners();
  }
}
