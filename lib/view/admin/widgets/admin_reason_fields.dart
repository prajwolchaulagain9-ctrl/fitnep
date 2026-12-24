import 'package:flutter/material.dart';

import '../../../model/staff/admin_attendance.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// The two texts of an attendance decision, kept apart: a reason the staff
/// member reads, and a note only admins may see.
class AdminReasonFields extends StatelessWidget {
  const AdminReasonFields({
    required this.staffReason,
    required this.internalNote,
    required this.enabled,
    this.isReasonRequired = true,
    super.key,
  });

  static const reasonKey = Key('admin_reason_staff');
  static const noteKey = Key('admin_reason_note');

  /// The server's limit.
  static const _maxLength = 500;

  final TextEditingController staffReason;
  final TextEditingController internalNote;
  final bool enabled;
  final bool isReasonRequired;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.sm,
    children: [
      // Above the fields, not as helper text, which an error would replace.
      const _Audience(
        'The staff member will see this',
        Icons.visibility_outlined,
      ),
      TextFormField(
        key: reasonKey,
        controller: staffReason,
        enabled: enabled,
        minLines: 2,
        maxLines: 6,
        maxLength: _maxLength,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: isReasonRequired ? 'Reason' : 'Reason (optional)',
          errorMaxLines: 3,
        ),
        validator: (text) => isReasonRequired && (text ?? '').trim().isEmpty
            ? 'Enter a reason for the staff member.'
            : null,
      ),
      const _Audience('Only admins can see this', Icons.lock_outline_rounded),
      TextFormField(
        key: noteKey,
        controller: internalNote,
        enabled: enabled,
        minLines: 2,
        maxLines: 6,
        maxLength: _maxLength,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Internal note (optional)',
        ),
      ),
    ],
  );
}

class _Audience extends StatelessWidget {
  const _Audience(this.text, this.icon);

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Row(
    spacing: AppSpacing.sm,
    children: [
      Icon(icon, size: AppSizes.iconSmall),
      Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
    ],
  );
}

/// The written text, or null when there is none.
String? writtenText(TextEditingController controller) {
  final text = controller.text.trim();
  return text.isEmpty ? null : text;
}

/// Shows the two texts under labels that say who can read them.
class AdminReasonRows extends StatelessWidget {
  const AdminReasonRows(this.reasons, {super.key});

  final AdminReasons reasons;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (reasons.staffReason case final reason?)
        FitDetailRow(
          label: 'Reason, shown to the staff member',
          value: reason,
          icon: Icons.visibility_outlined,
        ),
      if (reasons.internalNote case final note?)
        FitDetailRow(
          label: 'Internal note, admins only',
          value: note,
          icon: Icons.lock_outline_rounded,
        ),
    ],
  );
}
