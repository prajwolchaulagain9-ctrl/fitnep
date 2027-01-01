enum FitNepRole { client, staff, dietitian, admin }

extension FitNepRoleLabel on FitNepRole {
  String get label => switch (this) {
    FitNepRole.client => 'Client',
    FitNepRole.staff => 'Staff',
    FitNepRole.dietitian => 'Dietitian',
    FitNepRole.admin => 'Admin/CEO',
  };
}

FitNepRole? parseRole(Object? value) => switch (value) {
  'client' => FitNepRole.client,
  'staff' => FitNepRole.staff,
  'dietitian' => FitNepRole.dietitian,
  'admin' => FitNepRole.admin,
  _ => null,
};

abstract final class FitNepPermissions {
  static const own = {
    'view_dashboard',
    'view_own_profile',
    'edit_own_profile',
    'view_own_notifications',
    'update_own_notifications',
    'view_own_workflow',
  };
  static const byRole = {
    FitNepRole.client: {
      ...own,
      'view_client_dashboard',
      'view_packages',
      'manage_own_membership',
      'manage_own_privacy',
      'view_client_records',
      'view_own_client_records',
      'collect_own_records',
      'view_own_diet_plans',
      'view_own_consultations',
      'view_own_water_intake',
      'log_own_water_intake',
      'view_consultations',
      'use_support_chat',
    },
    FitNepRole.staff: {
      ...own,
      'view_staff_dashboard',
      'view_assigned_clients',
      'view_client_records',
      'view_own_diet_plans',
      'discuss_diet_plans',
      'use_support_chat',
      'manage_own_quick_replies',
      'record_own_attendance',
    },
    FitNepRole.dietitian: {
      ...own,
      'view_dietitian_dashboard',
      'view_assigned_clients',
      'view_client_records',
      'view_meal_records',
      'view_assigned_client_records',
      'manage_diet_plans',
      'view_own_diet_plans',
      'manage_consultations',
      'view_consultations',
      'view_consultation_agenda',
      'manage_meal_library',
      'manage_exchange_lists',
      'manage_plan_templates',
      'manage_client_water_targets',
      'discuss_diet_plans',
      'use_support_chat',
      'manage_own_quick_replies',
    },
    FitNepRole.admin: {
      ...own,
      'view_admin_dashboard',
      'view_packages',
      'manage_staff_accounts',
      'manage_dietitian_accounts',
      'manage_client_accounts',
      'manage_user_roles',
      'manage_business_settings',
      'verify_payments',
      'view_audit_logs',
      'manage_client_assignments',
      'view_client_records',
      'view_own_diet_plans',
      'manage_consultations',
      'view_consultations',
      'review_plans',
      'discuss_diet_plans',
      'manage_staff_shifts',
      'review_staff_attendance',
    },
  };
}

class AuthorizationService {
  const AuthorizationService(
    this.role, {
    this.auditRead = false,
    this.paymentsVerify = false,
    this.plansReview = false,
  });
  final FitNepRole? role;
  final bool auditRead;
  final bool paymentsVerify;
  final bool plansReview;
  bool hasPermission(String permission) =>
      (FitNepPermissions.byRole[role]?.contains(permission) ?? false) ||
      (role == FitNepRole.staff &&
          ((auditRead && permission == 'view_audit_logs') ||
              (paymentsVerify && permission == 'verify_payments') ||
              (plansReview && permission == 'review_plans')));
}

