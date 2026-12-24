// Matching a message being sent to the copy the phone reports (lib/chat/pending_reconciliation.dart), where the same
// words sent twice stay two messages, and one read of a chat at a time (lib/chat/thread_read_queue.dart).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/chat/pending_reconciliation.dart';
import 'package:ghost_messaging/chat/thread_read_queue.dart';
import 'package:ghost_messaging/sms.dart' show Attachment, Message;

Message _msg({
  required int id,
  required String body,
  required DateTime date,
  String kind = 'sms',
  bool outgoing = true,
  String state = 'sent',
  List<Attachment> attachments = const [],
}) => Message(
  id: id,
  kind: kind,
  address: '+15551230042',
  body: body,
  date: date,
  outgoing: outgoing,
  state: state,
  attachments: attachments,
);

Message _pendingMsg({
  required int id,
  required String body,
  required DateTime date,
  List<Attachment> attachments = const [],
}) => _msg(
  id: id,
  kind: 'pending',
  body: body,
  date: date,
  outgoing: true,
  state: 'sending',
  attachments: attachments,
);

void main() {
  final t0 = DateTime.utc(2026, 12, 23, 12, 0, 0);

  group('reconcilePendingMessages', () {
    test('returns empty result when no pending sends exist', () {
      final result = reconcilePendingMessages(
        previous: const [],
        latest: [_msg(id: 1, body: 'hi', date: t0)],
        pending: const [],
        now: t0,
      );
      expect(result.remaining, isEmpty);
      expect(result.confirmedRows, isEmpty);
      expect(result.released, isEmpty);
    });

    test('an already-known outgoing message cannot confirm a new pending send', () {
      final existing = _msg(id: 1, body: 'OK', date: t0);
      final pending = _pendingMsg(id: -10, body: 'OK', date: t0.add(const Duration(seconds: 1)));

      final first = reconcilePendingMessages(
        previous: [existing],
        latest: [existing],
        pending: [pending],
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(first.remaining, [pending]);
      expect(first.confirmedRows, isEmpty);
      expect(first.released, isEmpty);

      final arrived = _msg(id: 2, body: '  OK  ', date: t0.add(const Duration(seconds: 3)));
      final second = reconcilePendingMessages(
        previous: [existing],
        latest: [arrived, existing],
        pending: [pending],
        now: t0.add(const Duration(seconds: 3)),
      );
      expect(second.remaining, isEmpty);
      expect(second.confirmedRows, {arrived.key: pending.key});
      expect(second.released, [pending]);
    });

    test('incoming messages never confirm a pending send', () {
      final pending = _pendingMsg(id: -10, body: 'hello', date: t0);
      final incoming = _msg(id: 1, body: 'hello', date: t0, outgoing: false, state: 'received');

      final result = reconcilePendingMessages(
        previous: const [],
        latest: [incoming],
        pending: [pending],
        now: t0.add(const Duration(seconds: 5)),
      );
      expect(result.remaining, [pending]);
      expect(result.confirmedRows, isEmpty);
      expect(result.released, isEmpty);
    });

    test('identical pending sends confirm oldest first and preserve distinct row keys', () {
      final oldestPending = _pendingMsg(id: -100, body: 'Same words', date: t0);
      final newestPending = _pendingMsg(id: -200, body: 'Same words', date: t0.add(const Duration(seconds: 1)));
      // Pending list is newest-first.
      final pending = [newestPending, oldestPending];

      final firstSent = _msg(id: 1, body: 'Same words', date: t0.add(const Duration(seconds: 2)));
      final step1 = reconcilePendingMessages(
        previous: const [],
        latest: [firstSent],
        pending: pending,
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(step1.confirmedRows, {firstSent.key: oldestPending.key});
      expect(step1.remaining, [newestPending]);
      expect(step1.released, [oldestPending]);

      final secondSent = _msg(id: 2, body: 'Same words', date: t0.add(const Duration(seconds: 3)));
      final step2 = reconcilePendingMessages(
        previous: [firstSent],
        latest: [secondSent, firstSent],
        pending: step1.remaining,
        now: t0.add(const Duration(seconds: 3)),
      );
      expect(step2.confirmedRows, {secondSent.key: newestPending.key});
      expect(step2.remaining, isEmpty);
      expect(step2.released, [newestPending]);
    });

    test('two identical sends arriving together pair oldest-to-oldest and newest-to-newest', () {
      final oldestPending = _pendingMsg(id: -100, body: 'ping', date: t0);
      final newestPending = _pendingMsg(id: -200, body: 'ping', date: t0.add(const Duration(seconds: 1)));
      final firstSent = _msg(id: 10, body: 'ping', date: t0.add(const Duration(seconds: 2)));
      final secondSent = _msg(id: 11, body: 'ping', date: t0.add(const Duration(seconds: 3)));

      final result = reconcilePendingMessages(
        previous: const [],
        latest: [secondSent, firstSent],
        pending: [newestPending, oldestPending],
        now: t0.add(const Duration(seconds: 3)),
      );
      expect(result.remaining, isEmpty);
      expect(result.confirmedRows, {
        firstSent.key: oldestPending.key,
        secondSent.key: newestPending.key,
      });
      expect(result.released, [oldestPending, newestPending]);
    });

    test('respects the 1-minute clock-skew lower bound on confirmation timestamps', () {
      final pending = _pendingMsg(id: -1, body: 'skew', date: t0);
      final tooOld = _msg(
        id: 1,
        body: 'skew',
        date: t0.subtract(pendingClockSkew + const Duration(milliseconds: 1)),
      );
      final withinSkew = _msg(
        id: 2,
        body: 'skew',
        date: t0.subtract(pendingClockSkew),
      );

      final rejected = reconcilePendingMessages(
        previous: const [],
        latest: [tooOld],
        pending: [pending],
        now: t0,
      );
      expect(rejected.remaining, [pending]);
      expect(rejected.confirmedRows, isEmpty);

      final accepted = reconcilePendingMessages(
        previous: const [],
        latest: [withinSkew],
        pending: [pending],
        now: t0,
      );
      expect(accepted.remaining, isEmpty);
      expect(accepted.confirmedRows, {withinSkew.key: pending.key});
      expect(accepted.released, [pending]);
    });

    test('pending send with attachments requires a confirmed message with attachments', () {
      const part = Attachment(id: -5, type: 'video/mp4', name: 'clip.mp4');
      const confirmedPart = Attachment(id: 5, type: 'video/mp4', name: 'clip.mp4');
      final pending = _pendingMsg(id: -1, body: 'look', date: t0, attachments: const [part]);
      final textOnly = _msg(id: 1, body: 'look', date: t0.add(const Duration(seconds: 1)));
      final withAttachment = _msg(
        id: 2,
        body: 'look',
        date: t0.add(const Duration(seconds: 2)),
        attachments: const [confirmedPart],
      );

      final unmatched = reconcilePendingMessages(
        previous: const [],
        latest: [textOnly],
        pending: [pending],
        now: t0.add(const Duration(seconds: 1)),
      );
      expect(unmatched.remaining, [pending]);
      expect(unmatched.confirmedRows, isEmpty);

      final matched = reconcilePendingMessages(
        previous: [textOnly],
        latest: [withAttachment, textOnly],
        pending: [pending],
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(matched.remaining, isEmpty);
      expect(matched.confirmedRows, {withAttachment.key: pending.key});
      expect(matched.released, [pending]);
    });

    test('unconfirmed text expires after 2 minutes while attachments expire after 5 minutes', () {
      const part = Attachment(id: -5, type: 'video/mp4', name: 'late.mp4');
      final textPending = _pendingMsg(id: -1, body: 'Waiting for SMS', date: t0);
      final mediaPending = _pendingMsg(id: -2, body: 'Waiting for MMS', date: t0, attachments: const [part]);
      final pending = [mediaPending, textPending];

      final atTwoMinutes = reconcilePendingMessages(
        previous: const [],
        latest: const [],
        pending: pending,
        now: t0.add(pendingTextExpiry),
      );
      expect(atTwoMinutes.remaining, [mediaPending, textPending]);
      expect(atTwoMinutes.released, isEmpty);

      final afterTwoMinutes = reconcilePendingMessages(
        previous: const [],
        latest: const [],
        pending: pending,
        now: t0.add(pendingTextExpiry + const Duration(milliseconds: 1)),
      );
      expect(afterTwoMinutes.remaining, [mediaPending]);
      expect(afterTwoMinutes.confirmedRows, isEmpty);
      expect(afterTwoMinutes.released, [textPending]);

      final atFiveMinutes = reconcilePendingMessages(
        previous: const [],
        latest: const [],
        pending: afterTwoMinutes.remaining,
        now: t0.add(pendingAttachmentExpiry),
      );
      expect(atFiveMinutes.remaining, [mediaPending]);
      expect(atFiveMinutes.released, isEmpty);

      final afterFiveMinutes = reconcilePendingMessages(
        previous: const [],
        latest: const [],
        pending: afterTwoMinutes.remaining,
        now: t0.add(pendingAttachmentExpiry + const Duration(milliseconds: 1)),
      );
      expect(afterFiveMinutes.remaining, isEmpty);
      expect(afterFiveMinutes.confirmedRows, isEmpty);
      expect(afterFiveMinutes.released, [mediaPending]);
    });

    test('preserves newest-first order of remaining sends across mixed confirm and expiry', () {
      final oldestExpired = _pendingMsg(id: -1, body: 'old', date: t0.subtract(const Duration(minutes: 3)));
      final middleKeep = _pendingMsg(id: -2, body: 'keep-older', date: t0);
      final confirmed = _pendingMsg(id: -3, body: 'confirm-me', date: t0.add(const Duration(seconds: 1)));
      final newestKeep = _pendingMsg(id: -4, body: 'keep-newer', date: t0.add(const Duration(seconds: 2)));
      final sent = _msg(id: 99, body: 'confirm-me', date: t0.add(const Duration(seconds: 3)));

      final result = reconcilePendingMessages(
        previous: const [],
        latest: [sent],
        pending: [newestKeep, confirmed, middleKeep, oldestExpired],
        now: t0.add(const Duration(seconds: 3)),
      );
      expect(result.remaining, [newestKeep, middleKeep]);
      expect(result.confirmedRows, {sent.key: confirmed.key});
      expect(result.released, [oldestExpired, confirmed]);
    });
  });

  group('ThreadReadQueue', () {
    test('coalesces overlapping requests and preserves markRead intent', () async {
      final marks = <bool>[];
      final firstGate = Completer<void>();
      final queue = ThreadReadQueue(
        canRun: () => true,
        run: (markRead) async {
          marks.add(markRead);
          if (marks.length == 1) await firstGate.future;
        },
      );

      final f1 = queue.request(markRead: false);
      final f2 = queue.request(markRead: true);
      final f3 = queue.request(markRead: false);
      expect(identical(f1, f2), isTrue);
      expect(identical(f2, f3), isTrue);
      expect(marks, [false]);

      firstGate.complete();
      await f1;
      expect(marks, [false, true]);
    });

    test('defers stale smaller-window reads and keeps markRead without starving same-size reads', () async {
      var limit = 120;
      final published = <(int, bool)>[];
      final firstFetch = Completer<void>();
      late ThreadReadQueue queue;
      queue = ThreadReadQueue(
        canRun: () => true,
        run: (markRead) async {
          final asked = limit;
          if (asked == 120) await firstFetch.future;
          if (queue.shouldDeferForLargerWindow(askedLimit: asked, currentLimit: limit, markRead: markRead)) return;
          published.add((asked, markRead));
        },
      );

      final run = queue.request(markRead: true);
      limit = 420;
      queue.request(markRead: false);
      firstFetch.complete();
      await run;

      expect(published, [(420, true)]);

      // Same-size overlapping reads still publish immediately.
      final sameGate = Completer<void>();
      var runs = 0;
      late ThreadReadQueue sameSizeQueue;
      final samePublished = <int>[];
      sameSizeQueue = ThreadReadQueue(
        canRun: () => true,
        run: (markRead) async {
          final pass = ++runs;
          if (pass == 1) await sameGate.future;
          if (sameSizeQueue.shouldDeferForLargerWindow(askedLimit: 120, currentLimit: 120, markRead: markRead)) return;
          samePublished.add(pass);
        },
      );
      final r = sameSizeQueue.request();
      sameSizeQueue.request();
      sameGate.complete();
      await r;
      expect(samePublished, [1, 2]);
    });

    test('retries after an error when a follow-up is queued and rethrows otherwise', () async {
      var attempts = 0;
      final marks = <bool>[];
      final firstGate = Completer<void>();
      final queue = ThreadReadQueue(
        canRun: () => true,
        run: (markRead) async {
          attempts++;
          marks.add(markRead);
          if (attempts == 1) {
            await firstGate.future;
            throw StateError('transient');
          }
        },
      );

      final run = queue.request(markRead: true);
      queue.request(markRead: false);
      firstGate.complete();
      await run;
      expect(attempts, 2);
      expect(marks, [true, true]);

      final failing = ThreadReadQueue(
        canRun: () => true,
        run: (_) async => throw StateError('terminal'),
      );
      await expectLater(failing.request(), throwsStateError);
    });

    test('stops draining once canRun returns false', () async {
      var mounted = true;
      var runs = 0;
      final gate = Completer<void>();
      final queue = ThreadReadQueue(
        canRun: () => mounted,
        run: (_) async {
          runs++;
          if (runs == 1) await gate.future;
        },
      );

      final run = queue.request();
      queue.request();
      mounted = false;
      gate.complete();
      await run;
      expect(runs, 1);
    });
  });
}
