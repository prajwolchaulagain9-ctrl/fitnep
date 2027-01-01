import 'package:flutter/material.dart';

import '../models/client_entity.dart';
import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../shared/widgets/status_badges.dart';

/// One client in the admin client list: initials, name, status, package and
/// assigned dietitian. Chips wrap at narrow widths and large text.
class ClientCard extends StatelessWidget {
  final ClientEntity client;
  final VoidCallback onTap;

  const ClientCard({super.key, required this.client, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return FitCard(
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.md,
        children: [
          FitAvatar(name: client.name),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.sm,
              children: [
                Text(
                  client.name,
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    AccountStatusChip(active: client.isActive),
                    StatusChip(label: client.packageName, tone: FitTone.info),
                  ],
                ),
                Row(
                  spacing: AppSpacing.xs,
                  children: [
                    Icon(
                      Icons.person_outline_rounded,
                      size: AppSizes.iconSmall,
                      color: colors.onSurfaceVariant,
                    ),
                    Expanded(
                      child: Text(
                        client.dietitianLabel,
                        style: theme.textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
        ],
      ),
    );
  }
}
