/// Nepal Standard Time is UTC+05:45 and has no daylight-saving changes, so the
/// app can show FitNEP appointments in Nepal time regardless of device zone.
const nepalTimeOffset = Duration(hours: 5, minutes: 45);

/// The Nepal wall-clock fields for an instant. The result is flagged UTC so it
/// is never shifted again, but its fields read as Nepal Standard Time.
DateTime nepalWallClock(DateTime instant) =>
    instant.toUtc().add(nepalTimeOffset);

/// Converts Nepal wall-clock fields (for example from a date/time picker) into
/// the real UTC instant that is sent to the API.
DateTime nepalWallClockToUtc(DateTime wallClock) => DateTime.utc(
  wallClock.year,
  wallClock.month,
  wallClock.day,
  wallClock.hour,
  wallClock.minute,
).subtract(nepalTimeOffset);

/// True when two instants fall on the same Nepal calendar date.
bool isSameNepalDay(DateTime left, DateTime right) =>
    nepalWallClock(left).year == nepalWallClock(right).year &&
    nepalWallClock(left).month == nepalWallClock(right).month &&
    nepalWallClock(left).day == nepalWallClock(right).day;
