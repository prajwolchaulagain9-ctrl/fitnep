import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// The icon of a package, chosen from the first word of its name.
class PackageTierIcon extends StatelessWidget {
  const PackageTierIcon({
    required this.packageName,
    this.active = true,
    super.key,
  });

  final String packageName;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tier = packageName.trim().toLowerCase().split(RegExp(r'\s+')).first;
    return IconBadge(
      icon: switch (tier) {
        'basic' || 'one' => Icons.spa_outlined,
        'standard' || '3' => Icons.insights_rounded,
        'premium' || '6' => Icons.diamond_outlined,
        'elite' || 'transformation' => Icons.emoji_events_outlined,
        _ => Icons.inventory_2_outlined,
      },
      tone: active ? FitTone.brand : FitTone.neutral,
    );
  }
}
