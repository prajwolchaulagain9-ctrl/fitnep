import 'package:fitnep/model/client/weight_progress.dart';
import 'package:flutter_test/flutter_test.dart';

/// A weight recorded at a UTC instant. Nepal time is UTC+05:45, so a Nepal
/// day starts at 18:15 UTC on the day before.
WeightEntry _at(String utc, double weightKg) =>
    WeightEntry(weightKg: weightKg, recordedAt: DateTime.parse(utc));

List<double> _weights(WeightTrend trend) => [
  for (final entry in trend.points) entry.weightKg,
];

void main() {
  // 2026-12-18 10:00 in Nepal.
  final now = DateTime.parse('2026-12-18T04:15:00Z');

  group('weightTrend periods', () {
    test("Given the 7-day weight period, when it starts, then it starts at midnight Nepal time six days before today", () {
      // Nepal 2026-12-12 00:00 is 2026-12-11 18:15 UTC.
      final entries = [
        _at('2026-12-11T18:14:59Z', 70), // Nepal 2026-12-11 23:59:59
        _at('2026-12-11T18:15:00Z', 71), // Nepal 2026-12-12 00:00
        _at('2026-12-18T04:00:00Z', 72),
      ];
      final trend = weightTrend(entries, WeightPeriod.week, now: now);
      expect(_weights(trend), [71, 72]);
      expect(trend.hasEnoughForChart, isTrue);
    });

    test("Given the 30-day weight period, when it starts, then it starts 29 days before today", () {
      // Nepal 2026-11-19 00:00 is 2026-11-18 18:15 UTC.
      final entries = [
        _at('2026-11-18T18:14:00Z', 60),
        _at('2026-11-18T18:16:00Z', 61),
        _at('2026-12-01T06:00:00Z', 62),
      ];
      expect(_weights(weightTrend(entries, WeightPeriod.month, now: now)), [
        61,
        62,
      ]);
    });

    test("Given the All time weight period, when it shows days, then it keeps every day, however old", () {
      final entries = [
        _at('2024-02-29T06:00:00Z', 80),
        _at('2026-12-18T04:00:00Z', 75),
      ];
      final trend = weightTrend(entries, WeightPeriod.allTime, now: now);
      expect(_weights(trend), [80, 75]);
      expect(trend.allTimeDays, 2);
    });

    test("Given weight periods, when they cross month and year boundaries, then they still cover the correct days", () {
      // Nepal 2027-01-03 09:00; seven days start on 2026-12-28.
      final newYear = DateTime.parse('2027-01-03T03:15:00Z');
      final entries = [
        _at('2026-12-26T18:14:00Z', 70), // Nepal 2026-12-26
        _at('2026-12-27T18:15:00Z', 71), // Nepal 2026-12-28 00:00
        _at('2027-01-02T10:00:00Z', 72),
      ];
      expect(_weights(weightTrend(entries, WeightPeriod.week, now: newYear)), [
        71,
        72,
      ]);
      // Nepal 2027-03-01 09:00 in a non-leap year: 30 days start on Jan 31.
      final march = DateTime.parse('2027-03-01T03:15:00Z');
      final monthEntries = [
        _at('2027-01-30T06:00:00Z', 70),
        _at('2027-01-31T06:00:00Z', 71),
      ];
      expect(
        _weights(weightTrend(monthEntries, WeightPeriod.month, now: march)),
        [71],
      );
    });

    test("Given a device in any time zone, when today is checked, then today is the Nepal date", () {
      // 2026-12-17 18:30 UTC is already 2026-12-18 00:15 in Nepal.
      final lateUtc = DateTime.parse('2026-12-17T18:30:00Z');
      final entries = [
        _at('2026-12-11T18:15:00Z', 70), // Nepal 2026-12-12, day one
        _at('2026-12-11T18:14:00Z', 69), // Nepal 2026-12-11, outside
      ];
      expect(_weights(weightTrend(entries, WeightPeriod.week, now: lateUtc)), [
        70,
      ]);
      expect(
        _weights(
          weightTrend(entries, WeightPeriod.week, now: lateUtc.toLocal()),
        ),
        [70],
      );
    });
  });

  group('weights dated after today', () {
    // Nepal 2026-12-19 00:00 is 2026-12-18 18:15 UTC.
    final history = [
      _at('2026-10-01T06:00:00Z', 74), // older than 30 days
      _at('2026-12-01T06:00:00Z', 73), // within 30 days
      _at('2026-12-16T06:00:00Z', 72), // within 7 days
      _at('2026-12-18T18:14:59Z', 71), // Nepal 2026-12-18 23:59:59, today
    ];
    final future = [
      _at('2026-12-18T18:15:00Z', 90), // Nepal 2026-12-19 00:00
      _at('2026-12-25T06:00:00Z', 91),
      _at('2027-06-01T06:00:00Z', 92),
    ];

    test("Given future weights mixed with history, when periods are built, then future weights are left out of every period", () {
      // Future entries first, so input order cannot hide the result.
      final entries = [...future, ...history];
      expect(_weights(weightTrend(entries, WeightPeriod.week, now: now)), [
        72,
        71,
      ]);
      expect(_weights(weightTrend(entries, WeightPeriod.month, now: now)), [
        73,
        72,
        71,
      ]);
      final allTime = weightTrend(entries, WeightPeriod.allTime, now: now);
      expect(_weights(allTime), [74, 73, 72, 71]);
      expect(allTime.allTimeDays, 4);
    });

    test("Given a weight from later today, when progress is built, then it still counts", () {
      // 2026-12-18 17:00 UTC is Nepal 22:45, after `now` but still today.
      final entries = [
        _at('2026-12-17T06:00:00Z', 70),
        _at('2026-12-18T17:00:00Z', 71),
      ];
      expect(_weights(weightTrend(entries, WeightPeriod.week, now: now)), [
        70,
        71,
      ]);
    });

    test("Given future weights, when history and trends are built, then they never replace a historical weight or count toward a trend", () {
      final entries = [
        _at('2026-12-17T06:00:00Z', 70),
        _at('2026-12-20T06:00:00Z', 71),
      ];
      for (final period in WeightPeriod.values) {
        final trend = weightTrend(entries, period, now: now);
        expect(_weights(trend), [70], reason: period.label);
        expect(trend.hasEnoughForChart, isFalse, reason: period.label);
        expect(trend.allTimeHasEnough, isFalse, reason: period.label);
        expect(trend.allTimeDays, 1, reason: period.label);
      }
    });

    test("Given only future weights, when the chart is built, then nothing is left to chart", () {
      final trend = weightTrend(future, WeightPeriod.allTime, now: now);
      expect(trend.points, isEmpty);
      expect(trend.allTimeDays, 0);
    });

    test("Given future days only, when All time is checked, then future days do not make All time look sufficient", () {
      final entries = [
        _at('2026-10-01T06:00:00Z', 72), // only historical day outside 7 days
        _at('2026-12-19T06:00:00Z', 70),
      ];
      final week = weightTrend(entries, WeightPeriod.week, now: now);
      expect(week.points, isEmpty);
      expect(week.allTimeHasEnough, isFalse);
    });
  });

  group('weightTrend days and order', () {
    test("Given weights in any input order, when daily weights are built, then the latest weight of each Nepal day is kept", () {
      final entries = [
        _at('2026-12-16T12:00:00Z', 73), // Nepal 2026-12-16 17:45, latest
        _at('2026-12-15T05:00:00Z', 70),
        _at('2026-12-16T02:00:00Z', 72), // Nepal 2026-12-16 07:45
        _at('2026-12-15T18:20:00Z', 71), // Nepal 2026-12-16 00:05
      ];
      final input = List.of(entries);
      final trend = weightTrend(entries, WeightPeriod.week, now: now);
      expect(_weights(trend), [70, 73]);
      expect(entries, input, reason: 'the input is not changed');
    });

    test("Given one UTC date that spans two Nepal days, when weights are grouped, then each Nepal day is kept separate", () {
      final entries = [
        _at('2026-12-15T18:00:00Z', 70), // Nepal 2026-12-15 23:45
        _at('2026-12-15T18:30:00Z', 71), // Nepal 2026-12-16 00:15
      ];
      expect(_weights(weightTrend(entries, WeightPeriod.week, now: now)), [
        70,
        71,
      ]);
    });

    test("Given two weights at the same instant, when they are ordered, then the later one given is kept", () {
      final entries = [
        _at('2026-12-16T06:00:00Z', 70),
        _at('2026-12-16T06:00:00Z', 71),
      ];
      expect(_weights(weightTrend(entries, WeightPeriod.week, now: now)), [71]);
    });

    test("Given weight progress points, when they are read, then they are oldest first and cannot be changed", () {
      final trend = weightTrend(
        [_at('2026-12-17T06:00:00Z', 71), _at('2026-12-10T06:00:00Z', 70)],
        WeightPeriod.month,
        now: now,
      );
      expect(_weights(trend), [70, 71]);
      expect(
        () => trend.points.add(trend.points.first),
        throwsUnsupportedError,
      );
    });

    test("Given weights the server would refuse, when progress is built, then those weights are left out", () {
      final entries = [
        _at('2026-12-10T06:00:00Z', double.nan),
        _at('2026-12-11T06:00:00Z', double.infinity),
        _at('2026-12-12T06:00:00Z', 0.5),
        _at('2026-12-13T06:00:00Z', 500.5),
        _at('2026-12-14T06:00:00Z', 1),
        _at('2026-12-15T06:00:00Z', 500),
      ];
      final trend = weightTrend(entries, WeightPeriod.allTime, now: now);
      expect(_weights(trend), [1, 500]);
      expect(trend.allTimeDays, 2);
    });

    test("Given a valid weight and a refused weight on the same day, when progress is built, then the refused weight never replaces the valid one", () {
      final entries = [
        _at('2026-12-16T02:00:00Z', 70),
        _at('2026-12-16T09:00:00Z', double.nan),
      ];
      expect(_weights(weightTrend(entries, WeightPeriod.week, now: now)), [70]);
    });
  });

  group('fewer than two weights', () {
    test(
      "Given no weights, when progress is built, then no points are shown",
      () {
        final trend = weightTrend(const [], WeightPeriod.allTime, now: now);
        expect(trend.points, isEmpty);
        expect(trend.hasEnoughForChart, isFalse);
        expect(trend.allTimeHasEnough, isFalse);
        expect(trend.allTimeDays, 0);
      },
    );

    test(
      "Given one weight, when progress is built, then one point is shown",
      () {
        final trend = weightTrend(
          [_at('2026-12-17T06:00:00Z', 70)],
          WeightPeriod.week,
          now: now,
        );
        expect(trend.hasEnoughForChart, isFalse);
        expect(trend.allTimeHasEnough, isFalse);
      },
    );

    test("Given two weights on one day, when progress is built, then they become a single point", () {
      final trend = weightTrend(
        [_at('2026-12-17T02:00:00Z', 70), _at('2026-12-17T09:00:00Z', 71)],
        WeightPeriod.allTime,
        now: now,
      );
      expect(_weights(trend), [71]);
      expect(trend.hasEnoughForChart, isFalse);
    });

    test("Given enough weights only on older days, when the period is suggested, then All time is suggested", () {
      final entries = [
        _at('2026-10-01T06:00:00Z', 72),
        _at('2026-12-17T06:00:00Z', 70),
      ];
      final week = weightTrend(entries, WeightPeriod.week, now: now);
      expect(week.hasEnoughForChart, isFalse);
      expect(week.allTimeHasEnough, isTrue);
      final allTime = weightTrend(entries, WeightPeriod.allTime, now: now);
      expect(allTime.hasEnoughForChart, isTrue);
      expect(allTime.allTimeHasEnough, isFalse);
    });
  });

  test("Given weights from different days, when a chart opens, then it uses 7 days, else 30, and stays at 7 without enough", () {
    WeightPeriod opening(List<String> days) => openingWeightPeriod([
      for (final day in days) _at('${day}T06:00:00Z', 70),
    ], now: now);
    // The first of the last seven days is 12 December.
    expect(opening(['2026-12-12', '2026-12-18']), WeightPeriod.week);
    expect(opening(['2026-12-11', '2026-12-18']), WeightPeriod.month);
    // The first of the last thirty days is 19 November.
    expect(opening(['2026-11-19', '2026-12-18']), WeightPeriod.month);
    expect(opening(['2026-11-18', '2026-12-18']), WeightPeriod.week);
    // Two weights on one day are one day, and later days do not count.
    expect(opening(['2026-12-18', '2026-12-18']), WeightPeriod.week);
    expect(opening(['2026-12-18', '2026-12-19']), WeightPeriod.week);
    expect(opening([]), WeightPeriod.week);
  });

  test("Given each weight period, when its label and length are read, then they match the period", () {
    expect(
      [for (final period in WeightPeriod.values) period.label],
      ['7 days', '30 days', 'All time'],
    );
    expect(
      [for (final period in WeightPeriod.values) period.days],
      [7, 30, null],
    );
  });

  test("Given a UTC midnight date, when nepalDate is called, then it returns the Nepal calendar date", () {
    expect(
      nepalDate(DateTime.parse('2026-12-17T18:15:00Z')),
      DateTime.utc(2026, 12, 18),
    );
    expect(
      nepalDate(DateTime.parse('2026-12-17T18:14:59Z')),
      DateTime.utc(2026, 12, 17),
    );
  });
}
