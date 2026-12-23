import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../model/staff/staff_attendance.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/staff/own_attendance_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import 'attendance_entry.dart';
import 'own_attendance_builder.dart';

/// Today's own attendance on the Shifts tab, with Check in and Check out.
///
/// The server decides what is possible, and a check-in is shown only once the
/// server has confirmed it.
class MyAttendanceCard extends StatelessWidget {
  const MyAttendanceCard({super.key});

  static const cardKey = Key('my_attendance');
  static const historyKey = Key('my_attendance_history');
  static const retryKey = Key('my_attendance_retry');
  static Key checkInKey(String attendanceId) =>
      ValueKey('attendance_check_in_$attendanceId');
  static Key checkOutKey(String attendanceId) =>
      ValueKey('attendance_check_out_$attendanceId');

  @override
  Widget build(BuildContext context) {
    return FitCard(
      key: cardKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          const SectionHeader(
            title: 'My attendance',
            subtitle: 'Today, in Nepal time',
          ),
          OwnAttendanceBuilder(
            builder: (context, attendance, controller) => attendance.when(
              skipLoadingOnReload: true,
              loading: () => const Center(
                child: Padding(
                  padding: EdgeInsets.all(AppSpacing.lg),
                  child: FitSpinner(
                    size: AppSizes.icon,
                    semanticsLabel: 'Loading your attendance',
                  ),
                ),
              ),
              error: (error, _) =>
                  error is AuthorizationRequestFailure &&
                      error.statusCode == 403
                  ? const FitInlineError(
                      title: 'Attendance not available',
                      message:
                          'You do not have permission to access this feature.',
                    )
                  : FitInlineError(
                      title: 'Could not load your attendance',
                      message: friendlyErrorMessage(
                        error,
                        action: 'load your attendance',
                      ),
                      onRetry: controller.retry,
                      retryKey: retryKey,
                    ),
              data: (period) => _Today(period: period, controller: controller),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: historyKey,
              onPressed: () => context.push(AppRoutes.staffAttendance),
              icon: const Icon(Icons.history_rounded),
              label: const Text('View my attendance'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Today extends StatefulWidget {
  const _Today({required this.period, required this.controller});

  final AttendancePeriod period;
  final OwnAttendanceController controller;

  @override
  State<_Today> createState() => _TodayState();
}

class _TodayState extends State<_Today> {
  /// The entry whose check-in or check-out is being saved.
  String? _saving;

  Future<void> _checkIn(AttendanceItem item) => _save(
    item.attendanceId,
    'check-in',
    () => widget.controller.checkIn(item),
    (saved) =>
        'Checked in at ${formatTime(nepalWallClock(saved.checkInAt))}, '
        'Nepal time.',
  );

  Future<void> _checkOut(AttendanceItem item) async {
    final confirmed = await confirmAction(
      context,
      title: 'Check out now?',
      message:
          'Your check-out time is recorded now and cannot be changed. You '
          'cannot check in to this shift again.',
      confirmLabel: 'Check out',
      dialogKey: const Key('check_out_dialog'),
      confirmKey: const Key('check_out_confirm'),
      cancelKey: const Key('check_out_cancel'),
    );
    if (!confirmed || !mounted) return;
    await _save(
      item.attendanceId,
      'check-out',
      () => widget.controller.checkOut(item.attendance!),
      (saved) => switch (saved.checkOutAt) {
        final at? =>
          'Checked out at ${formatTime(nepalWallClock(at))}, Nepal time.',
        null => 'This attendance is closed.',
      },
    );
  }

  Future<void> _save(
    String attendanceId,
    String action,
    Future<StaffAttendance?> Function() send,
    String Function(StaffAttendance saved) done,
  ) async {
    if (_saving != null) return;
    setState(() => _saving = attendanceId);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final saved = await send();
      if (mounted && saved != null) {
        messenger.showMessage(done(saved), tone: FitTone.success);
      }
    } catch (error) {
      if (mounted) {
        messenger.showMessage(
          attendanceError(error, action),
          tone: FitTone.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final period = widget.period;
    final today = period.today;
    final muted = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    // One main button; another shift that is also open gets a quieter one.
    final main = today
        .where((item) => item.canCheckOut || item.canCheckIn)
        .fold<AttendanceItem?>(
          null,
          (first, item) => first == null || item.canCheckOut ? item : first,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        for (final (index, item) in today.indexed) ...[
          if (index > 0) const Divider(),
          AttendanceEntry(
            key: ValueKey('my_attendance_${item.attendanceId}'),
            item: item,
            showDate: item.date != nepalDate(period.now),
            action: _button(item, isMain: identical(item, main)),
          ),
        ],
        if (today.isEmpty) ...[
          Text('You have no shift today.', style: muted),
          if (period.next case final next?) ...[
            const Divider(),
            Text('Next', style: Theme.of(context).textTheme.labelLarge),
            AttendanceEntry(item: next, showDate: true),
          ] else
            Text('Nothing is scheduled for the next 7 days.', style: muted),
        ],
      ],
    );
  }

  Widget? _button(AttendanceItem item, {required bool isMain}) {
    final checkOut = item.canCheckOut;
    if (!checkOut && !item.canCheckIn) return null;
    final saving = _saving == item.attendanceId;
    final onPressed = _saving != null
        ? null
        : () => checkOut ? _checkOut(item) : _checkIn(item);
    final key = checkOut
        ? MyAttendanceCard.checkOutKey(item.attendanceId)
        : MyAttendanceCard.checkInKey(item.attendanceId);
    final icon = saving
        ? const FitSpinner()
        : Icon(checkOut ? Icons.logout_rounded : Icons.login_rounded);
    final label = Text(
      saving
          ? 'Saving…'
          : checkOut
          ? 'Check out'
          : 'Check in',
    );
    return isMain
        ? FilledButton.icon(
            key: key,
            onPressed: onPressed,
            icon: icon,
            label: label,
          )
        : OutlinedButton.icon(
            key: key,
            onPressed: onPressed,
            icon: icon,
            label: label,
          );
  }
}
