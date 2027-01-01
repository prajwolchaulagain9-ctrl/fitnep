import '../../shared/nepal_time.dart';
import 'client_health_measurements.dart';

export 'client_health_measurements.dart' show WeightEntry;

/// The periods a client can choose for the weight chart. A period of N days
/// covers today and the N − 1 Nepal calendar days before it.
enum WeightPeriod {
  week(7, '7 days'),
  month(30, '30 days'),
  allTime(null, 'All time');

  const WeightPeriod(this.days, this.label);

  /// Calendar days covered, or null for every recorded weight.
  final int? days;
  final String label;
}

/// The lowest and highest weight the server accepts, in kilograms.
const minWeightKg = 1.0;
const maxWeightKg = 500.0;

/// The weights to chart for one period: at most one per Nepal calendar day,
/// oldest first.
class WeightTrend {
  const WeightTrend._({
    required this.period,
    required this.points,
    required this.allTimeDays,
  });

  final WeightPeriod period;

  /// The latest weight of each Nepal day in the period, oldest first.
  final List<WeightEntry> points;

  /// How many days up to today have a weight in the whole history.
  final int allTimeDays;

  /// A trend needs two days with a weight; with fewer, show a message, not a
  /// chart.
  bool get hasEnoughForChart => points.length >= 2;

  /// True when this period has too few weights but All time has enough, so
  /// the message can suggest All time.
  bool get allTimeHasEnough =>
      !hasEnoughForChart && period != WeightPeriod.allTime && allTimeDays >= 2;
}

/// The Nepal calendar date of [instant], as a UTC midnight date.
DateTime nepalDate(DateTime instant) {
  final wallClock = nepalWallClock(instant);
  return DateTime.utc(wallClock.year, wallClock.month, wallClock.day);
}

/// Builds the chart points for [period] at [now].
///
/// Weights outside the accepted range or not finite are left out. When one
/// Nepal day has several weights, the one recorded last is kept; if two share
/// the same instant, the later one in [entries] wins. A weight dated after
/// today's Nepal date is left out of every period, All time included, since
/// the chart shows history; one from later today still counts.
/// [entries] may be in any order and is not changed.
WeightTrend weightTrend(
  Iterable<WeightEntry> entries,
  WeightPeriod period, {
  required DateTime now,
}) {
  final today = nepalDate(now);
  final latestByDay = <DateTime, WeightEntry>{};
  for (final entry in entries) {
    final weight = entry.weightKg;
    if (!weight.isFinite || weight < minWeightKg || weight > maxWeightKg) {
      continue;
    }
    final day = nepalDate(entry.recordedAt);
    if (day.isAfter(today)) continue;
    final current = latestByDay[day];
    if (current == null || !entry.recordedAt.isBefore(current.recordedAt)) {
      latestByDay[day] = entry;
    }
  }

  final days = period.days;
  final firstDay = days == null
      ? null
      : DateTime.utc(today.year, today.month, today.day - (days - 1));
  final points = [
    for (final MapEntry(key: day, value: entry) in latestByDay.entries)
      if (firstDay == null || !day.isBefore(firstDay)) entry,
  ]..sort((first, second) => first.recordedAt.compareTo(second.recordedAt));

  return WeightTrend._(
    period: period,
    points: List.unmodifiable(points),
    allTimeDays: latestByDay.length,
  );
}

/// The period a weight chart opens with: 7 days, or 30 days when only those
/// have weights on two different days. Without either it stays at 7 days.
WeightPeriod openingWeightPeriod(
  Iterable<WeightEntry> entries, {
  required DateTime now,
}) {
  for (final period in const [WeightPeriod.week, WeightPeriod.month]) {
    if (weightTrend(entries, period, now: now).hasEnoughForChart) return period;
  }
  return WeightPeriod.week;
}
