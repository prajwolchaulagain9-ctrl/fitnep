import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Nepal Standard Time is UTC+05:45 and has no daylight-saving changes, so the
/// app can show FitNEP appointments in Nepal time regardless of device zone.
const nepalTimeOffset = Duration(hours: 5, minutes: 45);

tz.Location? _nepalLocationCache;

bool _nepalTimeInitialized = false;

tz.Location get _nepalLocation {
  if (_nepalLocationCache case final location?) return location;
  if (!_nepalTimeInitialized) {
    tzdata.initializeTimeZones();
    _nepalTimeInitialized = true;
  }
  return _nepalLocationCache = tz.getLocation('Asia/Kathmandu');
}

/// The Nepal wall-clock fields for an instant. The result is flagged UTC so it
/// is never shifted again, but its fields read as Nepal Standard Time.
DateTime nepalWallClock(DateTime instant) {
  final nepal = tz.TZDateTime.from(instant.toUtc(), _nepalLocation);
  return DateTime.utc(
    nepal.year,
    nepal.month,
    nepal.day,
    nepal.hour,
    nepal.minute,
    nepal.second,
    nepal.millisecond,
    nepal.microsecond,
  );
}

/// Converts Nepal wall-clock fields (for example from a date/time picker) into
/// the real UTC instant that is sent to the API.
DateTime nepalWallClockToUtc(DateTime wallClock) {
  final nepal = tz.TZDateTime(
    _nepalLocation,
    wallClock.year,
    wallClock.month,
    wallClock.day,
    wallClock.hour,
    wallClock.minute,
    wallClock.second,
    wallClock.millisecond,
    wallClock.microsecond,
  );
  return nepal.toUtc();
}

/// True when two instants fall on the same Nepal calendar date.
bool isSameNepalDay(DateTime left, DateTime right) {
  final l = nepalWallClock(left);
  final r = nepalWallClock(right);
  return l.year == r.year && l.month == r.month && l.day == r.day;
}
