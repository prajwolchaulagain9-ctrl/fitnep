import '../health_assessment/screens/client_intake_page.dart';
import '../health_assessment/screens/intake_editor_page.dart';
import '../health_assessment/screens/intake_history_page.dart';

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../authentication/screens/password_recovery_pages.dart';
import '../authentication/screens/login_page.dart';
import '../authentication/screens/signup_page.dart';
import '../authentication/screens/verify_email_page.dart';
import '../authentication/screens/change_staff_password_page.dart';
import '../admin/screens/admin_attendance_page.dart';
import '../admin/screens/staff_accounts_page.dart';
import '../admin/screens/staff_shift_management_page.dart';
import '../admin/screens/staff_account_history_page.dart';
import '../authentication/providers/authentication_controller.dart';
import '../shared/widgets/app_startup_view.dart';
import '../account/screens/profile_page.dart';
import '../admin/screens/user_management_page.dart';
import '../shared/screens/assigned_clients_page.dart';
import '../shared/screens/client_records_page.dart';
import '../authentication/screens/privacy_policy_page.dart';
import '../authentication/screens/terms_and_conditions_page.dart';
import '../authentication/screens/privacy_preferences_page.dart';
import '../onboarding/screens/about_page.dart';
import '../onboarding/screens/dietitian_profile_page.dart';
import '../onboarding/screens/dietitians_page.dart';
import '../onboarding/screens/client_onboarding_page.dart';
import '../onboarding/screens/welcome_page.dart';
import '../shared/widgets/app_page.dart';
import '../packages/screens/packages_page.dart';
import '../admin/screens/package_approvals_page.dart';
import '../shared/app_config.dart';
import '../admin/screens/admin_home_page.dart';
import '../admin/screens/client_list_page.dart';
import '../admin/widgets/admin_bottom_navigation.dart';
import '../admin/screens/client_profile_page.dart';
import '../admin/screens/audit_log_page.dart';
import '../admin/screens/create_package_page.dart';
import '../admin/screens/edit_package_page.dart';
import '../admin/screens/package_management_page.dart';
import '../admin/screens/package_history_page.dart';
import '../admin/models/package_entity.dart';
import '../consultations/screens/consultation_details_page.dart';
import '../dietitian/screens/dietitian_consultation_agenda_page.dart';
import '../client/screens/client_explore_page.dart';
import '../client/screens/client_support_chat_page.dart';
import '../client/screens/client_staff_support_page.dart';
import '../client/screens/client_wellness_essentials_page.dart';
import '../client/screens/client_workout_routine_page.dart';
import '../client/screens/client_home_page.dart';
import '../client/screens/client_meals_page.dart';
import '../client/screens/client_meal_photos_page.dart';
import '../client/screens/client_meal_photo_preview_page.dart';
import '../dietitian/screens/dietitian_client_page.dart';
import '../dietitian/screens/dietitian_escalated_requests_page.dart';
import '../dietitian/screens/dietitian_escalation_audit_page.dart';
import '../dietitian/screens/dietitian_conversation_page.dart';
import '../dietitian/screens/dietitian_home_page.dart';
import '../dietitian/screens/dietitian_staff_support_history_page.dart';
import '../dietitian/screens/pending_intake_reviews_page.dart';
import '../dietitian/screens/dietitian_support_conversation_page.dart';
import '../dietitian/widgets/dietitian_bottom_navigation.dart';
import '../nutrition/screens/exchange_lists_page.dart';
import '../nutrition/screens/plan_templates_page.dart';
import '../nutrition/screens/meal_library_page.dart';
import '../staff/screens/staff_attendance_page.dart';
import '../staff/screens/staff_client_flags_page.dart';
import '../staff/screens/staff_home_page.dart';
import '../staff/screens/plan_review_queue_page.dart';
import '../staff/screens/plan_review_page.dart';
import '../nutrition/screens/plan_comments_page.dart';
import '../staff/screens/staff_chat_page.dart';
import '../staff/screens/staff_meal_photos_page.dart';
import '../staff/screens/staff_plans_page.dart';
import '../staff/screens/staff_shifts_page.dart';
import '../nutrition/screens/manage_food_alternatives_page.dart';
import '../staff/widgets/staff_bottom_navigation.dart';
import '../client/screens/client_wellness_page.dart';
import '../client/screens/client_record_weight_page.dart';
import '../client/screens/client_water_intake_page.dart';
import '../client/screens/client_health_data_page.dart';
import '../client/screens/client_activity_page.dart';
import '../client/screens/client_step_history_page.dart';
import '../client/screens/client_health_permission_explanation_page.dart';
import '../client/screens/client_health_permission_request_page.dart';
import '../client/widgets/client_bottom_navigation.dart';
import '../client/widgets/client_plan_access.dart';
import '../client/screens/client_consultations_page.dart';
import '../notifications/screens/notifications_page.dart';
import '../notifications/models/notification_entity.dart';
import '../notifications/screens/notification_destination_page.dart';
import '../packages/screens/checkout_page.dart';
import '../packages/screens/payment_details_page.dart';
import '../packages/screens/membership_page.dart';
import '../shared/widgets/ui/fitnep_ui.dart';
import 'app_routes.dart';
import 'route_access_gate.dart';
import '../notifications/providers/notification_controller.dart';
import '../notifications/providers/notification_destination_controller.dart';
import '../packages/providers/membership_controller.dart';
import '../authentication/providers/privacy_preferences_controller.dart';
import '../admin/providers/client_list_controller.dart';
import '../admin/providers/client_profile_controller.dart';
import '../admin/providers/audit_log_controller.dart';
import '../admin/providers/package_management_controller.dart';

