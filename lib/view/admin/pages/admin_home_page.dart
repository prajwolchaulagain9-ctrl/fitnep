import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/packages/payment_models.dart';
import '../../../repo/packages/package_repository.dart';
import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/admin/admin_dashboard_summary.dart';
import '../../../viewmodel/admin/package_management_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/formats.dart';
import '../../packages/widgets/payment_widgets.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../../shared/role_home.dart';
import '../../shared/role_menu.dart';
import '../widgets/admin_bottom_navigation.dart';

/// The admin's home screen. It only shows figures the backend returns in
/// full: the pending payment queue and the packages on sale. It never loads
/// the paged client list, so it cannot show a misleading partial count.
class AdminHomePage extends ConsumerWidget {
  const AdminHomePage({super.key});

  /// Prefix of the top bar action keys.
  static const keyPrefix = 'admin_home';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pendingQueue = paymentReviewQueueProvider(PaymentStatus.pending);
    final payments = ref.watch(pendingQueue);
    final packages = ref.watch(activePackagesProvider);
    return RoleHomeScaffold(
      appBar: RoleDashboardAppBar(
        title: 'Admin/CEO dashboard',
        keyPrefix: keyPrefix,
        // Both have their own bottom tab, so the bar follows.
        onNotifications: () => context.go(AppRoutes.notifications),
        onProfile: () => context.go(AppRoutes.ownProfile),
      ),
      tabBar: (scrollToTop) => AdminBottomNavigation(onReselect: scrollToTop),
      onRefresh: () async {
        ref.invalidate(pendingQueue);
        ref.invalidate(activePackagesProvider);
        await Future.wait([
          ref.read(pendingQueue.future).then<void>((_) {}, onError: (_) {}),
          ref
              .read(activePackagesProvider.future)
              .then<void>((_) {}, onError: (_) {}),
        ]);
      },
      children: [
        RoleGreeting(
          name: greetingName(ownDisplayName(ref)),
          title: 'Business overview',
          message: 'Payments, clients, staff and packages.',
          greetingKey: const Key('admin_home_greeting'),
        ),
        const SizedBox(height: AppSpacing.lg),
        _Tiles(
          pending: payments.whenData(summarizePendingPayments),
          packageCount: packages.whenData((items) => items.length),
        ),
        const SizedBox(height: AppSpacing.section),
        SectionHeader(
          title: 'Payments awaiting verification',
          actionLabel: 'View all',
          onAction: () => context.go(AppRoutes.adminPackageApprovals),
        ),
        const SizedBox(height: AppSpacing.md),
        payments.when(
          loading: () => const FitLoadingState(),
          error: (error, _) => FitCard(
            key: const Key('admin_home_payments_error'),
            child: FitInlineError(
              message: 'Pending payments could not be loaded.',
              onRetry: () => ref.invalidate(pendingQueue),
            ),
          ),
          data: (items) =>
              _PendingPayments(summary: summarizePendingPayments(items)),
        ),
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Manage'),
        const SizedBox(height: AppSpacing.md),
        const _Shortcuts(),
      ],
    );
  }
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.pending, required this.packageCount});

  final AsyncValue<AdminPaymentSummary> pending;
  final AsyncValue<int> packageCount;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final summary = pending.value;
    final packages = packageCount.value;
    final pendingLoading = summary == null && !pending.hasError;
    final packagesLoading = packages == null && !packageCount.hasError;
    return FitTileGrid(
      children: [
        StatTile(
          key: const Key('admin_home_pending_tile'),
          icon: Icons.payments_outlined,
          label: 'Pending payments',
          value: summary == null ? '—' : '${summary.pendingCount}',
          loading: pendingLoading,
          caption: switch (summary?.oldestWaitingSince) {
            final since? =>
              'Oldest from ${localizations.formatShortDate(since)}',
            _ when pending.hasError => 'Could not load',
            _ when summary != null => 'Nothing to verify',
            _ => 'Loading',
          },
          captionMaxLines: 2,
          tone: (summary?.pendingCount ?? 0) > 0
              ? FitTone.warning
              : FitTone.brand,
          onTap: () => context.go(AppRoutes.adminPackageApprovals),
        ),
        StatTile(
          key: const Key('admin_home_packages_tile'),
          icon: Icons.inventory_2_outlined,
          label: 'Packages on sale',
          value: packages?.toString() ?? '—',
          loading: packagesLoading,
          caption: packageCount.hasError
              ? 'Could not load'
              : packagesLoading
              ? 'Loading'
              : 'Active packages',
          tone: FitTone.info,
          onTap: () => context.push(AppRoutes.adminPackages),
        ),
      ],
    );
  }
}

