import 'package:flutter/material.dart';

import '../../../model/admin/client_entity.dart';
import '../../../widgets/ui/fitnep_ui.dart';

/// A client's account status as a toned pill (Active or Inactive).
class StatusBadge extends StatelessWidget {
  final ClientStatus status;
  final bool large;

  const StatusBadge({super.key, required this.status, this.large = false});

  @override
  Widget build(BuildContext context) {
    final isActive = status == ClientStatus.active;
    return StatusChip(
      label: isActive ? 'Active' : 'Inactive',
      tone: isActive ? FitTone.success : FitTone.danger,
      icon: large
          ? (isActive ? Icons.check_circle_outline : Icons.block_outlined)
          : null,
    );
  }
}
