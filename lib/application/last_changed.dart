/// When something last changed, in the words a person would use, relative to
/// [now]: "today 14:05", "yesterday 21:10", "Sunday, December 20", and with
/// the year once it is not this one: "December 20, 2025".
String lastChanged(DateTime t, DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(t.hour)}:${two(t.minute)}';
  // Whole days between the dates, counted in UTC: a day that loses an hour
  // to daylight saving still counts as one.
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  if (days == 0) return 'today $time';
  if (days == 1) return 'yesterday $time';
  final date = '${_months[t.month - 1]} ${t.day}';
  return t.year == now.year
      ? '${_weekdays[t.weekday - 1]}, $date'
      : '$date, ${t.year}';
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
