import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/admin/admin_dashboard_summary.dart'
    show greetingName;
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../widgets/staff_bottom_navigation.dart';

/// The staff member's home screen: greeting, three summary cards and the
/// tools their access allows.
///
/// It never loads the paged assigned-client list, diet plans (one audited
/// read per client) or payments. Payment verification belongs to the Admin
/// dashboard, so nothing here refers to it.
class StaffHomePage extends ConsumerStatefulWidget {
  const StaffHomePage({super.key});

  /// Prefix of the top bar keys: `staff_home_notifications`,
  /// `staff_home_notifications_badge` and `staff_home_profile`.
  static const keyPrefix = 'staff_home';

  @override
  ConsumerState<StaffHomePage> createState() => _StaffHomePageState();
}

class _StaffHomePageState extends ConsumerState<StaffHomePage> {
  /// Space above each Home section header.
  static const _sectionGap = 24.0;

  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(0);
    } else {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = greetingName(ownDisplayName(ref));
    return Scaffold(
      // Appearance and sign-out (with its confirmation) are in Profile.
      appBar: RoleDashboardAppBar(
        title: 'Staff dashboard',
        keyPrefix: StaffHomePage.keyPrefix,
        onNotifications: () => context.push(AppRoutes.notifications),
        onProfile: () => context.push(AppRoutes.ownProfile),
      ),
      bottomNavigationBar: StaffBottomNavigation(
        current: StaffTab.home,
        onReselect: _scrollToTop,
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () =>
              ref.read(notificationControllerProvider.notifier).refresh(),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  _Greeting(name: name),
                  const SizedBox(height: 16),
                  const _SummaryCards(),
                  const SizedBox(height: _sectionGap),
                  const SectionHeader(title: 'Tools'),
                  const SizedBox(height: 12),
                  const _Tools(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({required this.name});

  final String? name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return GradientHeader(
      borderRadius: BorderRadius.circular(24),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name == null ? 'Hello' : 'Hello, $name',
                  key: const Key('staff_home_greeting'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Your workspace',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Clients, diet plans, messages and meal photos for your '
                  'assigned clients.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const ExcludeSemantics(
            child: WellnessIllustration(scene: WellnessScene.care, size: 72),
          ),
        ],
      ),
    );
  }
}

/// Total clients, Published plans and Today's shift in one horizontally
/// scrolling row of fixed-width cards (wider with large text).
///
/// The backend has no source for these figures yet: there is no staff count
/// endpoint, no cross-client plan count and no shift data. Each card shows
/// "—" and "Not available yet" and still opens its tab. Never put a partial
/// count or a sample value here; a staff summary endpoint (like
/// `GET /dietitian/dashboard-summary`) needs the owner's approval first.
class _SummaryCards extends StatelessWidget {
  const _SummaryCards();

  static const _cardWidth = 160.0;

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
    (
      key: Key('staff_home_shift_tile'),
      icon: Icons.schedule_rounded,
      label: "Today's shift",
      tab: StaffTab.shifts,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    return SingleChildScrollView(
      key: const Key('staff_home_stats'),
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            for (final card in _cards)
              SizedBox(
                width: _cardWidth * scale,
                child: StatTile(
                  key: card.key,
                  icon: card.icon,
                  label: card.label,
                  value: '—',
                  caption: 'Not available yet',
                  onTap: () => context.go(card.tab.path),
                ),
              ),
          ],
        ),
      ),
    );
  }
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
    return Column(
      children: [
        const _Tool(
          path: AppRoutes.staffMealPhotos,
          icon: Icons.photo_library_outlined,
          title: 'Meal photos',
          subtitle: 'Follow the meals your clients share',
        ),
        if (allowed('review_plans'))
          const _Tool(
            path: AppRoutes.planReviews,
            icon: Icons.fact_check_outlined,
            title: 'Plan reviews',
            subtitle: 'Submitted plans waiting for review',
          ),
        if (allowed('view_audit_logs'))
          const _Tool(
            path: AppRoutes.auditLog,
            icon: Icons.policy_outlined,
            title: 'Audit logs',
            subtitle: 'Sign-ins, changes and plan timelines',
          ),
      ],
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({
    required this.path,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final String path;
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FitCard(
      key: ValueKey('staff_home_shortcut_$path'),
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: IconBadge(icon: icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.push(path),
      ),
    ),
  );
}
