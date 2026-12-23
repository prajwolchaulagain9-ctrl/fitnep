import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/staff/admin_attendance.dart';
import '../../../model/staff/staff_attendance.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../repo/staff/admin_attendance_repository.dart';
import '../../../viewmodel/staff/admin_attendance_controller.dart';
import '../../../viewmodel/staff/own_attendance_controller.dart';
import '../../../viewmodel/staff/team_schedule_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/day_stepper.dart';
import '../../shared/formats.dart';
import '../../shared/status_badges.dart';
import '../../staff/widgets/attendance_entry.dart';
import '../widgets/admin_reason_fields.dart';
import '../widgets/attendance_period.dart';
import 'attendance_details_page.dart';
import 'attendance_exception_form_page.dart';
import 'attendance_forms.dart';

enum AttendanceView {
  review('Needs review'),
  all('All attendance'),
  exceptions('Exceptions');

  const AttendanceView(this.label);

  final String label;
}

/// Staff attendance for admins: what needs a decision, every shift by week, and
/// the exceptions approved beforehand. The server decides every rule.
class AdminAttendancePage extends ConsumerStatefulWidget {
  const AdminAttendancePage({super.key});

  static const addExceptionKey = Key('attendance_exception_add');
  static const staffFilterKey = Key('attendance_filter_staff');
  static const stateFilterKey = Key('attendance_filter_state');
  static Key viewKey(AttendanceView view) =>
      ValueKey('attendance_view_${view.name}');
  static Key entryKey(String attendanceId) =>
      ValueKey('admin_attendance_$attendanceId');
  static Key revokeKey(String exceptionId) =>
      ValueKey('attendance_exception_revoke_$exceptionId');

  @override
  ConsumerState<AdminAttendancePage> createState() =>
      _AdminAttendancePageState();
}

class _AdminAttendancePageState extends ConsumerState<AdminAttendancePage> {
  late final AppLifecycleListener _lifecycle;
  AttendanceView _view = AttendanceView.review;
  late DateTime _week = _thisWeek;

  /// Kept with the name, so the choice still shows in a week without them.
  ({String id, String name})? _staff;
  AttendanceState? _state;
  bool _revoking = false;

  DateTime get _thisWeek =>
      weekStartOf(nepalDate(ref.read(teamScheduleClockProvider)()));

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

  Future<Object?> _read() {
    final range = attendanceWeek(_week);
    return switch (_view) {
      AttendanceView.review =>
        ref.read(attendanceReviewProvider.notifier).refresh(),
      AttendanceView.all =>
        ref.read(attendanceOverviewProvider(range).notifier).refresh(),
      AttendanceView.exceptions =>
        ref.read(attendanceExceptionsProvider(range).notifier).refresh(),
    };
  }

  Future<void> _refresh() async {
    final error = await _read();
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showMessage(
      friendlyErrorMessage(error, action: 'refresh the attendance'),
      tone: FitTone.danger,
    );
  }

