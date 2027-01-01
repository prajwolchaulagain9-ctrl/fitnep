import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/account/models/account.dart';
import 'package:fitnep/shared/models/assigned_client.dart';
import 'package:fitnep/nutrition/models/plan_review.dart';
import 'package:fitnep/notifications/models/notification_entity.dart';
import 'package:fitnep/packages/models/payment_models.dart';
import 'package:fitnep/staff/models/staff_shift.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/notifications/data/notification_repository.dart';
import 'package:fitnep/packages/data/package_repository.dart';
import 'package:fitnep/support_chat/data/support_chat_quick_reply_repository.dart';
import 'package:fitnep/support_chat/data/support_chat_repository.dart';
import 'package:fitnep/authentication/screens/change_staff_password_page.dart';
import 'package:fitnep/routes/app_router.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/staff/screens/staff_home_page.dart';
import 'package:fitnep/staff/widgets/staff_bottom_navigation.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:fitnep/account/providers/account_session.dart';
import 'package:fitnep/notifications/providers/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/offline_hosted_session.dart';
import '../support/staff_attendance.dart';
import '../support/team_schedule.dart';
import '../support/support_chat_server.dart';
import '../admin/admin_fakes.dart' show pendingPayment;

void main() {
  group('staff tabs and permissions', () {
    // These pages lead to clients' chats, plans and photos. Even admins have no
    // permission for them.
    test('Given staff workspace pages, when other roles open them, then access is denied', () {
      for (final path in [
        AppRoutes.staffHome,
        AppRoutes.staffPlans,
        AppRoutes.staffClientPlans('asha'),
        AppRoutes.staffChat,
        AppRoutes.staffClientChat('asha'),
        AppRoutes.staffShifts,
        AppRoutes.staffAttendance,
        AppRoutes.staffMealPhotos,
        AppRoutes.staffClientMealPhotos('asha'),
      ]) {
        final permission = permissionForRoute(path)!;
        for (final role in FitNepRole.values) {
          expect(
            AuthorizationService(role).hasPermission(permission),
            role == FitNepRole.staff,
            reason: '$path for ${role.name}',
          );
        }
      }
    });
  });

  group('navigation', () {
    // Until the temporary password is replaced, no staff page may open, not
    // even by its address.
    testWidgets(
      'Given a required password change, when the workspace opens, then staff tabs stay hidden',
      (tester) async {
        final harness = await _StaffHarness.open(tester, passwordChange: true);
        expect(find.byType(ChangeStaffPasswordPage), findsOneWidget);
        expect(find.byType(StaffBottomNavigation), findsNothing);
        expect(find.byType(StaffHomePage), findsNothing);
        for (final tab in StaffTab.values) {
          harness.router.go(tab.path);
          await tester.pumpAndSettle();
          expect(find.byType(ChangeStaffPasswordPage), findsOneWidget);
          expect(find.byType(StaffBottomNavigation), findsNothing);
        }
      },
    );
  });
}

/// A signed-in staff member whose permissions can change while the app is
/// open, with fakes that record every request.
class _StaffHarness {
  _StaffHarness._(this.container, this.router, this.api, this._accounts);

  final ProviderContainer container;
  final GoRouter router;
  final _StaffApi api;
  final StreamController<FitNepAccount?> _accounts;
  int paymentLoads = 0;
  int notificationLoads = 0;

  void setPermissions({bool payments = false, bool audit = false}) {
    api.payments = payments;
    api.audit = audit;
    _accounts.add(FitNepAccount.fromJson(api.account));
  }

