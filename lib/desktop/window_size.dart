import '../platform_info.dart';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;

/// Under `flutter test`, which draws no window.
bool get isUnderTest => PlatformInfo.environment.containsKey('FLUTTER_TEST');

/// The computer's window: small while signing up or in, its own size for the app (Matt, 2026-11-20: "make the sign up /
/// sign in window smaller"), as Discord's sign-in is a small window of its own. The Mac's and Windows' halves do it
/// (MainFlutterWindow.swift, splash.cpp), as they make the launch splash small.
abstract final class DeskWindow {
  static const _channel = MethodChannel('ghost_desktop/window');
  static bool? _compact;
  static bool get supportsOrbit => PlatformInfo.isMacOS && !isUnderTest;
  static final orbitWelcome = ValueNotifier(false);
  static const orbitWidth = 600.0;
  static const orbitMargin = 66.0;
  static bool extended = false;

  /// The Mac leaves room for the islands unless Reduce Transparency is on.
  static Future<double> splashInset() async {
    if (!supportsOrbit) return 0;
    try {
      return await _channel.invokeMethod<double>('splashInset') ?? 0;
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }
  }

  /// Reserve the final frame while keeping the Mac margins transparent.
  static Future<bool> expandSplash() async {
    if (!supportsOrbit) return false;
    try {
      if (await _channel.invokeMethod<bool>('expandSplash') != true) return false;
      _compact = false;
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Small ([on]) or the window's own size; said once for each change.
  static Future<void> compact(bool on) async {
    if (_compact == on || isUnderTest) return;
    _compact = on;
    try {
      if (on && orbitWelcome.value && PlatformInfo.isMacOS) {
        extended = await _channel.invokeMethod<bool>('orbitCompact', {'margin': orbitMargin, 'width': orbitWidth}) ?? false;
      } else {
        extended = false;
        await _channel.invokeMethod<void>('compact', on);
      }
    } catch (_) {
      // A window that can't (Linux): as it is.
    }
  }

  /// The splash given way to: straight to the small window for signing up, else the window's own size.
  static Future<void> leaveSplash({required bool compact}) async {
    if (isUnderTest) return;
    if (compact) return DeskWindow.compact(true);
    _compact = false;
    try {
      await _channel.invokeMethod<void>('splash', false);
    } catch (_) {}
  }
}
