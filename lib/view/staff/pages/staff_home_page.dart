import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/packages/payment_models.dart';
import '../../../repo/packages/package_repository.dart';
import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/admin/admin_dashboard_summary.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../authentication/widgets/dashboard_sign_out_button.dart';
import '../../authorization/pages/role_home_page.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../widgets/staff_bottom_navigation.dart';

/// The staff member's home screen. It shows only complete figures: the
/// unread count from the notification list loaded for this session and,
/// for staff who may verify payments, the unpaged pending payment queue.
/// It never loads the paged assigned-client list or audit records.
class StaffHomePage extends ConsumerStatefulWidget {
  const StaffHomePage({super.key});

  @override
  ConsumerState<StaffHomePage> createState() => _StaffHomePageState();
}

class _StaffHomePageState extends ConsumerState<StaffHomePage> {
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
    final session = ref.watch(routeSessionProvider).value;
    final canVerifyPayments =
        session?.authorization.hasPermission('verify_payments') ?? false;
    final name = greetingName(ownDisplayName(ref));
    return Scaffold(
      drawer: const RoleNavigationDrawer(),
      appBar: AppBar(
        titleSpacing: 16,
        actions: const [DashboardSignOutButton()],
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FitNepWordmark(width: 32),
            SizedBox(width: 9),
            Flexible(
              child: Text(
                'Staff dashboard',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: StaffBottomNavigation(onReselect: _scrollToTop),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async {
            final pending = paymentReviewQueueProvider(PaymentStatus.pending);
            if (canVerifyPayments) ref.invalidate(pending);
            await Future.wait([
              ref.read(notificationControllerProvider.notifier).refresh(),
              if (canVerifyPayments)
                ref
                    .read(pending.future)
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
                  _Tiles(showPayments: canVerifyPayments),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Shortcuts'),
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
                  'Assigned clients, notifications and the tasks your '
                  'access allows.',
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

/// Summary tiles. The pending-payment tile, and therefore its request, only
/// exists while the staff member may verify payments.
class _Tiles extends ConsumerWidget {
  const _Tiles({required this.showPayments});

  final bool showPayments;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifications = ref.watch(notificationControllerProvider);
    final unread = ref.watch(unreadNotificationCountProvider);
    final tiles = [
      StatTile(
        key: const Key('staff_home_unread_tile'),
        icon: Icons.notifications_none_rounded,
        label: 'Unread notifications',
        value: notifications.hasValue ? '$unread' : '–',
        caption: switch (notifications) {
          AsyncValue(hasValue: true) when unread > 0 => 'Open notifications',
          AsyncValue(hasValue: true) => 'All caught up',
          AsyncValue(hasError: true) => 'Could not load',
          _ => 'Loading',
        },
        tone: unread > 0 ? FitTone.info : FitTone.brand,
        onTap: () => context.go(AppRoutes.notifications),
      ),
      if (showPayments) const _PendingPaymentsTile(),
    ];
    if (tiles.length == 1) return tiles.single;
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

class _PendingPaymentsTile extends ConsumerWidget {
  const _PendingPaymentsTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref
        .watch(paymentReviewQueueProvider(PaymentStatus.pending))
        .whenData(summarizePendingPayments);
    final summary = pending.value;
    final localizations = MaterialLocalizations.of(context);
    return StatTile(
      key: const Key('staff_home_pending_tile'),
      icon: Icons.payments_outlined,
      label: 'Pending payments',
      value: summary == null ? '–' : '${summary.pendingCount}',
      caption: switch (summary?.oldestWaitingSince) {
        final since? => 'Oldest from ${localizations.formatShortDate(since)}',
        _ when pending.hasError => 'Could not load',
        _ when summary != null => 'Nothing to verify',
        _ => 'Loading',
      },
      tone: (summary?.pendingCount ?? 0) > 0 ? FitTone.warning : FitTone.brand,
      onTap: () => context.go(AppRoutes.adminPackageApprovals),
    );
  }
}

/// Shortcuts filtered by the same permission rules as the drawer, so Home
/// never offers a page the staff member cannot open.
class _Shortcuts extends ConsumerWidget {
  const _Shortcuts();

  /// Shown in this order; paths not listed here are not shortcuts.
  static const _subtitles = {
    AppRoutes.assignedClients: 'Contact details and onboarding progress',
    AppRoutes.planReviews: 'Submitted plans waiting for review',
    AppRoutes.adminPackageApprovals: 'Verify or reject payment proof',
    AppRoutes.auditLog: 'Sign-ins, changes and plan timelines',
    AppRoutes.notifications: 'Assignments, reviews and updates',
    AppRoutes.ownProfile: 'Personal details and account',
  };

  /// Pages that have their own bottom tab are opened with `go`.
  static const _tabPaths = {
    AppRoutes.assignedClients,
    AppRoutes.adminPackageApprovals,
    AppRoutes.notifications,
    AppRoutes.ownProfile,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(routeSessionProvider).value;
    final items = {
      for (final item in menusForRole(
        session?.role,
        auditRead: session?.auditRead ?? false,
        paymentsVerify: session?.paymentsVerify ?? false,
        plansReview: session?.plansReview ?? false,
      ))
        item.path: item,
    };
    return Column(
      children: [
        for (final path in _subtitles.keys)
          if (items[path] case final item?)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FitCard(
                key: ValueKey('staff_home_shortcut_$path'),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: IconBadge(icon: item.icon),
                  title: Text(item.label),
                  subtitle: Text(_subtitles[path]!),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _tabPaths.contains(path)
                      ? context.go(path)
                      : context.push(path),
                ),
              ),
            ),
      ],
    );
  }
}
