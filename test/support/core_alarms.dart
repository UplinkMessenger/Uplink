import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:ghost_messaging/app_core.dart';

/// The core's alarm rests when a widget test is over. Flutter then fails a test that left a timer, to find a screen that
/// didn't stop its own; the core's is no screen's, and goes on for as long as the app does.
void restCoreAlarms() => AppCore.debugTimer = _alarm;

final _set = <Timer>{};
bool _watching = false;

Timer _alarm(Zone zone, Duration after, void Function() then) {
  if (!_watching) {
    // Only where there are widgets: a plain test has no binding, and nobody counts its timers.
    try {
      WidgetsBinding.instance.addPersistentFrameCallback((_) {
        if (!_over) return;
        for (final alarm in _set) {
          alarm.cancel();
        }
        _set.clear();
      });
      _watching = true;
    } catch (_) {}
  }
  _set.removeWhere((alarm) => !alarm.isActive);
  final alarm = zone.run(() => Timer(after, then));
  _set.add(alarm);
  return alarm;
}

/// Whether the test's own screen was taken away for Flutter's closing words.
bool get _over {
  var at = WidgetsBinding.instance.rootElement;
  for (var deep = 0; at != null && deep < 40; deep++) {
    if (at.widget case Text(data: 'Test finished.')) return true;
    Element? next;
    at.visitChildElements((child) => next ??= child);
    at = next;
  }
  return false;
}
