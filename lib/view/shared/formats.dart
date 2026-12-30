import 'package:intl/intl.dart';

import '../../model/client/health_data_record.dart';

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

/// "8,000": a whole number such as a step count. The unit is written after it.
String formatCount(int count) => NumberFormat.decimalPattern().format(count);

/// "750 ml", "2 L" or "2.25 L": an amount of water, never rounded.
String formatWater(int ml) =>
    ml < 1000 ? '$ml ml' : '${NumberFormat('0.###').format(ml / 1000)} L';

/// "2.5 km" from metres, with one decimal at most.
String formatDistance(double metres) =>
    '${formatMeasurement(metres / 1000)} km';

/// "8150 steps · 30 min · 2.5 km · 210 kcal": what [record] holds. Missing
/// measurements are left out.
String formatHealthRecord(HealthDataRecord record) => [
  if (record.steps case final steps?) '$steps steps',
  if (record.activeMinutes case final minutes?) '$minutes min',
  if (record.distance case final metres?) formatDistance(metres),
  if (record.activeCalories case final kcal?) '${formatMeasurement(kcal)} kcal',
].join(' · ');
