import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../model/staff/admin_attendance.dart';
import '../../../model/staff/staff_attendance.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/staff/admin_attendance_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../../shared/person_header.dart';
import '../../shared/status_badges.dart';
import '../../staff/widgets/attendance_entry.dart';
import '../widgets/admin_reason_fields.dart';
import '../widgets/attendance_period.dart';
import 'attendance_forms.dart';

/// One attendance record for admins: times, decisions with both texts and the
/// admin's name, and every change made to it.
class AttendanceDetailsPage extends ConsumerStatefulWidget {
  const AttendanceDetailsPage({required this.attendanceId, super.key});

  final String attendanceId;

  static const resolveKey = Key('attendance_resolve');
  static const approveKey = Key('attendance_extra_approve');
  static const rejectKey = Key('attendance_extra_reject');
  static Key historyKey(int revision) =>
      ValueKey('attendance_history_$revision');

  @override
  ConsumerState<AttendanceDetailsPage> createState() =>
      _AttendanceDetailsPageState();
}

class _AttendanceDetailsPageState extends ConsumerState<AttendanceDetailsPage> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  AttendanceRecordController get _controller =>
      ref.read(attendanceRecordProvider(widget.attendanceId).notifier);

  Future<void> _refresh() async {
    final error = await _controller.refresh();
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showMessage(
      friendlyErrorMessage(error, action: 'refresh this attendance'),
      tone: FitTone.danger,
    );
  }

  Future<void> _open(Widget form) async {
    final change = await Navigator.of(context).push<AttendanceChange>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => form),
    );
    if (change == null || !mounted) return;
    ScaffoldMessenger.of(context)
        .showMessage(change.message, tone: change.tone);
  }

  @override
  Widget build(BuildContext context) {
    final record = ref.watch(attendanceRecordProvider(widget.attendanceId));
    return Scaffold(
      appBar: const FitAppBar(title: 'Attendance details'),
      body: FitPageList(
        onRefresh: _refresh,
        children: record.when(
          loading: () => const [
            FitLoadingState(label: 'Loading this attendance'),
          ],
          error: (error, _) => [
            if (error is AuthorizationRequestFailure && error.statusCode == 403)
              const FitErrorState.noAccess()
            else
              FitErrorState(
                title: 'Could not load this attendance',
                message: friendlyErrorMessage(
                  error,
                  action: 'load this attendance',
                ),
                onRetry: _controller.retry,
              ),
          ],
          data: _content,
        ),
      ),
    );
  }

  List<Widget> _content(AttendanceRecordHistory data) {
    final entry = data.entry;
    final attendance = data.attendance;
    final record = attendance.record;
    final resolution = attendance.resolution;
    final isMissing = record.state == AttendanceState.missingCheckout;
    const gap = SizedBox(height: AppSpacing.section);
    return [
      PersonHeader(
        name: entry.staffName,
        chips: [
          if (!entry.staffActive)
            StatusChip(
              label: 'Inactive account',
              tone: accountStatusTone(active: false),
            ),
        ],
        note:
            '${entry.item.title}, '
            '${attendancePeriod(record.date, record.startsAt, record.endsAt)}, '
            'Nepal time',
      ),
      const SizedBox(height: AppSpacing.md),
      AttendanceChips(state: record.state, attendance: record),
      gap,
      FitSection(
        title: 'Times',
        children: [
          AttendanceFigures(
            record,
            leftEarlySeconds: attendance.leftEarlySeconds,
          ),
        ],
      ),
      if (attendance.exceptionId case final id?) ...[
        gap,
        _ExceptionSection(id: id, record: record),
      ],
      if (attendance.canResolve || resolution != null) ...[
        gap,
        FitSection(
          title: isMissing
              ? 'Missing checkout'
              : 'Checkout settled by an admin',
          children: [
            if (isMissing)
              const FitNotice(
                tone: FitTone.warning,
                message:
                    'Self check-out has closed. Enter the finish time once you '
                    'have verified it, or close it without one.',
              ),
            if (record.state == AttendanceState.finishUnverified)
              const FitNotice(
                message:
                    'The finish time could not be verified, so no hours are '
                    'recorded.',
              ),
            if (resolution != null) _DecisionRows(resolution),
            if (attendance.canResolve) ...[
              const SizedBox(height: AppSpacing.md),
              isMissing
                  ? FilledButton(
                      key: AttendanceDetailsPage.resolveKey,
                      onPressed: () => _open(ResolveCheckoutPage(entry: entry)),
                      child: const Text('Settle checkout'),
                    )
                  : OutlinedButton(
                      key: AttendanceDetailsPage.resolveKey,
                      onPressed: () => _open(ResolveCheckoutPage(entry: entry)),
                      child: const Text('Correct finish time'),
                    ),
            ],
          ],
        ),
      ],
      if (record.extraStatus != ExtraHoursStatus.none) ...[
        gap,
        FitSection(
          title: 'Extra time',
          children: [
            FitDetailRow(
              label: record.extraStatus.label,
              value: formatSeconds(record.extraSeconds ?? 0),
              icon: Icons.timer_outlined,
            ),
            if (attendance.extraDecision case final decision?)
              _DecisionRows(decision),
            if (attendance.canDecideExtraHours) ...[
              const SizedBox(height: AppSpacing.md),
              FitButtonRow(
                children: [
                  OutlinedButton(
                    key: AttendanceDetailsPage.rejectKey,
                    onPressed: () => _open(
                      ExtraTimeDecisionPage(entry: entry, approve: false),
                    ),
                    child: const Text('Reject'),
                  ),
                  FilledButton(
                    key: AttendanceDetailsPage.approveKey,
                    onPressed: () => _open(
                      ExtraTimeDecisionPage(entry: entry, approve: true),
                    ),
                    child: const Text('Approve'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ],
      gap,
      const SectionHeader(
        title: 'History',
        subtitle: 'Every change, newest first. Only admins can see this.',
      ),
      const SizedBox(height: AppSpacing.md),
      if (!data.isHistoryCurrent) ...[
        const FitNotice(
          tone: FitTone.warning,
          message:
              'The latest change is saved, but its history could not be '
              'loaded. Pull down to try again.',
        ),
        const SizedBox(height: AppSpacing.md),
      ],
      for (final change in data.history.reversed) ...[
        _HistoryCard(change: change, date: record.date),
        const SizedBox(height: AppSpacing.md),
      ],
    ];
  }
}

String _moment(DateTime at) => formatDateTime(nepalWallClock(at));

class _DecisionRows extends StatelessWidget {
  const _DecisionRows(this.decision);

  final AdminDecision decision;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FitDetailRow(
        label: 'Decided by',
        value: decision.byName ?? unknownAdmin,
        icon: Icons.person_outline_rounded,
      ),
      FitDetailRow(
        label: 'Decided on',
        value: _moment(decision.at),
        icon: Icons.event_outlined,
      ),
      AdminReasonRows(decision.reasons),
    ],
  );
}

/// Why this work without a shift was approved. The record does not hold it, so
/// it is read from the exceptions of that date.
class _ExceptionSection extends ConsumerWidget {
  const _ExceptionSection({required this.id, required this.record});

  final String id;
  final StaffAttendance record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = attendanceExceptionsProvider((
      from: record.date,
      to: record.date,
    ));
    return FitSection(
      title: 'Approved exception',
      children: [
        ref
            .watch(provider)
            .when(
              loading: () => const Center(child: FitSpinner()),
              error: (error, _) => FitInlineError(
                message: friendlyErrorMessage(
                  error,
                  action: 'load the exception',
                ),
                onRetry: ref.read(provider.notifier).retry,
              ),
              data: (exceptions) {
                final exception = exceptions
                    .where((exception) => exception.id == id)
                    .firstOrNull;
                return exception == null
                    ? const Text('The exception could not be found.')
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FitDetailRow(
                            label: 'Approved by',
                            value: exception.createdByName ?? unknownAdmin,
                            icon: Icons.person_outline_rounded,
                          ),
                          AdminReasonRows(exception.reasons),
                        ],
                      );
              },
            ),
      ],
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.change, required this.date});

  final AttendanceHistoryEntry change;

  /// The day of the shift.
  final DateTime date;

  static const _titles = {
    'checked_in': 'Checked in',
    'checked_out': 'Checked out',
    'checkout_resolved': 'Missing checkout settled',
    'checkout_corrected': 'Finish time corrected',
    'extra_hours_approved': 'Extra time approved',
    'extra_hours_rejected': 'Extra time rejected',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      key: AttendanceDetailsPage.historyKey(change.revision),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _titles[change.action] ?? 'Changed',
            style: theme.textTheme.titleMedium,
          ),
          Text(
            '${_moment(change.at)} · '
            '${change.actorName ?? unknownAdmin} '
            '(${change.actorIsAdmin ? 'admin' : 'staff'})',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          for (final (label, before, after) in _changes())
            FitDetailRow(label: label, value: '$before → $after'),
          if (!change.reasons.isEmpty) AdminReasonRows(change.reasons),
        ],
      ),
    );
  }

  /// What the change replaced, for every value that is now different.
  Iterable<(String, String, String)> _changes() sync* {
    final (before, after) = (change.before, change.after);
    if (before == null || after == null) return;
    String seconds(AttendanceValues values, String key) =>
        switch (values.seconds(key)) {
          final seconds? => formatSeconds(seconds),
          null => 'None',
        };
    for (final (key, label, text)
        in <(String, String, String Function(AttendanceValues))>[
          (
            'check_out_at',
            'Check-out',
            (values) => switch (values.checkOutAt) {
              final at? => attendanceTime(at, date),
              null when values.finishUnverified => 'Could not be verified',
              null => 'None',
            },
          ),
          for (final (key, label) in const [
            ('early_seconds', 'Before the start'),
            ('within_shift_seconds', 'Within the scheduled time'),
            ('left_early_seconds', 'Left early by'),
            ('extra_seconds', 'Extra time after the end'),
            ('actual_seconds', 'Total time recorded'),
          ])
            (key, label, (values) => seconds(values, key)),
          (
            'extra_hours',
            'Extra time decision',
            (values) => values.extraStatus?.label ?? 'None',
          ),
        ]) {
      if (!after.has(key)) continue;
      final (old, now) = (text(before), text(after));
      if (old != now) yield (label, old, now);
    }
  }
}
