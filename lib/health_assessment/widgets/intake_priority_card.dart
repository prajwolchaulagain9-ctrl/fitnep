import 'package:flutter/material.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';

/// Highlights safety-relevant intake answers (allergies, conditions).
class IntakePriorityCard extends StatelessWidget {
  const IntakePriorityCard({
    super.key,
    required this.title,
    required this.values,
    required this.icon,
    required this.tone,
  });

  final String title;
  final List<String> values;
  final IconData icon;
  final FitTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = fitToneColors(context, tone);
    return FitNotice(
      tone: tone,
      icon: icon,
      title: title,
      message: values.isEmpty ? 'None reported' : null,
      child: values.isEmpty
          ? null
          : Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final value in values)
                  Chip(
                    label: Text(value),
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    side: BorderSide(
                      color: colors.foreground.withValues(alpha: 0.4),
                    ),
                  ),
              ],
            ),
    );
  }
}
