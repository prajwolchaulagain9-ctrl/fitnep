import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/staff/staff_attendance.dart';
import '../../../viewmodel/staff/own_attendance_controller.dart';
import '../../../viewmodel/staff/team_schedule_controller.dart';

/// Builds with the signed-in person's attendance around today and keeps it
/// current: it is read again when the user returns to the app, and once at the
/// moment something changes by itself (check-in opens, a new day starts).
class OwnAttendanceBuilder extends ConsumerStatefulWidget {
  const OwnAttendanceBuilder({required this.builder, super.key});

  final Widget Function(
    BuildContext context,
    AsyncValue<AttendancePeriod> attendance,
    OwnAttendanceController controller,
  )
  builder;

  @override
  ConsumerState<OwnAttendanceBuilder> createState() =>
      _OwnAttendanceBuilderState();
}

class _OwnAttendanceBuilderState extends ConsumerState<OwnAttendanceBuilder>
    with AutomaticKeepAliveClientMixin {
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  AttendancePeriod? _timed;
  bool _isFirstBuild = true;

  /// Scrolling it off the screen must not drop the answer or a running save.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _readAgain);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _readAgain() {
    if (!mounted) return;
    final range = currentAttendanceRangeOf(ref);
    unawaited(ref.read(ownAttendanceProvider(range).notifier).refresh());
    setState(() {}); // A new day reads another range.
  }

  /// Waits by the server's clock, so a wrong phone clock does not matter.
  void _waitForChange(AttendancePeriod? period) {
    if (identical(period, _timed)) return;
    _timed = period;
    _timer?.cancel();
    if (period == null) return;
    _timer = Timer(
      period.nextChange.difference(period.now) + const Duration(seconds: 1),
      _readAgain,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    ref.watch(teamScheduleClockProvider);
    final provider = ownAttendanceProvider(currentAttendanceRangeOf(ref));
    final attendance = ref.watch(provider);
    if (_isFirstBuild) {
      _isFirstBuild = false;
      // Home and Shifts share one answer while the user moves between them, so
      // a page that finds one already loaded reads it again.
      if (!attendance.isLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _readAgain());
      }
    }
    _waitForChange(attendance.value);
    return widget.builder(context, attendance, ref.read(provider.notifier));
  }
}
