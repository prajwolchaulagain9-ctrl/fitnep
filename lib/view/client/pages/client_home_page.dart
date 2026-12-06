import '../../../constants/app_assets.dart';
import '../../../widgets/wellness_illustration.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../authorization/pages/role_home_page.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../../model/health_assessment/client_intake.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../../onboarding/widgets/onboarding_progress_panel.dart';
import '../../../viewmodel/packages/membership_controller.dart';
import '../widgets/client_bottom_navigation.dart';
import '../widgets/today_focus_card.dart';

class ClientHomePage extends ConsumerStatefulWidget {
  static const notificationButtonKey = Key('client_notification_button');
  static const notificationBadgeKey = Key('client_notification_badge');

  const ClientHomePage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<ClientHomePage> createState() => _ClientHomePageState();
}

class _ClientHomePageState extends ConsumerState<ClientHomePage> {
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
    final clientId = widget.clientId;
    final theme = Theme.of(context);
    final unreadCount = ref.watch(unreadNotificationCountProvider);
    final purchase = ref.watch(membershipControllerProvider).purchase;
    final showOnboarding =
        ref.watch(clientOnboardingStatusProvider(clientId)).value ==
        ClientOnboardingStatus.skipped;
    final intake = ref.watch(ownClientIntakeProvider(clientId));
    final intakeError = intake.error;
    final journey = ref.watch(clientOnboardingJourneyProvider(clientId));
    ClientOnboardingStep? intakeStep;
    for (final step in journey.value?.steps ?? const <ClientOnboardingStep>[]) {
      if (step.key == 'intake') {
        intakeStep = step;
        break;
      }
    }
    // An intake that was never started, saved as a draft or returned for more
    // information must stay reachable until the tracker completes that step.
    // A successfully submitted form still hides the card even while the
    // tracker refreshes.
    final submitted =
        intake.value?.status == ClientIntakeStatus.submitted ||
        intake.value?.status == ClientIntakeStatus.reviewed;
    final intakeIncomplete =
        intakeStep != null && intakeStep.state != OnboardingStepState.completed;
    final showIntake =
        !submitted &&
        (intakeIncomplete ||
            (!intake.isLoading &&
                !intake.hasValue &&
                intakeError is ClientIntakeException &&
                intakeError.failure == ClientIntakeFailure.notFound));
    final intakeNeedsUpdate =
        !submitted &&
        (intake.value?.status == ClientIntakeStatus.informationRequested ||
            intakeStep?.state == OnboardingStepState.inProgress);

