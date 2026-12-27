import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/health_assessment/client_intake_form.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../viewmodel/account/own_profile_controller.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../viewmodel/client/client_engagement.dart';
import '../../../viewmodel/client/weight_history.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../../../viewmodel/packages/membership_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../../widgets/wellness_illustration.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../onboarding/widgets/onboarding_progress_panel.dart';
import '../../routes/app_routes.dart';
import '../../shared/formats.dart';
import '../../shared/role_dashboard_app_bar.dart';
import '../../shared/role_home.dart';
import '../widgets/client_bmi_check_in_card.dart';
import '../widgets/client_bottom_navigation.dart';
import '../widgets/client_engagement_sections.dart';
import '../widgets/client_quick_access.dart';

class ClientHomePage extends ConsumerWidget {
  const ClientHomePage({required this.clientId, super.key});

  final String clientId;

  /// Prefix of the top bar keys below.
  static const keyPrefix = 'client_home';
  static const notificationButtonKey = Key('${keyPrefix}_notifications');
  static const notificationBadgeKey = Key('${keyPrefix}_notifications_badge');
  static const profileButtonKey = Key('${keyPrefix}_profile');
  static const signOutButtonKey = Key('${keyPrefix}_sign_out');

  void _refreshDashboardRecords(WidgetRef ref) {
    ref.invalidate(ownConsultationsProvider(clientId));
    ref.read(membershipControllerProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final purchase = ref.watch(membershipControllerProvider).purchase;
    // The same profile request feeds the greeting; no extra load.
    final fullName = ref
        .watch(ownClientProfileProvider(clientId))
        .whenOrNull(data: (profile) => profile.fields.fullName);
    final journey = ref.watch(clientOnboardingJourneyProvider(clientId));
    final progress = journey.hasError ? null : journey.value;
    final showOnboarding =
        progress?.isComplete != true &&
        ref.watch(clientOnboardingStatusProvider(clientId)).value ==
            ClientOnboardingStatus.skipped;
    final showIntake = progress?.currentStepKey == 'intake';
    final intakeNeedsUpdate =
        progress?.currentStep?.state == OnboardingStepState.inProgress;
    final paymentComplete =
        progress?.steps.any(
          (step) =>
              step.key == 'payment' &&
              step.state == OnboardingStepState.completed,
        ) ??
        false;

    return RoleHomeScaffold(
      appBar: RoleDashboardAppBar(
        title: 'FitNep',
        keyPrefix: keyPrefix,
        // Already loaded for the greeting; no extra request.
        displayName: () => fullName,
        onNotifications: () => context.push(AppRoutes.clientNotifications),
        onProfile: () => context.push(AppRoutes.ownProfile),
      ),
      tabBar: (scrollToTop) => ClientBottomNavigation(onReselect: scrollToTop),
      onRefresh: () async {
        ref.invalidate(clientOnboardingJourneyProvider(clientId));
        ref.invalidate(clientMeasurementHistoryProvider(clientId));
        ref.invalidate(clientBmiCheckInProvider(clientId));
        ref.invalidate(clientEngagementProvider(clientId));
        _refreshDashboardRecords(ref);
        await Future.wait<Object?>([
          ref.read(clientOnboardingJourneyProvider(clientId).future),
          ref.read(clientHealthSnapshotProvider(clientId).future),
          ref.read(ownConsultationsProvider(clientId).future),
          ref.read(clientEngagementProvider(clientId).future),
        ]).then<void>((_) {}, onError: (Object _) {});
      },
      children: [
        RoleGreeting(
          name: fullName == null ? null : greetingName(fullName),
          title: 'Welcome back',
          message:
              'Your diet plan, consultations and payment updates are all in '
              'one place.',
          greetingKey: const Key('client_home_greeting'),
          scene: WellnessScene.movement,
        ),
        const SizedBox(height: AppSpacing.lg),
        _HealthSnapshot(clientId: clientId),
        ClientEngagementSections(clientId: clientId),
        ClientBmiCheckInCard(clientId: clientId, dueOnly: true),
        ClientOnboardingProgressCard(
          clientId: clientId,
          hideWhenComplete: true,
          showLoading: false,
          onRefresh: () => _refreshDashboardRecords(ref),
          onOpenIntake: paymentComplete
              ? () => context.pushNamed(AppRoutes.intakeEditorName)
              : null,
        ),
        const SizedBox(height: 16),
        ConsultationCard(clientId: clientId, hideCompleted: true),
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Quick access'),
        const SizedBox(height: 12),
        const ClientQuickAccessCarousel(),
        // The plan itself lives in My Plan. Home only counts today's
        // recorded meals and water (owner decision, 2026-12-26).
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Membership'),
        const SizedBox(height: 12),
        if (purchase != null) ...[
          FitCard(
            onTap: () => context.push(AppRoutes.clientMembership),
            child: Row(
              children: [
                const IconBadge(icon: Icons.card_membership_rounded),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        purchase.packageName,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      StatusChip(
                        label: purchase.isPending
                            ? 'Payment needed or under review'
                            : purchase.statusLabel,
                        tone: purchase.isPending
                            ? FitTone.warning
                            : purchase.isCurrent
                            ? FitTone.success
                            : FitTone.neutral,
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        const _MembershipActions(),
        if (showOnboarding) ...[
          const SizedBox(height: 12),
          FitActionCard(
            icon: Icons.monitor_weight_outlined,
            title: 'Body measurements',
            subtitle: 'Add your height and weight to see your BMI',
            onTap: () => context.pushNamed(AppRoutes.clientOnboardingName),
          ),
        ],
        if (showIntake) ...[
          const SizedBox(height: 12),
          FitActionCard(
            icon: Icons.assignment_outlined,
            tone: FitTone.warning,
            title: 'Health intake',
            subtitle: intakeNeedsUpdate
                ? 'Continue your intake form'
                : 'Start or resume your intake form',
            onTap: () => context.pushNamed(AppRoutes.intakeEditorName),
          ),
        ],
        const SizedBox(height: 12),
        FitActionCard(
          key: const Key('client_home_dietitians_link'),
          icon: Icons.groups_2_outlined,
          title: 'Our dietitians',
          subtitle: 'Meet the FitNep nutrition team',
          onTap: () => context.pushNamed(AppRoutes.dietitians),
        ),
        const SizedBox(height: 12),
        FitActionCard(
          key: const Key('client_home_staff_support_link'),
          icon: Icons.support_agent_rounded,
          title: 'Staff Support',
          subtitle: 'Chat with FitNep support staff',
          onTap: () => context.pushNamed(AppRoutes.clientStaffSupportName),
        ),
        const SizedBox(height: AppSpacing.section),
        const SectionHeader(title: 'Your FitNep updates'),
        const SizedBox(height: 12),
        const _UpdateTypesCard(),
      ],
    );
  }
}

class _MembershipActions extends StatelessWidget {
  const _MembershipActions();

  @override
  Widget build(BuildContext context) {
    return FitButtonRow(
      children: [
        OutlinedButton.icon(
          key: const Key('client_view_packages_button'),
          onPressed: () => context.push(AppRoutes.clientPackages),
          icon: const Icon(Icons.inventory_2_outlined),
          label: const Text('Packages'),
        ),
        FilledButton.icon(
          key: const Key('client_membership_button'),
          onPressed: () => context.push(AppRoutes.clientMembership),
          icon: const Icon(Icons.card_membership_rounded),
          label: const Text('Membership'),
        ),
      ],
    );
  }
}

/// The Home health overview: four cards in a responsive two-column grid,
/// for every registered client whatever their package status.
///
/// BMI and Weight use the client's newest measurements, weights from Record
/// weight included, and open the wellness page. Sleep Tracking and Steps
/// Counter have no data source yet (no device integration), so they only say
/// "Not connected": never show invented readings there. Real tracking is a
/// separate future phase.
class _HealthSnapshot extends ConsumerWidget {
  const _HealthSnapshot({required this.clientId});

  final String clientId;

  static const sleepKey = Key('client_home_sleep_tile');
  static const stepsKey = Key('client_home_steps_tile');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(clientHealthSnapshotProvider(clientId));
    final snapshot = state.value;
    final loading = state.isLoading && snapshot == null;
    // A source could not be read: values may be old and missing ones unknown.
    final incomplete =
        !loading && (state.hasError || snapshot?.mayBeOutdated == true);
    // Shown instead of a value when no measurement is available.
    final missingCaption = loading
        ? 'Loading'
        : incomplete
        ? 'Could not load. Tap to try again.'
        : 'Not recorded yet';
    final bmi = snapshot?.bmi;
    final weight = snapshot?.weightKg;
    final height = snapshot?.heightCm;
    void openWellness() => context.pushNamed(AppRoutes.clientWellnessName);
    void retry() {
      ref.invalidate(clientMeasurementHistoryProvider(clientId));
      ref.invalidate(weightHistoryProvider(clientId));
      ref.invalidate(clientOnboardingProgressProvider(clientId));
    }

    final tiles = [
      StatTile(
        key: const Key('client_home_bmi_tile'),
        icon: Icons.speed_rounded,
        label: 'BMI',
        value: bmi == null ? '—' : bmi.bmi.toStringAsFixed(1),
        caption: bmi == null
            ? missingCaption
            : incomplete
            ? 'May be out of date'
            : bmi.category == null
            ? 'Tap for details'
            : bmi.headline,
        captionMaxLines: 4,
        tone: bmi == null ? FitTone.neutral : _bmiTone(bmi.category),
        onTap: bmi != null
            ? openWellness
            : incomplete
            ? retry
            : null,
      ),
      StatTile(
        key: const Key('client_home_weight_tile'),
        icon: Icons.monitor_weight_outlined,
        label: 'Weight',
        value: weight == null ? '—' : '${formatMeasurement(weight)} kg',
        caption: weight == null
            ? missingCaption
            : snapshot!.weightPending
            ? 'Pending sync'
            : incomplete
            ? 'May be out of date'
            : height == null
            ? 'Tap for details'
            : 'Height ${formatMeasurement(height)} cm',
        captionMaxLines: 4,
        tone: weight == null ? FitTone.neutral : FitTone.info,
        onTap: weight != null
            ? openWellness
            : incomplete
            ? retry
            : () => context.pushNamed(AppRoutes.clientRecordWeightName),
      ),
      const StatTile(
        key: sleepKey,
        icon: Icons.bedtime_outlined,
        label: 'Sleep Tracking',
        value: '—',
        caption: 'Not connected',
        tone: FitTone.neutral,
      ),
      const StatTile(
        key: stepsKey,
        icon: Icons.directions_walk_rounded,
        label: 'Steps Counter',
        value: '—',
        caption: 'Not connected',
        tone: FitTone.neutral,
      ),
    ];
    return Padding(
      key: const Key('client_home_health_overview'),
      padding: const EdgeInsets.only(bottom: 16),
      child: FitTileGrid(children: tiles),
    );
  }
}

FitTone _bmiTone(BmiCategory? category) => switch (category) {
  BmiCategory.normalWeight => FitTone.success,
  BmiCategory.underweight || BmiCategory.overweight => FitTone.warning,
  BmiCategory.obesity => FitTone.danger,
  null => FitTone.brand,
};

class _UpdateTypesCard extends StatelessWidget {
  const _UpdateTypesCard();

  @override
  Widget build(BuildContext context) {
    return const FitCard(
      child: Column(
        children: [
          // Only notices the app sends to clients today.
          _UpdateTypeRow(
            icon: Icons.restaurant_menu_rounded,
            title: 'Diet plans',
            subtitle: 'When your diet plan is ready to view',
          ),
          Divider(height: 24),
          _UpdateTypeRow(
            icon: Icons.event_note_rounded,
            title: 'Consultations',
            subtitle: 'Scheduled and cancelled consultations',
          ),
          Divider(height: 24),
          _UpdateTypeRow(
            icon: Icons.assignment_outlined,
            title: 'Intake requests',
            subtitle: 'When your care team needs more intake details',
          ),
          Divider(height: 24),
          _UpdateTypeRow(
            icon: Icons.payments_outlined,
            title: 'Payments',
            subtitle: 'Payment decisions and membership updates',
          ),
        ],
      ),
    );
  }
}

class _UpdateTypeRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _UpdateTypeRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconBadge(icon: icon, size: AppSizes.badgeSmall),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 2),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}
