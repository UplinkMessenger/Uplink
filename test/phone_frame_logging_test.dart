// The frame times a phone writes to its developer log (watchPhoneFrames in lib/main.dart). Off unless the Android side
// allows it, and nothing is written for a stretch without frames.
import 'dart:ui' show FrameTiming;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/main.dart' show watchPhoneFrames;

FrameTiming _frame(int build, int raster) => FrameTiming(
  vsyncStart: 0,
  buildStart: 1000,
  buildFinish: 1000 + build,
  rasterStart: 1000 + build,
  rasterFinish: 1000 + build + raster,
  rasterFinishWallTime: 1000 + build + raster,
);

void main() {
  void enable(WidgetTester tester, bool? enabled) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('ghost_messaging/sms'), (call) async {
      if (call.method != 'perfOn') return null;
      if (enabled == null) throw PlatformException(code: 'unavailable');
      return enabled;
    });
  }

  testWidgets('device frame logging stays inactive without permission or support', (tester) async {
    for (final supported in [false, null]) {
      enable(tester, supported);
      expect(await watchPhoneFrames(), isNull);
    }
    await tester.pump(const Duration(seconds: 5));
  });
  testWidgets('frame statistics report separate build and raster timings in nonempty two-second windows', (tester) async {
    final reports = <String>[];
    enable(tester, true);
    final stop = (await watchPhoneFrames(report: reports.add))!;
    addTearDown(stop);
    final send = tester.binding.platformDispatcher.onReportTimings!;
    send([_frame(24000, 2000), _frame(4000, 11000), _frame(16000, 5000)]);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(reports, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(reports, ['GhostPerf frames=3 build mid=16.0 max=24.0 over16ms=1 raster mid=5.0 max=11.0']);
    await tester.pump(const Duration(seconds: 2));
    expect(reports, hasLength(1));
    send([_frame(5500, 7500)]);
    await tester.pump(const Duration(seconds: 2));
    expect(reports.last, 'GhostPerf frames=1 build mid=5.5 max=5.5 over16ms=0 raster mid=7.5 max=7.5');
    stop();
    await tester.pump(const Duration(seconds: 3));
    expect(reports, hasLength(2));
  });
}
