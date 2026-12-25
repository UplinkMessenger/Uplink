// Work the app avoids while nothing changes: message timelines used again (lib/inbox/threads.dart), decoded pictures
// kept within a limit, and decorative motion stopped while the window is behind.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app/app_seen.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/inbox/threads.dart';
import 'package:ghost_messaging/kit/picture_decode.dart';
import 'package:ghost_messaging/ui/look/decorative_motion.dart';

void main() {
  test('reuse a timeline only while every immutable message stays in order', () {
    InboxMessage item(String id, {String? thread, String? localId, String text = ''}) =>
        InboxMessage(id: id, text: text, date: DateTime(2026), mine: true, thread: thread, localId: localId);
    final messages = [item('a'), item('b'), item('local')];
    final first = InboxTimeline(messages);
    expect(first.places, {'local': 0, 'b': 1, 'a': 2});
    expect(InboxTimeline([...messages], previous: first), same(first));
    messages[1] = item('b', text: 'changed');
    final edit = InboxTimeline(messages, previous: first);
    expect(edit.newest[1].text, 'changed');
    expect(first.newest[1].text, isEmpty);
    messages[2] = item('remote', localId: 'local');
    final confirmed = InboxTimeline(messages, previous: edit);
    expect(confirmed.newest.first.id, 'remote');
    expect(confirmed.places['local'], 0);
    messages[1] = item('b', thread: 'a');
    final threaded = InboxTimeline(messages, previous: confirmed);
    expect(threaded.newest.map((m) => m.id), ['remote', 'a']);
    expect(threaded.threads.lineOf('a')?.count, 1);
    messages.removeAt(0);
    final deleted = InboxTimeline(messages, previous: threaded);
    expect(deleted.threads.strays, {'b'});
    expect(deleted.newest, hasLength(2));
    final reordered = InboxTimeline(messages.reversed.toList(), previous: deleted);
    expect(reordered, isNot(same(deleted)));
  });

  test('byte limits evict old pictures without invalidating a live image', () {
    addTearDown(clearPictureBytes);
    final bytes = Uint8List(1 << 20);
    final original = base64Encode(bytes);
    final image = MemoryImage(pictureBytes(original)!);
    for (var i = 1; i <= 8; i++) {
      bytes[0] = i;
      pictureBytes(base64Encode(bytes));
    }
    final again = pictureBytes(original)!;
    expect(again, isNot(same(image.bytes)));
    expect(image.bytes.first, 0);
    expect(pictureBytes(original), same(again));
    clearPictureBytes();
    expect(pictureBytes(original), isNot(same(again)));
  });

  testWidgets('decorative motion follows focus and respects covered routes', (tester) async {
    final front = AppSeen.front.value;
    addTearDown(() => AppSeen.front.value = front);
    bool? enabled;
    final child = DecorativeMotion(child: Builder(builder: (context) {
      enabled = TickerMode.valuesOf(context).enabled;
      return const SizedBox();
    }));
    await tester.pumpWidget(TickerMode(enabled: true, child: child));
    AppSeen.front.value = false;
    await tester.pump();
    expect(enabled, isFalse);
    AppSeen.front.value = true;
    await tester.pump();
    expect(enabled, isTrue);
    await tester.pumpWidget(TickerMode(enabled: false, child: child));
    expect(enabled, isFalse);
  });
}
