import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/account.dart';
import '../../../model/staff/admin_staff_shift.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../repo/packages/package_repository.dart'
    show newPackageRequestId;
import '../../../repo/shared/friendly_error.dart';
import '../../../repo/staff/admin_shift_repository.dart';
import '../../../viewmodel/staff/admin_shift_controller.dart';
import '../../../viewmodel/staff/team_schedule_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../staff/widgets/team_schedule_day.dart';
import '../widgets/staff_member_field.dart';

/// What the form changed, and the day to show next.
typedef ShiftChange = ({String message, FitTone tone, DateTime day});

/// Adds a shift, or edits one that has not started: a staff member, a date
/// and one of the three official shifts. Only what every shift needs is
/// checked here; the server checks the schedule and its answer is shown.
class StaffShiftFormPage extends ConsumerStatefulWidget {
  const StaffShiftFormPage({required this.day, this.shift, super.key});

  /// The shift to edit; null adds one.
  final AdminStaffShift? shift;

  /// The day shown in the schedule, suggested for a new shift.
  final DateTime day;

  static const staffKey = Key('shift_form_staff');
  static const dateKey = Key('shift_form_date');
  static const saveKey = Key('shift_form_save');
  static const confirmSecondShiftKey = Key('shift_form_confirm_second_shift');
  static Key typeKey(StaffShiftType? type) =>
      ValueKey('shift_form_type_${type?.name}');

  @override
  ConsumerState<StaffShiftFormPage> createState() => _StaffShiftFormPageState();
}

class _StaffShiftFormPageState extends ConsumerState<StaffShiftFormPage> {
  final _form = GlobalKey<FormState>();
  final _dateText = TextEditingController();

  /// Last night's shift still runs until the morning, so a replacement can be
  /// added for yesterday too.
  late final DateTime _firstDate = nepalDate(
    ref.read(teamScheduleClockProvider)(),
  ).subtract(const Duration(days: 1));

  late String? _staffId = widget.shift?.staffId;
  late StaffShiftType? _type = widget.shift?.type;
  late DateTime _date;

  // One ID for each different new shift, so trying again after an unclear
  // answer never adds the same shift twice.
  ShiftDraft? _sentDraft;
  String _requestId = '';
  bool _saving = false;
  bool _typeMissing = false;
  String? _error;

  bool get _editing => widget.shift != null;

  @override
  void initState() {
    super.initState();
    final day = widget.shift?.date ?? widget.day;
    // A past day in the schedule suggests today.
    _setDate(
      day.isBefore(_firstDate) ? _firstDate.add(const Duration(days: 1)) : day,
    );
  }

  @override
  void dispose() {
    _dateText.dispose();
    super.dispose();
  }

  void _setDate(DateTime date) {
    _date = date;
    _dateText.text = DateFormat.yMMMMEEEEd().format(date);
  }

