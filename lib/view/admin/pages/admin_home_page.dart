import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/packages/payment_models.dart';
import '../../../repo/packages/package_repository.dart';
import '../../../viewmodel/admin/admin_dashboard_summary.dart';
import '../../../viewmodel/admin/package_management_controller.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../authentication/widgets/dashboard_sign_out_button.dart';
import '../../authorization/pages/role_home_page.dart';
import '../../packages/widgets/payment_widgets.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/admin_bottom_navigation.dart';
import '../../../viewmodel/account/own_profile_controller.dart';
import '../../shared/top_back_button.dart';

/// The admin's home screen. It only shows figures the backend returns in
/// full: the pending payment queue and the packages on sale. It never loads
/// the paged client list, so it cannot show a misleading partial count.
class AdminHomePage extends ConsumerStatefulWidget {
  const AdminHomePage({super.key});

  @override
  ConsumerState<AdminHomePage> createState() => _AdminHomePageState();
}

class _AdminHomePageState extends ConsumerState<AdminHomePage> {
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
    final pendingQueue = paymentReviewQueueProvider(PaymentStatus.pending);
    final payments = ref.watch(pendingQueue);
    final packages = ref.watch(activePackagesProvider);
    final name = greetingName(ownDisplayName(ref));
    return Scaffold(
      drawer: const RoleNavigationDrawer(),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 16,
        actions: const [DashboardSignOutButton(), TopBackButton()],
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FitNepWordmark(width: 32),
            SizedBox(width: 9),
            Flexible(
              child: Text(
                'Admin/CEO dashboard',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: AdminBottomNavigation(onReselect: _scrollToTop),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(pendingQueue);
            ref.invalidate(activePackagesProvider);
            await Future.wait([
              ref
                  .read(pendingQueue.future)
                  .then<void>((_) {}, onError: (Object _) {}),
              ref
                  .read(activePackagesProvider.future)
                  .then<void>((_) {}, onError: (Object _) {}),
            ]);
          },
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
                  _Tiles(
                    pending: payments.whenData(summarizePendingPayments),
                    packageCount: packages.whenData((items) => items.length),
                  ),
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Payments awaiting verification',
                    actionLabel: 'View all',
                    onAction: () => context.go(AppRoutes.adminPackageApprovals),
                  ),
                  const SizedBox(height: 12),
                  payments.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (error, _) => FitCard(
                      key: const Key('admin_home_payments_error'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Pending payments could not be loaded.'),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => ref.invalidate(pendingQueue),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Try again'),
                          ),
                        ],
                      ),
                    ),
                    data: (items) => _PendingPayments(
                      summary: summarizePendingPayments(items),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Manage'),
                  const SizedBox(height: 12),
                  const _Shortcuts(),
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
                  key: const Key('admin_home_greeting'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Business overview',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Payments, clients, staff and packages.',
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

class _Tiles extends StatelessWidget {
  const _Tiles({required this.pending, required this.packageCount});

  final AsyncValue<AdminPaymentSummary> pending;
  final AsyncValue<int> packageCount;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final summary = pending.value;
    final tiles = [
      StatTile(
        key: const Key('admin_home_pending_tile'),
        icon: Icons.payments_outlined,
        label: 'Pending payments',
        value: summary == null ? '–' : '${summary.pendingCount}',
        caption: switch (summary?.oldestWaitingSince) {
          final since? => 'Oldest from ${localizations.formatShortDate(since)}',
          _ when pending.hasError => 'Could not load',
          _ when summary != null => 'Nothing to verify',
          _ => 'Loading',
        },
        tone: (summary?.pendingCount ?? 0) > 0
            ? FitTone.warning
            : FitTone.brand,
        onTap: () => context.go(AppRoutes.adminPackageApprovals),
      ),
      StatTile(
        key: const Key('admin_home_packages_tile'),
        icon: Icons.inventory_2_outlined,
        label: 'Packages on sale',
        value: packageCount.value?.toString() ?? '–',
        caption: packageCount.hasError ? 'Could not load' : 'Active packages',
        tone: FitTone.info,
        onTap: () => context.push(AppRoutes.adminPackages),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        if (constraints.maxWidth < 360 * textScale.clamp(1, 1.6)) {
          return Column(
            children: [tiles[0], const SizedBox(height: 12), tiles[1]],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[0]),
              const SizedBox(width: 12),
              Expanded(child: tiles[1]),
            ],
          ),
        );
      },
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
      return FitCard(
        key: const Key('admin_home_no_pending'),
        child: Row(
          children: [
            const IconBadge(
              icon: Icons.task_alt_rounded,
              tone: FitTone.success,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'No payments are awaiting verification.',
                style: theme.textTheme.bodyLarge,
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      children: [
        for (final payment in summary.latest)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FitCard(
              key: ValueKey('admin_home_payment_${payment.id}'),
              onTap: () => context.pushNamed(
                AppRoutes.paymentDetailsName,
                pathParameters: {'id': payment.id},
              ),
              child: Row(
                children: [
                  const IconBadge(
                    icon: Icons.receipt_long_outlined,
                    tone: FitTone.warning,
                  ),
                  const SizedBox(width: 12),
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
                          '${packagePrice(payment.amountNpr)}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          paymentDate(payment.createdAt),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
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

/// Management shortcuts, filtered by the same permission rules as the
/// drawer, so the dashboard never offers a page the admin cannot open.
class _Shortcuts extends ConsumerWidget {
  const _Shortcuts();

  static const _subtitles = {
    AppRoutes.adminClients: 'Profiles, care teams and diet plans',
    AppRoutes.adminUsers: 'Roles, account status and care teams',
    AppRoutes.adminStaffAccounts: 'Create and manage staff accounts',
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
    return Column(
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FitCard(
              key: ValueKey('admin_home_shortcut_${item.path}'),
              padding: EdgeInsets.zero,
              child: ListTile(
                leading: IconBadge(icon: item.icon),
                title: Text(item.label),
                subtitle: Text(_subtitles[item.path]!),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _tabPaths.contains(item.path)
                    ? context.go(item.path)
                    : context.push(item.path),
              ),
            ),
          ),
      ],
    );
  }
}
