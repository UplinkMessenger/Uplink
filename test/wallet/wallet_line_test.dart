import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/wallet/wallet.dart';

class _Link implements HubLink {
  final messages = StreamController<Object>();
  bool failed = false;
  final written = <Object>[];

  @override
  Stream<Object> get said => messages.stream;
  @override
  Future<void> close() async {
    unawaited(messages.close());
  }

  @override
  void say(Object message) {
    if (failed) throw StateError('closed');
    written.add(message);
  }
}

void main() {
  test('an old dial cannot replace a live link with the same number after restart', () async {
    final earlier = Completer<HubLink>();
    final first = _Link(), next = _Link();
    var events = 0;
    final line = WalletLine((url) => url == 'first' ? earlier.future : Future.value(next), (_) async {
      events++;
    });
    final waiting = line.dial(1, 'first');
    line.lost();
    await line.dial(1, 'next');
    earlier.complete(first);
    await waiting;
    expect(first.messages.isClosed, isTrue);
    expect(events, 1);
    line.say(1, 'words');
    expect(next.written, ['words']);
    line.lost();
  });

  test('failed writes and stream errors each close the link once, even without a done event', () async {
    for (final failWriting in [false, true]) {
      final link = _Link();
      var events = 0;
      final line = WalletLine((_) async => link, (_) async {
        events++;
      });
      await line.dial(1, 'link');
      if (failWriting) {
        link.failed = true;
        line.say(1, 'words');
      } else {
        link.messages.addError(StateError('stopped'));
      }
      await Future<void>.delayed(Duration.zero);
      expect(link.messages.isClosed, isTrue);
      expect(events, 2);
      line.say(1, 'ignored');
      expect(events, 2);
    }
  });
}
