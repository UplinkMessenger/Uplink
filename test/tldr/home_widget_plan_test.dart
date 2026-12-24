// Finding a date and time in a message for the countdown on Android's home screen widget (lib/tldr/chat_plan.dart).
// Unclear, cancelled and past plans give nothing.

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/tldr/chat_plan.dart';

void main() {
  final sent = DateTime(2026, 12, 31, 19);
  test('chat plans use the sending day, including across New Year', () {
    expect(
      chatPlanTime('Tomorrow at 10 AM at Elm Café', sent),
      DateTime(2027, 1, 1, 10),
    );
    expect(
      chatPlanTime('Call Friday 12:25 pm', sent),
      DateTime(2027, 1, 1, 12, 25),
    );
    expect(
      chatPlanTime('Today at 20:15', sent),
      DateTime(2026, 12, 31, 20, 15),
    );
    expect(chatPlanTime('Tomorrow 12am', sent), DateTime(2027, 1, 1));
  });
  test('ambiguous, cancelled and past plans do not get a countdown', () {
    for (final text in [
      '10:00',
      'Tomorrow at 6',
      'Today 10am',
      'Tomorrow 30:00',
      'Tomorrow 13pm',
      'Monday 4pm or 6pm',
      'Cancelled tomorrow at 5pm',
      'Sunday 9am GMT',
    ]) {
      expect(chatPlanTime(text, sent), isNull, reason: text);
    }
  });
}
