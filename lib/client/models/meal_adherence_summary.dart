import '../../shared/nepal_time.dart';

/// One Nepal calendar day of meal adherence from
/// `GET /clients/:id/meal-adherence`. Counts only: the server never sends
/// meal names, foods or plan content.
class MealAdherenceDay {
  const MealAdherenceDay({
    required this.date,
    required this.hasPlan,
    required this.inProgress,
    required this.planned,
    required this.logged,
    required this.skipped,
    required this.notRecorded,
    required this.upcoming,
    required this.adherencePercent,
  });

  /// `YYYY-MM-DD`, a Nepal date.
  final String date;
  final bool hasPlan;

  /// True only for today: [adherencePercent] is provisional ("so far").
  final bool inProgress;
  final int planned;
  final int logged;
  final int skipped;
  final int notRecorded;

  /// Today only: meals not due yet (or without a time), left out of the
  /// percentage. Always 0 for past days.
  final int upcoming;

  /// Calculated by the server; null when there is nothing to measure yet.
  /// Never treat null as 0%.
  final int? adherencePercent;

  /// The date as a UTC calendar date, for formatting.
  DateTime get day => DateTime.parse('${date}T00:00:00Z');

  /// Reads one day, refusing anything that does not match the API contract.
  factory MealAdherenceDay.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('Invalid adherence day.');
    int count(String key) => switch (json[key]) {
      final int value when value >= 0 && value <= 1000 => value,
      _ => throw FormatException('Invalid adherence count: $key.'),
    };
    final date = json['date'];
    final hasPlan = json['has_plan'];
    final inProgress = json['in_progress'];
    final percent = json['adherence_percent'];
    if (date is! String || !isMealAdherenceDate(date) || hasPlan is! bool) {
      throw const FormatException('Invalid adherence day.');
    }
    if (inProgress is! bool) throw const FormatException('Invalid day.');
    if (percent != null && (percent is! int || percent < 0 || percent > 100)) {
      throw const FormatException('Invalid adherence percentage.');
    }
    final day = MealAdherenceDay(
      date: date,
      hasPlan: hasPlan,
      inProgress: inProgress,
      planned: count('planned'),
      logged: count('logged'),
      skipped: count('skipped'),
      notRecorded: count('not_recorded'),
      upcoming: count('upcoming'),
      adherencePercent: percent as int?,
    );
    final consistent =
        day.logged + day.skipped + day.notRecorded + day.upcoming ==
            day.planned &&
        (hasPlan ? day.planned > 0 : day.planned == 0 && percent == null) &&
        (inProgress || day.upcoming == 0) &&
        (percent != null ||
            !hasPlan ||
            day.logged + day.skipped + day.notRecorded == 0);
    if (!consistent) throw const FormatException('Inconsistent day.');
    return day;
  }
}

/// The days of one request, oldest first.
class MealAdherenceReport {
  const MealAdherenceReport({
    required this.from,
    required this.to,
    required this.today,
    required this.days,
  });

  final String from;
  final String to;
  final String today;
  final List<MealAdherenceDay> days;

  /// True when at least one day in the range had planned meals.
  bool get hasAnyPlan => days.any((day) => day.hasPlan);

  /// Today's entry, when today is in the range.
  MealAdherenceDay? get todayEntry =>
      days.where((day) => day.inProgress).firstOrNull;

  /// Days before today, newest first.
  List<MealAdherenceDay> get pastDays =>
      days.where((day) => !day.inProgress).toList().reversed.toList();

  /// Reads the response for the requested range; every day must be present,
  /// in order, and only today may be in progress.
  factory MealAdherenceReport.fromJson(
    Map<String, dynamic> json, {
    required String from,
    required String to,
  }) {
    final rows = json['days'];
    final today = json['today'];
    if (json['from'] != from ||
        json['to'] != to ||
        today is! String ||
        !isMealAdherenceDate(today) ||
        rows is! List) {
      throw const FormatException('Invalid adherence response.');
    }
    final days = rows.map(MealAdherenceDay.fromJson).toList(growable: false);
    final expected = mealAdherenceDates(from, to);
    if (days.length != expected.length) {
      throw const FormatException('Adherence days are missing.');
    }
    for (final (index, day) in days.indexed) {
      if (day.date != expected[index] ||
          day.inProgress != (day.date == today)) {
        throw const FormatException('Adherence days are out of order.');
      }
    }
    return MealAdherenceReport(
      from: from,
      to: to,
      today: today,
      days: List.unmodifiable(days),
    );
  }
}

bool isMealAdherenceDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final parsed = DateTime.tryParse('${value}T00:00:00Z');
  return parsed != null && _dateKey(parsed) == value;
}

/// Every date from [from] to [to], inclusive.
List<String> mealAdherenceDates(String from, String to) {
  final first = DateTime.parse('${from}T00:00:00Z');
  final last = DateTime.parse('${to}T00:00:00Z');
  return [
    for (
      var day = first;
      !day.isAfter(last);
      day = DateTime.utc(day.year, day.month, day.day + 1)
    )
      _dateKey(day),
  ];
}

/// The last [days] Nepal days ending today, as the API expects them.
({String from, String to}) mealAdherenceRange(DateTime now, {int days = 7}) {
  final today = nepalWallClock(now);
  final last = DateTime.utc(today.year, today.month, today.day);
  final first = DateTime.utc(last.year, last.month, last.day - (days - 1));
  return (from: _dateKey(first), to: _dateKey(last));
}

String _dateKey(DateTime day) => day.toIso8601String().substring(0, 10);
