import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../model/authorization/account.dart';
import '../../../model/authorization/role_permissions.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/person_header.dart';
import '../../shared/status_badges.dart';

/// The top of the account hub: initials, name, sign-in email, role and the
/// month the account was created.
class AccountHeader extends StatelessWidget {
  const AccountHeader({required this.account, super.key});

  final FitNepAccount account;

  @override
  Widget build(BuildContext context) {
    final name = account.fullName.trim();
    final since = DateFormat.yMMMM().format(account.createdAt.toLocal());
    return PersonHeader(
      key: const Key('account_header'),
      name: name.isEmpty ? 'Your account' : name,
      nameKey: const Key('account_header_name'),
      email: account.email,
      chips: [
        StatusChip(
          key: const Key('account_role_chip'),
          label: account.role.label,
          tone: roleTone,
          icon: _roleIcon(account.role),
        ),
        if (!account.isActive) const AccountStatusChip(active: false),
      ],
      note: 'Member since $since',
      noteKey: const Key('account_member_since'),
    );
  }

  static IconData _roleIcon(FitNepRole role) => switch (role) {
    FitNepRole.client => Icons.person_rounded,
    FitNepRole.dietitian => Icons.restaurant_menu_rounded,
    FitNepRole.staff => Icons.badge_rounded,
    FitNepRole.admin => Icons.admin_panel_settings_rounded,
  };
}
