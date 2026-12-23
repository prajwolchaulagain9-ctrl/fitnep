import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("Given a UTC instant, when it is converted, then Nepal wall-clock fields are returned", () {
    final nepal = nepalWallClock(DateTime.utc(2027, 1, 5, 4, 45));

    expect(nepal, DateTime.utc(2027, 1, 5, 10, 30));
  });

  test("Given Nepal wall-clock fields, when they are converted, then the correct UTC instant is returned", () {
    final utc = nepalWallClockToUtc(DateTime(2027, 1, 5, 10, 30));

    expect(utc, DateTime.utc(2027, 1, 5, 4, 45));
    expect(utc.isUtc, isTrue);
  });

  test("Given the Nepal midnight date boundary, when time is converted in both directions, then the boundary is handled", () {
    // 2027-01-01 00:15 in Nepal is still 2026-12-31 in UTC.
    final utc = nepalWallClockToUtc(DateTime(2027, 1, 1, 0, 15));
    expect(utc, DateTime.utc(2026, 12, 31, 18, 30));

    final nepal = nepalWallClock(utc);
    expect(nepal.year, 2027);
    expect(nepal.month, 1);
    expect(nepal.day, 1);
    expect(nepal.hour, 0);
    expect(nepal.minute, 15);
    expect(isSameNepalDay(utc, DateTime.utc(2026, 12, 31, 23, 59)), isTrue);
  });

  test("Given an instant, when it round-trips through Nepal wall-clock fields, then the instant is preserved", () {
    final instant = DateTime.utc(2027, 6, 30, 20, 5);
    final roundTrip = nepalWallClockToUtc(nepalWallClock(instant));

    expect(roundTrip, instant);
  });
}
