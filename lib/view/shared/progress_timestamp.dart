import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../model/shared/nepal_time.dart';

String formatProgressTimestamp(BuildContext context, DateTime instant) {
  final date = nepalWallClock(instant);
  final locale = Localizations.localeOf(context).toString();
  final time = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(date),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${DateFormat.yMMMd(locale).format(date)} · $time NPT';
}