  Future<void> _pickDate() async {
    final last = _firstDate.add(const Duration(days: 366));
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: _firstDate,
      lastDate: _date.isAfter(last) ? _date : last,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _setDate(DateTime.utc(picked.year, picked.month, picked.day));
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final valid = _form.currentState!.validate();
    setState(() => _typeMissing = _type == null);
    if (!valid || _type == null) return;
    final draft = (staffId: _staffId!, date: _date, type: _type!);
    final shift = widget.shift;
    if (shift != null &&
        draft == (staffId: shift.staffId, date: shift.date, type: shift.type)) {
      Navigator.of(context).pop();
      return;
    }
    if (draft != _sentDraft) {
      _sentDraft = draft;
      _requestId = newPackageRequestId();
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repository = ref.read(adminShiftRepositoryProvider);
    var confirmed = false;
    try {
      AdminStaffShift? saved;
      while (saved == null) {
        try {
          saved = shift == null
              ? await repository.create(
                  draft,
                  requestId: _requestId,
                  confirmSecondShift: confirmed,
                )
              : await repository.update(
                  shift,
                  draft,
                  confirmSecondShift: confirmed,
                );
        } catch (error) {
          // The server asks once; the admin's answer is sent with the same
          // request ID, so the shift is still saved at most once.
          if (confirmed || !needsSecondShiftConfirmation(error) || !mounted) {
            rethrow;
          }
          confirmed = await confirmAction(
            context,
            title: 'Add a second shift?',
            message: shiftChangeError(error),
            confirmLabel: 'Confirm second shift',
            confirmKey: StaffShiftFormPage.confirmSecondShiftKey,
          );
          if (!confirmed) {
            if (mounted) setState(() => _saving = false);
            return;
          }
          if (!mounted) return;
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop<ShiftChange>((
        message: shift == null
            ? 'Shift added for ${saved.staffName}.'
            : 'Shift changed for ${saved.staffName}.',
        tone: FitTone.success,
        day: saved.date,
      ));
    } catch (error) {
      if (!mounted) return;
      final message = shiftChangeError(error);
      if (shift != null && isOutdatedShift(error)) {
        Navigator.of(context).pop<ShiftChange>((
          message: message,
          tone: FitTone.danger,
          day: shift.date,
        ));
        return;
      }
      setState(() {
        _saving = false;
        _error = message;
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
          title: _editing ? 'Edit shift' : 'Add shift',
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
                      'Create or reactivate a staff account before adding a '
                      'shift.',
                )
              : _fields(context, staff),
        ),
      ),
    );
  }

  Widget _fields(BuildContext context, List<FitNepAccount> staff) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final official = _type?.officialTimes(_date);
    final assigneeLeft =
        _editing &&
        !staff.any((account) => account.id == widget.shift!.staffId);
    return Form(
      key: _form,
      child: FitPageScroll(
        children: [
          if (assigneeLeft) ...[
            FitNotice(
              tone: FitTone.warning,
              message:
                  '${widget.shift!.staffName} no longer has an active staff '
                  'account. Choose someone else.',
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
          StaffMemberField(
            key: StaffShiftFormPage.staffKey,
            staff: staff,
            selected: _staffId,
            onChanged: _saving
                ? null
                : (id) => setState(() {
                    _staffId = id;
                    _error = null;
                  }),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextFormField(
            key: StaffShiftFormPage.dateKey,
            controller: _dateText,
            readOnly: true,
            minLines: 1,
            maxLines: 3, // Large text wraps instead of being cut off.
            enabled: !_saving,
            onTap: _pickDate,
            decoration: const InputDecoration(
              labelText: 'Start date',
              helperText: 'The date in Nepal on which the shift starts',
              helperMaxLines: 2,
              suffixIcon: Icon(Icons.calendar_today_outlined),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Text('Shift', style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          FitChoiceChips<StaffShiftType?>(
            label: 'Shift',
            options: StaffShiftType.values,
            selected: _type,
            labelOf: (type) => type!.label,
            keyOf: StaffShiftFormPage.typeKey,
            onSelected: _saving
                ? null
                : (type) => setState(() {
                    _type = type;
                    _typeMissing = false;
                    _error = null;
                  }),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (_typeMissing)
            const FitErrorText('Choose the morning, evening or night shift.')
          else
            Text(
              official == null
                  ? 'Choose a shift to see its times.'
                  : '${shiftHours(official.start, official.end)} (Nepal time)',
              style: muted,
            ),
          const SizedBox(height: AppSpacing.section),
          if (_error case final error?) ...[
            FitErrorText(error),
            const SizedBox(height: AppSpacing.md),
          ],
          FilledButton(
            key: StaffShiftFormPage.saveKey,
            onPressed: _saving ? null : _save,
            child: Text(
              _saving
                  ? 'Saving…'
                  : _editing
                  ? 'Save changes'
                  : 'Add shift',
            ),
          ),
        ],
      ),
    );
  }
}
