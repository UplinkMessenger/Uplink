import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:uplink_core/uplink_core.dart' show pairTimers;

/// AppKit asks Flutter before terminating, including after the last window
/// closes. Keep the engine alive while TDLib finishes its last receive and
/// the desktop store commits pending changes. Repeated Quit requests join it.
class MacQuit {
  MacQuit(this.tasks, {Duration? deadline}) : deadline = deadline ?? Duration(milliseconds: pairTimers().quit);
  final List<Future<void> Function()> tasks;
  final Duration deadline;
  Future<AppExitResponse>? _pending;

  Future<AppExitResponse> request() => _pending ??= _drain();

  Future<AppExitResponse> _drain() async {
    try {
      await Future.wait([for (final task in tasks) Future<void>.sync(task)]).timeout(deadline);
    } catch (error) {
      // One unavailable service mustn't leave a windowless app stuck at quit.
      debugPrint('Uplink quit cleanup failed: ${error.runtimeType}');
    }
    return AppExitResponse.exit;
  }

  static AppLifecycleListener? _listener;
  static MacQuit? _attached;

  void attach() {
    _listener?.dispose();
    _listener = AppLifecycleListener(onExitRequested: request);
    _attached = this;
  }

  /// A quit waits for [task] too: something opened after [attach]. Windows and
  /// Linux ask Flutter as their last window closes, and attach nothing before.
  static void also(Future<void> Function() task) {
    if (_attached == null) MacQuit([]).attach();
    _attached!.tasks.add(task);
  }
}