class _PendingPayments extends StatelessWidget {
  const _PendingPayments({required this.summary});

  final AdminPaymentSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (summary.latest.isEmpty) {
      return const FitNotice(
        key: Key('admin_home_no_pending'),
        tone: FitTone.success,
        icon: Icons.task_alt_rounded,
        message: 'No payments are awaiting verification.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FitCardColumn(
          children: [
            for (final payment in summary.latest)
              FitCard(
                key: ValueKey('admin_home_payment_${payment.id}'),
                onTap: () => context.pushNamed(
                  AppRoutes.paymentDetailsName,
                  pathParameters: {'id': payment.id},
                ),
                child: Row(
                  spacing: AppSpacing.md,
                  children: [
                    const IconBadge(
                      icon: Icons.receipt_long_outlined,
                      tone: FitTone.warning,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            payment.clientName,
                            style: theme.textTheme.titleMedium,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${payment.package.name} · '
                            '${formatMoney(payment.amountNpr)}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            paymentDate(payment.createdAt),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
              ),
          ],
        ),
        if (summary.pendingCount > summary.latest.length)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => context.go(AppRoutes.adminPackageApprovals),
              child: Text('See all ${summary.pendingCount} pending payments'),
            ),
          ),
      ],
    );
  }
}

/// Management shortcuts, filtered by the same permission rules as their
/// routes, so the dashboard never offers a page the admin cannot open.
class _Shortcuts extends ConsumerWidget {
  const _Shortcuts();

  static const _subtitles = {
    AppRoutes.adminClients: 'Profiles, care teams and diet plans',
    AppRoutes.adminUsers: 'Roles, account status and care teams',
    AppRoutes.adminStaffAccounts: 'Create and manage staff accounts',
    AppRoutes.adminStaffShifts: 'Plan who works each shift',
    AppRoutes.adminStaffAttendance: 'Missing checkouts, extra time, exceptions',
    AppRoutes.planReviews: 'Submitted plans of clients on your care team',
    AppRoutes.adminPackages: 'Prices, durations and history',
    AppRoutes.adminPackageApprovals: 'Verify or reject payment proof',
    AppRoutes.auditLog: 'Sign-ins, changes and plan timelines',
  };

  /// Pages that have their own bottom tab are opened with `go`.
  static const _tabPaths = {
    AppRoutes.adminClients,
    AppRoutes.adminPackageApprovals,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(routeSessionProvider).value;
    final items = menusForRole(
      session?.role,
      auditRead: session?.auditRead ?? false,
      paymentsVerify: session?.paymentsVerify ?? false,
      plansReview: session?.plansReview ?? false,
    ).where((item) => _subtitles.containsKey(item.path));
    return FitCardColumn(
      children: [
        for (final item in items)
          FitActionCard(
            key: ValueKey('admin_home_shortcut_${item.path}'),
            icon: item.icon,
            title: item.label,
            subtitle: _subtitles[item.path]!,
            onTap: () => _tabPaths.contains(item.path)
                ? context.go(item.path)
                : context.push(item.path),
          ),
      ],
    );
  }
}
