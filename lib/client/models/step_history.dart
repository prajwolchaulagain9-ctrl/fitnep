import '../../shared/nepal_time.dart';
import '../../staff/models/staff_shift.dart' show weekStartOf;

/// The most days one request may ask for, as on the server.
const maxStepHistoryDays = 90;

/// The highest total the server accepts for one day.
const maxDailySteps = 200000;

/// Whether the server accepts [steps] as one day's total. It refuses a whole
/// upload for one impossible day.
bool isValidDailySteps(int steps) => steps >= 0 && steps <= maxDailySteps;

/// The most days one upload may hold, as on the server.
const maxStepUploadDays = 31;

/// One day's whole total as the phone counted it at [observedAt]. Never an
/// amount to add to what is saved.
typedef StepDayReading = ({String date, int steps, DateTime observedAt});

/// The Nepal calendar date of [instant], flagged UTC so it is never shifted.
DateTime nepalToday(DateTime instant) {
  final wall = nepalWallClock(instant);
  return DateTime.utc(wall.year, wall.month, wall.day);
}

final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

DateTime _nepalDate(Object? value) {
  if (value is String && _datePattern.hasMatch(value)) {
    final date = DateTime.parse('${value}T00:00:00Z');
    // DateTime turns February 30 into March 2.
    if (stepHistoryDate(date) == value) return date;
  }
  throw const FormatException('Invalid step history date.');
}

/// `YYYY-MM-DD` for a calendar date.
String stepHistoryDate(DateTime date) =>
    date.toIso8601String().substring(0, 10);

/// The saved step total of one Nepal day.
class StepHistoryDay {
  const StepHistoryDay({
    required this.date,
    required this.steps,
    required this.inProgress,
    required this.complete,
  });

  factory StepHistoryDay.fromJson(Object? json) {
    if (json
        case {
          'date': final Object date,
          'steps': final int? steps,
          'in_progress': final bool inProgress,
          'complete': final bool complete,
        }
        when steps == null || steps >= 0) {
      return StepHistoryDay(
        date: _nepalDate(date),
        steps: steps,
        inProgress: inProgress,
        complete: complete,
      );
    }
    throw const FormatException('Invalid step history day.');
  }

  /// A calendar date in Nepal, flagged UTC so it is never shifted.
  final DateTime date;

  /// Null when nothing was saved for this day, which is not 0 steps.
  final int? steps;

  /// Today: the total can still grow.
  final bool inProgress;

  /// False for a past day whose total was read before that day ended.
  final bool complete;
}

/// The client's saved daily steps, one entry for every day of the range.
class StepHistory {
  const StepHistory(this.days);

  factory StepHistory.fromJson(
    Map<String, dynamic> json, {
    required DateTime from,
    required DateTime to,
  }) {
    final days = [
      for (final day in json['days'] as List) StepHistoryDay.fromJson(day),
    ];
    // A shortened or shuffled answer must not look like days without steps.
    if (days.length != to.difference(from).inDays + 1 ||
        days.indexed.any((d) => d.$2.date != from.add(Duration(days: d.$1)))) {
      throw const FormatException('Invalid step history range.');
    }
    return StepHistory(days);
  }

  /// Oldest first.
  final List<StepHistoryDay> days;

  bool get isEmpty => days.every((day) => day.steps == null);
}

/// One week, Sunday to Saturday, as Nepal calendar dates.
class StepHistoryWeek {
  /// The week [weeksBack] weeks before the one [now] falls in.
  factory StepHistoryWeek.of(DateTime now, {int weeksBack = 0}) {
    final wall = nepalWallClock(now);
    final today = DateTime.utc(wall.year, wall.month, wall.day);
    final start = weekStartOf(today).subtract(Duration(days: 7 * weeksBack));
    final end = start.add(const Duration(days: 6));
    return StepHistoryWeek._(start, end, end.isAfter(today) ? today : end);
  }

  const StepHistoryWeek._(this.start, this.end, this.lastDay);

  final DateTime start;
  final DateTime end;

  /// The last day to ask for: the server refuses days after today.
  final DateTime lastDay;
}

/// Why a deletion did not end with the server's confirmation.
enum StepHistoryDeletionProblem {
  /// The sign-in is too old or has ended.
  signInAgain,

  /// The server does not allow it for this account now.
  refused,

  /// No answer, or one that confirms nothing. Trying again is safe.
  unconfirmed,
}

class StepHistoryDeletionFailure implements Exception {
  const StepHistoryDeletionFailure(this.problem);

  factory StepHistoryDeletionFailure.fromStatus(int? status) =>
      StepHistoryDeletionFailure(switch (status) {
        401 => StepHistoryDeletionProblem.signInAgain,
        403 => StepHistoryDeletionProblem.refused,
        _ => StepHistoryDeletionProblem.unconfirmed,
      });

  final StepHistoryDeletionProblem problem;
}
