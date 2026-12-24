import 'dart:convert';

import 'package:fitnep/view/account/widgets/profile_avatar_button.dart';
import 'package:fitnep/view/shared/role_dashboard_app_bar.dart';
import 'package:fitnep/view/shared/top_back_button.dart';
import 'package:fitnep/model/packages/payment_models.dart';
import 'package:dio/dio.dart';

import '../../support/admin_local_datasource.dart';

import 'package:fitnep/repo/admin/client_assignment_repository.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/view/admin/pages/admin_home_page.dart';
import 'package:fitnep/view/admin/pages/audit_log_page.dart';
import 'package:fitnep/view/admin/pages/client_list_page.dart';
import 'package:fitnep/view/admin/pages/client_profile_page.dart';
import 'package:fitnep/view/admin/widgets/admin_bottom_navigation.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/authorization/pages/user_management_page.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/packages/pages/package_approvals_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/account/own_profile_controller.dart'
    show greetingName;
import 'package:fitnep/viewmodel/admin/admin_dashboard_summary.dart';
import 'package:fitnep/model/admin/client_entity.dart' show ClientEntity;
import 'package:fitnep/viewmodel/admin/client_list_controller.dart';
import 'package:fitnep/viewmodel/admin/package_management_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/view/staff/pages/staff_home_page.dart';
import 'package:fitnep/view/staff/widgets/staff_bottom_navigation.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/offline_hosted_session.dart';
import '../dietitian/dietitian_fakes.dart' show NoNotifications;
import 'admin_fakes.dart';

void main() {
  group('pending payment summary', () {
    test("Given pending payments, when the admin summary loads, then it counts every payment and lists the newest five", () {
      final base = DateTime.utc(2026, 12, 1);
      final payments = [
        for (var day = 0; day < 7; day++)
          pendingPayment('p$day', base.add(Duration(days: day))),
      ];
      final summary = summarizePendingPayments(payments);
      expect(summary.pendingCount, 7);
      expect(summary.latest.map((p) => p.id), ['p6', 'p5', 'p4', 'p3', 'p2']);
      expect(summary.oldestWaitingSince, base);
    });

    test("Given an empty payment queue, when the admin summary loads, then nothing is waiting", () {
      final summary = summarizePendingPayments(const []);
      expect(summary.pendingCount, 0);
      expect(summary.latest, isEmpty);
      expect(summary.oldestWaitingSince, isNull);
    });

    test("Given a staff member's name, when the admin greeting shows, then it uses the first name", () {
      expect(greetingName('Sita Karki'), 'Sita');
      expect(greetingName('   '), isNull);
    });
  });

  testWidgets(
    "Given the admin workspace, when the admin opens the tabs, then every page opens and Home never loads client lists",
    (tester) async {
      final api = AdminApi();
      final clientLists = _RecordingClients();
      final (router, _) = await _pumpRouter(
        tester,
        api,
        AppRoutes.adminHome,
        clients: clientLists,
      );

      expect(find.byType(AdminHomePage), findsOneWidget);
      expect(find.text('Admin/CEO dashboard'), findsOneWidget);
      expect(find.text('Hello, Sita'), findsOneWidget);
      final pending = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('admin_home_pending_tile')),
          matching: find.text('7'),
        ),
      );
      expect(pending.data, '7');
      expect(find.text('See all 7 pending payments'), findsOneWidget);
      // No paged client list or audited client read on the dashboard.
      expect(clientLists.loads, 0);
      expect(api.paths, isNot(contains('admin/clients')));
      expect(api.paths, isNot(contains('clients/assigned')));

      final expectations = <AdminTab, (String, Type)>{
        AdminTab.clients: (AppRoutes.adminClients, ClientListPage),
        AdminTab.payments: (
          AppRoutes.adminPackageApprovals,
          PackageApprovalsPage,
        ),
        AdminTab.notifications: (AppRoutes.notifications, NotificationsPage),
        AdminTab.profile: (AppRoutes.ownProfile, ProfilePage),
        AdminTab.home: (AppRoutes.adminHome, AdminHomePage),
      };
      for (final MapEntry(key: tab, value: (path, page))
          in expectations.entries) {
        await tester.tap(find.byKey(ValueKey('admin_tab_${tab.name}')));
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, path);
        expect(find.byType(page), findsOneWidget, reason: tab.label);
        final bar = tester.widget<AdminBottomNavigation>(
          find.byType(AdminBottomNavigation),
        );
        expect(bar.current, tab);
        // Tabs are not deeper pages: no back arrow.
        expect(
          find.byKey(TopBackButton.buttonKey),
          findsNothing,
          reason: tab.label,
        );
        expect(tester.takeException(), isNull);
      }

      // Shortcuts are filtered by permission and open the existing pages.
      final users = find.byKey(
        ValueKey('admin_home_shortcut_${AppRoutes.adminUsers}'),
      );
      await tester.scrollUntilVisible(
        users,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // Centre the card so neither the app bar nor the tab bar covers it.
      await Scrollable.ensureVisible(tester.element(users), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(users);
      await tester.pumpAndSettle();
      expect(find.byType(UserManagementPage), findsOneWidget);
      expect(find.byType(AdminBottomNavigation), findsNothing);

      // The back arrow at the top right returns to the admin Home.
      final back = find.byKey(TopBackButton.buttonKey);
      expect(
        tester.getCenter(back).dx,
        greaterThan(tester.getSize(find.byType(UserManagementPage)).width / 2),
      );
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.byType(AdminHomePage), findsOneWidget);
      expect(back, findsNothing);

      // The account menu offers only Profile; Sign out has its own button.
      await tester.tap(
        find.byKey(RoleDashboardAppBar.profileKey(AdminHomePage.keyPrefix)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsOneWidget);
      expect(find.byKey(ProfileAvatarButton.profileItemKey), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
      await tester.tapAt(const Offset(20, 400));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(RoleDashboardAppBar.signOutKey(AdminHomePage.keyPrefix)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
    },
  );

  testWidgets(
    "Given staff who verify payments, when their workspace opens, then they use the staff workspace without payment links",
    (tester) async {
      final api = AdminApi(role: 'staff', paymentsVerify: true);
      final (router, _) = await _pumpRouter(
        tester,
        api,
        AppRoutes.staffHome,
        role: FitNepRole.staff,
        paymentsVerify: true,
      );
      expect(find.byType(StaffHomePage), findsOneWidget);
      expect(find.text('Staff dashboard'), findsOneWidget);
      expect(find.byType(AdminHomePage), findsNothing);
      expect(find.byType(AdminBottomNavigation), findsNothing);
      expect(find.byType(StaffBottomNavigation), findsOneWidget);
      expect(find.textContaining('ayment'), findsNothing);

      // The existing grant is still honoured on the route itself, outside
      // the staff workspace.
      router.go(AppRoutes.adminPackageApprovals);
      await tester.pumpAndSettle();
      expect(find.byType(PackageApprovalsPage), findsOneWidget);
      expect(find.byType(AdminBottomNavigation), findsNothing);
      expect(find.byType(StaffBottomNavigation), findsNothing);
      expect(find.text('Users and roles'), findsNothing);
    },
  );

  testWidgets(
    "Given staff without payment access, when they try to open payment review, then they cannot open it",
    (tester) async {
      final (router, _) = await _pumpRouter(
        tester,
        AdminApi(role: 'staff'),
        AppRoutes.staffHome,
        role: FitNepRole.staff,
      );
      expect(find.text('Payment approvals'), findsNothing);
      router.go(AppRoutes.adminPackageApprovals);
      await tester.pumpAndSettle();
      expect(find.byType(PackageApprovalsPage), findsNothing);
      expect(
        find.text('You do not have permission to access this feature.'),
        findsOneWidget,
      );
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the admin screens at 320px and 2x text ($mode), when they open, then they fit the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final path in [
          AppRoutes.adminHome,
          AppRoutes.adminClients,
          '/admin/clients/client_001',
          AppRoutes.adminPackageApprovals,
          '/payments/p1',
          AppRoutes.adminUsers,
          AppRoutes.auditLog,
        ]) {
          await _pumpRouter(tester, AdminApi(), path, mode: mode, textScale: 2);
          expect(tester.takeException(), isNull, reason: path);
          if (path == AppRoutes.adminHome) {
            expect(find.byTooltip('Sign out').hitTestable(), findsOneWidget);
          }
          final scrollable = find.byType(Scrollable);
          if (scrollable.evaluate().isNotEmpty) {
            await tester.fling(scrollable.first, const Offset(0, -3000), 3000);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$path scrolled');
          }
          if (path == '/admin/clients/client_001') {
            expect(find.byType(ClientProfilePage), findsOneWidget);
          }
          if (path == AppRoutes.auditLog) {
            expect(find.byType(AuditLogPage), findsOneWidget);
          }
        }
      },
    );
  }
}

