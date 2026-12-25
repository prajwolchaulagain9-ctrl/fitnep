import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/authorization/account.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../model/staff/admin_attendance.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../repo/staff/admin_attendance_repository.dart';
import '../../../viewmodel/staff/admin_attendance_controller.dart';
import '../../../viewmodel/staff/admin_shift_controller.dart';
import '../../../viewmodel/staff/team_schedule_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../widgets/admin_reason_fields.dart';
import '../widgets/nepal_date_time_field.dart';
import '../widgets/staff_member_field.dart';

/// What the form added, and the date to show next.
typedef ExceptionChange = ({String message, DateTime date});

/// Approves beforehand that someone works without a scheduled shift. The server
/// checks the time and its answer is shown.
class AttendanceExceptionFormPage extends ConsumerStatefulWidget {
  const AttendanceExceptionFormPage({super.key});

  static const staffKey = Key('exception_form_staff');
  static const startKey = Key('exception_form_start');
  static const endKey = Key('exception_form_end');
  static const saveKey = Key('exception_form_save');

  @override
  ConsumerState<AttendanceExceptionFormPage> createState() =>
      _AttendanceExceptionFormPageState();
}

class _AttendanceExceptionFormPageState
    extends ConsumerState<AttendanceExceptionFormPage> {
  final _form = GlobalKey<FormState>();
  final _staffReason = TextEditingController();
  final _internalNote = TextEditingController();
  late final DateTime _today = nepalDate(ref.read(teamScheduleClockProvider)());

  String? _staffId;

  /// Both in Nepal.
  DateTime? _start;
  DateTime? _end;

  // One ID for each different exception, so trying again after an unclear
  // answer never adds the same one twice.
  ExceptionDraft? _sentDraft;
  String _requestId = '';
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _staffReason.dispose();
    _internalNote.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final draft = (
      staffId: _staffId!,
      startsAt: nepalWallClockToUtc(_start!),
      endsAt: nepalWallClockToUtc(_end!),
      staffReason: _staffReason.text.trim(),
      internalNote: writtenText(_internalNote),
    );
    if (draft != _sentDraft) {
      _sentDraft = draft;
      _requestId = newPackageRequestId();
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(adminAttendanceRepositoryProvider)
          .createException(draft, requestId: _requestId);
      if (!mounted) return;
      Navigator.of(context).pop<ExceptionChange>((
        message: 'Exception added for ${saved.staffName}.',
        date: saved.date,
      ));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = attendanceChangeError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = ref.watch(activeShiftStaffProvider);
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: FitAppBar.form(
          title: 'Add exception',
          onClose: _saving ? null : () => Navigator.of(context).pop(),
        ),
        body: staff.when(
          loading: () => const FitLoadingState(label: 'Loading staff'),
          error: (error, _) => FitErrorState(
            title: 'Could not load staff',
            message: friendlyErrorMessage(error, action: 'load the staff'),
            onRetry: () => ref.invalidate(activeShiftStaffProvider),
          ),
          data: (staff) => staff.isEmpty
              ? const FitEmptyState(
                  icon: Icons.badge_outlined,
                  title: 'No active staff',
                  message:
                      'Create or reactivate a staff account before adding an '
                      'exception.',
                )
              : _fields(staff),
        ),
      ),
    );
  }

  Widget _fields(List<FitNepAccount> staff) {
    void change(VoidCallback set) => setState(() {
      set();
      _error = null;
    });
    // The server allows a start within 31 days.
    final last = _today.add(const Duration(days: 32));
    return Form(
      key: _form,
      child: FitPageScroll(
        children: [
          const FitNotice(
            message:
                'An exception lets one person check in once for work without '
                'a scheduled shift. It never gives access to client records.',
          ),
          const SizedBox(height: AppSpacing.lg),
          StaffMemberField(
            key: AttendanceExceptionFormPage.staffKey,
            staff: staff,
            selected: _staffId,
            onChanged: _saving ? null : (id) => change(() => _staffId = id),
          ),
          const SizedBox(height: AppSpacing.lg),
          NepalDateTimeField(
            key: AttendanceExceptionFormPage.startKey,
            label: 'Start',
            firstDate: _today,
            lastDate: last,
            enabled: !_saving,
            onChanged: (start) => change(() => _start = start),
          ),
          const SizedBox(height: AppSpacing.lg),
          NepalDateTimeField(
            key: AttendanceExceptionFormPage.endKey,
            label: 'End',
            firstDate: _today,
            lastDate: last,
            suggestedDate: _start,
            suggestedTime: const TimeOfDay(hour: 17, minute: 0),
            enabled: !_saving,
            onChanged: (end) => change(() => _end = end),
          ),
          const SizedBox(height: AppSpacing.lg),
          AdminReasonFields(
            staffReason: _staffReason,
            internalNote: _internalNote,
            enabled: !_saving,
          ),
          const SizedBox(height: AppSpacing.section),
          if (_error case final error?) ...[
            FitErrorText(error),
            const SizedBox(height: AppSpacing.md),
          ],
          FilledButton(
            key: AttendanceExceptionFormPage.saveKey,
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Add exception'),
          ),
        ],
      ),
    );
  }
}
