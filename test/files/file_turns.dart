import 'package:flutter_test/flutter_test.dart';

/// A queue write goes from a turn on the widget clock to real file I/O and
/// back to that clock. Running the whole operation in runAsync stops the
/// clock it needs to finish. Keep pumping until the actual result is ready.
Future<void> finishFileTurns(WidgetTester tester, Future<void> work) async {
  var done = false;
  final result = work.whenComplete(() => done = true);
  result.ignore();
  for (var i = 0; !done && i < 1000; i++) {
    await tester.pump();
    if (!done) await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 3)));
  }
  expect(done, isTrue, reason: 'The Files operation did not finish');
  await result;
}
