import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../follow_up_dashboard.dart';
import '../../../repo/follow_ups.dart';

import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../../shared/role_home.dart';
import '../../support_chat/widgets/support_chat_quick_replies_sheet.dart';
import '../widgets/dietitian_bottom_navigation.dart';

/// The dietitian's home screen. It uses only the consultation agenda and the
/// count-only dashboard summary, so opening it never reads client health
/// records (no per-client audit entries).
///
/// Layout (D2a, D2b): greeting; one swipeable row of four cards (Assigned
/// clients and Pending clients from the dashboard summary, Today's
/// consultations from the agenda, and a link to Staff support history with no
/// count); Your Tasks (Meal Plans to Prepare and Plans
/// to Revise, from the dashboard summary); Tools (Meal library, Exchange
/// lists, Plan templates, Quick replies). Clients and Agenda are reached from
/// the bottom tabs.
/// Plans has no backend source and is absent.
class DietitianHomePage extends ConsumerStatefulWidget {
  const DietitianHomePage({super.key});

  /// Prefix of the top bar action keys.
  static const keyPrefix = 'dietitian_home';

  @override
  ConsumerState<DietitianHomePage> createState() => _DietitianHomePageState();
}

class _DietitianHomePageState extends ConsumerState<DietitianHomePage> {
  /// Pull-to-refresh for the summary figures and Your Tasks counts. A
  /// failure with no counts on screen already shows the summary error card;
  /// a failure that keeps earlier counts is reported once in a snack bar.
  Future<void> _refreshCounts() async {
    final hadCounts = ref.read(dietitianDashboardSummaryProvider).hasValue;
    try {
      await ref.read(dietitianDashboardSummaryProvider.notifier).refresh();
    } catch (error) {
      if (!hadCounts || !mounted) return;
      ScaffoldMessenger.of(context).showMessage(
        friendlyErrorMessage(error, action: 'refresh your client figures'),
        tone: FitTone.danger,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final agenda = ref.watch(dietitianConsultationsProvider);
    // One summary for the stats and the agenda list, present only when the
    // agenda shows its data (not while loading or after an error).
    final summary = agenda.whenOrNull(
      data: (items) => summarizeDietitianAgenda(items, DateTime.now()),
    );
    return RoleHomeScaffold(
      appBar: RoleDashboardAppBar(
        title: 'Dietitian dashboard',
        keyPrefix: DietitianHomePage.keyPrefix,
        onNotifications: () => context.push(AppRoutes.notifications),
        onProfile: () => context.go(AppRoutes.ownProfile),
      ),
      tabBar: (scrollToTop) =>
          DietitianBottomNavigation(onReselect: scrollToTop),
      onRefresh: () async {
        ref.invalidate(followUpsProvider);
        ref.invalidate(dietitianConsultationsProvider);
        await Future.wait([
          ref
              .read(dietitianConsultationsProvider.future)
              .then<void>((_) {}, onError: (Object _) {}),
          _refreshCounts(),
        ]);
      },
      children: [
        RoleGreeting(
          name: greetingName(ownDisplayName(ref)),
          title: 'Your workspace',
          message:
              'Consultations, client intakes and meal plans for your '
              'assigned clients.',
          greetingKey: const Key('dietitian_home_greeting'),
        ),
        const SizedBox(height: AppSpacing.lg),
        _DashboardStats(agenda: summary, agendaLoading: agenda.isLoading),
        const FollowUpDashboard(),
        // The agenda feeds Today's consultations only; its card shows the
        // loading spinner, and a failure adds Try again.
        ...agenda.maybeWhen(
          error: (error, _) => [
            const SizedBox(height: AppSpacing.lg),
            FitCard(
              key: const Key('dietitian_home_agenda_error'),
              padding: EdgeInsets.zero,
              child: FitErrorState(
                title: 'Your agenda could not be loaded',
                message: friendlyErrorMessage(
                  error,
                  action: 'load your agenda',
                ),
                onRetry: () => ref.invalidate(dietitianConsultationsProvider),
              ),
            ),
          ],
          orElse: () => const [],
        ),
        const SizedBox(height: AppSpacing.section),
        const _YourTasks(),
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Tools'),
        const SizedBox(height: AppSpacing.md),
        const _Tools(),
      ],
    );
  }
}

/// Your tasks: the dietitian's plan work, from the dashboard summary.
///
/// Meal Plans to Prepare counts assigned clients who are ready for a plan
/// (verified package, complete intake, completed consultation) and have no
/// plan or a draft; Plans to Revise counts plans staff returned for changes.
/// Neither includes the plans awaiting review (the Pending clients card).
/// While the summary loads each count is a spinner; when it cannot be loaded
/// it is "—" (the summary error card above has Try again). Never a made-up
/// number.
class _YourTasks extends ConsumerWidget {
  const _YourTasks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts = ref.watch(dietitianDashboardSummaryProvider);
    final summary = counts.value;
    final loading = counts.isLoading && summary == null;
    return Column(
      key: const Key('dietitian_home_tasks'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: 'Your Tasks',
          actionLabel: 'View all',
          onAction: () => context.go(AppRoutes.assignedClients),
        ),
        const SizedBox(height: AppSpacing.md),
        FitCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.xxs,
          ),
          child: Column(
            children: [
              _TaskRow(
                key: const Key('dietitian_home_task_prepare'),
                icon: Icons.edit_note_rounded,
                title: 'Meal Plans to Prepare',
                description: 'Assigned clients awaiting meal plans',
                count: summary?.plansToPrepare,
                loading: loading,
              ),
              const Divider(height: 1),
              _TaskRow(
                key: const Key('dietitian_home_task_revise'),
                icon: Icons.update_rounded,
                title: 'Plans to Revise',
                description: 'Meal plans requiring revision',
                count: summary?.plansReturned,
                loading: loading,
                tone: FitTone.warning,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One task: icon, title and description, and its count on the right.
class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.icon,
    required this.title,
    required this.description,
    required this.count,
    required this.loading,
    this.tone = FitTone.brand,
    super.key,
  });

  final IconData icon;
  final String title;
  final String description;
  final int? count;
  final bool loading;
  final FitTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spoken = loading
        ? 'loading'
        : count == null
        ? 'not available'
        : '$count';
    return Semantics(
      // One announcement per task row.
      container: true,
      label: '$title, $description, $spoken',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Row(
          children: [
            IconBadge(icon: icon, tone: tone, size: AppSizes.badgeSmall),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(description, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (loading)
              const FitSpinner(size: AppSpacing.xl)
            else
              Text(
                count == null ? '—' : '$count',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The Home cards in one horizontally scrolling row: three real figures and
/// a link to Staff support history, which counts and loads nothing here.
///
/// Assigned clients and Pending clients come from
/// [dietitianDashboardSummaryProvider], watched here so the rest of Home
/// does not rebuild for it; Today's consultations comes from the agenda the
/// page already loads. Each figure shows a spinner while it loads and "—"
/// with "Not available" when it cannot be loaded: never a made-up number.
/// A summary failure adds one card with Try again, which uses the
/// provider's refresh.
class _DashboardStats extends ConsumerStatefulWidget {
  const _DashboardStats({required this.agenda, required this.agendaLoading});

  /// Today's agenda, or null while it loads or after it failed.
  final DietitianAgendaSummary? agenda;
  final bool agendaLoading;

  @override
  ConsumerState<_DashboardStats> createState() => _DashboardStatsState();
}

class _DashboardStatsState extends ConsumerState<_DashboardStats> {
  bool _retrying = false;

  Future<void> _retry() async {
    setState(() => _retrying = true);
    try {
      await ref.read(dietitianDashboardSummaryProvider.notifier).refresh();
    } catch (_) {
      // The provider keeps its error, which the card below shows again.
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final counts = ref.watch(dietitianDashboardSummaryProvider);
    final summary = counts.value;
    final countsLoading = _retrying || (counts.isLoading && summary == null);
    final countsFailed = !countsLoading && summary == null;
    final agenda = widget.agenda;
    final scheduledToday = agenda?.todayScheduled.length ?? 0;
    void openClients() => context.go(AppRoutes.assignedClients);
    StatTile figure({
      required Key key,
      required IconData icon,
      required String label,
      required int? value,
      required bool loading,
      required String caption,
      required VoidCallback onTap,
      FitTone tone = FitTone.brand,
    }) => StatTile(
      key: key,
      icon: icon,
      label: label,
      value: value == null ? '—' : '$value',
      loading: loading,
      caption: loading
          ? 'Loading'
          : value == null
          ? 'Not available'
          : caption,
      captionMaxLines: 2,
      tone: tone,
      onTap: onTap,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FitCardStrip(
          key: const Key('dietitian_home_stats'),
          children: [
            figure(
              key: const Key('dietitian_home_assigned_tile'),
              icon: Icons.people_alt_outlined,
              label: 'Assigned clients',
              value: summary?.assignedClients,
              loading: countsLoading,
              caption: 'Currently assigned to you',
              onTap: openClients,
            ),
            figure(
              key: const Key('dietitian_home_review_tile'),
              icon: Icons.rate_review_outlined,
              label: 'Pending clients',
              value: summary?.plansAwaitingReview,
              loading: countsLoading,
              caption: 'Awaiting diet-plan review',
              tone: FitTone.info,
              onTap: openClients,
            ),
            figure(
              key: const Key('dietitian_home_today_tile'),
              icon: Icons.today_rounded,
              label: "Today's consultations",
              value: agenda?.today.length,
              loading: widget.agendaLoading,
              caption: scheduledToday == 1
                  ? '1 still scheduled'
                  : '$scheduledToday still scheduled',
              onTap: () => context.go(AppRoutes.dietitianConsultations),
            ),
            // A link, not a figure: it counts nothing.
            StatTile(
              key: const Key('dietitian_home_messages_tile'),
              icon: Icons.chat_bubble_outline_rounded,
              label: 'Staff support history',
              value: 'View',
              caption: 'Concerns shared with you',
              captionMaxLines: 2,
              onTap: () => context.push(AppRoutes.dietitianStaffSupport),
            ),
          ],
        ),
        if (countsFailed && counts.hasError) ...[
          const SizedBox(height: 12),
          FitCard(
            key: const Key('dietitian_home_summary_error'),
            padding: EdgeInsets.zero,
            child: FitErrorState(
              title: 'Your client figures could not be loaded',
              message: friendlyErrorMessage(
                counts.error,
                action: 'load your client figures',
              ),
              onRetry: _retry,
            ),
          ),
        ],
      ],
    );
  }
}

/// The dietitian's own working tools.
class _Tools extends ConsumerWidget {
  const _Tools();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(routeSessionProvider).asData?.value;
    return FitCardColumn(
      children: [
        FitActionCard(
          key: const Key('dietitian_home_meal_library_shortcut'),
          icon: Icons.menu_book_outlined,
          title: 'Meal library',
          subtitle: 'Your saved, reusable meals',
          onTap: () => context.push(AppRoutes.dietitianMealLibrary),
        ),
        FitActionCard(
          key: const Key('dietitian_home_exchange_lists_shortcut'),
          icon: Icons.swap_horiz_rounded,
          title: 'Exchange lists',
          subtitle: 'Food alternatives you choose',
          onTap: () => context.push(AppRoutes.dietitianExchangeLists),
        ),
        FitActionCard(
          key: const Key('dietitian_home_plan_templates_shortcut'),
          icon: Icons.library_books_outlined,
          title: 'Plan templates',
          subtitle: 'Shared diet plan templates',
          onTap: () => context.push(AppRoutes.dietitianPlanTemplates),
        ),
        FitActionCard(
          key: const Key('dietitian_home_escalated_requests_shortcut'),
          icon: Icons.forum_outlined,
          title: 'Escalated requests',
          subtitle: 'Concerns referred by support staff',
          onTap: () => context.push(AppRoutes.dietitianEscalatedRequests),
        ),
        if (account?.authorization.hasPermission('manage_own_quick_replies') ==
            true)
          FitActionCard(
            key: const Key('dietitian_home_quick_replies_shortcut'),
            icon: Icons.quickreply_outlined,
            title: 'Quick replies',
            subtitle: 'Manage your saved replies',
            onTap: () => showSupportChatQuickReplies(context, account!.uid),
          ),
      ],
    );
  }
}
