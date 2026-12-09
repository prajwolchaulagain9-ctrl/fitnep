import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/packages/payment_models.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/view/admin/pages/audit_log_page.dart';
import 'package:fitnep/view/authentication/pages/change_staff_password_page.dart';
import 'package:fitnep/view/authorization/pages/assigned_clients_page.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/packages/pages/package_approvals_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/staff/pages/staff_home_page.dart';
import 'package:fitnep/view/staff/widgets/staff_bottom_navigation.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/offline_hosted_session.dart';
import '../admin/admin_fakes.dart' show pendingPayment;

const _denied = 'You do not have permission to access this feature.';

/// Pages only the admin may open; staff must never reach them, whatever
/// their payment or audit access.
const _adminOnlyRoutes = [
  AppRoutes.adminHome,
  AppRoutes.adminUsers,
  AppRoutes.adminClients,
  AppRoutes.adminStaffAccounts,
  AppRoutes.adminPackages,
];

void main() {
  group('staff tabs and permissions', () {
    test('only the payment permission adds the Payments tab', () {
      for (final payments in [false, true]) {
        for (final audit in [false, true]) {
          final tabs = staffTabsFor(
            AuthorizationService(
              FitNepRole.staff,
              auditRead: audit,
              paymentsVerify: payments,
            ),
          );
          expect(tabs, [
            StaffTab.home,
            StaffTab.clients,
            if (payments) StaffTab.payments,
            StaffTab.notifications,
            StaffTab.profile,
          ]);
        }
      }
      // A missing session or another role never sees Payments through
      // the staff bar's own rule.
      expect(
        staffTabsFor(const AuthorizationService(null)),
        isNot(contains(StaffTab.payments)),
      );
    });

    test('staff permissions are not widened by the workspace', () {
      final adminOnly = FitNepPermissions.byRole[FitNepRole.admin]!.difference(
        FitNepPermissions.byRole[FitNepRole.staff]!,
      );
      for (final payments in [false, true]) {
        for (final audit in [false, true]) {
          final staff = AuthorizationService(
            FitNepRole.staff,
            auditRead: audit,
            paymentsVerify: payments,
          );
          final granted = adminOnly.where(staff.hasPermission).toSet();
          expect(granted, {
            if (payments) 'verify_payments',
            if (audit) 'view_audit_logs',
          });
        }
      }
    });

    for (final payments in [false, true]) {
      for (final audit in [false, true]) {
        testWidgets('payments $payments, audit $audit: tabs, shortcuts, '
            'drawer and routes', (tester) async {
          final harness = await _StaffHarness.open(
            tester,
            payments: payments,
            audit: audit,
          );
          expect(find.byType(StaffHomePage), findsOneWidget);
          expect(find.text('Staff dashboard'), findsOneWidget);
          expect(find.text('Hello, Hari'), findsOneWidget);

          // Tabs.
          expect(_visibleTabs(tester), [
            StaffTab.home.key,
            StaffTab.clients.key,
            if (payments) StaffTab.payments.key,
            StaffTab.notifications.key,
            StaffTab.profile.key,
          ]);

          // Home shortcuts and the pending-payment tile.
          for (final (path, shown) in [
            (AppRoutes.assignedClients, true),
            (AppRoutes.adminPackageApprovals, payments),
            (AppRoutes.auditLog, audit),
            (AppRoutes.notifications, true),
            (AppRoutes.ownProfile, true),
          ]) {
            expect(
              find.byKey(ValueKey('staff_home_shortcut_$path')),
              shown ? findsOneWidget : findsNothing,
              reason: path,
            );
          }
          expect(
            find.byKey(const Key('staff_home_pending_tile')),
            payments ? findsOneWidget : findsNothing,
          );
          expect(harness.paymentLoads, payments ? 1 : 0);

          // Drawer links.
          await tester.tap(find.byTooltip('Open navigation menu'));
          await tester.pumpAndSettle();
          final drawer = find.byType(Drawer);
          for (final (label, shown) in [
            ('Assigned clients', true),
            ('Payment approvals', payments),
            ('Audit logs', audit),
            ('Users and roles', false),
            ('Staff accounts', false),
          ]) {
            expect(
              find.descendant(of: drawer, matching: find.text(label)),
              shown ? findsOneWidget : findsNothing,
              reason: label,
            );
          }
          await tester.scrollUntilVisible(
            find.byKey(const Key('drawer_sign_out')),
            120,
            scrollable: find.descendant(
              of: drawer,
              matching: find.byType(Scrollable),
            ),
          );
          expect(find.byKey(const Key('drawer_sign_out')), findsOneWidget);
          await tester.tapAt(const Offset(390, 300));
          await tester.pumpAndSettle();

          // Direct navigation is still checked by the router and the gate.
          harness.router.go(AppRoutes.adminPackageApprovals);
          await tester.pumpAndSettle();
          expect(
            find.byType(PackageApprovalsPage),
            payments ? findsOneWidget : findsNothing,
          );
          expect(find.text(_denied), payments ? findsNothing : findsOneWidget);
          expect(
            find.byType(StaffBottomNavigation),
            payments ? findsOneWidget : findsNothing,
          );

          harness.router.go(AppRoutes.auditLog);
          await tester.pumpAndSettle();
          expect(
            find.byType(AuditLogPage),
            audit ? findsOneWidget : findsNothing,
          );
          expect(find.text(_denied), audit ? findsNothing : findsOneWidget);

          for (final path in _adminOnlyRoutes) {
            harness.router.go(path);
            await tester.pumpAndSettle();
            expect(find.text(_denied), findsOneWidget, reason: path);
            expect(find.byType(StaffBottomNavigation), findsNothing);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('live permission changes', () {
    testWidgets('revoking payments hides the tab, shortcut and tile and '
        'closes an open payment page', (tester) async {
      final harness = await _StaffHarness.open(
        tester,
        payments: true,
        audit: true,
      );
      expect(_visibleTabs(tester), hasLength(5));

      // On Notifications, losing Payments keeps the right tab selected.
      await tester.tap(find.byKey(StaffTab.notifications.key));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsPage), findsOneWidget);
      expect(_selectedTab(tester), StaffTab.notifications.key);
      harness.setPermissions(payments: false, audit: true);
      await tester.pumpAndSettle();
      expect(_visibleTabs(tester), hasLength(4));
      expect(find.byKey(StaffTab.payments.key), findsNothing);
      expect(_selectedTab(tester), StaffTab.notifications.key);

      // Home no longer offers payments.
      await tester.tap(find.byKey(StaffTab.home.key));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey(
            'staff_home_shortcut_${AppRoutes.adminPackageApprovals}',
          ),
        ),
        findsNothing,
      );
      expect(find.byKey(const Key('staff_home_pending_tile')), findsNothing);

      // An open payment page closes when the permission goes.
      harness.setPermissions(payments: true, audit: true);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(StaffTab.payments.key));
      await tester.pumpAndSettle();
      expect(find.byType(PackageApprovalsPage), findsOneWidget);
      expect(_selectedTab(tester), StaffTab.payments.key);
      harness.setPermissions(payments: false, audit: true);
      await tester.pumpAndSettle();
      expect(find.byType(PackageApprovalsPage), findsNothing);
      expect(find.text(_denied), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('revoking audit access closes an open audit log', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(tester, audit: true);
      final shortcut = find.byKey(
        const ValueKey('staff_home_shortcut_${AppRoutes.auditLog}'),
      );
      await tester.ensureVisible(shortcut);
      await tester.pumpAndSettle();
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(find.byType(AuditLogPage), findsOneWidget);

      harness.setPermissions(payments: false, audit: false);
      await tester.pumpAndSettle();
      // The router closes pages opened on top of Home when the session
      // changes, and Home no longer offers the shortcut.
      expect(find.byType(AuditLogPage), findsNothing);
      expect(find.byType(StaffHomePage), findsOneWidget);
      expect(shortcut, findsNothing);

      // Opening it directly is refused.
      harness.router.go(AppRoutes.auditLog);
      await tester.pumpAndSettle();
      expect(find.byType(AuditLogPage), findsNothing);
      expect(find.text(_denied), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('notification badge', () {
    for (final (count, shown) in [(0, null), (3, '3'), (120, '99+')]) {
      testWidgets('$count unread', (tester) async {
        final semantics = tester.ensureSemantics();
        final harness = await _StaffHarness.open(tester, unread: count);
        final badge = find.byKey(fitTabBadgeKey(StaffTab.notifications.key));
        if (shown == null) {
          expect(badge, findsNothing);
          expect(find.bySemanticsLabel('Notifications'), findsWidgets);
        } else {
          expect(
            find.descendant(of: badge, matching: find.text(shown)),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel('Notifications, $count unread'),
            findsOneWidget,
          );
        }
        // The Home tile reads the same count.
        expect(
          find.descendant(
            of: find.byKey(const Key('staff_home_unread_tile')),
            matching: find.text('$count'),
          ),
          findsOneWidget,
        );

        // The list is loaded once for the session; nothing polls it.
        expect(harness.notificationLoads, 1);
        if (count > 0) {
          // The badge follows the notification state when it changes.
          await harness.container
              .read(notificationControllerProvider.notifier)
              .markAllAsRead();
          await tester.pumpAndSettle();
          expect(badge, findsNothing);
          expect(
            find.descendant(
              of: find.byKey(const Key('staff_home_unread_tile')),
              matching: find.text('0'),
            ),
            findsOneWidget,
          );
        }
        semantics.dispose();
      });
    }
  });

  group('Home data loading', () {
    for (final (payments, audit) in [
      (false, false),
      (true, false),
      (false, true),
      (true, true),
    ]) {
      testWidgets('payments $payments, audit $audit', (tester) async {
        final harness = await _StaffHarness.open(
          tester,
          payments: payments,
          audit: audit,
        );
        expect(harness.api.paths, isNot(contains('clients/assigned')));
        expect(
          harness.api.paths.where((path) => path.startsWith('admin/')),
          isEmpty,
        );
        expect(harness.paymentLoads, payments ? 1 : 0);
        if (payments) {
          expect(
            find.descendant(
              of: find.byKey(const Key('staff_home_pending_tile')),
              matching: find.text('2'),
            ),
            findsOneWidget,
          );
        }
        // A Home rebuild does not repeat the requests.
        await tester.pump(const Duration(seconds: 1));
        expect(harness.paymentLoads, payments ? 1 : 0);
        expect(harness.notificationLoads, 1);
      });
    }
  });

  group('navigation', () {
    testWidgets('every tab opens its page inside the staff workspace', (
      tester,
    ) async {
      await _StaffHarness.open(tester, payments: true);
      for (final (tab, page) in [
        (StaffTab.clients, AssignedClientsPage),
        (StaffTab.payments, PackageApprovalsPage),
        (StaffTab.notifications, NotificationsPage),
        (StaffTab.profile, ProfilePage),
        (StaffTab.home, StaffHomePage),
      ]) {
        await tester.tap(find.byKey(tab.key));
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget, reason: tab.name);
        expect(find.byType(StaffBottomNavigation), findsOneWidget);
        expect(_selectedTab(tester), tab.key);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping Home again scrolls the dashboard to the top', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 560);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = await _StaffHarness.open(
        tester,
        payments: true,
        audit: true,
        textScale: 1.6,
      );
      final list = find.descendant(
        of: find.byType(StaffHomePage),
        matching: find.byType(ListView),
      );
      final controller = tester.widget<ListView>(list).controller!;
      await tester.drag(list, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(0));
      await tester.tap(find.byKey(StaffTab.home.key));
      await tester.pumpAndSettle();
      expect(controller.offset, 0);
      expect(
        harness.router.routeInformationProvider.value.uri.path,
        AppRoutes.staffHome,
      );
    });

    testWidgets('signing out from the drawer asks for confirmation', (
      tester,
    ) async {
      await _StaffHarness.open(tester);
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('drawer_sign_out')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsNothing);
      expect(find.byType(StaffHomePage), findsOneWidget);
    });

    testWidgets('a required password change shows no staff tabs', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(
        tester,
        payments: true,
        passwordChange: true,
      );
      expect(find.byType(ChangeStaffPasswordPage), findsOneWidget);
      expect(find.byType(StaffBottomNavigation), findsNothing);
      expect(find.byType(StaffHomePage), findsNothing);
      for (final path in [
        AppRoutes.staffHome,
        AppRoutes.assignedClients,
        AppRoutes.adminPackageApprovals,
      ]) {
        harness.router.go(path);
        await tester.pumpAndSettle();
        expect(find.byType(ChangeStaffPasswordPage), findsOneWidget);
        expect(find.byType(StaffBottomNavigation), findsNothing);
      }
    });
  });

  group('responsive layout', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final payments in [false, true]) {
        testWidgets('320 px at 2x text, ${mode.name}, '
            '${payments ? 5 : 4} tabs', (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final harness = await _StaffHarness.open(
            tester,
            payments: payments,
            audit: true,
            unread: 120,
            mode: mode,
            textScale: 2,
          );
          expect(_visibleTabs(tester), hasLength(payments ? 5 : 4));
          expect(find.byTooltip('Sign out').hitTestable(), findsOneWidget);
          for (final path in [
            AppRoutes.staffHome,
            AppRoutes.assignedClients,
            if (payments) AppRoutes.adminPackageApprovals,
            AppRoutes.notifications,
            AppRoutes.ownProfile,
          ]) {
            harness.router.go(path);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: path);
            expect(find.byType(StaffBottomNavigation), findsOneWidget);
            // Every tab label stays on screen inside the bar.
            final bar = tester.getRect(find.byType(StaffBottomNavigation));
            for (final key in _visibleTabs(tester)) {
              final tab = tester.getRect(find.byKey(key));
              expect(tab.left, greaterThanOrEqualTo(bar.left), reason: path);
              expect(tab.right, lessThanOrEqualTo(bar.right), reason: path);
            }
            final scrollable = find.byType(Scrollable);
            if (scrollable.evaluate().isNotEmpty) {
              await tester.fling(
                scrollable.first,
                const Offset(0, -3000),
                3000,
              );
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: '$path scrolled');
            }
          }
          // Let any pending read retry (ApiClient, 400 ms) finish.
          await tester.pump(const Duration(seconds: 2));
        });
      }
    }
  });
}

List<Key> _visibleTabs(WidgetTester tester) => [
  for (final item in tester.widget<FitTabBar>(find.byType(FitTabBar)).items)
    item.key,
];

Key? _selectedTab(WidgetTester tester) {
  final bar = tester.widget<FitTabBar>(find.byType(FitTabBar));
  return bar.selectedIndex < 0 ? null : bar.items[bar.selectedIndex].key;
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

  void setPermissions({required bool payments, required bool audit}) {
    api.payments = payments;
    api.audit = audit;
    _accounts.add(FitNepAccount.fromJson(api.account));
  }

  static Future<_StaffHarness> open(
    WidgetTester tester, {
    bool payments = false,
    bool audit = false,
    int unread = 0,
    bool passwordChange = false,
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
  }) async {
    final api = _StaffApi(payments: payments, audit: audit);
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
  _StaffApi({required this.payments, required this.audit});

  bool payments;
  bool audit;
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
  };

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
  }) async {
    paths.add(path);
    return switch (path) {
      'profile/me' => {'account': account},
      'admin/audit-events' => {'events': const [], 'next_cursor': null},
      'clients/assigned' => {'clients': const [], 'next_cursor': null},
      _ => <String, dynamic>{},
    };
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