Future<(GoRouter, ProviderContainer)> _pumpRouter(
  WidgetTester tester,
  AdminApi api,
  String location, {
  FitNepRole role = FitNepRole.admin,
  bool paymentsVerify = false,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  AdminLocalDatasource? clients,
}) async {
  final base = DateTime.utc(2026, 12, 1);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: role == FitNepRole.admin ? 'admin-1' : 'staff-1',
          role: role,
          auditRead: false,
          paymentsVerify: paymentsVerify,
          plansReview: false,
        ),
      ),
      accountSessionProvider.overrideWith(
        (ref) => Stream.value(adminAccount(role)),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
      // Assignment changes are not exercised here; the profile only needs
      // the repository to exist.
      clientAssignmentRepositoryProvider.overrideWithValue(
        ClientAssignmentRepository(
          Dio(BaseOptions(baseUrl: 'https://fitnep.test/')),
        ),
      ),
      adminDatasourceProvider.overrideWithValue(
        clients ?? AdminLocalDatasource(),
      ),
      paymentReviewQueueProvider.overrideWith(
        (ref, status) async => status == PaymentStatus.pending
            ? [
                for (var day = 0; day < 7; day++)
                  pendingPayment('p$day', base.add(Duration(days: day))),
              ]
            : const [],
      ),
      paymentDetailsProvider.overrideWith(
        (ref, id) async => (
          payment: pendingPayment(id, base),
          adjustments: const <PaymentAdjustment>[],
        ),
      ),
      paymentProofProvider.overrideWith((ref, id) async => _png),
      activePackagesProvider.overrideWith(
        (ref) async => [activePackage('a'), activePackage('b')],
      ),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  router.go(location);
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
  return (router, container);
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);

/// Counts how often the paged admin client list is loaded.
class _RecordingClients extends AdminLocalDatasource {
  int loads = 0;

  @override
  Future<List<ClientEntity>> getAllClients() {
    loads++;
    return super.getAllClients();
  }
}
