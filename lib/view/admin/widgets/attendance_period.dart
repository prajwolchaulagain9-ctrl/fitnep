import 'package:intl/intl.dart';

import '../../../model/shared/nepal_time.dart';
import '../../staff/widgets/team_schedule_day.dart';

/// "Mon, Feb 1 · 7:00 AM – 3:00 PM", in Nepal time.
String attendancePeriod(DateTime date, DateTime startsAt, DateTime endsAt) =>
    '${DateFormat.MMMEd().format(date)} · '
    '${shiftHours(nepalWallClock(startsAt), nepalWallClock(endsAt))}';
