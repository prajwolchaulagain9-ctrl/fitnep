import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

/// The client's current package as a toned pill.
class PackageChip extends StatelessWidget {
  final String packageName;
  final bool large;

  const PackageChip({super.key, required this.packageName, this.large = false});

  @override
  Widget build(BuildContext context) => StatusChip(
    label: packageName,
    tone: FitTone.info,
    icon: large ? Icons.inventory_2_outlined : null,
  );
}
