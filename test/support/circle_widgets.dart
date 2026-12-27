import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/circles/circles.dart';

/// Dispose the page first, then end its device while the widget clock is still
/// running. Flutter checks pending timers before a test's tearDown callbacks.
void testCircleWidgets(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    final circles = Circles.instance, previous = circles.signerOverride;
    try {
      await body(tester);
    } finally {
      try {
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        circles.signerOverride = previous;
        await circles.clear();
      }
    }
  });
}
