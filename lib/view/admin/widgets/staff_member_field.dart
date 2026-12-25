import 'package:flutter/material.dart';

import '../../../model/authorization/account.dart';

/// Chooses one active staff member in a form.
class StaffMemberField extends StatelessWidget {
  const StaffMemberField({
    required this.staff,
    required this.selected,
    required this.onChanged,
    super.key,
  });

  final List<FitNepAccount> staff;
  final String? selected;

  /// Null while the form is being saved.
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final names = [for (final account in staff) account.fullName];
    return DropdownButtonFormField<String>(
      initialValue: staff.any((account) => account.id == selected)
          ? selected
          : null,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Staff member'),
      items: [
        for (final account in staff)
          DropdownMenuItem(
            value: account.id,
            child: Text(
              // Two people can share a name.
              names.where((name) => name == account.fullName).length > 1
                  ? '${account.fullName} (${account.email})'
                  : account.fullName,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      validator: (id) => id == null ? 'Choose a staff member.' : null,
      onChanged: onChanged,
    );
  }
}
