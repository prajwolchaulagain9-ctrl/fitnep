import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/shared/nepal_time.dart';
import '../../../model/staff/admin_attendance.dart';
import '../../../model/staff/staff_attendance.dart';
import '../../../model/staff/staff_shift.dart';
import '../../../viewmodel/staff/admin_attendance_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../../staff/widgets/attendance_entry.dart';
import '../widgets/admin_reason_fields.dart';
import '../widgets/attendance_period.dart';
import '../widgets/nepal_date_time_field.dart';

/// What a form changed, or why it could not.
typedef AttendanceChange = ({String message, FitTone tone});

/// Shown when the server no longer knows an admin's name.
const unknownAdmin = 'Name not available';

/// The shared part of both decision forms: it sends once, keeps what was
/// written after an error, and closes when the record is out of date.
mixin _DecisionForm<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  final form = GlobalKey<FormState>();
  final staffReason = TextEditingController();
  final internalNote = TextEditingController();
  bool saving = false;
  String? error;

  @override
  void dispose() {
    staffReason.dispose();
    internalNote.dispose();
    super.dispose();
  }

  Future<void> save({
    required Future<bool> Function() confirm,
    required Future<bool> Function() send,
    required String done,
  }) async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    if (!await confirm()) {
      if (mounted) setState(() => saving = false);
      return;
    }
    if (!mounted) return;
    try {
      final saved = await send();
      if (!mounted) return;
      if (saved) {
        Navigator.of(context)
            .pop<AttendanceChange>((message: done, tone: FitTone.success));
      } else {
        Navigator.of(context).pop();
      }
    } catch (failure) {
      if (!mounted) return;
      final message = attendanceChangeError(failure);
      if (isOutdatedAttendance(failure)) {
        Navigator.of(context)
            .pop<AttendanceChange>((message: message, tone: FitTone.danger));
        return;
      }
      setState(() {
        saving = false;
        error = message;
      });
    }
  }

  /// The page around the fields, with the error and the save button.
  Widget page({
    required String title,
    required Key saveKey,
    required String saveLabel,
    required VoidCallback onSave,
    required List<Widget> children,
  }) => PopScope(
    canPop: !saving,
    child: Scaffold(
      appBar: FitAppBar.form(
        title: title,
        onClose: saving ? null : () => Navigator.of(context).pop(),
      ),
      body: Form(
        key: form,
        child: FitPageScroll(
          children: [
            ...children,
            const SizedBox(height: AppSpacing.section),
            if (error case final error?) ...[
              FitErrorText(error),
              const SizedBox(height: AppSpacing.md),
            ],
            FilledButton(
              key: saveKey,
              onPressed: saving ? null : onSave,
              child: Text(saving ? 'Saving…' : saveLabel),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Whose attendance a form is about, and when.
class _About extends StatelessWidget {
  const _About(this.entry);

  final AdminAttendanceEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final record = entry.attendance!.record;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(entry.staffName, style: theme.textTheme.titleLarge),
        Text(
          '${entry.item.title}, '
          '${attendancePeriod(record.date, record.startsAt, record.endsAt)}',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          'Checked in at ${attendanceTime(record.checkInAt, record.date)}',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Settles a missing checkout, or corrects a finish time an admin entered: a
/// verified finish time, or none at all when it cannot be verified.
class ResolveCheckoutPage extends ConsumerStatefulWidget {
  const ResolveCheckoutPage({required this.entry, super.key});

  final AdminAttendanceEntry entry;

  static const saveKey = Key('resolve_checkout_save');
  static const confirmKey = Key('resolve_checkout_confirm');
  static const finishKey = Key('resolve_checkout_finish');
  static Key choiceKey({required bool? verified}) =>
      ValueKey('resolve_checkout_verified_$verified');

  @override
  ConsumerState<ResolveCheckoutPage> createState() =>
      _ResolveCheckoutPageState();
}

class _ResolveCheckoutPageState extends ConsumerState<ResolveCheckoutPage>
    with _DecisionForm {
  /// Null until the admin has chosen.
  bool? _verified;
  bool _choiceMissing = false;

  /// In Nepal.
  DateTime? _finish;

  AdminAttendance get _attendance => widget.entry.attendance!;
  bool get _isCorrection =>
      _attendance.record.state != AttendanceState.missingCheckout;

  Future<void> _save() async {
    if (_verified == null) {
      form.currentState!.validate();
      setState(() => _choiceMissing = true);
      return;
    }
    final verified = _verified!;
    await save(
      confirm: () => confirmAction(
        context,
        title: verified
            ? 'Save this finish time?'
            : 'Close without a finish time?',
        message: [
          if (verified)
            '${formatDateTime(_finish!)}, Nepal time.'
          else
            'No hours are recorded for this shift.',
          if (_attendance.extraDecision != null)
            'An earlier decision about extra time no longer counts.',
          '${widget.entry.staffName} will see this and your reason.',
        ].join(' '),
        confirmLabel: verified ? 'Save finish time' : 'Close it',
        confirmKey: ResolveCheckoutPage.confirmKey,
      ),
      send: () => ref
          .read(attendanceRecordProvider(_attendance.record.id).notifier)
          .resolveCheckout(
            _attendance,
            finishTime: verified ? nepalWallClockToUtc(_finish!) : null,
            staffReason: staffReason.text.trim(),
            internalNote: writtenText(internalNote),
          ),
      done: verified ? 'Finish time saved.' : 'Closed without a finish time.',
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keeps the record while this form is open.
    ref.watch(attendanceRecordProvider(_attendance.record.id));
    final record = _attendance.record;
    final end = nepalWallClock(record.endsAt);
    return page(
      title: _isCorrection ? 'Correct finish time' : 'Settle checkout',
      saveKey: ResolveCheckoutPage.saveKey,
      saveLabel: 'Continue',
      onSave: _save,
      children: [
        _About(widget.entry),
        const SizedBox(height: AppSpacing.section),
        Text(
          'Can the finish time be verified?',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: AppSpacing.sm),
        FitChoiceChips<bool?>(
          label: 'Can the finish time be verified?',
          options: const [true, false],
          selected: _verified,
          labelOf: (verified) =>
              verified! ? 'Yes, enter it' : 'No, it can’t be verified',
          keyOf: (verified) =>
              ResolveCheckoutPage.choiceKey(verified: verified),
          onSelected: saving
              ? null
              : (verified) => setState(() {
                  _verified = verified;
                  _finish = null;
                  _choiceMissing = false;
                  error = null;
                }),
        ),
        if (_choiceMissing) ...[
          const SizedBox(height: AppSpacing.sm),
          const FitErrorText('Choose whether the finish time can be verified.'),
        ],
        const SizedBox(height: AppSpacing.lg),
        if (_verified ?? false) ...[
          NepalDateTimeField(
            key: ResolveCheckoutPage.finishKey,
            label: 'Finish',
            firstDate: nepalDate(record.checkInAt),
            lastDate: nepalDate(record.selfCheckOutUntil),
            suggestedDate: nepalDate(record.endsAt),
            suggestedTime: TimeOfDay(hour: end.hour, minute: end.minute),
            enabled: !saving,
            onChanged: (finish) => setState(() {
              _finish = finish;
              error = null;
            }),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        AdminReasonFields(
          staffReason: staffReason,
          internalNote: internalNote,
          enabled: !saving,
        ),
      ],
    );
  }
}

/// Approves or rejects the whole extra time of one attendance.
class ExtraTimeDecisionPage extends ConsumerStatefulWidget {
  const ExtraTimeDecisionPage({
    required this.entry,
    required this.approve,
    super.key,
  });

  final AdminAttendanceEntry entry;
  final bool approve;

  static const saveKey = Key('extra_time_save');
  static const confirmKey = Key('extra_time_confirm');

  @override
  ConsumerState<ExtraTimeDecisionPage> createState() =>
      _ExtraTimeDecisionPageState();
}

class _ExtraTimeDecisionPageState extends ConsumerState<ExtraTimeDecisionPage>
    with _DecisionForm {
  AdminAttendance get _attendance => widget.entry.attendance!;

  Future<void> _save() {
    final amount = formatSeconds(_attendance.record.extraSeconds ?? 0);
    final approve = widget.approve;
    return save(
      confirm: () => confirmAction(
        context,
        title: approve ? 'Approve $amount?' : 'Reject $amount?',
        message: [
          'This decides about the whole extra time.',
          _attendance.canResolve
              ? 'Only a corrected finish time opens it again.'
              : 'It can’t be changed afterwards.',
          if (writtenText(staffReason) == null)
            '${widget.entry.staffName} will see the decision.'
          else
            '${widget.entry.staffName} will see the decision and your reason.',
        ].join(' '),
        confirmLabel: approve ? 'Approve' : 'Reject',
        confirmKey: ExtraTimeDecisionPage.confirmKey,
        destructive: !approve,
      ),
      send: () => ref
          .read(attendanceRecordProvider(_attendance.record.id).notifier)
          .decideExtraHours(
            _attendance,
            approve: approve,
            staffReason: writtenText(staffReason),
            internalNote: writtenText(internalNote),
          ),
      done: approve ? 'Extra time approved.' : 'Extra time rejected.',
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(attendanceRecordProvider(_attendance.record.id));
    return page(
      title: widget.approve ? 'Approve extra time' : 'Reject extra time',
      saveKey: ExtraTimeDecisionPage.saveKey,
      saveLabel: 'Continue',
      onSave: _save,
      children: [
        _About(widget.entry),
        const SizedBox(height: AppSpacing.md),
        FitDetailRow(
          label: 'Extra time after the end',
          value: formatSeconds(_attendance.record.extraSeconds ?? 0),
          icon: Icons.timer_outlined,
        ),
        const SizedBox(height: AppSpacing.lg),
        AdminReasonFields(
          staffReason: staffReason,
          internalNote: internalNote,
          enabled: !saving,
          isReasonRequired: !widget.approve,
        ),
      ],
    );
  }
}