bool _usesNativeBack(BuildContext context) =>
    Theme.of(context).platform == TargetPlatform.iOS;

Page<void> _publicPage(
  BuildContext context,
  GoRouterState state,
  Widget child, {
  bool fadeThrough = false,
  bool sharedHeader = false,
}) {
  final arguments = {...state.pathParameters, ...state.uri.queryParameters};
  final reduced = MediaQuery.disableAnimationsOf(context);
  if (_usesNativeBack(context) && !reduced) {
    // Keep the Cupertino route's interactive edge gesture.
    return MaterialPage<void>(
      key: state.pageKey,
      name: state.name,
      arguments: arguments,
      restorationId: state.pageKey.value,
      child: child,
    );
  }
  return CustomTransitionPage<void>(
    key: state.pageKey,
    name: state.name,
    arguments: arguments,
    restorationId: state.pageKey.value,
    transitionDuration: reduced ? Duration.zero : AppMotion.screen,
    reverseTransitionDuration: reduced ? Duration.zero : AppMotion.screen,
    child: child,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (sharedHeader || MediaQuery.disableAnimationsOf(context)) return child;
      if (fadeThrough) {
        return FadeThroughTransition(
          animation: animation,
          secondaryAnimation: kAlwaysDismissedAnimation,
          fillColor: Theme.of(context).scaffoldBackgroundColor,
          child: child,
        );
      }
      return FadeTransition(
        opacity: animation.drive(CurveTween(curve: AppMotion.easeOut)),
        child: child,
      );
    },
  );
}

