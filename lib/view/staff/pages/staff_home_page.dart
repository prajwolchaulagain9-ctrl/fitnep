import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/shared/nepal_time.dart';
import '../../follow_up_dashboard.dart';
import '../../../repo/follow_ups.dart';

import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../viewmodel/staff/own_attendance_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../../shared/role_home.dart';
import '../widgets/own_attendance_builder.dart';
import '../widgets/staff_bottom_navigation.dart';
import '../widgets/team_schedule_day.dart';

/// Put follow-ups and available tools ahead of the provisional summary.
///
/// It never loads the paged assigned-client list, diet plans (one audited
/// read per client) or payments. Payment verification belongs to the Admin
/// dashboard, so nothing here refers to it.
class StaffHomePage extends ConsumerWidget {
  const StaffHomePage({super.key});

  /// Prefix of the top bar keys: `staff_home_notifications`,
  /// `staff_home_notifications_badge` and `staff_home_profile`.
  static const keyPrefix = 'staff_home';

  @override
  Widget build(BuildContext context, WidgetRef ref) => RoleHomeScaffold(
    // Appearance and sign-out (with its confirmation) are in Profile.
    appBar: RoleDashboardAppBar(
      title: 'Staff dashboard',
      keyPrefix: keyPrefix,
      onNotifications: () => context.push(AppRoutes.notifications),
      onProfile: () => context.push(AppRoutes.ownProfile),
    ),
    tabBar: (scrollToTop) =>
        StaffBottomNavigation(current: StaffTab.home, onReselect: scrollToTop),
    onRefresh: () {
      ref.invalidate(followUpsProvider);
      return Future.wait([
        ref.read(notificationControllerProvider.notifier).refresh(),
        ref
            .read(ownAttendanceProvider(currentAttendanceRangeOf(ref)).notifier)
            .refresh(),
      ]);
    },
    children: [
      RoleGreeting(
        name: greetingName(ownDisplayName(ref)),
        title: 'Your workspace',
        message:
            'Clients, diet plans, messages and meal photos for your '
            'assigned clients.',
        greetingKey: const Key('staff_home_greeting'),
      ),
      const FollowUpDashboard(),
      const SizedBox(height: AppSpacing.section),
      const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(title: 'Tools'),
          SizedBox(height: AppSpacing.md),
          _Tools(),
          SizedBox(height: AppSpacing.section),
          _SummaryCards(),
        ],
      ),
    ],
  );
}

/// Total clients, Published plans and Today's shift in one horizontally
/// scrolling row.
///
/// Today's shift comes from the signed-in person's own attendance. The backend
/// has no source for the other two figures yet: there is no staff count
/// endpoint and no cross-client plan count. Those cards show "—" and "Not
/// available yet" and still open their tabs. Never put a partial
/// count or a sample value here; a staff summary endpoint (like
/// `GET /dietitian/dashboard-summary`) needs the owner's approval first.
class _SummaryCards extends StatelessWidget {
  const _SummaryCards();

  static const _cards = [
    (
      key: Key('staff_home_clients_tile'),
      icon: Icons.people_alt_outlined,
      label: 'Total clients',
      tab: StaffTab.clients,
    ),
    (
      key: Key('staff_home_plans_tile'),
      icon: Icons.restaurant_menu_rounded,
      label: 'Published plans',
      tab: StaffTab.plans,
    ),
  ];

  @override
  Widget build(BuildContext context) => FitCardStrip(
    key: const Key('staff_home_stats'),
    children: [
      for (final card in _cards)
        StatTile(
          key: card.key,
          icon: card.icon,
          label: card.label,
          value: '—',
          caption: 'Not available yet',
          onTap: () => context.go(card.tab.path),
        ),
      const _ShiftTile(),
    ],
  );
}

/// The signed-in person's own shift or approved exception today.
class _ShiftTile extends StatelessWidget {
  const _ShiftTile();

  @override
  Widget build(BuildContext context) => OwnAttendanceBuilder(
    builder: (context, attendance, _) {
      final item = attendance.value?.mainToday;
      final (value, caption) = switch (attendance) {
        AsyncValue(hasValue: true) when item != null => (
          item.shiftType?.label ?? 'Exception',
          '${shiftHours(nepalWallClock(item.startsAt), nepalWallClock(item.endsAt))}'
              ' · ${item.state.label}',
        ),
        AsyncValue(hasValue: true) => ('None', 'No shift today'),
        AsyncValue(hasError: true) => ('—', 'Not available'),
        _ => ('—', null),
      };
      return StatTile(
        key: const Key('staff_home_shift_tile'),
        icon: Icons.schedule_rounded,
        label: "Today's shift",
        value: value,
        caption: caption,
        captionMaxLines: 3,
        loading: attendance.isLoading && !attendance.hasValue,
        onTap: () => context.go(StaffTab.shifts.path),
      );
    },
  );
}

/// Pages without their own tab, filtered by the same permission rules as
/// their routes, so Home never offers a page the staff member cannot open.
class _Tools extends ConsumerWidget {
  const _Tools();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authorization = ref.watch(routeSessionProvider).value?.authorization;
    bool allowed(String permission) =>
        authorization?.hasPermission(permission) ?? false;
    Widget tool({
      required String path,
      required IconData icon,
      required String title,
      required String subtitle,
    }) => FitActionCard(
      key: ValueKey('staff_home_shortcut_$path'),
      icon: icon,
      title: title,
      subtitle: subtitle,
      onTap: () => context.push(path),
    );
    return FitCardColumn(
      children: [
        tool(
          path: AppRoutes.staffClientFlags,
          icon: Icons.outlined_flag_rounded,
          title: 'Client flags',
          subtitle: 'Missing meals, overdue weight and inactivity',
        ),
        tool(
          path: AppRoutes.staffMealPhotos,
          icon: Icons.photo_library_outlined,
          title: 'Meal photos',
          subtitle: 'Review photos shared by your clients',
        ),
        if (allowed('review_plans'))
          tool(
            path: AppRoutes.planReviews,
            icon: Icons.fact_check_outlined,
            title: 'Plan reviews',
            subtitle: 'Submitted plans waiting for review',
          ),
        if (allowed('view_audit_logs'))
          tool(
            path: AppRoutes.auditLog,
            icon: Icons.policy_outlined,
            title: 'Audit logs',
            subtitle: 'Sign-ins, changes and plan timelines',
          ),
      ],
    );
  }
}
