import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/consultations/consultation.dart';
import '../../../repo/shared/friendly_error.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../consultations/widgets/consultation_details_view.dart';
import '../../routes/app_routes.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../widgets/dietitian_bottom_navigation.dart';
import '../../../viewmodel/account/own_profile_controller.dart';

/// The dietitian's home screen. It only uses the consultation agenda, so
/// opening it never reads client health records (no extra audit entries).
///
/// D2a layout: greeting, the two real consultation figures (today and this
/// week), Clients and Agenda quick actions, today's agenda and Tools (Meal
/// library, Exchange lists). Plans, Chat and client or plan counts need
/// backend work and are deliberately absent (deferred, D3).
class DietitianHomePage extends ConsumerStatefulWidget {
  const DietitianHomePage({super.key});

  /// Prefix of the top bar keys: `dietitian_home_notifications`,
  /// `dietitian_home_notifications_badge` and `dietitian_home_profile`.
  static const keyPrefix = 'dietitian_home';

  @override
  ConsumerState<DietitianHomePage> createState() => _DietitianHomePageState();
}

class _DietitianHomePageState extends ConsumerState<DietitianHomePage> {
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
    final agenda = ref.watch(dietitianConsultationsProvider);
    // One summary for the stats and the agenda list, present only when the
    // agenda shows its data (not while loading or after an error).
    final summary = agenda.whenOrNull(
      data: (items) => summarizeDietitianAgenda(items, DateTime.now()),
    );
    final name = dietitianFirstName(ownDisplayName(ref));
    return Scaffold(
      // D1: bell and avatar; Appearance and sign-out are in Profile.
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
            await ref
                .read(dietitianConsultationsProvider.future)
                .then<void>((_) {}, onError: (Object _) {});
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
                  ...agenda.when(
                    loading: () => const [
                      FitLoadingState(
                        key: Key('dietitian_home_agenda_loading'),
                        label: 'Loading your agenda',
                      ),
                    ],
                    error: (error, _) => [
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
                    data: (_) => [_AgendaStats(summary: summary!)],
                  ),
                  const SizedBox(height: 20),
                  const SectionHeader(title: 'Quick actions'),
                  const SizedBox(height: 12),
                  const _QuickActions(),
                  if (summary != null) ...[
                    const SizedBox(height: 20),
                    ..._agenda(context, summary),
                  ],
                  const SizedBox(height: 8),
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

  List<Widget> _agenda(BuildContext context, DietitianAgendaSummary summary) {
    final theme = Theme.of(context);
    return [
      SectionHeader(
        title: "Today's agenda",
        actionLabel: 'View all',
        onAction: () => context.go(AppRoutes.dietitianConsultations),
      ),
      const SizedBox(height: 12),
      if (summary.today.isEmpty)
        FitCard(
          key: const Key('dietitian_home_no_consultations'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const IconBadge(
                icon: Icons.event_available_outlined,
                tone: FitTone.neutral,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No consultations today',
                      style: theme.textTheme.titleMedium,
                    ),
                    if (summary.nextUpcoming case final next?) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Next: ${_when(context, next)} with '
                        '${next.clientName ?? 'a client'}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        )
      else
        for (final consultation in summary.today)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _TodayConsultation(consultation: consultation),
          ),
    ];
  }

  static String _when(BuildContext context, Consultation consultation) {
    final localizations = MaterialLocalizations.of(context);
    final at = consultation.nepalScheduledAt;
    return '${localizations.formatMediumDate(at)}, '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(at))}';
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

class _TodayConsultation extends StatelessWidget {
  const _TodayConsultation({required this.consultation});

  final Consultation consultation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      onTap: () => context.pushNamed(
        AppRoutes.consultationDetailsName,
        pathParameters: {'id': consultation.id},
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconBadge(icon: Icons.event_note_outlined, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  consultation.clientName ?? 'Client',
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: ConsultationStatusChip(
                  status: consultation.status,
                  upcoming: consultation.isUpcoming,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ConsultationDetailsView(consultation: consultation),
        ],
      ),
    );
  }
}

/// The two consultation figures the agenda really provides, in one compact
/// card: side by side, or stacked when large text needs the room. Both
/// open the Agenda tab.
class _AgendaStats extends StatelessWidget {
  const _AgendaStats({required this.summary});

  final DietitianAgendaSummary summary;

  @override
  Widget build(BuildContext context) {
    final scheduledToday = summary.todayScheduled.length;
    void openAgenda() => context.go(AppRoutes.dietitianConsultations);
    final today = _StatCell(
      key: const Key('dietitian_home_today_tile'),
      icon: Icons.today_rounded,
      label: "Today's consultations",
      value: '${summary.today.length}',
      caption: scheduledToday == 1
          ? '1 still scheduled'
          : '$scheduledToday still scheduled',
      onTap: openAgenda,
    );
    final week = _StatCell(
      key: const Key('dietitian_home_week_tile'),
      icon: Icons.date_range_rounded,
      label: 'This week',
      value: '${summary.thisWeekCount}',
      caption: 'Sunday to Saturday',
      tone: FitTone.info,
      onTap: openAgenda,
    );
    return FitCard(
      key: const Key('dietitian_home_stats'),
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          if (constraints.maxWidth < 260 * textScale.clamp(1, 2)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [today, const Divider(height: 1), week],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: today),
                const VerticalDivider(width: 1),
                Expanded(child: week),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({
    required this.icon,
    required this.label,
    required this.value,
    required this.caption,
    required this.onTap,
    this.tone = FitTone.brand,
    super.key,
  });

  final IconData icon;
  final String label;
  final String value;
  final String caption;
  final VoidCallback onTap;
  final FitTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      label: '$label, $value, $caption',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconBadge(icon: icon, tone: tone, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(color: muted),
                    ),
                    Text(caption, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Clients and Agenda, the two workspace actions that exist today. Plans
/// and Chat (in the overview) need backend work first and are not shown.
class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final clients = _QuickAction(
      key: const Key('dietitian_home_clients_action'),
      icon: Icons.people_outline_rounded,
      label: 'Clients',
      onTap: () => context.go(AppRoutes.assignedClients),
    );
    final agenda = _QuickAction(
      key: const Key('dietitian_home_agenda_action'),
      icon: Icons.event_note_outlined,
      label: 'Agenda',
      onTap: () => context.go(AppRoutes.dietitianConsultations),
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: clients),
          const SizedBox(width: 12),
          Expanded(child: agenda),
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FitCard(
      onTap: onTap,
      semanticLabel: label,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconBadge(icon: icon),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall,
          ),
        ],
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
      ],
    );
  }
}
