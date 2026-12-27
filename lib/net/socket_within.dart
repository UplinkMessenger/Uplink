import 'dart:async';
import 'dart:io';

/// The WebSocket [connecting] opens, waited for up to [timeout], and then a [TimeoutException] that says [late]. Null
/// where [givenUp] completes first. One given up on that connects after all is closed, and an error of it is swallowed.
Future<WebSocket?> socketWithin(Future<WebSocket> connecting, Duration timeout, {required Future<void> givenUp, required String late}) async {
  final done = Completer<WebSocket?>();
  final timer = Timer(timeout, () {
    if (!done.isCompleted) done.completeError(TimeoutException(late, timeout));
  });
  unawaited(givenUp.then((_) {
    if (!done.isCompleted) done.complete(null);
  }));
  unawaited(connecting.then<void>(
    (ws) => done.isCompleted ? closeSocket(ws) : done.complete(ws),
    onError: (Object e, StackTrace st) {
      if (!done.isCompleted) done.completeError(e, st);
    },
  ));
  try {
    return await done.future;
  } finally {
    timer.cancel();
  }
}

/// Closes [ws], whatever state it is in, and doesn't wait for it.
void closeSocket(WebSocket ws) {
  try {
    unawaited(ws.close().catchError((Object _) {}));
  } catch (_) {}
}
