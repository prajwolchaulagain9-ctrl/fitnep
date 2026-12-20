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

/// "70" or "70.5": a weight or height with one decimal at most. The unit is
/// written after it.
String formatMeasurement(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);
