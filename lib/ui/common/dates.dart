import 'package:uplink_core/uplink_core.dart' as core;

// How dates and times are written across the app: on a message, in a list, over a day and for a range.

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

const _longMonths = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

String monthName(DateTime date) => _longMonths[date.month - 1];
String weekdayName(DateTime date) => _weekdays[date.weekday - 1];
String monthDay(DateTime date) => '${_months[date.month - 1]} ${date.day}';

/// The day at the head of a page: "Tuesday, Dec 22".
String longDay(DateTime date) => '${_weekdays[date.weekday - 1]}, ${monthDay(date)}';

/// Compact calendar interval for a digest, including both years across New Year.
String shortDateRange(DateTime from, DateTime until) {
  final years = from.year != until.year;
  final start = monthDay(from);
  final end = monthDay(until);
  if (years) return '$start, ${from.year} – $end, ${until.year}';
  return '$start – ${from.month == until.month ? until.day : end}';
}

/// The time of day on a twelve-hour clock: 9:05 AM.
String clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// A message's time (GMFB-96): the time alone today; from before today, its date beside it, "Dec 2 · 3:59 AM", with the
/// year when it is not this year's.
String messageWhen(DateTime d, [DateTime? now]) {
  now ??= DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return clock(d);
  final date = '${monthDay(d)}${d.year == now.year ? '' : ', ${d.year}'}';
  return '$date · ${clock(d)}';
}

/// A conversation's time in the list: the time today, the weekday this week, else the date.
String listWhen(DateTime d, [DateTime? now]) {
  now ??= DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  return switch (core.windowDay(day: day.millisecondsSinceEpoch, today: today.millisecondsSinceEpoch, sameYear: d.year == now.year)) {
    core.WindowDay.today => clock(d),
    core.WindowDay.yesterday => 'Yesterday',
    core.WindowDay.week => _days[d.weekday - 1],
    core.WindowDay.year => monthDay(d),
    core.WindowDay.older => '${d.month}/${d.day}/${d.year % 100}',
  };
}

/// The heading over a day's messages in a conversation.
String dayHeading(DateTime d, [DateTime? now]) {
  now ??= DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  return switch (core.windowDay(day: day.millisecondsSinceEpoch, today: today.millisecondsSinceEpoch, sameYear: d.year == now.year)) {
    core.WindowDay.today => 'Today',
    core.WindowDay.yesterday => 'Yesterday',
    core.WindowDay.week => _weekdays[d.weekday - 1],
    core.WindowDay.year => '${_days[d.weekday - 1]}, ${monthDay(d)}',
    core.WindowDay.older => '${monthDay(d)}, ${d.year}',
  };
}
