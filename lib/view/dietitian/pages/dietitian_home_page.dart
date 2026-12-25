import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:timeago/timeago.dart' as timeago;

import '../../follow_up_dashboard.dart';
import '../../../model/dietitians/dietitian_dashboard_summary.dart';
import '../../../model/support_chat/support_chat_escalation.dart';
import '../../../repo/follow_ups.dart';

import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary_controller.dart';
import '../../../viewmodel/dietitian/dietitian_escalated_requests_controller.dart';
import '../../../viewmodel/dietitian/dietitian_task_summary_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../../shared/role_home.dart';
import '../../support_chat/widgets/support_chat_quick_replies_sheet.dart';
import '../widgets/dietitian_bottom_navigation.dart';
import '../widgets/dietitian_work_summary.dart';

/// The dietitian's home screen, most urgent work first (US57).
///
/// Layout: greeting; Needs your attention (pending intake reviews, support
/// concerns); client follow-ups, overdue first; Your Tasks (plans to revise,
/// today's consultations, meal plans to prepare); Overview (waiting for staff,
/// assigned clients); Your work (finished today or this month); Tools. Work
/// with nothing in it is left out, and [_AllClear] replaces it only when every
/// source loaded and nothing is open. A source that failed shows "—" and Try
/// again, never "nothing to do".
///
/// It uses counts and the person's own agenda, follow-ups and open concerns,
/// so opening it never reads client health records (no per-client audit
/// entries).
class DietitianHomePage extends ConsumerStatefulWidget {
  const DietitianHomePage({super.key});

  /// Prefix of the top bar action keys.
  static const keyPrefix = 'dietitian_home';

  @override
  ConsumerState<DietitianHomePage> createState() => _DietitianHomePageState();
}

class _DietitianHomePageState extends ConsumerState<DietitianHomePage> {
  late final AppLifecycleListener _lifecycle;
  bool _retryingCounts = false;