  Future<void> _openRecord(String attendanceId) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AttendanceDetailsPage(attendanceId: attendanceId),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _addException() async {
    final change = await Navigator.of(context).push<ExceptionChange>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const AttendanceExceptionFormPage(),
      ),
    );
    if (change == null || !mounted) return;
    setState(() => _week = weekStartOf(change.date));
    await _showChange((message: change.message, tone: FitTone.success));
  }

  Future<void> _revoke(AttendanceException exception) async {
    if (_revoking) return;
    final confirmed = await confirmAction(
      context,
      title: 'Revoke this exception?',
      message:
          '${exception.staffName}, '
          '${attendancePeriod(exception.date, exception.startsAt, exception.endsAt)}. '
          'They can no longer check in for this time. A record of it is kept.',
      cancelLabel: 'Keep exception',
      confirmLabel: 'Revoke',
      confirmKey: const Key('attendance_exception_revoke_confirm'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _revoking = true);
    AttendanceChange change;
    try {
      await ref
          .read(adminAttendanceRepositoryProvider)
          .revokeException(exception);
      change = (message: 'Exception revoked.', tone: FitTone.success);
    } catch (error) {
      change = (message: attendanceChangeError(error), tone: FitTone.danger);
    }
    if (!mounted) return;
    setState(() => _revoking = false);
    await _showChange(change);
  }

  /// Says what happened, then reads the list again: it shows only what the
  /// server has, also after a change that could not be confirmed.
  Future<void> _showChange(AttendanceChange change) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showMessage(change.message, tone: change.tone);
    final error = await _read();
    if (error == null || !mounted) return;
    messenger.showMessage(
      '${change.message} The list could not be refreshed. Pull down to try '
      'again.',
      tone: FitTone.warning,
    );
  }

  @override
  Widget build(BuildContext context) {
    final range = attendanceWeek(_week);
    final exceptions = _view == AttendanceView.exceptions
        ? ref.watch(attendanceExceptionsProvider(range))
        : null;
    final canAdd = exceptions?.hasValue ?? false;
    return Scaffold(
      appBar: const FitAppBar(title: 'Staff attendance'),
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(
              key: AdminAttendancePage.addExceptionKey,
              onPressed: _revoking ? null : _addException,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add exception'),
            )
          : null,
      body: Column(
        children: [
          if (_revoking) const LinearProgressIndicator(),
          Expanded(
            child: FitPageList(
              onRefresh: _refresh,
              hasFab: canAdd,
              children: [
                FitChoiceChips<AttendanceView>(
                  label: 'View',
                  options: AttendanceView.values,
                  selected: _view,
                  labelOf: (view) => view.label,
                  keyOf: AdminAttendancePage.viewKey,
                  onSelected: _revoking
                      ? null
                      : (view) => setState(() => _view = view),
                ),
                const SizedBox(height: AppSpacing.lg),
                if (_view != AttendanceView.review) ..._weekControls(range),
                ...switch (_view) {
                  AttendanceView.review => _states(
                    ref.watch(attendanceReviewProvider),
                    ref.read(attendanceReviewProvider.notifier).retry,
                    _review,
                  ),
                  AttendanceView.all => _states(
                    ref.watch(attendanceOverviewProvider(range)),
                    ref.read(attendanceOverviewProvider(range).notifier).retry,
                    _overview,
                  ),
                  AttendanceView.exceptions => _states(
                    exceptions!,
                    ref
                        .read(attendanceExceptionsProvider(range).notifier)
                        .retry,
                    _exceptions,
                  ),
                },
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _states<T>(
    AsyncValue<T> value,
    VoidCallback retry,
    List<Widget> Function(T data) data,
  ) => value.when(
    loading: () => const [FitLoadingState(label: 'Loading attendance')],
    error: (error, _) => [
      if (error is AuthorizationRequestFailure && error.statusCode == 403)
        const FitErrorState.noAccess()
      else
        FitErrorState(
          title: 'Could not load the attendance',
          message: friendlyErrorMessage(error, action: 'load the attendance'),
          onRetry: retry,
        ),
    ],
    data: data,
  );

  List<Widget> _weekControls(AttendanceRange range) {
    final isThisWeek = _week == _thisWeek;
    void move(int weeks) =>
        setState(() => _week = _week.add(Duration(days: 7 * weeks)));
    return [
      DayStepper(
        label: formatDateRange(range.from, range.to),
        caption: isThisWeek ? 'This week' : null,
        previousTooltip: 'Previous week',
        nextTooltip: 'Next week',
        onPrevious: _revoking ? null : () => move(-1),
        onNext: _revoking ? null : () => move(1),
      ),
      if (!isThisWeek)
        Center(
          child: TextButton.icon(
            key: const Key('admin_attendance_this_week'),
            onPressed: _revoking
                ? null
                : () => setState(() => _week = _thisWeek),
            icon: const Icon(Icons.today_rounded),
            label: const Text('Go to this week'),
          ),
        ),
      const SizedBox(height: AppSpacing.md),
    ];
  }

  List<Widget> _review(AttendanceReview review) => review.isEmpty
      ? const [
          FitEmptyState(
            key: Key('attendance_review_empty'),
            icon: Icons.task_alt_rounded,
            title: 'Nothing to review',
            message:
                'Missing checkouts and extra time that needs a decision appear '
                'here.',
          ),
        ]
      : [
          for (final (title, subtitle, entries) in [
            (
              'Missing checkouts',
              'Settle each one with a verified finish time, or without one.',
              review.missingCheckouts,
            ),
            (
              'Extra time to decide',
              'Time worked after the scheduled end.',
              review.extraHours,
            ),
          ])
            if (entries.isNotEmpty) ...[
              SectionHeader(
                title: '$title (${entries.length})',
                subtitle: subtitle,
              ),
              const SizedBox(height: AppSpacing.md),
              ..._cards(entries),
              const SizedBox(height: AppSpacing.md),
            ],
        ];

  List<Widget> _overview(List<AdminAttendanceEntry> entries) {
    if (entries.isEmpty) {
      return const [
        FitEmptyState(
          key: Key('attendance_all_empty'),
          icon: Icons.event_busy_outlined,
          title: 'Nothing this week',
          message: 'No shifts or approved exceptions start in this week.',
        ),
      ];
    }
    final names = {
      for (final entry in entries) entry.staffId: entry.staffName,
      if (_staff case final staff?) staff.id: staff.name,
    };
    final staff = names.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final shown = [
      for (final entry in entries)
        if ((_staff == null || entry.staffId == _staff!.id) &&
            (_state == null || entry.item.state == _state))
          entry,
    ];
    return [
      DropdownButtonFormField<String?>(
        // Built again when the filters are cleared.
        key: AdminAttendancePage.staffFilterKey,
        initialValue: _staff?.id,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Staff member'),
        items: [
          const DropdownMenuItem(child: Text('All staff')),
          for (final MapEntry(key: id, value: name) in staff)
            DropdownMenuItem(
              value: id,
              child: Text(name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (id) => setState(
          () => _staff = id == null ? null : (id: id, name: names[id]!),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      DropdownButtonFormField<AttendanceState?>(
        key: AdminAttendancePage.stateFilterKey,
        initialValue: _state,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Status'),
        items: [
          const DropdownMenuItem(child: Text('All statuses')),
          for (final state in AttendanceState.values)
            DropdownMenuItem(
              value: state,
              child: Text(state.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (state) => setState(() => _state = state),
      ),
      const SizedBox(height: AppSpacing.md),
      Text(
        '${shown.length} of ${entries.length} shown. Times are Nepal time.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: AppSpacing.md),
      if (shown.isEmpty)
        const FitEmptyState(
          key: Key('attendance_filter_empty'),
          icon: Icons.filter_alt_off_outlined,
          title: 'No matches',
          message: 'Nothing in this week matches these filters.',
        ),
      ..._cards(shown),
    ];
  }

  List<Widget> _cards(List<AdminAttendanceEntry> entries) => [
    for (final entry in entries) ...[
      _EntryCard(
        key: AdminAttendancePage.entryKey(entry.item.attendanceId),
        entry: entry,
        onOpen: entry.attendance == null
            ? null
            : () => _openRecord(entry.item.attendanceId),
      ),
      const SizedBox(height: AppSpacing.md),
    ],
  ];

  List<Widget> _exceptions(List<AttendanceException> exceptions) =>
      exceptions.isEmpty
      ? const [
          FitEmptyState(
            key: Key('attendance_exceptions_empty'),
            icon: Icons.event_available_outlined,
            title: 'No exceptions this week',
            message:
                'An exception lets someone check in for work without a '
                'scheduled shift.',
          ),
        ]
      : [
          for (final exception in exceptions) ...[
            _ExceptionCard(
              exception: exception,
              onOpen: exception.attendanceId == null
                  ? null
                  : () => _openRecord(exception.attendanceId!),
              onRevoke: _revoking ? null : () => _revoke(exception),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
        ];
}

/// The person and the time of a shift or exception, at the top of a card.
class _PersonRow extends StatelessWidget {
  const _PersonRow({
    required this.name,
    required this.active,
    required this.lines,
    this.trailing,
  });

  final String name;
  final bool active;
  final List<String> lines;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.md,
      children: [
        FitAvatar(name: name),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.hairline,
            children: [
              Text(name, style: theme.textTheme.titleMedium),
              for (final line in lines)
                Text(
                  line,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (!active)
                StatusChip(
                  label: 'Inactive account',
                  tone: accountStatusTone(active: false),
                ),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry, required this.onOpen, super.key});

  final AdminAttendanceEntry entry;

  /// Null when nobody checked in, so there is no record to open.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final item = entry.item;
    return FitCard(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.sm,
        children: [
          _PersonRow(
            name: entry.staffName,
            active: entry.staffActive,
            lines: [
              item.title,
              attendancePeriod(item.date, item.startsAt, item.endsAt),
            ],
            trailing: onOpen == null
                ? null
                : const Icon(Icons.chevron_right_rounded),
          ),
          AttendanceChips(state: item.state, attendance: item.attendance),
          if (item.exceptionReason != null || entry.internalNote != null)
            AdminReasonRows(
              AdminReasons(
                staffReason: item.exceptionReason,
                internalNote: entry.internalNote,
              ),
            ),
          if (entry.attendance case final attendance?)
            AttendanceFigures(
              attendance.record,
              leftEarlySeconds: attendance.leftEarlySeconds,
            ),
        ],
      ),
    );
  }
}

class _ExceptionCard extends StatelessWidget {
  const _ExceptionCard({
    required this.exception,
    required this.onOpen,
    required this.onRevoke,
  });

  final AttendanceException exception;
  final VoidCallback? onOpen;

  /// Null while a change is being saved.
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) => FitCard(
    key: ValueKey('attendance_exception_${exception.id}'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        _PersonRow(
          name: exception.staffName,
          active: exception.staffActive,
          lines: [
            attendancePeriod(
              exception.date,
              exception.startsAt,
              exception.endsAt,
            ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: StatusChip(
            label: exception.status.label,
            tone: attendanceExceptionTone(exception.status),
          ),
        ),
        AdminReasonRows(exception.reasons),
        FitDetailRow(
          label: 'Approved by',
          value: exception.createdByName ?? unknownAdmin,
          icon: Icons.person_outline_rounded,
        ),
        if (exception.status == AttendanceExceptionStatus.revoked)
          FitDetailRow(
            label: 'Revoked by',
            value: exception.revokedByName ?? unknownAdmin,
            icon: Icons.person_outline_rounded,
          ),
        if (onOpen != null)
          OutlinedButton(
            onPressed: onOpen,
            child: const Text('View attendance'),
          ),
        if (exception.canRevoke)
          OutlinedButton(
            key: AdminAttendancePage.revokeKey(exception.id),
            onPressed: onRevoke,
            child: const Text('Revoke exception'),
          ),
      ],
    ),
  );
}
