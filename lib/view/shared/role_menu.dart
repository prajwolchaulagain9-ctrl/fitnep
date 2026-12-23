import 'package:flutter/material.dart';

import '../../model/authorization/role_permissions.dart';
import '../routes/app_routes.dart';

typedef RoleMenuItem = ({
  String label,
  String permission,
  String path,
  IconData icon,
});

/// Every management page that is not a role's own workspace tab, with the
/// permission its route needs.
const roleMenuItems = <RoleMenuItem>[
  (
    label: 'Staff accounts',
    permission: 'manage_staff_accounts',
    path: AppRoutes.adminStaffAccounts,
    icon: Icons.badge_outlined,
  ),
  (
    label: 'Staff account history',
    permission: 'manage_staff_accounts',
    path: AppRoutes.adminStaffHistory,
    icon: Icons.history_rounded,
  ),
  (
    label: 'Staff shifts',
    permission: 'manage_staff_shifts',
    path: AppRoutes.adminStaffShifts,
    icon: Icons.calendar_month_outlined,
  ),
  (
    label: 'Staff attendance',
    permission: 'review_staff_attendance',
    path: AppRoutes.adminStaffAttendance,
    icon: Icons.how_to_reg_outlined,
  ),
  (
    label: 'My profile',
    permission: 'view_own_profile',
    path: AppRoutes.ownProfile,
    icon: Icons.person_outline_rounded,
  ),
  (
    label: 'Notifications',
    permission: 'view_own_notifications',
    path: AppRoutes.notifications,
    icon: Icons.notifications_none_rounded,
  ),
  (
    label: 'My records and diet plans',
    permission: 'view_client_dashboard',
    path: AppRoutes.clientRecords,
    icon: Icons.restaurant_menu_rounded,
  ),
  (
    label: 'Packages',
    permission: 'manage_own_membership',
    path: AppRoutes.clientPackages,
    icon: Icons.inventory_2_outlined,
  ),
  (
    label: 'Membership',
    permission: 'manage_own_membership',
    path: AppRoutes.clientMembership,
    icon: Icons.card_membership_rounded,
  ),
  (
    label: 'Privacy preferences',
    permission: 'manage_own_privacy',
    path: AppRoutes.clientPrivacyPreferences,
    icon: Icons.privacy_tip_outlined,
  ),
  (
    label: 'Assigned clients',
    permission: 'view_assigned_clients',
    path: AppRoutes.assignedClients,
    icon: Icons.people_outline_rounded,
  ),
  (
    label: 'Plan reviews',
    permission: 'review_plans',
    path: AppRoutes.planReviews,
    icon: Icons.fact_check_outlined,
  ),
  (
    label: 'Consultation agenda',
    permission: 'view_consultation_agenda',
    path: AppRoutes.dietitianConsultations,
    icon: Icons.event_note_outlined,
  ),
  (
    label: 'Users and roles',
    permission: 'manage_user_roles',
    path: AppRoutes.adminUsers,
    icon: Icons.manage_accounts_outlined,
  ),
  (
    label: 'Client accounts',
    permission: 'manage_client_accounts',
    path: AppRoutes.adminClients,
    icon: Icons.people_alt_outlined,
  ),
  (
    label: 'Package management',
    permission: 'manage_business_settings',
    path: AppRoutes.adminPackages,
    icon: Icons.inventory_outlined,
  ),
  (
    label: 'Payment approvals',
    permission: 'verify_payments',
    path: AppRoutes.adminPackageApprovals,
    icon: Icons.payments_outlined,
  ),
  (
    label: 'Package history',
    permission: 'manage_business_settings',
    path: AppRoutes.adminPackageHistory,
    icon: Icons.history_rounded,
  ),
  (
    label: 'Audit logs',
    permission: 'view_audit_logs',
    path: AppRoutes.auditLog,
    icon: Icons.policy_outlined,
  ),
];

/// The pages [role] may open, by the same permission rules as their routes,
/// so a Home never offers a page the user cannot open.
List<RoleMenuItem> menusForRole(
  FitNepRole? role, {
  bool auditRead = false,
  bool paymentsVerify = false,
  bool plansReview = false,
}) {
  final authorization = AuthorizationService(
    role,
    auditRead: auditRead,
    paymentsVerify: paymentsVerify,
    plansReview: plansReview,
  );
  return roleMenuItems
      .where(
        (item) =>
            authorization.hasPermission(item.permission) &&
            // Payments are verified from the Admin dashboard only, so staff
            // get no link to them even with a payment grant.
            !(role == FitNepRole.staff &&
                item.path == AppRoutes.adminPackageApprovals),
      )
      .toList();
}
