import 'package:intl/intl.dart';

/// How FitNep writes money and dates, so the same value looks the same on
/// every screen.

/// "Rs. 5,000" or "Rs. 5,000.5".
String formatMoney(num amount) =>
    'Rs. ${NumberFormat('#,##0.##').format(amount)}';

/// "Dec 8, 2026". Pass the date as it should read: local time, or
/// `nepalWallClock` for a time that is shown in Nepal time.
String formatDate(DateTime date) => DateFormat.yMMMd().format(date);

/// "Dec 8, 2026 3:45 PM". See [formatDate] about time zones.
String formatDateTime(DateTime date) =>
    DateFormat.yMMMd().add_jm().format(date);

/// "3:45 PM". See [formatDate] about time zones.
String formatTime(DateTime date) => DateFormat.jm().format(date);

/// "7 h 5 min 12 s", exact to the second: nothing is rounded or left out except
/// parts that are zero.
String formatSeconds(int seconds) {
  final parts = [
    if (seconds >= 3600) '${seconds ~/ 3600} h',
    if (seconds % 3600 >= 60) '${seconds % 3600 ~/ 60} min',
    if (seconds % 60 != 0) '${seconds % 60} s',
  ];
  return parts.isEmpty ? '0 s' : parts.join(' ');
}

/// "Dec 27, 2026 – Jan 2, 2027", or "Dec 20 – 26, 2026" within one month.
String formatDateRange(DateTime first, DateTime last) {
  if (first.year != last.year) {
    return '${formatDate(first)} – ${formatDate(last)}';
  }
  final end = first.month == last.month
      ? '${last.day}'
      : DateFormat.MMMd().format(last);
  return '${DateFormat.MMMd().format(first)} – $end, ${last.year}';
}

/// "70" or "70.5": a weight or height with one decimal at most. The unit is
/// written after it.
String formatMeasurement(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

/// "750 ml", "2 L" or "2.25 L": an amount of water, never rounded.
String formatWater(int ml) =>
    ml < 1000 ? '$ml ml' : '${NumberFormat('0.###').format(ml / 1000)} L';
