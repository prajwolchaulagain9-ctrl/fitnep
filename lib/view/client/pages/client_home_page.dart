import '../../../constants/app_assets.dart';
import '../../../widgets/wellness_illustration.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../account/widgets/profile_avatar_button.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../../onboarding/widgets/onboarding_progress_panel.dart';
import '../../../viewmodel/packages/membership_controller.dart';
import '../widgets/client_bottom_navigation.dart';
import '../widgets/client_dashboard_cards.dart';
import '../widgets/client_quick_access.dart';
import '../widgets/today_focus_card.dart';
import '../../../model/health_assessment/client_intake_form.dart';
import '../../../viewmodel/client/client_dashboard_providers.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class ClientHomePage extends ConsumerStatefulWidget {
  static const notificationButtonKey = Key('client_notification_button');
  static const notificationBadgeKey = Key('client_notification_badge');
  static const profileButtonKey = Key('client_profile_button');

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

  /// Content is at most [_maxContentWidth] wide and centred on wide screens.
  static const _maxContentWidth = 720.0;

  static EdgeInsets _contentPadding(double width) {
    final side = width > _maxContentWidth + 32
        ? (width - _maxContentWidth) / 2
        : 16.0;
    return EdgeInsets.fromLTRB(side, 12, side, 24);
  }

  void _refreshDashboardRecords() {
    ref.invalidate(ownConsultationsProvider(widget.clientId));
    ref.read(membershipControllerProvider.notifier).refresh();
  }

  @override
  Widget build(BuildContext context) {
    final clientId = widget.clientId;
    final theme = Theme.of(context);
    final unreadCount = ref.watch(unreadNotificationCountProvider);
    final purchase = ref.watch(membershipControllerProvider).purchase;
    // The same profile request feeds the greeting; no extra load.
    final fullName = ref
        .watch(ownClientProfileProvider(clientId))
        .whenOrNull(data: (profile) => profile.fields.fullName);
    final showOnboarding =
        ref.watch(clientOnboardingStatusProvider(clientId)).value ==
        ClientOnboardingStatus.skipped;
    final journey = ref.watch(clientOnboardingJourneyProvider(clientId));
    final progress = journey.hasError ? null : journey.value;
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

    // Privacy preferences, appearance and sign-out live in Profile, which
    // opens from the avatar; the client Home has no side menu.
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        titleSpacing: 16,
        automaticallyImplyLeading: false,
        title: const _ClientAppBarTitle(),
        actions: [
          // The tooltip carries the unread count, so screen readers and
          // long-press both announce it.
          IconButton(
            key: ClientHomePage.notificationButtonKey,
            tooltip: unreadCount > 0
                ? 'Notifications, $unreadCount unread'
                : 'Notifications',
            onPressed: () => context.push(AppRoutes.clientNotifications),
            icon: unreadCount > 0
                ? Badge.count(
                    key: ClientHomePage.notificationBadgeKey,
                    count: unreadCount,
                    maxCount: 99,
                    backgroundColor: theme.colorScheme.primary,
                    textColor: theme.colorScheme.onPrimary,
                    child: const Icon(Icons.notifications_none_rounded),
                  )
                : const Icon(Icons.notifications_none_rounded),
          ),
          ProfileAvatarButton(
            key: ClientHomePage.profileButtonKey,
            name: fullName,
            onPressed: () => context.push(AppRoutes.ownProfile),
          ),
          const SizedBox(width: 8),
        ],
      ),
      bottomNavigationBar: ClientBottomNavigation(onReselect: _scrollToTop),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(clientOnboardingJourneyProvider(clientId));
            _refreshDashboardRecords();
            await Future.wait<Object?>([
              ref.read(clientOnboardingJourneyProvider(clientId).future),
              ref.read(ownConsultationsProvider(clientId).future),
            ]).then<void>((_) {}, onError: (Object _) {});
          },
          child: ListView(
            controller: _scrollController,
            // Pull-to-refresh works even when the content is shorter than
            // the screen.
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _contentPadding(MediaQuery.sizeOf(context).width),
            children: [
              _WelcomeCard(clientId: clientId),
              const SizedBox(height: 16),
              _HealthSnapshot(clientId: clientId),
              ClientOnboardingProgressCard(
                clientId: clientId,
                onRefresh: _refreshDashboardRecords,
                onOpenIntake: paymentComplete
                    ? () => context.pushNamed(AppRoutes.intakeEditorName)
                    : null,
              ),
              const SizedBox(height: 16),
              ConsultationCard(clientId: clientId, compact: true),
              const SizedBox(height: 20),
              const SectionHeader(title: 'Quick access'),
              const SizedBox(height: 12),
              const ClientQuickAccessCarousel(),
              const SizedBox(height: 20),
              const SectionHeader(title: 'Your plan today'),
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
              const SizedBox(height: 12),
              ClientMealsShortcut(
                onTap: () => context.push(AppRoutes.clientMeals),
              ),
              const SizedBox(height: 16),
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
                            const SizedBox(height: 6),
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
                FitCard(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: const IconBadge(
                      icon: Icons.monitor_weight_outlined,
                    ),
                    title: const Text('Body measurements'),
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
                FitCard(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: const IconBadge(
                      icon: Icons.assignment_outlined,
                      tone: FitTone.warning,
                    ),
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
              const SizedBox(height: 12),
              FitCard(
                key: const Key('client_home_dietitians_link'),
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const IconBadge(icon: Icons.groups_2_outlined),
                  title: const Text('Our dietitians'),
                  subtitle: const Text('Meet the FitNep nutrition team'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.pushNamed(AppRoutes.dietitians),
                ),
              ),
              const SizedBox(height: 20),
              const SectionHeader(title: 'Your FitNep updates'),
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
    // Scales down instead of clipping on narrow screens or large text.
    return const FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FitNepWordmark(width: 32),
          SizedBox(width: 9),
          Text('FitNep', maxLines: 1),
        ],
      ),
    );
  }
}

