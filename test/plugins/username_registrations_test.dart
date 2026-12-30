import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/plugins/username_registrations.dart';
import 'package:uplink_plugin_sdk/username_marketplace.dart';

void main() {
  late bool allowed;
  late Completer<void> done;
  late UsernameRegistrationReview review;
  late UsernameRegistrations client;
  late int shows;

  setUp(() {
    allowed = true;
    done = Completer<void>();
    shows = 0;
    client = UsernameRegistrationHost(
      bind: () =>
          () => allowed,
      present: (page) {
        shows++;
        review = page;
        return done.future;
      },
    );
  });

  tearDown(() async {
    if (!done.isCompleted) done.complete();
    await done.future;
  });

  test('preflight is atomic and private with an exact whole batch quote', () async {
    final plan = (await client.prepare(['@Maya', 'maya', 'Luna']))!;
    expect(plan.names, ['maya', 'luna']);
    expect(plan.duplicates, 1);
    expect(plan.totalWei.toString(), '2000000000000000000');
    expect(plan.names.clear, throwsUnsupportedError);
    for (final names in <List<String>>[
      [],
      ['maya', 'admin'],
      ['maya,luna'],
      ['maya#4321'],
      List.filled(33, 'maya'),
    ]) {
      await expectLater(client.register(names), throwsArgumentError);
    }
    expect(shows, 0);
  });

  test('one prompt, no disclosure across requests, pending is not confirmed at close', () async {
    final input = ['@Maya', 'luna'];
    final first = (await client.register(input))!;
    input.clear();
    expect(first.ticket, matches(RegExp(r'^[a-f0-9]{48}$')));
    expect(await client.register(['other']), isNull);
    expect(shows, 1);
    expect(await client.progress('wrong-ticket'), isNull);
    review.update('other', UsernameRegistrationState.registered);
    review.update('maya', UsernameRegistrationState.pending);
    review.update('maya', UsernameRegistrationState.ready);
    review.update('luna', UsernameRegistrationState.registered);
    expect(first.states['maya'], UsernameRegistrationState.queued);
    expect(first.states.clear, throwsUnsupportedError);
    done.complete();
    await done.future;
    expect(review.active, isFalse);
    review.update('maya', UsernameRegistrationState.registered);
    final end = (await client.progress(first.ticket))!;
    expect(end.closed, isTrue);
    expect(end.states, {'maya': UsernameRegistrationState.pending, 'luna': UsernameRegistrationState.registered});
  });

  test('revoking the session stops the queue even after permissions return', () async {
    final first = (await client.register(['maya']))!;
    allowed = false;
    expect(review.active, isFalse);
    expect(await client.register(['maya']), isNull);
    expect(await client.prepare(['maya']), isNull);
    allowed = true;
    expect(review.active, isFalse);
    expect(await client.progress(first.ticket), isNull);
  });
}