  @override
  void initState() {
    super.initState();
    // Consent, assignment or status can change while the app is away.
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          ref.invalidate(dietitianEscalatedRequestsControllerProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Pull-to-refresh for the summary counts. A failure with no counts on
  /// screen already shows the summary error card; a failure that keeps
  /// earlier counts is reported once in a snack bar.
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

  Future<void> _retryCounts() async {
    setState(() => _retryingCounts = true);
    try {
      await ref.read(dietitianDashboardSummaryProvider.notifier).refresh();
    } catch (_) {
      // The provider keeps its error, which the error card shows again.
    } finally {
      if (mounted) setState(() => _retryingCounts = false);
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(followUpsProvider);
    ref.invalidate(dietitianConsultationsProvider);
    ref.invalidate(dietitianEscalatedRequestsControllerProvider);
    ref.invalidate(dietitianTaskSummaryProvider);
    await Future.wait([
      ref
          .read(dietitianConsultationsProvider.future)
          .then<void>((_) {}, onError: (Object _) {}),
      _refreshCounts(),
    ]);
  }

  Future<void> _openConcerns() async {
    await context.push(AppRoutes.dietitianEscalatedRequests);
    if (mounted) ref.invalidate(dietitianEscalatedRequestsControllerProvider);
  }

  @override
  Widget build(BuildContext context) {
    final summary = ref.watch(dietitianDashboardSummaryProvider);
    final agenda = ref.watch(dietitianConsultationsProvider);
    final requests = ref.watch(dietitianEscalatedRequestsControllerProvider);
    final uid = ref.watch(routeSessionProvider).value?.uid;
    final followUps = uid == null
        ? const AsyncLoading<List<FollowUpData>>()
        : ref.watch(followUpsProvider(uid));
    if (uid != null) {
      // A follow-up finished here belongs in Your work.
      ref.listen(followUpsProvider(uid), (previous, next) {
        if (previous?.value != null &&
            next.value != null &&
            previous!.value!.length != next.value!.length) {
          ref.invalidate(dietitianTaskSummaryProvider);
        }
      });
    }

    final counts = summary.value;
    final countsLoading =
        _retryingCounts || (summary.isLoading && counts == null);
    // After a failed reload an earlier list may name ended concerns.
    final concerns = requests.hasError ? null : requests.value;
    final concernsLoading = requests.isLoading && concerns == null;
    // Present only while the agenda shows its data.
    final today = agenda.whenOrNull(
      data: (items) =>
          summarizeDietitianAgenda(items, DateTime.now()).todayScheduled.length,
    );
    final mine = followUps.hasError
        ? null
        : followUps.value?.where((task) => task['can_complete'] == true).length;
    final open = [
      summary.hasError ? null : counts?.intakesToReview,
      concerns?.length,
      mine,
      counts?.plansReturned,
      today,
      counts?.plansToPrepare,
    ];
    // Unknown while any part is missing, so a failure never looks like a
    // finished day.
    final openTasks = open.contains(null)
        ? null
        : open.fold<int>(0, (total, count) => total + count!);
    final openLoading =
        countsLoading ||
        concernsLoading ||
        agenda.isLoading && today == null ||
        followUps.isLoading && mine == null;

    void openClients() => context.go(AppRoutes.assignedClients);
    final attention = [
      if (counts?.intakesToReview != 0)
        _TaskRow(
          key: const Key('dietitian_home_intake_reviews'),
          icon: Icons.assignment_late_outlined,
          title: 'Pending intake reviews',
          description: 'Submitted intake forms to review',
          count: counts?.intakesToReview,
          loading: countsLoading,
          tone: FitTone.warning,
          onTap: () => context.push(AppRoutes.dietitianIntakeReviews),
        ),
      if (concerns == null || concerns.isNotEmpty)
        _TaskRow(
          key: const Key('dietitian_home_open_concerns'),
          icon: Icons.forum_outlined,
          title: 'Support concerns',
          description: concerns == null
              ? 'Shared with you by support staff'
              : _describeConcerns(concerns),
          count: concerns?.length,
          loading: concernsLoading,
          tone: FitTone.danger,
          onTap: _openConcerns,
        ),
    ];
    final tasks = [
      if (counts?.plansReturned != 0)
        _TaskRow(
          key: const Key('dietitian_home_task_revise'),
          icon: Icons.update_rounded,
          title: 'Plans to Revise',
          description: 'Meal plans requiring revision',
          count: counts?.plansReturned,
          loading: countsLoading,
          tone: FitTone.warning,
          onTap: openClients,
        ),
      if (today != 0)
        _TaskRow(
          key: const Key('dietitian_home_task_today'),
          icon: Icons.today_rounded,
          title: "Today's consultations",
          description: 'Still scheduled for today',
          count: today,
          loading: agenda.isLoading && today == null,
          tone: FitTone.info,
          onTap: () => context.go(AppRoutes.dietitianConsultations),
        ),
      if (counts?.plansToPrepare != 0)
        _TaskRow(
          key: const Key('dietitian_home_task_prepare'),
          icon: Icons.edit_note_rounded,
          title: 'Meal Plans to Prepare',
          description: 'Assigned clients awaiting meal plans',
          count: counts?.plansToPrepare,
          loading: countsLoading,
          onTap: openClients,
        ),
    ];

    return RoleHomeScaffold(
      appBar: RoleDashboardAppBar(
        title: 'Dietitian dashboard',
        keyPrefix: DietitianHomePage.keyPrefix,
        onNotifications: () => context.push(AppRoutes.notifications),
        onProfile: () => context.go(AppRoutes.ownProfile),
      ),
      tabBar: (scrollToTop) =>
          DietitianBottomNavigation(onReselect: scrollToTop),
      onRefresh: _refresh,
      children: [
        RoleGreeting(
          name: greetingName(ownDisplayName(ref)),
          title: 'Your workspace',
          message:
              'Consultations, client intakes and meal plans for your '
              'assigned clients.',
          greetingKey: const Key('dietitian_home_greeting'),
        ),
        if (openTasks == 0) ...const [
          SizedBox(height: AppSpacing.section),
          _AllClear(),
        ],
        if (attention.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.section),
          _TaskSection(
            key: const Key('dietitian_home_attention'),
            title: 'Needs your attention',
            rows: attention,
          ),
        ],
        if (counts == null && summary.hasError && !countsLoading) ...[
          const SizedBox(height: AppSpacing.lg),
          FitCard(
            key: const Key('dietitian_home_summary_error'),
            padding: EdgeInsets.zero,
            child: FitErrorState(
              title: 'Your client figures could not be loaded',
              message: friendlyErrorMessage(
                summary.error,
                action: 'load your client figures',
              ),
              onRetry: _retryCounts,
            ),
          ),
        ],
        const FollowUpDashboard(showWhenEmpty: false),
        // The agenda feeds Today's consultations only.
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
        if (tasks.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.section),
          _TaskSection(
            key: const Key('dietitian_home_tasks'),
            title: 'Your Tasks',
            rows: tasks,
          ),
        ],
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Overview'),
        const SizedBox(height: AppSpacing.md),
        _Overview(counts: counts, loading: countsLoading),
        const SizedBox(height: AppSpacing.section),
        DietitianWorkSummary(openTasks: openTasks, openLoading: openLoading),
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Tools'),
        const SizedBox(height: AppSpacing.md),
        const _Tools(),
      ],
    );
  }
}

/// How many concerns are new or have an unread reply, and how long the first
/// has waited: never a client's name, the reason or a message. The list comes
/// from the server, which checks consent, assignment and status each time.
String _describeConcerns(List<SupportChatEscalation> open) {
  final unopened = open.where((item) => item.isNew).length;
  final replies = open.where((item) => item.hasUnreadReply).length;
  final oldest = open
      .map((item) => item.escalatedAt)
      .reduce((first, next) => next.isBefore(first) ? next : first);
  return [
    if (unopened > 0) '$unopened new',
    if (replies > 0) '$replies with an unread reply',
    'oldest shared ${timeago.format(oldest)}',
  ].join(' · ');
}

/// Shown only when every source loaded and nothing waits for the dietitian.
/// Plans waiting for staff do not count: somebody else acts on them.
class _AllClear extends StatelessWidget {
  const _AllClear();

