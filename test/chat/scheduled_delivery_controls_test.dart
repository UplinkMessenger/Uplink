// Messages set to go later (lib/chat/scheduled.dart): picking a time, changing it, sending now and trying again.
// However often it is asked for, a message is sent once, and a refused one is kept.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/app_state.dart';
import 'package:ghost_messaging/chat/scheduled.dart';
import 'package:ghost_messaging/friends/friends.dart';
import 'package:ghost_messaging/inbox/inbox.dart';
import 'package:ghost_messaging/ui/chat/schedule_ui.dart';

import '../inbox/inbox_screens_test.dart' show FakeNetwork;
import '../support/list_harness.dart';

class _Port extends Fake implements FriendsPort {}

class _Refusing extends Friends {
  _Refusing() : super(_Port());
  final requested = <String>[];
  @override
  Future<bool> sendText(String address, String text) async {
    requested.add(address);
    return false;
  }
}

class _Network extends FakeNetwork {
  _Network() : super('telegram', 'Telegram', [], {});
  @override
  Future<void> send(String chatId, String text) async {
    sent.add((chatId, text));
    sendFailed();
  }
}

void main() {
  const to = (kind: 'text', target: '+15550100012', who: 'Maya');
  final now = DateTime(2026, 12, 10, 14);
  final service = Scheduled.instance;
  final sent = <String>[];
  final confirm = find.byKey(const ValueKey('schedule-confirm'));
  late bool accepted;
  late int cleared;
  setUp(() {
    ListPhone([]).install();
    final old = Scheduled.sender;
    final clock = Scheduled.now;
    Scheduled.now = () => now;
    accepted = true;
    cleared = 0;
    sent.clear();
    service.reset();
    Scheduled.sender = (m) async {
      sent.add(m.text);
      return accepted;
    };
    addTearDown(() {
      service.reset();
      Scheduled.sender = old;
      Scheduled.now = clock;
    });
  });
  Future<void> open(WidgetTester t, {ScheduleTarget? target = to, String text = ' New plans '}) async {
    await pumpScreen(
      t,
      await loadSheet(t),
      Center(
        child: Builder(
          builder: (context) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: () => openSendMenu(context, to: target, text: text, onScheduled: () => cleared++),
                child: const Text('Send later'),
              ),
              const ScheduledStrip(to: to),
            ],
          ),
        ),
      ),
      AppState(),
      size: const Size(580, 1050),
    );
  }

  Future<void> tap(WidgetTester t, Finder item) async {
    await t.ensureVisible(item.last);
    await t.tap(item.last);
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  }

  for (final invalid in ['missing destination', 'empty draft']) {
    testWidgets('The schedule menu explains a $invalid without changing the composer', (t) async {
      await open(t, target: invalid == 'missing destination' ? null : to, text: '   ');
      await tap(t, find.text('Send later'));
      expect(
        find.textContaining(invalid == 'missing destination' ? "can't be scheduled" : 'Write something to schedule'),
        findsOneWidget,
      );
      expect(cleared, 0);
      expect(sent, isEmpty);
      expect(service.all, isEmpty);
      await close(t);
    });
  }

  testWidgets('Picking a custom day schedules a trimmed draft only after confirmation', (t) async {
    await open(t);
    await tap(t, find.text('Send later'));
    await tap(t, find.text('Pick a time…'));
    await tap(t, find.byKey(const ValueKey('schedule-day-1')));
    expect(cleared, 0);
    expect(service.all, isEmpty);
    await tap(t, confirm);
    final scheduled = service.all.single;
    expect(scheduled.text, 'New plans');
    expect(scheduled.when, DateTime(2026, 12, 11, 15));
    expect(cleared, 1);
    expect(sent, isEmpty);
    await close(t);
  });

  for (final outcome in ['reschedule', 'cancelled', 'delivered', 'in progress']) {
    testWidgets('Changing a scheduled message respects its delivery state ($outcome)', (t) async {
      final entry = service.add(to, 'Plans', now.add(const Duration(hours: 1)));
      await open(t);
      await tap(t, find.byKey(ValueKey('scheduled-${entry.id}')));
      await tap(t, find.text('Change the time'));
      await tap(t, find.byKey(const ValueKey('schedule-day-2')));
      final gate = Completer<bool>();
      Future<bool>? pending;
      if (outcome == 'cancelled') service.cancel(entry.id);
      if (outcome == 'delivered') expect(await service.sendNow(entry.id), isTrue);
      if (outcome == 'in progress') {
        Scheduled.sender = (m) async {
          sent.add(m.text);
          return gate.future;
        };
        pending = service.sendNow(entry.id);
        await t.pump();
      }
      await tap(t, confirm);
      if (pending != null) {
        gate.complete(true);
        expect(await pending, isTrue);
        await settle(t);
      }
      if (outcome == 'reschedule') {
        final update = service.all.single;
        expect(update.when, DateTime(2026, 12, 12, 15));
        expect(update.target, entry.target);
        expect(update.text, entry.text);
      } else {
        expect(service.all, isEmpty);
      }
      expect(sent, outcome == 'delivered' || outcome == 'in progress' ? ['Plans'] : isEmpty);
      await close(t);
    });
  }

  testWidgets('Send now reports a refused delivery and keeps the message for retry', (t) async {
    accepted = false;
    final entry = service.add(to, 'Plans', now.add(const Duration(days: 1)));
    await open(t);
    await t.longPress(find.byKey(ValueKey('scheduled-${entry.id}')));
    await settle(t);
    await tap(t, find.text('Send now'));
    expect(sent, ['Plans']);
    expect(service.all.single.tries, 1);
    expect(find.textContaining("Couldn't send it just now"), findsOneWidget);
    await close(t);
  });

  test('A scheduled pass and simultaneous Send now share a single delivery attempt', () async {
    final gate = Completer<bool>();
    Scheduled.sender = (m) async {
      sent.add(m.text);
      return gate.future;
    };
    final entry = service.add(to, 'Only once', now);
    final pass = service.sendDue();
    final manual = service.sendNow(entry.id);
    gate.complete(true);
    await pass;
    expect(await manual, isTrue);
    expect(sent, ['Only once']);
    expect(service.all, isEmpty);
  });

  test('A queued message cancelled while the previous delivery runs is never sent', () async {
    final gate = Completer<bool>();
    Scheduled.sender = (m) async {
      sent.add(m.text);
      return gate.future;
    };
    service.add(to, 'First', now.subtract(const Duration(minutes: 1)));
    final later = service.add(to, 'Cancelled', now);
    final pass = service.sendDue();
    service.cancel(later.id);
    gate.complete(true);
    await pass;
    expect(sent, ['First']);
    expect(service.all, isEmpty);
  });

  for (final reset in [false, true]) {
    for (final oldSent in [false, true]) {
      test('An old scheduled delivery cannot update another profile (reset $reset, sent $oldSent)', () async {
        final oldAttempt = Completer<bool>();
        final nextAttempt = Completer<bool>();
        Scheduled.sender = (m) async {
          sent.add(m.text);
          return m.text == 'Old profile' ? oldAttempt.future : nextAttempt.future;
        };
        final firstApp = AppState();
        service.start(firstApp);
        final first = service.add(to, 'Old profile', now.add(const Duration(hours: 1)));
        final old = service.sendNow(first.id);
        expect(sent, ['Old profile']);
        if (reset) service.reset();
        final replacement = AppState()
          ..set(
            Scheduled.storeKey,
            jsonEncode([
              {...first.toJson(), 'x': 'New profile'},
            ]),
          );
        service.start(replacement);
        final next = service.sendNow(first.id);
        expect(sent, ['Old profile', 'New profile']);
        oldAttempt.complete(oldSent);
        expect(await old, oldSent);
        final pending = service.all.single;
        expect(pending.text, 'New profile');
        expect(pending.tries, 0);
        expect(replacement.choice(Scheduled.storeKey, ''), contains('New profile'));
        final same = service.sendNow(first.id);
        nextAttempt.complete(true);
        expect(await next, isTrue);
        expect(await same, isTrue);
        expect(sent, ['Old profile', 'New profile']);
        expect(service.all, isEmpty);
      });
    }
  }

  test('Reopening an unchanged queue keeps an active send in progress', () async {
    final gate = Completer<bool>();
    Scheduled.sender = (m) async {
      sent.add(m.text);
      return gate.future;
    };
    final app = AppState();
    service.start(app);
    final first = service.add(to, 'Waiting', now);
    final pass = service.sendDue();
    service.start(app);
    final manual = service.sendNow(first.id);
    gate.complete(true);
    await pass;
    expect(await manual, isTrue);
    expect(sent, ['Waiting']);
    expect(service.all, isEmpty);
  });

  test('A scheduled network refusal keeps the selected chat pending', () async {
    final net = _Network();
    final original = Inbox.instance;
    Inbox.instance = Inbox.of([net]);
    addTearDown(() {
      Inbox.instance = original;
      net.dispose();
    });
    Scheduled.sender = sendScheduled;
    final entry = service.add((kind: 'inbox', target: 'telegram:work', who: 'Office'), 'Plans', now);
    expect(await service.sendNow(entry.id), isFalse);
    expect(net.sent, [('work', 'Plans')]);
    expect(service.all.single.tries, 1);
  });

  test('A failed scheduled username message stays pending without a phone fallback', () async {
    final friends = _Refusing();
    Friends.instance = friends;
    addTearDown(() => Friends.instance = null);
    final attempted = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ghost_messaging/sms'),
      (call) async {
        if (call.method == 'send') attempted.add('SMS');
        return 11;
      },
    );
    Scheduled.sender = sendScheduled;
    final entry = service.add((kind: 'text', target: '@maya', who: 'Maya'), 'Plans', now);
    expect(await service.sendNow(entry.id), isFalse);
    expect(friends.requested, ['@maya']);
    expect(attempted, isEmpty);
    expect(service.all.single.tries, 1);
  });
}
