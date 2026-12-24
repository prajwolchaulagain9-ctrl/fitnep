import 'package:fitnep/model/client/meal_adherence_summary.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _day(
  String date, {
  bool hasPlan = true,
  bool today = false,
  int planned = 3,
  int logged = 1,
  int skipped = 1,
  int notRecorded = 1,
  int upcoming = 0,
  Object? percent = 33,
}) => {
  'date': date,
  'has_plan': hasPlan,
  'in_progress': today,
  'planned': planned,
  'logged': logged,
  'skipped': skipped,
  'not_recorded': notRecorded,
  'upcoming': upcoming,
  'adherence_percent': percent,
};

Map<String, dynamic> _none(String date, {bool today = false}) => _day(
  date,
  hasPlan: false,
  today: today,
  planned: 0,
  logged: 0,
  skipped: 0,
  notRecorded: 0,
  percent: null,
);

Map<String, dynamic> _report(List<Map<String, dynamic>> days) => {
  'from': '2026-12-16',
  'to': '2026-12-18',
  'today': '2026-12-18',
  'time_zone': 'Asia/Kathmandu',
  'days': days,
};

MealAdherenceReport _parse(Map<String, dynamic> json) =>
    MealAdherenceReport.fromJson(json, from: '2026-12-16', to: '2026-12-18');

void main() {
  test("Given a meal adherence response, when the summary is parsed, then server counts and percentages are kept unchanged", () {
    final report = _parse(
      _report([
        _day('2026-12-16', logged: 2, skipped: 1, notRecorded: 0, percent: 67),
        _none('2026-12-17'),
        _day(
          '2026-12-18',
          today: true,
          logged: 1,
          skipped: 0,
          notRecorded: 1,
          upcoming: 1,
          percent: 50,
        ),
      ]),
    );
    expect(report.hasAnyPlan, isTrue);
    expect(report.today, '2026-12-18');
    final today = report.todayEntry!;
    expect(
      [
        today.planned,
        today.logged,
        today.skipped,
        today.notRecorded,
        today.upcoming,
        today.adherencePercent,
        today.inProgress,
      ],
      [3, 1, 0, 1, 1, 50, true],
    );
    // Past days newest first; a day without a plan has no percentage.
    expect(report.pastDays.map((day) => day.date), [
      '2026-12-17',
      '2026-12-16',
    ]);
    expect(report.pastDays.first.hasPlan, isFalse);
    expect(report.pastDays.first.adherencePercent, isNull);
    expect(report.pastDays.last.adherencePercent, 67);
    expect(report.pastDays.last.day, DateTime.utc(2026, 12, 16));
    expect(() => report.days.add(report.days.first), throwsUnsupportedError);
  });

  test("Given nothing is due today, when the adherence summary is parsed, then today keeps a null percentage", () {
    final today = _parse(
      _report([
        _none('2026-12-16'),
        _none('2026-12-17'),
        _day(
          '2026-12-18',
          today: true,
          logged: 0,
          skipped: 0,
          notRecorded: 0,
          upcoming: 3,
          percent: null,
        ),
      ]),
    ).todayEntry!;
    expect(today.adherencePercent, isNull);
    expect(today.upcoming, 3);
  });

  test("Given a range with no plan, when the adherence summary is parsed, then it has no plan days", () {
    final report = _parse(
      _report([
        _none('2026-12-16'),
        _none('2026-12-17'),
        _none('2026-12-18', today: true),
      ]),
    );
    expect(report.hasAnyPlan, isFalse);
    expect(report.todayEntry!.hasPlan, isFalse);
  });

  test("Given a response that breaks the contract, when the adherence summary is parsed, then it is refused", () {
    final valid = [
      _day('2026-12-16'),
      _none('2026-12-17'),
      _none('2026-12-18', today: true),
    ];
    Map<String, dynamic> withDay(int index, Map<String, dynamic> day) =>
        _report([...valid]..[index] = day);
    final broken = <String, Map<String, dynamic>>{
      'missing day': _report(valid.sublist(0, 2)),
      'extra day': _report([...valid, _none('2026-12-19')]),
      'days out of order': _report([valid[1], valid[0], valid[2]]),
      'other range': {..._report(valid), 'from': '2026-12-15'},
      'no days': {..._report(valid), 'days': null},
      'bad today': {..._report(valid), 'today': '18-12-2026'},
      'past day in progress': withDay(0, _day('2026-12-16', today: true)),
      'today not in progress': withDay(2, _none('2026-12-18')),
      'counts do not add up': withDay(0, _day('2026-12-16', notRecorded: 4)),
      'negative count': withDay(
        0,
        _day('2026-12-16', logged: -1, skipped: 2, notRecorded: 2),
      ),
      'count as text': withDay(0, {..._day('2026-12-16'), 'logged': '1'}),
      'percentage over 100': withDay(0, _day('2026-12-16', percent: 101)),
      'percentage as decimal': withDay(0, _day('2026-12-16', percent: 33.3)),
      'upcoming on a past day': withDay(
        0,
        _day('2026-12-16', notRecorded: 0, upcoming: 1),
      ),
      'no-plan day with meals': withDay(
        1,
        _day('2026-12-17', hasPlan: false, percent: null),
      ),
      'no-plan day with a percentage': withDay(1, {
        ..._none('2026-12-17'),
        'adherence_percent': 0,
      }),
      'counted meals without a percentage': withDay(
        0,
        _day('2026-12-16', percent: null),
      ),
      'invalid date': withDay(0, {..._day('2026-12-16'), 'date': '2026-02-30'}),
      'missing flag': withDay(0, {..._day('2026-12-16')}..remove('has_plan')),
      'not an object': {
        ..._report(valid),
        'days': ['2026-12-16', valid[1], valid[2]],
      },
    };
    for (final MapEntry(key: name, value: json) in broken.entries) {
      expect(() => _parse(json), throwsFormatException, reason: name);
    }
  });

  test("Given the adherence summary, when it asks for a range, then it requests the last seven Nepal days, today included", () {
    // 10:00 in Nepal on Dec 18.
    expect(mealAdherenceRange(DateTime.parse('2026-12-18T04:15:00Z')), (
      from: '2026-12-12',
      to: '2026-12-18',
    ));
    // 00:05 in Nepal on Dec 18 is still Dec 17 in UTC.
    expect(mealAdherenceRange(DateTime.parse('2026-12-17T18:20:00Z')), (
      from: '2026-12-12',
      to: '2026-12-18',
    ));
    // 23:55 in Nepal on Dec 17.
    expect(mealAdherenceRange(DateTime.parse('2026-12-17T18:10:00Z')), (
      from: '2026-12-11',
      to: '2026-12-17',
    ));
    // Across a month and a year.
    expect(mealAdherenceRange(DateTime.parse('2027-01-02T06:00:00Z')), (
      from: '2026-12-27',
      to: '2027-01-02',
    ));
    expect(mealAdherenceDates('2026-12-30', '2027-01-01'), [
      '2026-12-30',
      '2026-12-31',
      '2027-01-01',
    ]);
    expect(isMealAdherenceDate('2026-02-29'), isFalse);
    expect(isMealAdherenceDate('2028-02-29'), isTrue);
  });
}