  @override
  Widget build(BuildContext context) => const FitNotice(
    key: Key('dietitian_home_all_clear'),
    tone: FitTone.success,
    icon: Icons.task_alt_rounded,
    title: "You're all caught up",
    message:
        'No intake forms, support concerns, follow-ups, consultations or meal '
        'plans are waiting for you right now.',
  );
}

/// A titled card of [_TaskRow]s.
class _TaskSection extends StatelessWidget {
  const _TaskSection({required this.title, required this.rows, super.key});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(title: title),
      const SizedBox(height: AppSpacing.md),
      FitCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final (index, row) in rows.indexed) ...[
              if (index > 0) const Divider(height: 1),
              row,
            ],
          ],
        ),
      ),
    ],
  );
}

/// One kind of work: icon, title and description, its count on the right, and
/// the page it opens. The count is a spinner while it loads and "—" when it
/// is not available: never a made-up number.
class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.icon,
    required this.title,
    required this.description,
    required this.count,
    required this.loading,
    required this.onTap,
    this.tone = FitTone.brand,
    super.key,
  });

  final IconData icon;
  final String title;
  final String description;
  final int? count;
  final bool loading;
  final FitTone tone;
  final VoidCallback onTap;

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
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: AppSpacing.md,
            horizontal: AppSpacing.lg,
          ),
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
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

/// Figures that need nothing from the dietitian now: plans staff are
/// reviewing, and the assigned clients.
class _Overview extends StatelessWidget {
  const _Overview({required this.counts, required this.loading});

  final DietitianDashboardSummary? counts;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    StatTile figure({
      required Key key,
      required IconData icon,
      required String label,
      required int? value,
      required String caption,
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
      onTap: () => context.go(AppRoutes.assignedClients),
    );

    return FitCardStrip(
      key: const Key('dietitian_home_stats'),
      children: [
        figure(
          key: const Key('dietitian_home_review_tile'),
          icon: Icons.rate_review_outlined,
          label: 'Waiting for staff',
          value: counts?.plansAwaitingReview,
          caption: 'Plans sent for review',
          tone: FitTone.info,
        ),
        figure(
          key: const Key('dietitian_home_assigned_tile'),
          icon: Icons.people_alt_outlined,
          label: 'Assigned clients',
          value: counts?.assignedClients,
          caption: 'Currently assigned to you',
        ),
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
        FitActionCard(
          key: const Key('dietitian_home_staff_support_shortcut'),
          icon: Icons.chat_bubble_outline_rounded,
          title: 'Staff support history',
          subtitle: 'Read the concerns shared with you',
          onTap: () => context.push(AppRoutes.dietitianStaffSupport),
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
