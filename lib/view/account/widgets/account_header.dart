import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/account.dart';
import '../../../model/authorization/role_permissions.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/status_badges.dart';

/// The top of the account hub: initials, name, sign-in email, role and the
/// month the account was created. FitNEP stores no profile photos, so the
/// avatar always shows initials.
class AccountHeader extends StatelessWidget {
  const AccountHeader({required this.account, super.key});

  final FitNepAccount account;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = account.fullName.trim();
    return GradientHeader(
      key: const Key('account_header'),
      borderRadius: BorderRadius.circular(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: CircleAvatar(
              radius: 30,
              backgroundColor: colors.primaryContainer,
              child: Text(
                accountInitials(name),
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colors.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(
                  name.isEmpty ? 'Your account' : name,
                  key: const Key('account_header_name'),
                  style: theme.textTheme.titleLarge,
                ),
                Text(
                  account.email,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    StatusChip(
                      key: const Key('account_role_chip'),
                      label: account.role.label,
                      tone: roleTone,
                      icon: _roleIcon(account.role),
                    ),
                    if (!account.isActive)
                      const StatusChip(label: 'Inactive', tone: FitTone.danger),
                  ],
                ),
                Text(
                  'Member since ${DateFormat.yMMMM().format(account.createdAt.toLocal())}',
                  key: const Key('account_member_since'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static IconData _roleIcon(FitNepRole role) => switch (role) {
    FitNepRole.client => Icons.person_rounded,
    FitNepRole.dietitian => Icons.restaurant_menu_rounded,
    FitNepRole.staff => Icons.badge_rounded,
    FitNepRole.admin => Icons.admin_panel_settings_rounded,
  };
}

/// Up to two initials from a name, or "?" when there is no name.
String accountInitials(String name) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final letters = words.take(2).map((word) => word[0].toUpperCase()).join();
  return letters.isEmpty ? '?' : letters;
}