  static Future<_StaffHarness> open(
    WidgetTester tester, {
    bool payments = false,
    bool audit = false,
    bool reviews = false,
    int unread = 0,
    bool passwordChange = false,
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
    FakeSupportChatServer? inbox,
    SupportChatQuickReplyRepository? quickReplies,
  }) async {
    final api = _StaffApi(payments: payments, audit: audit, reviews: reviews);
    final accounts = StreamController<FitNepAccount?>();
    accounts.add(FitNepAccount.fromJson(api.account));
    late final _StaffHarness harness;
    final notifications = _Notifications(unread, () {
      harness.notificationLoads++;
    });
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        offlineHostedSessionOverride,
        authenticationStateProvider.overrideWith(
          (ref) => Stream.value(_Identity()),
        ),
        // The real check is a network request that answers after the
        // router is running.
        staffPasswordChangeRequiredProvider.overrideWith((ref) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return passwordChange;
        }),
        accountSessionProvider.overrideWith((ref) => accounts.stream),
        authorizationRepositoryProvider.overrideWithValue(api),
        if (inbox != null)
          supportChatRepositoryProvider.overrideWithValue(inbox.repository),
        if (quickReplies != null)
          supportChatQuickReplyRepositoryProvider.overrideWithValue(
            quickReplies,
          ),
        notificationRepositoryProvider.overrideWithValue(notifications),
        paymentReviewQueueProvider.overrideWith((ref, status) async {
          harness.paymentLoads++;
          final base = DateTime.utc(2026, 12, 1);
          return status == PaymentStatus.pending
              ? [
                  pendingPayment('p1', base),
                  pendingPayment('p2', base.add(const Duration(days: 1))),
                ]
              : const <PackagePayment>[];
        }),
      ],
    );
    // The app keeps the sign-in state alive through the account session;
    // this harness replaces that session, so it listens directly.
    container.listen(authenticationStateProvider, (_, _) {});
    final router = container.read(appRouterProvider);
    harness = _StaffHarness._(container, router, api, accounts);
    addTearDown(() async {
      container.dispose();
      await accounts.close();
    });
    router.go(AppRoutes.staffHome);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return harness;
  }
}

class _Identity extends Fake implements User {
  @override
  String get uid => 'staff-1';
  @override
  bool get emailVerified => true;
}

/// The staff member's account plus every request the app sends.
class _StaffApi extends Fake implements AuthorizationRepository {
  _StaffApi({
    required this.payments,
    required this.audit,
    required this.reviews,
  });

  bool payments;
  bool audit;
  final bool reviews;

  /// Names of the assigned clients, page by page.
  List<List<String>> clientPages = const [[]];
  Object? clientsError;
  Completer<void>? holdNextClientPage;
  final paths = <String>[];

  Map<String, dynamic> get account => {
    'id': 'staff-1',
    'role': 'staff',
    'account_status': 'active',
    'created_at': '2026-01-01T00:00:00Z',
    'updated_at': '2026-01-01T00:00:00Z',
    'full_name': 'Hari Shrestha',
    'email': 'hari@example.test',
    'payments_verify': payments,
    'audit_read': audit,
    'plans_review': reviews,
  };

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    paths.add(path);
    return switch (path) {
      'profile/me' => {'account': account},
      'admin/audit-events' => {'events': const [], 'next_cursor': null},
      'clients/assigned' => {'clients': const [], 'next_cursor': null},
      'staff/attendance' => attendancePeriodJson(
        query!,
        now: DateTime.now().toUtc(),
      ),
      'staff/shifts' => {
        'from': query!['from'],
        'to': query['to'],
        'shifts': [
          teamShiftJson('s1', 'Bina Rai', nepalDate(DateTime.now()), 'night'),
        ],
      },
      _ => <String, dynamic>{},
    };
  }

  @override
  Future<AssignedClientPage> assignedClients({
    String? search,
    AssignedClientPlanStatus? planStatus,
    String? after,
  }) async {
    paths.add('clients/assigned');
    final hold = holdNextClientPage;
    holdNextClientPage = null;
    if (hold != null) await hold.future;
    if (clientsError case final error?) throw error;
    final index = after == null ? 0 : int.parse(after);
    return (
      clients: [
        for (final name in clientPages[index])
          AssignedClient.fromJson({
            'id': name.toLowerCase(),
            'full_name': name,
            'email': '${name.toLowerCase()}@example.test',
          }),
      ],
      nextCursor: index + 1 < clientPages.length ? '${index + 1}' : null,
    );
  }

  @override
  Future<List<PlanReviewSummary>> planReviews() async {
    paths.add('admin/plan-reviews');
    return const [];
  }

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async {
    paths.add(path);
    return const [];
  }

  @override
  Future<void> checkPermission(String permission) async {}
}

class _Notifications extends Fake implements NotificationRepository {
  _Notifications(this.unread, this.onLoad);

  final int unread;
  final VoidCallback onLoad;
  bool _allRead = false;

  @override
  Future<List<NotificationEntity>> getNotifications() async {
    onLoad();
    return [
      for (var index = 0; index < unread; index++)
        NotificationEntity(
          id: 'notice-$index',
          recipientId: 'staff-1',
          title: 'Plan submitted $index',
          message: 'A diet plan is ready for review.',
          type: NotificationType.dietPlan,
          referenceId: 'plan-$index',
          isRead: _allRead,
          createdAt: DateTime.utc(2026, 12, 1, 0, index % 60),
        ),
    ];
  }

  @override
  Future<void> markAllAsRead() async => _allRead = true;

  @override
  Future<void> markAsRead(String notificationId) async {}
}
