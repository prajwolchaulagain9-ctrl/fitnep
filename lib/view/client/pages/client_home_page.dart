import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../model/health_assessment/client_intake.dart';
import '../../../model/onboarding/client_onboarding_status.dart';
import '../../../model/onboarding/onboarding_journey.dart';
import '../../../model/packages/package_purchase_entity.dart';
import '../../../repo/health_assessment/client_intake_remote_datasource.dart';
import '../../../viewmodel/authentication/authentication_controller.dart';
import '../../../viewmodel/authorization/account_session.dart';
import '../../../viewmodel/client/client_daily_meals.dart';
import '../../../viewmodel/consultations/consultation_controller.dart';
import '../../../viewmodel/health_assessment/client_intake_controller.dart';
import '../../../viewmodel/notifications/notification_controller.dart';
import '../../../viewmodel/onboarding/client_onboarding_providers.dart';
import '../../../viewmodel/packages/membership_controller.dart';
import '../../../widgets/fitnep_wordmark.dart';
import '../../authorization/pages/role_home_page.dart';
import '../../consultations/widgets/consultation_card.dart';
import '../../onboarding/widgets/onboarding_progress_panel.dart';
import '../../routes/app_routes.dart';
import '../widgets/client_bottom_navigation.dart';
import '../widgets/client_dashboard_cards.dart';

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
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (ModalRoute.isCurrentOf(context) ?? true) {
          ref.invalidate(clientDailyMealsProvider(widget.clientId));
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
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

  Future<void> _refresh() async {
    final clientId = widget.clientId;
    ref.invalidate(clientOnboardingProgressProvider(clientId));
    await Future.wait<void>([
      _refreshData(clientOnboardingJourneyProvider(clientId)),
      _refreshData(ownConsultationsProvider(clientId)),
      _refreshData(clientDailyMealsProvider(clientId)),
    ]);
  }

  Future<void> _refreshData<T>(FutureProvider<T> provider) async {
    ref.invalidate(provider);
    try {
      await ref.read(provider.future);
    } catch (_) {
      // Individual cards manage their loading and error states.
    }
  }

  Future<void> _logout() async {
    final success = await ref
        .read(authenticationControllerProvider.notifier)
        .signOut();
    if (!mounted) return;
    if (success) {
      context.go(AppRoutes.loginPath);
    } else if (ref.read(authenticationControllerProvider).errorMessage
        case final error?) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final clientId = widget.clientId;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final headerColor = dark ? colors.primaryContainer : colors.primary;
    final headerInk = dark ? colors.onPrimaryContainer : colors.onPrimary;
    final overlay =
        theme.appBarTheme.systemOverlayStyle ??
        (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark);
    final account = ref.watch(accountSessionProvider).value;
    final name = account?.id == clientId ? account?.fullName.trim() : null;
    final firstName = name == null || name.isEmpty
        ? null
        : name.split(RegExp(r'\s+')).first;
    final progress = ref
        .watch(clientOnboardingProgressProvider(clientId))
        .value;
    final weight = progress?.weightKg;
    final formattedWeight = weight != null && weight.isFinite && weight > 0
        ? '${NumberFormat('0.#', Localizations.localeOf(context).toString()).format(weight)} kg'
        : null;
    final unreadCount = ref.watch(unreadNotificationCountProvider);
    final signingOut = ref.watch(authenticationControllerProvider).isLoading;
    final purchase = ref.watch(membershipControllerProvider).purchase;
    final showOnboarding = progress?.status == ClientOnboardingStatus.skipped;
    final intake = ref.watch(ownClientIntakeProvider(clientId));
    final intakeError = intake.error;
    final journey = ref.watch(clientOnboardingJourneyProvider(clientId));
    final intakeStep = journey.value?.steps
        .where((step) => step.key == 'intake')
        .firstOrNull;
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

    void openIntake() => context.pushNamed(AppRoutes.intakeEditorName);

    return Scaffold(
      drawer: const RoleNavigationDrawer(),
      appBar: AppBar(
        titleSpacing: 4,
        backgroundColor: headerColor,
        foregroundColor: headerInk,
        titleTextStyle:
            (theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleLarge)
                ?.copyWith(color: headerInk),
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: overlay.copyWith(
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
        ),
        title: const _ClientAppBarTitle(),
        actions: [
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
                    backgroundColor: headerInk,
                    textColor: headerColor,
                    child: const Icon(Icons.notifications_none_rounded),
                  )
                : const Icon(Icons.notifications_none_rounded),
          ),
          IconButton(
            tooltip: 'My profile',
            onPressed: () => context.push(AppRoutes.ownProfile),
            icon: const Icon(Icons.person_outline_rounded),
          ),
          IconButton(
            tooltip: 'Logout',
            onPressed: signingOut ? null : _logout,
            icon: const Icon(Icons.logout_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      bottomNavigationBar: ClientBottomNavigation(onHomePressed: _scrollToTop),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              ColoredBox(
                color: headerColor,
                child: _DashboardWidth(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            firstName == null
                                ? 'Welcome back'
                                : 'Hi, $firstName!',
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: headerInk,
                            ),
                          ),
                        ),
                        Text(
                          'Your meals, progress and care team in one place.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: headerInk,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 24,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: headerColor,
                        borderRadius: const BorderRadius.vertical(
                          bottom: Radius.circular(24),
                        ),
                      ),
                    ),
                  ),
                  _DashboardWidth(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: ClientActivityCard(
                        clientId: clientId,
                        weight: formattedWeight,
                        onOpenWeightHistory: () =>
                            context.push(AppRoutes.clientWeightHistory),
                        onOpenNutrition: () =>
                            context.push(AppRoutes.clientRecords),
                        onOpenMeals: () => context.push(AppRoutes.clientMeals),
                      ),
                    ),
                  ),
                ],
              ),
              _DashboardWidth(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      const ClientHydrationPreview(),
                      if (showOnboarding || showIntake)
                        _HealthAssessmentCard(
                          showOnboarding: showOnboarding,
                          showIntake: showIntake,
                          intakeNeedsUpdate: intakeNeedsUpdate,
                          onOpenIntake: openIntake,
                        ),
                      const ClientNutritionTip(),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 10,
                        children: [
                          const ClientDashboardSectionTitle('Your care team'),
                          ClientOnboardingProgressCard(
                            clientId: clientId,
                            compact: true,
                            onOpenIntake: openIntake,
                          ),
                          ConsultationCard(clientId: clientId, compact: true),
                        ],
                      ),
                      _ProgramCard(purchase: purchase),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardWidth extends StatelessWidget {
  const _DashboardWidth({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

class _ClientAppBarTitle extends StatelessWidget {
  const _ClientAppBarTitle();

  @override
  Widget build(BuildContext context) => const FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [FitNepWordmark(width: 30), Text('FitNEP')],
    ),
  );
}

class _HealthAssessmentCard extends StatelessWidget {
  const _HealthAssessmentCard({
    required this.showOnboarding,
    required this.showIntake,
    required this.intakeNeedsUpdate,
    required this.onOpenIntake,
  });

  final bool showOnboarding;
  final bool showIntake;
  final bool intakeNeedsUpdate;
  final VoidCallback onOpenIntake;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: ClientDashboardSectionTitle('Health assessment'),
          ),
          if (showOnboarding)
            ListTile(
              leading: const Icon(Icons.monitor_weight_outlined),
              title: const Text('Finish onboarding'),
              subtitle: const Text('Add your height and weight'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.pushNamed(AppRoutes.clientOnboardingName),
            ),
          if (showIntake)
            ListTile(
              leading: const Icon(Icons.assignment_outlined),
              title: const Text('Health intake'),
              subtitle: Text(
                intakeNeedsUpdate
                    ? 'Continue your intake form'
                    : 'Start or resume your intake form',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: onOpenIntake,
            ),
        ],
      ),
    ),
  );
}

class _ProgramCard extends StatelessWidget {
  const _ProgramCard({required this.purchase});

  final PackagePurchaseEntity? purchase;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            const ClientDashboardSectionTitle('Plans and membership'),
            if (purchase case final current?)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.card_membership_rounded),
                title: Text(current.packageName),
                subtitle: Text(
                  current.isPending
                      ? 'Payment needed or under review'
                      : current.statusLabel,
                ),
              )
            else
              Text(
                'Browse nutrition programs or view your membership and payments.',
                style: theme.textTheme.bodyMedium,
              ),
            OverflowBar(
              alignment: MainAxisAlignment.start,
              spacing: 8,
              overflowSpacing: 8,
              overflowAlignment: OverflowBarAlignment.start,
              children: [
                FilledButton.icon(
                  key: const Key('client_view_packages_button'),
                  onPressed: () => context.push(AppRoutes.clientPackages),
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('View all plans'),
                ),
                OutlinedButton.icon(
                  key: const Key('client_membership_button'),
                  onPressed: () => context.push(AppRoutes.clientMembership),
                  icon: const Icon(Icons.card_membership_rounded),
                  label: const Text('Membership'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
