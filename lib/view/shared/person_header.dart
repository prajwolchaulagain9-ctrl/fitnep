import 'package:flutter/material.dart';

import '../../widgets/ui/fitnep_ui.dart';

/// The top of a page about one person: initials, name, email, status chips
/// and an optional note. The account hub and the client pages of dietitians
/// and admins all start with it.
class PersonHeader extends StatelessWidget {
  const PersonHeader({
    required this.name,
    this.email,
    this.chips = const [],
    this.note,
    this.nameKey,
    this.noteKey,
    super.key,
  });

  final String name;
  final String? email;

  /// `StatusChip`s for the role or the account status.
  final List<Widget> chips;

  /// One short line, such as "Member since March 2025".
  final String? note;
  final Key? nameKey;
  final Key? noteKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return GradientHeader(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.lg,
        children: [
          FitAvatar(name: name, size: AppSizes.badgeLarge),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xs,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    name,
                    key: nameKey,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (email case final email?)
                  Text(
                    email,
                    style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  ),
                if (chips.isNotEmpty)
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: chips,
                  ),
                if (note case final note?)
                  Text(
                    note,
                    key: noteKey,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
