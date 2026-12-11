import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/consultations/consultation.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/dietitian/dietitian_dashboard_summary.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../authentication/widgets/dashboard_sign_out_button.dart';
import '../../authorization/pages/role_home_page.dart';
import '../../consultations/widgets/consultation_details_view.dart';
import '../../routes/app_routes.dart';
import '../widgets/dietitian_bottom_navigation.dart';
import '../../../viewmodel/account/own_profile_controller.dart';

/// The dietitian's home screen. It only uses the consultation agenda, so
/// opening it never reads client health records (no extra audit entries).
class DietitianHomePage extends ConsumerStatefulWidget {
  const DietitianHomePage({super.key});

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
    final name = dietitianFirstName(ownDisplayName(ref));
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
                'Dietitian dashboard',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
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
                      Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ],
                    error: (error, _) => [
                      FitCard(
                        key: const Key('dietitian_home_agenda_error'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Your agenda could not be loaded.'),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () => ref.invalidate(
                                dietitianConsultationsProvider,
                              ),
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    ],
                    data: (items) => _agenda(
                      context,
                      summarizeDietitianAgenda(items, DateTime.now()),
                    ),
                  ),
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

  List<Widget> _agenda(BuildContext context, DietitianAgendaSummary summary) {
    final theme = Theme.of(context);
    final scheduledToday = summary.todayScheduled.length;
    final tiles = [
      StatTile(
        key: const Key('dietitian_home_today_tile'),
        icon: Icons.today_rounded,
        label: 'Today',
        value: '${summary.today.length}',
        caption: scheduledToday == 1
            ? '1 still scheduled'
            : '$scheduledToday still scheduled',
        onTap: () => context.go(AppRoutes.dietitianConsultations),
      ),
      StatTile(
        key: const Key('dietitian_home_week_tile'),
        icon: Icons.date_range_rounded,
        label: 'This week',
        value: '${summary.thisWeekCount}',
        caption: 'Sunday to Saturday',
        tone: FitTone.info,
        onTap: () => context.go(AppRoutes.dietitianConsultations),
      ),
    ];
    return [
      LayoutBuilder(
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
      ),
      const SizedBox(height: 20),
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

class _Shortcuts extends StatelessWidget {
  const _Shortcuts();

  @override
  Widget build(BuildContext context) {
    Widget shortcut({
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
        shortcut(
          key: const Key('dietitian_home_clients_shortcut'),
          icon: Icons.people_outline_rounded,
          title: 'Assigned clients',
          subtitle: 'Intakes, records and meal plans',
          onTap: () => context.go(AppRoutes.assignedClients),
        ),
        shortcut(
          key: const Key('dietitian_home_agenda_shortcut'),
          icon: Icons.event_note_outlined,
          title: 'Consultation agenda',
          subtitle: 'Upcoming, completed and cancelled',
          onTap: () => context.go(AppRoutes.dietitianConsultations),
        ),
        shortcut(
          key: const Key('dietitian_home_meal_library_shortcut'),
          icon: Icons.menu_book_outlined,
          title: 'Meal library',
          subtitle: 'Your saved, reusable meals',
          onTap: () => context.push(AppRoutes.dietitianMealLibrary),
        ),
        shortcut(
          key: const Key('dietitian_home_exchange_lists_shortcut'),
          icon: Icons.swap_horiz,
          title: 'Exchange lists',
          subtitle: 'Food alternatives you choose',
          onTap: () => context.push(AppRoutes.dietitianExchangeLists),
        ),
        shortcut(
          key: const Key('dietitian_home_notifications_shortcut'),
          icon: Icons.notifications_none_rounded,
          title: 'Notifications',
          subtitle: 'Assignments, intakes and plan updates',
          onTap: () => context.go(AppRoutes.notifications),
        ),
      ],
    );
  }
}
