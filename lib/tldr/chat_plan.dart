/// Only explicit local dates and times qualify for a countdown. Resolve
/// "tomorrow" relative to the message, even after the day rolls over.
DateTime? chatPlanTime(String message, DateTime sent) {
  final words = message.toLowerCase();
  if (_cancelled.hasMatch(words)) return null;
  final dates = _day.allMatches(words);
  final clocks = _clock.allMatches(words);
  if (dates.length != 1 || clocks.length != 1) return null;
  final date = dates.first.group(0)!;
  final clock = clocks.first;
  var hour = int.parse(clock[1]!);
  final minute = int.tryParse(clock[2] ?? '') ?? 0;
  if (clock[3] != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (clock[3] == 'pm' ? 12 : 0);
  } else if (hour > 23 || clock[2] == null) {
    return null;
  }
  final offset = switch (date) {
    'today' || 'tonight' => 0,
    'tomorrow' => 1,
    _ => (_weekdays.indexOf(date) + 1 - sent.weekday) % 7,
  };
  final at = DateTime(sent.year, sent.month, sent.day + offset, hour, minute);
  if (at.hour != hour || !at.isAfter(sent)) return null;
  return at;
}

const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
final _day = RegExp(
  r'\b(today|tonight|tomorrow|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b',
);
final _clock = RegExp(
  r'\b(\d{1,2})(?::([0-5]\d))?(?:\s*(am|pm)\b|(?<=:\d\d)\b)',
);
final _cancelled = RegExp(
  r"\b(cancelled|canceled|cancel|postponed|reschedule|not|never|instead|can.t|won.t|utc|gmt|est|pst|edt|pdt)\b",
);
