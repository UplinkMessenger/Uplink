import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Image decoding runs outside the test clock. Finish the visible banner,
/// logo and rail images before comparing a profile screenshot.
Future<void> settleProfileArt(WidgetTester tester) async {
  final images = find.byType(Image).evaluate().toList();
  await tester.runAsync(() => Future.wait([
        for (final element in images) precacheImage((element.widget as Image).image, element),
      ]));
  await tester.pump();
}