    return Scaffold(
      drawer: const RoleNavigationDrawer(),
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        titleSpacing: 16,
        title: const _ClientAppBarTitle(),
        actions: [
          IconButton(
            tooltip: 'Privacy preferences',
            onPressed: () => context.push(AppRoutes.clientPrivacyPreferences),
            icon: const Icon(Icons.privacy_tip_outlined),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Semantics(
              button: true,
              label: unreadCount > 0
                  ? 'Notifications, $unreadCount unread'
                  : 'Notifications',
              child: IconButton(
                key: ClientHomePage.notificationButtonKey,
                tooltip: 'Notifications',
                onPressed: () => context.push(AppRoutes.clientNotifications),
                icon: unreadCount > 0
                    ? Badge.count(
                        key: ClientHomePage.notificationBadgeKey,
                        count: unreadCount,
                        maxCount: 99,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        textColor: Theme.of(context).colorScheme.onPrimary,
                        child: const Icon(Icons.notifications_none_rounded),
                      )
                    : const Icon(Icons.notifications_none_rounded),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: ClientBottomNavigation(onHomePressed: _scrollToTop),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(clientOnboardingJourneyProvider(clientId));
            ref.invalidate(ownConsultationsProvider(clientId));
            try {
              await ref.read(clientOnboardingJourneyProvider(clientId).future);
              await ref.read(ownConsultationsProvider(clientId).future);
            } catch (_) {
              // The card shows its own error and retry action.
            }
          },
          child: ListView(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              const _WelcomeCard(),
              const SizedBox(height: 16),
              ClientOnboardingProgressCard(
                clientId: clientId,
                onOpenIntake: () =>
                    context.pushNamed(AppRoutes.intakeEditorName),
              ),
              const SizedBox(height: 16),
              ConsultationCard(clientId: clientId, compact: true),
              const SizedBox(height: 20),
              Semantics(
                header: true,
                child: Text(
                  'Your plan today',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 12),
              const TodayFocusCard(
                title: 'Training',
                summary: 'Strength, mobility and movement',
                photo: AppAssets.training,
                icon: Icons.fitness_center_rounded,
              ),
              const SizedBox(height: 12),
              TodayFocusCard(
                title: 'Nutrition',
                summary: 'Diet plans and meal records',
                photo: AppAssets.nutrition,
                icon: Icons.restaurant_menu_rounded,
                action: TextButton.icon(
                  onPressed: () => context.push(AppRoutes.clientRecords),
                  label: const Text('View nutrition'),
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  iconAlignment: IconAlignment.end,
                ),
              ),
              const SizedBox(height: 16),
              if (purchase != null) ...[
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.card_membership_rounded),
                    title: Text(purchase.packageName),
                    subtitle: Text(
                      purchase.isPending
                          ? 'Payment needed or under review'
                          : purchase.statusLabel,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push(AppRoutes.clientMembership),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              const _MembershipActions(),
              if (showOnboarding) ...[
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.monitor_weight_outlined),
                    title: const Text('Finish onboarding'),
                    subtitle: const Text(
                      'Add your height and weight to see your BMI',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () =>
                        context.pushNamed(AppRoutes.clientOnboardingName),
                  ),
                ),
              ],
              if (showIntake) ...[
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.assignment_outlined),
                    title: const Text('Health intake'),
                    subtitle: Text(
                      intakeNeedsUpdate
                          ? 'Continue your intake form'
                          : 'Start or resume your intake form',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.pushNamed(AppRoutes.intakeEditorName),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Text(
                'Your FitNep updates',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              const _UpdateTypesCard(),
            ],
          ),
        ),
      ),
    );
  }
}

class _MembershipActions extends StatelessWidget {
  const _MembershipActions();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('client_view_packages_button'),
            onPressed: () => context.push(AppRoutes.clientPackages),
            icon: const Icon(Icons.inventory_2_outlined),
            label: const Text('Packages'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            key: const Key('client_membership_button'),
            onPressed: () => context.push(AppRoutes.clientMembership),
            icon: const Icon(Icons.card_membership_rounded),
            label: const Text('Membership'),
          ),
        ),
      ],
    );
  }
}

class _ClientAppBarTitle extends StatelessWidget {
  const _ClientAppBarTitle();

  @override
  Widget build(BuildContext context) {
    return const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FitNepWordmark(width: 32),
        SizedBox(width: 9),
        Flexible(
          child: Text('FitNEP', maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard();
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Welcome back',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const WellnessIllustration(
                scene: WellnessScene.movement,
                size: 86,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Your diet plan, messages, tasks, and payment updates are all in one place.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onPrimaryContainer,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _UpdateTypesCard extends StatelessWidget {
  const _UpdateTypesCard();

  @override
  Widget build(BuildContext context) {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          children: [
            _UpdateTypeRow(
              icon: Icons.restaurant_menu_rounded,
              title: 'Diet plans',
              subtitle: 'Plan assignments and nutrition updates',
            ),
            Divider(height: 25),
            _UpdateTypeRow(
              icon: Icons.chat_bubble_outline_rounded,
              title: 'Messages',
              subtitle: 'New conversations from your care team',
            ),
            Divider(height: 25),
            _UpdateTypeRow(
              icon: Icons.task_alt_rounded,
              title: 'Tasks',
              subtitle: 'Activities assigned by your dietitian',
            ),
            Divider(height: 25),
            _UpdateTypeRow(
              icon: Icons.payments_outlined,
              title: 'Payments',
              subtitle: 'Payment submissions and decisions',
            ),
          ],
        ),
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
        SizedBox(
          width: 36,
          child: Icon(icon, color: Theme.of(context).colorScheme.primary),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}