final _routerRefreshProvider = Provider<_RouterRefreshNotifier>((ref) {
  final notifier = _RouterRefreshNotifier();
  ref.listen(authenticationStateProvider, (_, _) => notifier.refresh());
  ref.listen(
    authenticationControllerProvider.select((action) => action.isLoading),
    (previous, next) {
      if (previous == true && !next) notifier.refresh();
    },
  );
  ref.listen(staffPasswordChangeRequiredProvider, (_, _) => notifier.refresh());
  ref.listen(routeSessionProvider, (previous, next) {
    if (next.hasValue && !next.isLoading) {
      final session = next.value;
      if (notifier.lastSession != session) {
        if (notifier.lastSession?.role != null &&
            session?.role != null &&
            notifier.lastSession!.role != session!.role) {
          notifier.roleChanged = true;
        }
        // Clear data left by a previous identity/role before a new page mounts.
        if (notifier.lastSession != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            notifier.navigatorKey.currentState?.popUntil(
              (route) => route.isFirst,
            );
          });
        }
        ref.invalidate(notificationControllerProvider);
        ref.invalidate(notificationDestinationProvider);
        ref.invalidate(membershipControllerProvider);
        ref.invalidate(activePackagesProvider);
        ref.invalidate(packageManagementControllerProvider);
        ref.invalidate(privacyPreferencesControllerProvider);
        ref.invalidate(clientListControllerProvider);
        ref.invalidate(clientProfileControllerProvider);
        ref.invalidate(auditLogControllerProvider);
        notifier.lastSession = session;
      }
    }
    notifier.refresh();
  });
  ref.onDispose(notifier.dispose);
  return notifier;
});

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = ref.watch(_routerRefreshProvider);
  final router = GoRouter(
    navigatorKey: refreshNotifier.navigatorKey,
    initialLocation: AppRoutes.welcomePath,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      if (ref.read(authenticationControllerProvider).isLoading) return null;
      final authentication = ref.read(authenticationStateProvider);
      if (!authentication.hasValue) return null;

      final isAuthenticated = authentication.value != null;
      final path = state.uri.path;
      final isPublicRoute =
          path.startsWith('${AppRoutes.dietitiansPath}/') ||
          const {
            AppRoutes.welcomePath,
            AppRoutes.aboutPath,
            AppRoutes.dietitiansPath,
            AppRoutes.privacyPolicyPath,
            AppRoutes.termsPath,
            AppRoutes.loginPath,
            AppRoutes.signupPath,
            AppRoutes.forgotPasswordPath,
            AppRoutes.resetPasswordPath,
          }.contains(path);

      if (!isAuthenticated && !isPublicRoute) return AppRoutes.loginPath;
      if (isAuthenticated) {
        final change = ref.read(staffPasswordChangeRequiredProvider);
        if (change.isLoading) return null;
        if (change.value == true) {
          return path == AppRoutes.changeStaffPasswordPath
              ? null
              : AppRoutes.changeStaffPasswordPath;
        }
      }
      if (isAuthenticated && !AppConfig.useFirebaseEmulators) {
        final user = authentication.value!;
        if (!user.emailVerified &&
            user.providerData.any(
              (provider) => provider.providerId == 'password',
            )) {
          // Recovery and the policy stay reachable before email verification.
          if (path != AppRoutes.verifyEmailPath &&
              path != AppRoutes.forgotPasswordPath &&
              path != AppRoutes.resetPasswordPath &&
              path != AppRoutes.privacyPolicyPath &&
              path != AppRoutes.termsPath) {
            return AppRoutes.verifyEmailPath;
          }
          return null;
        }
      }
      if (isAuthenticated &&
          (path == AppRoutes.welcomePath ||
              path == AppRoutes.loginPath ||
              path == AppRoutes.signupPath ||
              (path == AppRoutes.changeStaffPasswordPath &&
                  state.uri.queryParameters['recover'] != 'google') ||
              path == AppRoutes.verifyEmailPath)) {
        return AppRoutes.dashboard;
      }
      final session = ref.read(routeSessionProvider).value;
      if (isAuthenticated && session?.role != null) {
        final home = dashboardForRole(session!.role!);
        final permission = permissionForRoute(path);
        if (refreshNotifier.roleChanged) {
          refreshNotifier.roleChanged = false;
          if (permission != null &&
              !session.authorization.hasPermission(permission)) {
            return home;
          }
        }
        if (path == AppRoutes.dashboard) {
          return home;
        }
        if (permission != null &&
            !session.authorization.hasPermission(permission)) {
          return '${AppRoutes.accessDenied}?permission=${Uri.encodeQueryComponent(permission)}';
        }
      }
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.changeStaffPasswordPath,
        name: AppRoutes.changeStaffPassword,
        builder: (_, _) => const ChangeStaffPasswordPage(),
      ),
      GoRoute(
        path: AppRoutes.dietitianClientIntake,
        name: AppRoutes.dietitianClientIntakeName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_assigned_client_records',
          builder: (_) => ClientIntakePage(
            clientId: state.pathParameters['id']!,
            viewerId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientIntake,
        name: AppRoutes.clientIntakeName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_client_dashboard',
          builder: (_) => ClientIntakePage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
            viewerId: ref.read(routeSessionProvider).requireValue!.uid,
            readOnly: true,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.intakeEditor,
        name: AppRoutes.intakeEditorName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_own_client_records',
          builder: (_) => IntakeEditorPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
            returnToProgress:
                state.uri.queryParameters[AppRoutes.returnToProgressQuery] ==
                'true',
          ),
        ),
      ),
      for (final own in [true, false])
        GoRoute(
          path: own
              ? AppRoutes.ownIntakeHistory
              : AppRoutes.dietitianIntakeHistory,
          name: own
              ? AppRoutes.ownIntakeHistoryName
              : AppRoutes.dietitianIntakeHistoryName,
          builder: (context, state) => RouteAccessGate(
            requiredPermission: permissionForRoute(state.uri.path)!,
            builder: (_) => IntakeHistoryPage(
              clientId: own
                  ? ref.read(routeSessionProvider).requireValue!.uid
                  : state.pathParameters['id']!,
              openVersion: (context, version) => context.pushNamed<void>(
                own
                    ? AppRoutes.ownIntakeVersionName
                    : AppRoutes.dietitianIntakeVersionName,
                pathParameters: {
                  if (!own) 'id': state.pathParameters['id']!,
                  'version': version.toString(),
                },
              ),
            ),
          ),
          routes: [
            GoRoute(
              path: ':version',
              name: own
                  ? AppRoutes.ownIntakeVersionName
                  : AppRoutes.dietitianIntakeVersionName,
              builder: (context, state) => RouteAccessGate(
                requiredPermission: permissionForRoute(state.uri.path)!,
                builder: (_) {
                  final viewer = ref
                      .read(routeSessionProvider)
                      .requireValue!
                      .uid;
                  final version = int.tryParse(
                    state.pathParameters['version']!,
                  );
                  if (version == null || version < 1) {
                    return const Scaffold(
                      appBar: FitAppBar(title: 'Intake'),
                      body: FitErrorState(
                        title: 'Intake unavailable',
                        message: 'Intake version unavailable.',
                      ),
                    );
                  }
                  return ClientIntakePage(
                    clientId: own ? viewer : state.pathParameters['id']!,
                    viewerId: viewer,
                    readOnly: true,
                    version: version,
                  );
                },
              ),
            ),
          ],
        ),
      GoRoute(
        path: AppRoutes.adminStaffAccounts,
        builder: (_, _) => RouteAccessGate(
          requiredPermission: 'manage_staff_accounts',
          builder: (_) => const StaffAccountsPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.adminStaffHistory,
        builder: (_, _) => RouteAccessGate(
          requiredPermission: 'manage_staff_accounts',
          builder: (_) => const StaffAccountHistoryPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.adminStaffShifts,
        builder: (_, _) => RouteAccessGate(
          requiredPermission: 'manage_staff_shifts',
          builder: (_) => const StaffShiftManagementPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.adminStaffAttendance,
        builder: (_, _) => RouteAccessGate(
          requiredPermission: 'review_staff_attendance',
          builder: (_) => const AdminAttendancePage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.accessDenied,
        builder: (context, state) => AccessDeniedPage(
          permission:
              state.uri.queryParameters['permission'] ?? 'view_admin_dashboard',
        ),
      ),
      for (final path in [
        AppRoutes.dashboard,
        AppRoutes.staffHome,
        AppRoutes.dietitianHome,
        AppRoutes.adminHome,
      ])
        GoRoute(
          path: path,
          builder: (context, state) => RouteAccessGate(
            requiredPermission: permissionForRoute(state.uri.path)!,
            builder: (_) {
              final role = ref.read(routeSessionProvider).requireValue!.role!;
              if (role == FitNepRole.dietitian &&
                  state.uri.path == AppRoutes.dietitianHome) {
                return const DietitianHomePage();
              }
              if (role == FitNepRole.admin &&
                  state.uri.path == AppRoutes.adminHome) {
                return const AdminHomePage();
              }
              if (role == FitNepRole.staff &&
                  state.uri.path == AppRoutes.staffHome) {
                return const StaffHomePage();
              }
              // The redirect above sends every other path here to the
              // role's own Home; this only shows until it has run.
              return const AppStartupView();
            },
          ),
        ),
      GoRoute(
        path: AppRoutes.staffPlans,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const StaffTabScaffold(
            current: StaffTab.plans,
            child: StaffPlansPage(),
          ),
        ),
        routes: [
          GoRoute(
            path: ':id',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => ClientRecordsPage(
                clientId: state.pathParameters['id']!,
                plansOnly: true,
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.staffChat,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const StaffTabScaffold(
            current: StaffTab.chat,
            child: StaffChatPage(),
          ),
        ),
        routes: [
          GoRoute(
            path: ':id',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => StaffChatThreadPage(
                clientId: state.pathParameters['id']!,
                viewerId: ref.read(routeSessionProvider).requireValue!.uid,
                clientName: switch (state.extra) {
                  final String name => name,
                  _ => null,
                },
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.staffShifts,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const StaffTabScaffold(
            current: StaffTab.shifts,
            child: StaffShiftsPage(),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.staffAttendance,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          // Opened from the Shifts tab; not a tab of its own.
          builder: (_) => const StaffTabScaffold(child: StaffAttendancePage()),
        ),
      ),
      GoRoute(
        path: AppRoutes.staffClientFlags,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => StaffClientFlagsPage(
            viewerId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.staffMealPhotos,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => StaffMealPhotosPage(
            viewerId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
        routes: [
          GoRoute(
            path: ':id',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => StaffClientMealPhotosPage(
                clientId: state.pathParameters['id']!,
                viewerId: ref.read(routeSessionProvider).requireValue!.uid,
                clientName: switch (state.extra) {
                  final String name => name,
                  _ => null,
                },
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.ownProfile,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_own_profile',
          builder: (_) => switch (ref.read(routeSessionProvider).value?.role) {
            // Profile opens from the Home avatar; it is not a client tab.
            FitNepRole.client => const ClientTabScaffold(child: ProfilePage()),
            FitNepRole.dietitian => const DietitianTabScaffold(
              current: DietitianTab.profile,
              child: ProfilePage(),
            ),
            FitNepRole.admin => const AdminTabScaffold(
              current: AdminTab.profile,
              child: ProfilePage(),
            ),
            // Profile and Notifications open from Home; not staff tabs.
            FitNepRole.staff => const StaffTabScaffold(child: ProfilePage()),
            _ => const ProfilePage(),
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.adminUsers,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'manage_user_roles',
          builder: (_) => const UserManagementPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.assignedClients,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_assigned_clients',
          builder: (_) => switch (ref.read(routeSessionProvider).value?.role) {
            FitNepRole.dietitian => const DietitianTabScaffold(
              current: DietitianTab.clients,
              child: AssignedClientsPage(),
            ),
            FitNepRole.staff => const StaffTabScaffold(
              current: StaffTab.clients,
              child: AssignedClientsPage(),
            ),
            _ => const AssignedClientsPage(),
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.clientRecords,
        builder: (context, state) => ClientPlanAccess(
          initialCategory: state.uri.queryParameters['category'],
        ),
      ),
      GoRoute(
        path: AppRoutes.clientWellness,
        name: AppRoutes.clientWellnessName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientWellnessPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientConsultations,
        name: AppRoutes.clientConsultationsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientTabScaffold(
            current: ClientTab.consultations,
            child: ClientConsultationsPage(
              clientId: ref.read(routeSessionProvider).requireValue!.uid,
            ),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.assignedClientRecords,
        name: AppRoutes.assignedClientRecordsName,
        builder: (context, state) => RouteAccessGate(
          // Read-only records for assigned staff; clinical intake stays on
          // view_assigned_client_records.
          requiredPermission: 'view_assigned_clients',
          builder: (_) => ClientRecordsPage(
            key: ValueKey((
              state.pathParameters['id'],
              state.uri.queryParameters[AppRoutes.reviewPlanQuery],
            )),
            clientId: state.pathParameters['id']!,
            clientName: state.extra is String ? state.extra as String : null,
            reviewPlanId: state.uri.queryParameters[AppRoutes.reviewPlanQuery],
          ),
        ),
        routes: [
          GoRoute(
            path: 'meal-photos/:photoId',
            name: AppRoutes.assignedClientMealPhotoPreviewName,
            builder: (context, state) => RouteAccessGate(
              requiredPermission: 'view_assigned_clients',
              builder: (_) => ClientMealPhotoPreviewPage(
                clientId: state.pathParameters['id']!,
                viewerId: ref.read(routeSessionProvider).requireValue!.uid,
                photoId: state.pathParameters['photoId']!,
                fromSupportChat:
                    state.uri.queryParameters[AppRoutes.fromSupportChatQuery] ==
                    '1',
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.planReviews,
        name: AppRoutes.planReviewsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'review_plans',
          builder: (_) => const PlanReviewQueuePage(),
        ),
        routes: [
          GoRoute(
            path: ':id',
            name: AppRoutes.planReviewDetailName,
            builder: (context, state) => RouteAccessGate(
              requiredPermission: 'review_plans',
              builder: (_) =>
                  PlanReviewPage(planId: state.pathParameters['id']!),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.planComments,
        name: AppRoutes.planCommentsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'discuss_diet_plans',
          builder: (_) => PlanCommentsPage(planId: state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianConsultations,
        name: AppRoutes.dietitianConsultationsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_consultation_agenda',
          builder: (_) => const DietitianTabScaffold(
            current: DietitianTab.agenda,
            child: DietitianConsultationAgendaPage(),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianMealLibrary,
        name: AppRoutes.dietitianMealLibraryName,
        builder: (context, state) => RouteAccessGate(
          // Dietitian only; the backend also scopes every request to the
          // signed-in dietitian's own library.
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const MealLibraryPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianExchangeLists,
        name: AppRoutes.dietitianExchangeListsName,
        builder: (context, state) => RouteAccessGate(
          // Dietitian only; the backend also scopes every request to the
          // signed-in dietitian's own lists.
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ExchangeListsPage(
            destination: state.extra is AlternativeDestination
                ? state.extra as AlternativeDestination
                : null,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianPlanTemplates,
        name: AppRoutes.dietitianPlanTemplatesName,
        builder: (context, state) => RouteAccessGate(
          // Dietitian only. Every dietitian sees the shared library; the
          // backend lets only a template's creator edit or delete it.
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const PlanTemplatesPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianIntakeReviews,
        name: AppRoutes.dietitianIntakeReviewsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const DietitianTabScaffold(
            current: DietitianTab.home,
            child: PendingIntakeReviewsPage(),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianEscalatedRequests,
        name: AppRoutes.dietitianEscalatedRequestsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const DietitianTabScaffold(
            current: DietitianTab.home,
            child: DietitianEscalatedRequestsPage(),
          ),
        ),
      ),
      GoRoute(
        path: '${AppRoutes.dietitianChat}/:clientId',
        name: AppRoutes.dietitianClientChatName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => DietitianConversationPage(
            clientId: state.pathParameters['clientId']!,
          ),
        ),
      ),
      GoRoute(
        path: '${AppRoutes.dietitianEscalationAudit}/:conversationId',
        name: AppRoutes.dietitianEscalationAuditName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => DietitianEscalationAuditPage(
            conversationId: state.pathParameters['conversationId']!,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianStaffSupport,
        name: AppRoutes.dietitianStaffSupportName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const DietitianTabScaffold(
            current: DietitianTab.home,
            child: DietitianStaffSupportHistoryPage(),
          ),
        ),
      ),
      GoRoute(
        path: '${AppRoutes.dietitianClientSupport}/:clientId',
        name: AppRoutes.dietitianClientSupportName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => DietitianSupportConversationPage(
            clientId: state.pathParameters['clientId']!,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.adminPackageApprovals,
        name: 'admin-package-approvals',
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          // Part of the Admin dashboard only: the staff workspace has no link
          // here, although an existing verify_payments grant is still honoured.
          builder: (_) =>
              ref.read(routeSessionProvider).value?.role == FitNepRole.admin
              ? const AdminTabScaffold(
                  current: AdminTab.payments,
                  child: PackageApprovalsPage(),
                )
              : const PackageApprovalsPage(),
        ),
      ),
      GoRoute(
        name: AppRoutes.welcome,
        path: AppRoutes.welcomePath,
        builder: (context, state) =>
            const _AuthenticationEntry(child: WelcomePage()),
      ),
      GoRoute(
        name: AppRoutes.about,
        path: AppRoutes.aboutPath,
        pageBuilder: (context, state) =>
            _publicPage(context, state, const AboutPage(), fadeThrough: true),
      ),
      GoRoute(
        name: AppRoutes.dietitians,
        path: AppRoutes.dietitiansPath,
        pageBuilder: (context, state) => _publicPage(
          context,
          state,
          const DietitiansPage(),
          fadeThrough: true,
        ),
        routes: [
          GoRoute(
            name: AppRoutes.dietitianProfile,
            path: ':id',
            pageBuilder: (context, state) {
              final profile = DietitianProfilePage(
                dietitianId: state.pathParameters['id'],
              );
              final arguments = {
                ...state.pathParameters,
                ...state.uri.queryParameters,
              };
              if (MediaQuery.disableAnimationsOf(context)) {
                return NoTransitionPage<void>(
                  key: state.pageKey,
                  name: state.name,
                  arguments: arguments,
                  restorationId: state.pageKey.value,
                  child: profile,
                );
              }
              // An animated route gives the portrait Hero time to fly.
              return MaterialPage<void>(
                key: state.pageKey,
                name: state.name,
                arguments: arguments,
                restorationId: state.pageKey.value,
                child: profile,
              );
            },
          ),
        ],
      ),
      GoRoute(
        name: AppRoutes.login,
        path: AppRoutes.loginPath,
        pageBuilder: (context, state) => _publicPage(
          context,
          state,
          const _AuthenticationEntry(child: LoginPage()),
        ),
      ),
      GoRoute(
        name: AppRoutes.signup,
        path: AppRoutes.signupPath,
        pageBuilder: (context, state) {
          final nativeBack = _usesNativeBack(context);
          return _publicPage(
            context,
            state,
            _AuthenticationEntry(child: SignupPage(animateHeader: !nativeBack)),
            sharedHeader: !nativeBack,
          );
        },
      ),
      GoRoute(
        name: AppRoutes.verifyEmail,
        path: AppRoutes.verifyEmailPath,
        pageBuilder: (context, state) =>
            _publicPage(context, state, const VerifyEmailPage()),
      ),
      GoRoute(
        name: AppRoutes.privacyPolicy,
        path: AppRoutes.privacyPolicyPath,
        builder: (context, state) => PrivacyPolicyPage(
          key: ValueKey(state.uri.toString()),
          anchor: state.uri.fragment,
        ),
      ),
      GoRoute(
        path: AppRoutes.termsPath,
        builder: (context, state) => TermsAndConditionsPage(
          key: ValueKey(state.uri.toString()),
          anchor: state.uri.fragment,
        ),
      ),
      GoRoute(
        name: AppRoutes.forgotPassword,
        path: AppRoutes.forgotPasswordPath,
        builder: (context, state) => const ForgotPasswordPage(),
      ),
      GoRoute(
        name: AppRoutes.resetPassword,
        path: AppRoutes.resetPasswordPath,
        builder: (context, state) => ResetPasswordPage(
          key: ValueKey(state.uri.toString()),
          initialLink: state.uri.query.isEmpty
              ? null
              : 'fitnep://auth/reset-password?${state.uri.query}',
        ),
      ),
      GoRoute(
        path: AppRoutes.clientHome,
        name: AppRoutes.clientHomeName,
        builder: (context, state) => ClientOfflineAccess(
          child: RouteAccessGate(
            requiredPermission: permissionForRoute(state.uri.path)!,
            requiresClientOnboarding: true,
            builder: (_) => ClientHomePage(
              clientId: ref.read(routeSessionProvider).requireValue!.uid,
            ),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientMeals,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          requiresClientOnboarding: true,
          allowOfflineMeals: true,
          builder: (_) => ClientMealsPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientMealPhotos,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientMealPhotosPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
        routes: [
          GoRoute(
            path: ':photoId',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => ClientMealPhotoPreviewPage(
                clientId: ref.read(routeSessionProvider).requireValue!.uid,
                viewerId: ref.read(routeSessionProvider).requireValue!.uid,
                photoId: state.pathParameters['photoId']!,
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.clientOnboarding,
        name: AppRoutes.clientOnboardingName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientOnboardingPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientNotifications,
        name: AppRoutes.clientNotificationsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          // Notifications open from the Home bell; they are not a client tab.
          builder: (_) => const ClientTabScaffold(
            child: NotificationsPage(isCustomer: true),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientSupportChat,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientTabScaffold(
            current: ClientTab.supportChat,
            child: ClientSupportChatPage(
              clientId: ref.read(routeSessionProvider).requireValue!.uid,
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRoutes.clientStaffSupportName,
        path: AppRoutes.clientStaffSupport,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientTabScaffold(
            current: ClientTab.supportChat,
            child: ClientStaffSupportPage(
              clientId: ref.read(routeSessionProvider).requireValue!.uid,
            ),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientWaterIntake,
        name: AppRoutes.clientWaterIntakeName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientWaterIntakePage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientRecordWeight,
        name: AppRoutes.clientRecordWeightName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientRecordWeightPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientHealthData,
        name: AppRoutes.clientHealthDataName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientHealthDataPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientStepHistory,
        name: AppRoutes.clientStepHistoryName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => ClientStepHistoryPage(
            clientId: ref.read(routeSessionProvider).requireValue!.uid,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientActivity,
        name: AppRoutes.clientActivityName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const ClientActivityPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientHealthPermissionExplanation,
        name: AppRoutes.clientHealthPermissionExplanationName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const ClientHealthPermissionExplanationPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientHealthPermissionRequest,
        name: AppRoutes.clientHealthPermissionRequestName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const ClientHealthPermissionRequestPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientExplore,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          // Not a tab: opened from its Home Quick Access card, with the bar
          // and no tab highlighted.
          builder: (_) => const ClientTabScaffold(child: ClientExplorePage()),
        ),
        routes: [
          GoRoute(
            path: 'wellness-essentials',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => const ClientWellnessEssentialsPage(),
            ),
          ),
          GoRoute(
            path: 'workout-routine',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => const ClientWorkoutRoutinePage(),
            ),
          ),
        ],
      ),
      // Customer-facing: active packages only
      GoRoute(
        path: AppRoutes.clientPackages,
        name: AppRoutes.clientPackagesName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          requiresClientOnboarding: true,
          builder: (_) => PackagesPage(
            showDoItLater:
                state.extra == AppRoutes.packagesFromInitialOnboarding,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientCheckout,
        name: AppRoutes.clientCheckoutName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          requiresClientOnboarding: true,
          builder: (_) =>
              CheckoutPage(membershipId: state.pathParameters['membershipId']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientMembership,
        name: AppRoutes.clientMembershipName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const MembershipPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.clientPrivacyPreferences,
        name: 'client-privacy-preferences',
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const PrivacyPreferencesPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.notifications,
        name: 'notifications',
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => switch (ref.read(routeSessionProvider).value?.role) {
            // Not a dietitian tab since D1: opened from the Home bell.
            FitNepRole.dietitian => const DietitianTabScaffold(
              child: NotificationsPage(),
            ),
            FitNepRole.admin => const AdminTabScaffold(
              current: AdminTab.notifications,
              child: NotificationsPage(),
            ),
            FitNepRole.staff => const StaffTabScaffold(
              child: NotificationsPage(),
            ),
            _ => const NotificationsPage(),
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.consultationDetails,
        name: AppRoutes.consultationDetailsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_consultations',
          builder: (_) => ConsultationDetailsPage(
            consultationId: state.pathParameters['id']!,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietPlanDetails,
        name: AppRoutes.dietPlanDetailsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => NotificationDestinationPage(
            type: NotificationType.dietPlan,
            referenceId: state.pathParameters['id']!,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.messageThread,
        name: AppRoutes.messageThreadName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => NotificationDestinationPage(
            type: NotificationType.message,
            referenceId: state.pathParameters['id']!,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.taskDetails,
        name: AppRoutes.taskDetailsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => NotificationDestinationPage(
            type: NotificationType.task,
            referenceId: state.pathParameters['id']!,
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.paymentDetails,
        name: AppRoutes.paymentDetailsName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) =>
              PaymentDetailsPage(paymentId: state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.dietitianAssignedClient,
        name: AppRoutes.dietitianAssignedClientName,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: 'view_assigned_client_records',
          builder: (_) =>
              DietitianClientPage(clientId: state.pathParameters['id']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.adminClients,
        name: 'admin-clients',
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) =>
              ref.read(routeSessionProvider).value?.role == FitNepRole.admin
              ? const AdminTabScaffold(
                  current: AdminTab.clients,
                  child: ClientListPage(),
                )
              : const ClientListPage(),
        ),
        routes: [
          GoRoute(
            path: ':id',
            name: 'client-profile',

            builder: (context, state) {
              final clientId = state.pathParameters['id']!;
              return RouteAccessGate(
                requiredPermission: permissionForRoute(state.uri.path)!,
                builder: (_) => ClientProfilePage(clientId: clientId),
              );
            },
          ),
          GoRoute(
            path: ':id/plans',
            name: AppRoutes.adminClientPlansName,
            builder: (context, state) => RouteAccessGate(
              requiredPermission: 'manage_client_assignments',
              builder: (_) => ClientRecordsPage(
                clientId: state.pathParameters['id']!,
                plansOnly: true,
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.auditLog,
        name: 'audit-log',
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const AuditLogPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.legacyAuditLog,
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const LegacyAuditLogPage(),
        ),
      ),
      GoRoute(
        path: AppRoutes.adminPackages,
        name: 'admin-packages',
        builder: (context, state) => RouteAccessGate(
          requiredPermission: permissionForRoute(state.uri.path)!,
          builder: (_) => const PackageManagementPage(),
        ),
        routes: [
          GoRoute(
            path: 'history',
            name: 'admin-package-history',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => const PackageHistoryPage(),
            ),
          ),
          GoRoute(
            path: 'create',
            name: 'admin-create-package',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (_) => const CreatePackagePage(),
            ),
          ),
          GoRoute(
            path: ':packageId/edit',
            name: 'admin-edit-package',
            builder: (context, state) => RouteAccessGate(
              requiredPermission: permissionForRoute(state.uri.path)!,
              builder: (context) {
                final package = state.extra;
                if (package is PackageEntity &&
                    package.id == state.pathParameters['packageId']) {
                  return EditPackagePage(package: package);
                }
                return Scaffold(
                  appBar: const FitAppBar(title: 'Edit package'),
                  body: FitEmptyState(
                    icon: Icons.inventory_2_outlined,
                    title: 'No package selected',
                    message: 'Select a package from the list to edit it.',
                    action: FilledButton(
                      onPressed: () => context.go(AppRoutes.adminPackages),
                      child: const Text('Manage packages'),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => AppPage(
      title: 'Page unavailable',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Let’s get you back.',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 16),
          const Text(
            'This page is not available. Return to FitNep to continue.',
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () => context.goNamed(AppRoutes.welcome),
            child: const Text('Back to FitNep'),
          ),
        ],
      ),
    ),
  );
  ref.onDispose(router.dispose);
  return router;
});

class _AuthenticationEntry extends ConsumerWidget {
  const _AuthenticationEntry({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authenticationStateProvider);
    if (auth.isLoading && !auth.hasValue) return const AppStartupView();
    return child;
  }
}

class _RouterRefreshNotifier extends ChangeNotifier {
  final navigatorKey = GlobalKey<NavigatorState>();
  RouteSession? lastSession;
  bool roleChanged = false;
  void refresh() => notifyListeners();
}
