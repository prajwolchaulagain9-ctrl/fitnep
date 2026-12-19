import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../routes/app_routes.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../widgets/dietitian_bottom_navigation.dart';
import '../../../viewmodel/account/own_profile_controller.dart';

/// The dietitian's home screen. It uses only the consultation agenda and the
/// count-only dashboard summary, so opening it never reads client health
/// records (no per-client audit entries).
///
/// Layout (D2a, D2b): greeting; one swipeable row of four cards (Assigned
/// clients and Pending clients from the dashboard summary, Today's
/// consultations from the agenda, and New messages as a "Coming soon"
/// placeholder with no count); Your Tasks (Meal Plans to Prepare and Plans
/// to Revise, from the dashboard summary); Tools (Meal library, Exchange
/// lists). Clients and Agenda are reached from the bottom tabs.
/// Plans and Chat have no backend source and are absent.
class DietitianHomePage extends ConsumerStatefulWidget {
  const DietitianHomePage({super.key});

  /// Prefix of the top bar action keys.
  static const keyPrefix = 'dietitian_home';

  @override
  ConsumerState<DietitianHomePage> createState() => _DietitianHomePageState();
}

class _DietitianHomePageState extends ConsumerState<DietitianHomePage> {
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

  /// Pull-to-refresh for the summary figures and Your Tasks counts. A failure with no counts
  /// on screen already shows the summary error card; a failure that keeps
  /// earlier counts is reported once in a snack bar.
  Future<void> _refreshCounts() async {
    final hadCounts = ref.read(dietitianDashboardSummaryProvider).hasValue;
    try {
      await ref.read(dietitianDashboardSummaryProvider.notifier).refresh();
    } catch (error) {
      if (!hadCounts || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            friendlyErrorMessage(error, action: 'refresh your client figures'),
          ),
        ),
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
    final name = dietitianFirstName(ownDisplayName(ref));
    return Scaffold(
      appBar: RoleDashboardAppBar(
        title: 'Dietitian dashboard',
        keyPrefix: DietitianHomePage.keyPrefix,
        onNotifications: () => context.push(AppRoutes.notifications),
        onProfile: () => context.go(AppRoutes.ownProfile),
      ),
      bottomNavigationBar: DietitianBottomNavigation(onReselect: _scrollToTop),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(dietitianConsultationsProvider);
            await Future.wait([
              ref
                  .read(dietitianConsultationsProvider.future)
                  .then<void>((_) {}, onError: (Object _) {}),
              _refreshCounts(),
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
                  _DashboardStats(
                    agenda: summary,
                    agendaLoading: agenda.isLoading,
                  ),
                  // The agenda feeds Today's consultations only; its card
                  // shows the loading spinner, and a failure adds Try again.
                  ...agenda.maybeWhen(
                    error: (error, _) => [
                      const SizedBox(height: 16),
                      FitCard(
                        key: const Key('dietitian_home_agenda_error'),
                        padding: EdgeInsets.zero,
                        child: FitErrorState(
                          title: 'Your agenda could not be loaded',
                          message: friendlyErrorMessage(
                            error,
                            action: 'load your agenda',
                          ),
                          onRetry: () =>
                              ref.invalidate(dietitianConsultationsProvider),
                        ),
                      ),
                    ],
                    orElse: () => const [],
                  ),
                  const SizedBox(height: _sectionGap),
                  const _YourTasks(),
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
                  key: const Key('dietitian_home_greeting'),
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
                  'Consultations, client intakes and meal plans for your '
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
        const SizedBox(height: 12),
        FitCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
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
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            IconBadge(icon: icon, tone: tone, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (loading)
              const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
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

/// The Home cards in one horizontally scrolling row of fixed-width cards
/// (wider with large text, never shrunk to fit): three real figures and
/// the New messages placeholder.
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

  /// Card width at normal text size.
  static const cardWidth = 148.0;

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

    final cards = [
      _StatCard(
        key: const Key('dietitian_home_assigned_tile'),
        icon: Icons.people_alt_outlined,
        label: 'Assigned clients',
        value: summary?.assignedClients,
        loading: countsLoading,
        caption: 'Currently assigned to you',
        onTap: openClients,
      ),
      _StatCard(
        key: const Key('dietitian_home_review_tile'),
        icon: Icons.rate_review_outlined,
        label: 'Pending clients',
        value: summary?.plansAwaitingReview,
        loading: countsLoading,
        caption: 'Awaiting diet-plan review',
        tone: FitTone.info,
        onTap: openClients,
      ),
      _StatCard(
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
      const _ComingSoonCard(
        key: Key('dietitian_home_messages_tile'),
        icon: Icons.chat_bubble_outline_rounded,
        label: 'New messages',
      ),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          key: const Key('dietitian_home_stats'),
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                for (final card in cards)
                  SizedBox(
                    width: _DashboardStats.cardWidth * scale,
                    child: card,
                  ),
              ],
            ),
          ),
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

/// A feature that is not available yet: icon, "Coming soon" where a count
/// would be, and its label. It has no number, badge or destination and
/// sends no request (New messages waits for the Support Chat work).
class _ComingSoonCard extends StatelessWidget {
  const _ComingSoonCard({required this.icon, required this.label, super.key});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final valueHeight =
        (theme.textTheme.headlineSmall?.fontSize ?? 24) *
        (theme.textTheme.headlineSmall?.height ?? 1.3);
    return FitCard(
      semanticLabel: '$label, coming soon',
      padding: const EdgeInsets.all(14),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconBadge(icon: icon, tone: FitTone.neutral, size: 36),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: MediaQuery.textScalerOf(context).scale(valueHeight),
              ),
              child: Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 16, color: muted),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Coming soon',
                      style: theme.textTheme.titleSmall?.copyWith(color: muted),
                    ),
                  ),
                ],
              ),
            ),
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// One Home figure: icon, value, label and caption. While [loading] the
/// value is a small spinner; without a value it is "—", "Not available".
class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.loading,
    required this.caption,
    required this.onTap,
    this.tone = FitTone.brand,
    super.key,
  });

  final IconData icon;
  final String label;
  final int? value;
  final bool loading;
  final String caption;
  final VoidCallback onTap;
  final FitTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final valueStyle = theme.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final description = loading
        ? 'loading'
        : value == null
        ? 'not available'
        : '$value, $caption';
    final shownCaption = loading
        ? 'Loading'
        : value == null
        ? 'Not available'
        : caption;
    return FitCard(
      onTap: onTap,
      semanticLabel: '$label, $description',
      padding: const EdgeInsets.all(14),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconBadge(icon: icon, tone: tone, size: 36),
            const SizedBox(height: 10),
            if (loading)
              SizedBox(
                height: (valueStyle?.fontSize ?? 24) * 1.3,
                child: const Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              )
            else
              Text(value == null ? '—' : '$value', style: valueStyle),
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(color: muted),
            ),
            const SizedBox(height: 2),
            Text(shownCaption, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// The dietitian's own working tools.
class _Tools extends StatelessWidget {
  const _Tools();

  @override
  Widget build(BuildContext context) {
    Widget tool({
      required Key key,
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FitCard(
        key: key,
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: IconBadge(icon: icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      ),
    );

    return Column(
      children: [
        tool(
          key: const Key('dietitian_home_meal_library_shortcut'),
          icon: Icons.menu_book_outlined,
          title: 'Meal library',
          subtitle: 'Your saved, reusable meals',
          onTap: () => context.push(AppRoutes.dietitianMealLibrary),
        ),
        tool(
          key: const Key('dietitian_home_exchange_lists_shortcut'),
          icon: Icons.swap_horiz,
          title: 'Exchange lists',
          subtitle: 'Food alternatives you choose',
          onTap: () => context.push(AppRoutes.dietitianExchangeLists),
        ),
        tool(
          key: const Key('dietitian_home_plan_templates_shortcut'),
          icon: Icons.library_books_outlined,
          title: 'Plan templates',
          subtitle: 'Shared diet plan templates',
          onTap: () => context.push(AppRoutes.dietitianPlanTemplates),
        ),
      ],
    );
  }
}