class _WelcomeCard extends ConsumerWidget {
  const _WelcomeCard({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = ref
        .watch(ownClientProfileProvider(clientId))
        .whenOrNull(data: (profile) => firstNameOf(profile.fields.fullName));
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
                  key: const Key('client_home_greeting'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Welcome back',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Your diet plan, consultations and payment updates are all '
                  'in one place.',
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
            child: WellnessIllustration(
              scene: WellnessScene.movement,
              size: 80,
            ),
          ),
        ],
      ),
    );
  }
}

/// BMI and weight recorded during setup, linking to the wellness page.
class _HealthSnapshot extends ConsumerWidget {
  const _HealthSnapshot({required this.clientId});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(clientHealthSnapshotProvider(clientId)).value;
    if (snapshot == null || !snapshot.hasMeasurements) {
      return const SizedBox.shrink();
    }
    final bmi = snapshot.bmi;
    void openWellness() => context.pushNamed(AppRoutes.clientWellnessName);
    final tiles = [
      StatTile(
        key: const Key('client_home_bmi_tile'),
        icon: Icons.speed_rounded,
        label: 'BMI',
        value: bmi == null ? '—' : bmi.bmi.toStringAsFixed(1),
        caption: bmi?.category == null ? 'Tap for details' : bmi!.headline,
        tone: _bmiTone(bmi?.category),
        onTap: openWellness,
      ),
      StatTile(
        key: const Key('client_home_weight_tile'),
        icon: Icons.monitor_weight_outlined,
        label: 'Weight',
        value: '${_trim(snapshot.weightKg!)} kg',
        caption: 'Height ${_trim(snapshot.heightCm!)} cm',
        tone: FitTone.info,
        onTap: openWellness,
      ),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LayoutBuilder(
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
    );
  }
}

FitTone _bmiTone(BmiCategory? category) => switch (category) {
  BmiCategory.normalWeight => FitTone.success,
  BmiCategory.underweight || BmiCategory.overweight => FitTone.warning,
  BmiCategory.obesity => FitTone.danger,
  null => FitTone.brand,
};

String _trim(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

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
          Divider(height: 25),
          _UpdateTypeRow(
            icon: Icons.event_note_rounded,
            title: 'Consultations',
            subtitle: 'Scheduled and cancelled consultations',
          ),
          Divider(height: 25),
          _UpdateTypeRow(
            icon: Icons.assignment_outlined,
            title: 'Intake requests',
            subtitle: 'When your care team needs more intake details',
          ),
          Divider(height: 25),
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
        IconBadge(icon: icon, size: 36),
        const SizedBox(width: 12),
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
