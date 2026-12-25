// The app's own title bar on a computer (lib/ui/shell/window_chrome.dart) and Windows' minimise, maximise and close buttons
// (lib/desktop/ui/windows_caption.dart).
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/ui/windows_caption.dart';
import 'package:ghost_messaging/ui/shell/window_chrome.dart';

const _channel = MethodChannel('ghost_desktop/window');

Future<void> _nativeFrame(WidgetTester tester, Map<String, Object?> properties) async {
  final reply = Completer<void>();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall('frame', properties)),
    (_) => reply.complete(),
  );
  await reply.future;
  await tester.pump();
}

void main() {
  late List<MethodCall> calls;
  final enabled = MacChrome.enabled;
  final strip = MacChrome.stripEnabled;
  final windows = MacChrome.windowsButtons;

  setUp(() {
    calls = [];
    MacChrome.enabled = true;
    MacChrome.stripEnabled = true;
    MacChrome.windowsButtons = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() {
    MacChrome.enabled = enabled;
    MacChrome.stripEnabled = strip;
    MacChrome.windowsButtons = windows;
    MacChrome.frame.value = const WindowFrame();
  });

  testWidgets('a newer native frame wins over a delayed startup snapshot', (tester) async {
    final initial = Completer<Map<String, Object?>>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return call.method == 'frame' ? initial.future : null;
    });
    MacChrome.listenFrame();
    await _nativeFrame(tester, {'maximized': true, 'active': false, 'resizable': 'unknown'});
    const current = WindowFrame(maximized: true, active: false);
    expect(MacChrome.frame.value, current);
    expect({current}, contains(MacChrome.frame.value));
    initial.complete({'maximized': false});
    await tester.pump();
    expect(MacChrome.frame.value, current);
    expect(calls.where((c) => c.method == 'frame'), hasLength(1));
  });

  testWidgets('native chrome is changed only when size or brightness changes', (tester) async {
    MacChrome.say(height: 35, dark: false);
    MacChrome.say(height: 35, dark: false);
    MacChrome.say(height: 35, dark: true);
    MacChrome.say(height: 40, dark: true);
    await tester.pump();
    expect(calls.map((c) => c.method), ['chrome', 'chrome', 'chrome']);
    expect(calls.last.arguments, {'height': 40.0, 'x': MacChrome.lightsX, 'dark': true});
  });

  testWidgets('drag, double click, cancel and right click are distinct and preserve strip buttons', (tester) async {
    await tester.pumpWidget(
      const WindowDragArea(
        child: Align(
          alignment: Alignment.topLeft,
          child: MouseRegion(cursor: SystemMouseCursors.click, child: SizedBox(width: 80, height: 40)),
        ),
      ),
    );
    const ground = Offset(170, 25);
    const button = Offset(40, 25);
    final drag = await tester.startGesture(ground, kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(2, 0));
    expect(calls, isEmpty);
    await drag.moveBy(const Offset(2, 0));
    await drag.moveBy(const Offset(15, 0));
    await drag.up();
    expect(calls.map((c) => c.method), ['drag']);
    final cancel = await tester.startGesture(ground, kind: PointerDeviceKind.mouse);
    await cancel.cancel();
    for (final position in [button, ground]) {
      await tester.tapAt(position, kind: PointerDeviceKind.mouse);
      await tester.tapAt(position, kind: PointerDeviceKind.mouse);
      await tester.tapAt(position, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    }
    await tester.pump();
    expect(calls.map((c) => c.method), ['drag', 'zoom', 'menu']);
  });

  testWidgets('caption close lights on hover and a cancelled press does not close the app', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: WindowsCaptionButtons(height: 40, ink: Color(0xffeeeeee))),
      ),
    );
    final close = find.byKey(const ValueKey('win-close'));
    Color? background() => tester.widget<Container>(find.descendant(of: close, matching: find.byType(Container))).color;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    final at = tester.getCenter(close);
    await mouse.moveTo(at);
    await tester.pump();
    expect(background(), WindowsCaptionButton.closeRed);
    await mouse.down(at);
    await tester.pump();
    expect(background(), WindowsCaptionButton.closeRedPressed);
    await mouse.cancel();
    await mouse.removePointer();
    await tester.pump();
    expect(calls, isEmpty);
    final other = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await other.addPointer();
    final min = tester.getCenter(find.byKey(const ValueKey('win-minimize')));
    await other.moveTo(min);
    await tester.pump();
    await other.down(min);
    await tester.pump();
    await other.up();
    await other.moveTo(Offset.zero);
    await other.removePointer();
    await tester.pump();
    expect(calls.map((c) => c.method), ['minimize']);
  });

  testWidgets('the Windows top edge resizes physical corners in RTL and disappears when maximized', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.rtl,
        child: Align(alignment: Alignment.topCenter, child: WindowsTopEdge()),
      ),
    );
    for (final x in [3.0, 300.0, 797.0]) {
      await tester.tapAt(Offset(x, 2), kind: PointerDeviceKind.mouse);
    }
    await tester.tapAt(const Offset(100, 2), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    MacChrome.frame.value = const WindowFrame(maximized: true);
    await tester.pump();
    await tester.tapAt(const Offset(200, 2), kind: PointerDeviceKind.mouse);
    expect(calls.map((c) => c.method), ['resize', 'resize', 'resize']);
    expect(calls.map((c) => c.arguments), ['topLeft', 'top', 'topRight']);
  });
}
