import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('converts a UTC instant into Nepal wall-clock fields', () {
    final nepal = nepalWallClock(DateTime.utc(2027, 1, 5, 4, 45));

    expect(nepal, DateTime.utc(2027, 1, 5, 10, 30));
  });

  test('converts Nepal wall-clock fields back to the correct UTC instant', () {
    final utc = nepalWallClockToUtc(DateTime(2027, 1, 5, 10, 30));

    expect(utc, DateTime.utc(2027, 1, 5, 4, 45));
    expect(utc.isUtc, isTrue);
  });

  test('handles the Nepal midnight date boundary in both directions', () {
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

  test('round-trips an instant through Nepal wall-clock fields', () {
    final instant = DateTime.utc(2027, 6, 30, 20, 5);
    final roundTrip = nepalWallClockToUtc(nepalWallClock(instant));

    expect(roundTrip, instant);
  });
}