String dashboardForRole(FitNepRole role) => switch (role) {
  FitNepRole.client => '/client/home',
  FitNepRole.staff => '/staff/home',
  FitNepRole.dietitian => '/dietitian/home',
  FitNepRole.admin => '/admin/home',
};
String? permissionForRoute(String path) {
  if (path == '/dashboard') return 'view_dashboard';
  if (path == '/client/home' ||
      path == '/client/meals' ||
      path == '/client/explore' ||
      // The client's own chat page. Staff hold use_support_chat too, so this
      // stays client only; the server checks use_support_chat on each call.
      path == '/client/support-chat' ||
      path == '/client/staff-support' ||
      path.startsWith('/client/explore/')) {
    return 'view_client_dashboard';
  }
  // Every staff workspace page is staff only. The client data inside still
  // needs its own permission, assignment and consent on each API call.
  if (path == '/staff/attendance') return 'record_own_attendance';
  if (path.startsWith('/staff/')) return 'view_staff_dashboard';
  if (path == '/dietitian/home') return 'view_dietitian_dashboard';
  if (path == '/admin/home') return 'view_admin_dashboard';
  if (path == '/account/profile') return 'view_own_profile';
  if (path == '/admin/users') return 'manage_user_roles';
  if (path.startsWith('/admin/staff-accounts')) return 'manage_staff_accounts';
  if (path == '/admin/staff-shifts') return 'manage_staff_shifts';
  if (path == '/admin/staff-attendance') return 'review_staff_attendance';
  if (path == '/admin/audit-log') return 'view_audit_logs';
  if (path == '/admin/audit-log/legacy') return 'manage_user_roles';
  if (path == '/admin/package-approvals') return 'verify_payments';
  if (path.startsWith('/admin/clients')) return 'manage_client_accounts';
  if (path.startsWith('/admin/')) return 'manage_business_settings';
  if (path == '/care/clients') return 'view_assigned_clients';
  if (path.startsWith('/care/plan-reviews')) return 'review_plans';
  if (path == '/dietitian/consultations') return 'view_consultation_agenda';
  if (path == '/dietitian/meal-library') return 'manage_meal_library';
  if (path == '/dietitian/exchange-lists') return 'manage_exchange_lists';
  if (path == '/dietitian/plan-templates') return 'manage_plan_templates';
  if (path == '/dietitian/escalated-requests' ||
      path.startsWith('/dietitian/escalation-audit/') ||
      path.startsWith('/dietitian/chat/') ||
      path == '/dietitian/staff-support' ||
      path.startsWith('/dietitian/client-support/')) {
    return 'view_dietitian_dashboard';
  }
  if (path == '/dietitian/intake-reviews' ||
      path.startsWith('/dietitian/assigned-clients/')) {
    return 'view_assigned_client_records';
  }
  if (path.startsWith('/care/clients/')) return 'view_assigned_clients';
  if (path == '/client/records') return 'view_own_client_records';
  if (path == '/client/meals/photos' ||
      path.startsWith('/client/meals/photos/')) {
    return 'view_own_client_records';
  }
  if (path == '/client/wellness') return 'view_own_client_records';
  if (path == '/client/consultations') return 'view_own_consultations';
  if (path == '/client/water-intake') return 'view_own_water_intake';
  if (path == '/client/record-weight') return 'view_own_client_records';
  if (path == '/client/health-data') return 'view_own_client_records';
  if (path == '/client/activity') return 'view_own_client_records';
  if (path.startsWith('/client/health-data/')) {
    return 'view_own_client_records';
  }
  if (path == '/client/intake' || path.startsWith('/client/intake/')) {
    return 'view_own_client_records';
  }
  if (path == '/client/onboarding') return 'view_client_dashboard';
  if (path == '/client/packages' || path.startsWith('/client/checkout/')) {
    return 'manage_own_membership';
  }
  if (path == '/client/membership') return 'manage_own_membership';
  if (path == '/client/privacy-preferences') return 'manage_own_privacy';
  if (path.contains('notifications')) return 'view_own_notifications';
  if (path.startsWith('/consultations/')) return 'view_consultations';
  if (path.contains('/comments')) return 'discuss_diet_plans';
  if (path.startsWith('/diet-plans/') ||
      path.startsWith('/messages/') ||
      path.startsWith('/tasks/') ||
      path.startsWith('/payments/')) {
    return 'view_own_workflow';
  }
  return null;
}
