import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_core.dart';

void main() {
  test('a refused home request ends its own wait and leaves the next move alone', () async {
    // Only the host's completion callbacks. No core, signer or route is attached.
    final host = AppCore();
    final ask = Completer<void>();
    late int first, next;
    final move = host.waitForHome((number) {
      first = number;
      return ask.future;
    });
    final pending = host.waitForHome((number) async { next = number; });
    var finished = false;
    unawaited(pending.then((_) => finished = true));
    ask.completeError(StateError('request ended'));
    await move.timeout(const Duration(seconds: 1));
    host.homesDone(first);
    await Future<void>.value();
    expect(finished, isFalse);
    host.homesDone(next);
    await pending;
    expect(finished, isTrue);
  });
}
