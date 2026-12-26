import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/view/account/widgets/profile_avatar_button.dart';
import 'package:fitnep/view/shared/top_back_button.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/authorization/assigned_client.dart';
import 'package:fitnep/model/authorization/plan_review.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/packages/payment_models.dart';
import 'package:fitnep/model/staff/staff_shift.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/repo/shared/api_client.dart';
import 'package:fitnep/repo/support_chat/support_chat_quick_reply_repository.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/admin/pages/audit_log_page.dart';
import 'package:fitnep/view/authentication/pages/change_staff_password_page.dart';
import 'package:fitnep/view/authorization/pages/assigned_clients_page.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/packages/pages/package_approvals_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/role_dashboard_app_bar.dart';
import 'package:fitnep/view/shared/role_menu.dart';
import 'package:fitnep/view/staff/pages/plan_review_queue_page.dart';
import 'package:fitnep/view/staff/pages/staff_attendance_page.dart';
import 'package:fitnep/view/staff/pages/staff_chat_page.dart';
import 'package:fitnep/view/staff/pages/staff_home_page.dart';
import 'package:fitnep/view/staff/pages/staff_meal_photos_page.dart';
import 'package:fitnep/view/staff/pages/staff_plans_page.dart';
import 'package:fitnep/view/staff/pages/staff_shifts_page.dart';
import 'package:fitnep/view/staff/widgets/staff_bottom_navigation.dart';
import 'package:fitnep/view/staff/widgets/staff_client_directory.dart';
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
import '../../support/staff_attendance.dart';
import '../../support/team_schedule.dart';
import '../../support/support_chat_server.dart';
import '../admin/admin_fakes.dart' show pendingPayment;

const _denied = 'You do not have permission to access this feature.';

final _bell = RoleDashboardAppBar.notificationsKey(StaffHomePage.keyPrefix);
final _badge = RoleDashboardAppBar.notificationsBadgeKey(
  StaffHomePage.keyPrefix,
);
final _avatar = RoleDashboardAppBar.profileKey(StaffHomePage.keyPrefix);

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
    test('the bar has exactly Home, Clients, Plans, Chat and Shifts', () {
      expect(StaffTab.values.map((tab) => tab.label), [
        'Home',
        'Clients',
        'Plans',
        'Chat',
        'Shifts',
      ]);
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

    test('staff workspace pages are for staff only', () {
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

    test('every staff menu destination is reachable without the side menu', () {
      final reachable = {
        for (final tab in StaffTab.values) tab.path,
        AppRoutes.notifications, // Bell.
        AppRoutes.ownProfile, // Avatar.
        AppRoutes.planReviews, // Home tool and Plans.
        AppRoutes.auditLog, // Home tool.
      };
      final menu = menusForRole(
        FitNepRole.staff,
        auditRead: true,
        paymentsVerify: true,
        plansReview: true,
      ).map((item) => item.path).toList();
      expect(menu, isNotEmpty);
      expect(reachable, containsAll(menu));
      expect(menu, isNot(contains(AppRoutes.adminPackageApprovals)));
      // The admin keeps payments.
      expect(
        menusForRole(FitNepRole.admin).map((item) => item.path),
        contains(AppRoutes.adminPackageApprovals),
      );
    });

    for (final payments in [false, true]) {
      for (final audit in [false, true]) {
        testWidgets('payments $payments, audit $audit: tabs, tools, routes', (
          tester,
        ) async {
          final harness = await _StaffHarness.open(
            tester,
            payments: payments,
            audit: audit,
          );
          expect(find.byType(StaffHomePage), findsOneWidget);
          expect(find.text('Staff dashboard'), findsOneWidget);
          expect(find.text('Hello, Hari'), findsOneWidget);
          expect(_visibleTabs(tester), [
            for (final tab in StaffTab.values) tab.key,
          ]);
          expect(find.byTooltip('Open navigation menu'), findsNothing);

          for (final (path, shown) in [
            (AppRoutes.staffMealPhotos, true),
            (AppRoutes.planReviews, false),
            (AppRoutes.auditLog, audit),
          ]) {
            expect(
              find.byKey(ValueKey('staff_home_shortcut_$path')),
              shown ? findsOneWidget : findsNothing,
              reason: path,
            );
          }
          // Nothing about payments, whatever the server grant.
          expect(find.textContaining('ayment'), findsNothing);
          expect(harness.paymentLoads, 0);

          // Direct navigation is still checked by the router and the gate,
          // and the existing grant is neither widened nor removed.
          harness.router.go(AppRoutes.adminPackageApprovals);
          await tester.pumpAndSettle();
          expect(
            find.byType(PackageApprovalsPage),
            payments ? findsOneWidget : findsNothing,
          );
          expect(find.text(_denied), payments ? findsNothing : findsOneWidget);
          expect(find.byType(StaffBottomNavigation), findsNothing);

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

    testWidgets('reviewers reach plan reviews from Home and Plans', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(tester, reviews: true);
      final tool = find.byKey(
        const ValueKey('staff_home_shortcut_${AppRoutes.planReviews}'),
      );
      await tester.ensureVisible(tool);
      await tester.pumpAndSettle();
      await tester.tap(tool);
      await tester.pumpAndSettle();
      expect(find.byType(PlanReviewQueuePage), findsOneWidget);
      // A back button, not the side menu.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(StaffHomePage), findsOneWidget);

      harness.router.go(AppRoutes.staffPlans);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('staff_plans_reviews')));
      await tester.pumpAndSettle();
      expect(find.byType(PlanReviewQueuePage), findsOneWidget);
    });
  });

  testWidgets('revoking audit access closes an open audit log', (tester) async {
    final harness = await _StaffHarness.open(tester, audit: true);
    final shortcut = find.byKey(
      const ValueKey('staff_home_shortcut_${AppRoutes.auditLog}'),
    );
    await tester.ensureVisible(shortcut);
    await tester.pumpAndSettle();
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byType(AuditLogPage), findsOneWidget);

    harness.setPermissions();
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

  group('top bar', () {
    for (final (count, shown) in [(0, null), (3, '3'), (120, '99+')]) {
      testWidgets('bell with $count unread', (tester) async {
        final harness = await _StaffHarness.open(tester, unread: count);
        if (shown == null) {
          expect(find.byKey(_badge), findsNothing);
          expect(find.byTooltip('Notifications'), findsOneWidget);
        } else {
          expect(
            find.descendant(of: find.byKey(_badge), matching: find.text(shown)),
            findsOneWidget,
          );
          expect(
            find.byTooltip('Notifications, $count unread'),
            findsOneWidget,
          );
        }
        // The list is loaded once for the session; nothing polls it.
        expect(harness.notificationLoads, 1);
        if (count > 0) {
          // The badge follows the notification state when it changes.
          await harness.container
              .read(notificationControllerProvider.notifier)
              .markAllAsRead();
          await tester.pumpAndSettle();
          expect(find.byKey(_badge), findsNothing);
        }
      });
    }

    testWidgets('the bell and avatar open their pages with no tab selected', (
      tester,
    ) async {
      await _StaffHarness.open(tester);
      for (final (key, page) in [
        (_bell, NotificationsPage),
        (_avatar, ProfilePage),
      ]) {
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
        // The avatar opens the account menu; Profile is its only item.
        if (key == _avatar) {
          await tester.tap(find.byKey(ProfileAvatarButton.profileItemKey));
          await tester.pumpAndSettle();
        }
        expect(find.byType(page), findsOneWidget);
        expect(find.byType(StaffBottomNavigation), findsOneWidget);
        expect(_selectedTab(tester), isNull);
        // Opened from the top bar: the back arrow returns to Home.
        expect(find.byKey(TopBackButton.buttonKey), findsOneWidget);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(StaffHomePage), findsOneWidget);
      }
    });
  });

  group('Home summary', () {
    testWidgets('shows no figures without a source and loads no client data', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(
        tester,
        payments: true,
        audit: true,
        reviews: true,
      );
      for (final (key, label) in [
        ('staff_home_clients_tile', 'Total clients'),
        ('staff_home_plans_tile', 'Published plans'),
      ]) {
        final tile = find.byKey(Key(key));
        for (final text in [label, '—', 'Not available yet']) {
          expect(
            find.descendant(of: tile, matching: find.text(text)),
            findsOneWidget,
            reason: '$key $text',
          );
        }
      }
      expect(find.textContaining('nread messages'), findsNothing);
      expect(
        harness.api.paths.where(
          (path) =>
              path.startsWith('admin/') ||
              path.startsWith('clients/') ||
              path.startsWith('support-chat/'),
        ),
        isEmpty,
      );
      expect(harness.paymentLoads, 0);
      expect(harness.notificationLoads, 1);
    });

    for (final (key, page) in [
      ('staff_home_clients_tile', AssignedClientsPage),
      ('staff_home_plans_tile', StaffPlansPage),
      ('staff_home_shift_tile', StaffShiftsPage),
    ]) {
      testWidgets('$key opens its tab', (tester) async {
        await _StaffHarness.open(tester);
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget);
      });
    }
  });

  group('navigation', () {
    testWidgets('every tab opens its page inside the staff workspace', (
      tester,
    ) async {
      await _StaffHarness.open(tester);
      for (final (tab, page) in [
        (StaffTab.clients, AssignedClientsPage),
        (StaffTab.plans, StaffPlansPage),
        (StaffTab.chat, StaffChatPage),
        (StaffTab.shifts, StaffShiftsPage),
        (StaffTab.home, StaffHomePage),
      ]) {
        await tester.tap(find.byKey(tab.key));
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget, reason: tab.name);
        expect(find.byType(StaffBottomNavigation), findsOneWidget);
        expect(_selectedTab(tester), tab.key);
        // Tabs are not deeper pages: no back arrow.
        expect(
          find.byKey(TopBackButton.buttonKey),
          findsNothing,
          reason: tab.name,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Plans lists clients by page and opens one client’s plans', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(tester);
      harness.api.clientPages = const [
        ['Asha'],
        ['Bina'],
      ];
      harness.router.go(AppRoutes.staffPlans);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('staff_plans_reviews')), findsNothing);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('Bina'), findsNothing);
      await tester.tap(find.text('Load more clients'));
      await tester.pumpAndSettle();
      expect(find.text('Bina'), findsOneWidget);
      expect(find.text('Load more clients'), findsNothing);
      expect(
        harness.api.paths.where((path) => path.contains('diet-plans')),
        isEmpty,
      );

      await tester.tap(find.byKey(StaffClientDirectoryPage.clientKey('bina')));
      await tester.pumpAndSettle();
      expect(find.byType(ClientRecordsPage), findsOneWidget);
      expect(find.text('Records'), findsNothing);
      expect(
        harness.api.paths.where((path) => path.startsWith('clients/bina')),
        ['clients/bina/diet-plans'],
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('chat directory filters locally and clears the search', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(tester);
      harness.api.clientPages = const [
        ['Asha', 'Bina'],
      ];
      harness.router.go(AppRoutes.staffChat);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  bIN ');
      await tester.pumpAndSettle();
      expect(find.text('Bina'), findsOneWidget);
      expect(find.text('Asha'), findsNothing);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Asha'), findsOneWidget);
      expect(
        harness.api.paths.where((path) => path.startsWith('support-chat/')),
        isEmpty,
      );
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'chat inbox shows recent previews and swipe actions in ${mode.name}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final now = DateTime.now();
          final server = FakeSupportChatServer()
            ..inboxSummaries = [
              {
                'client_id': 'asha',
                'unread_count': 0,
                'latest': {
                  'preview': 'Thanks for checking in',
                  'sender_role': 'staff',
                  'created_at': DateTime(
                    now.year,
                    now.month,
                    now.day - 1,
                    12,
                  ).toIso8601String(),
                },
              },
              {
                'client_id': 'bina',
                'unread_count': 3,
                'latest': {
                  'preview': 'I have a meal question',
                  'sender_role': 'client',
                  'created_at': now.toIso8601String(),
                },
              },
            ];
          final harness = await _StaffHarness.open(
            tester,
            mode: mode,
            textScale: 2,
            inbox: server,
          );
          harness.api.clientPages = const [
            ['Asha', 'Bina'],
          ];
          harness.router.go(AppRoutes.staffChat);
          await tester.pumpAndSettle();

          final bina = find.byKey(StaffClientDirectoryPage.clientKey('bina'));
          final asha = find.byKey(StaffClientDirectoryPage.clientKey('asha'));
          expect(
            tester.getTopLeft(bina).dy,
            lessThan(tester.getTopLeft(asha).dy),
          );
          expect(find.text('I have a meal question'), findsOneWidget);
          expect(find.text('Staff: Thanks for checking in'), findsOneWidget);
          expect(find.text('Yesterday'), findsOneWidget);
          expect(find.text('3'), findsOneWidget);
          expect(find.text('bina@example.test'), findsNothing);
          expect(server.historyReads, 0);
          expect(server.requests.single.path, 'support-chat/unread');

          await tester.drag(bina, const Offset(-200, 0));
          await tester.pumpAndSettle();
          expect(find.text('Follow-up').hitTestable(), findsOneWidget);
          await tester.drag(bina, const Offset(200, 0));
          await tester.pumpAndSettle();
          await tester.longPress(find.text('Bina'));
          await tester.pumpAndSettle();
          expect(find.text('Open conversation').hitTestable(), findsOneWidget);
          expect(find.text('Latest from client').hitTestable(), findsOneWidget);
          expect(server.historyReads, 0);
          expect(find.text('Archive'), findsOneWidget);
          expect(find.text('Mute'), findsOneWidget);
          expect(find.text('Clear chat'), findsOneWidget);
          expect(find.text('Block'), findsNothing);
          final records = find.text('Client records');
          await tester.ensureVisible(records);
          await tester.pumpAndSettle();
          expect(records.hitTestable(), findsOneWidget);
          final followUp = find.text('Create follow-up');
          await tester.ensureVisible(followUp);
          await tester.pumpAndSettle();
          expect(followUp.hitTestable(), findsOneWidget);

          final openConversation = find.text('Open conversation');
          await tester.ensureVisible(openConversation);
          await tester.pumpAndSettle();
          await tester.tap(openConversation);
          await tester.pumpAndSettle();
          expect(find.byType(StaffChatThreadPage), findsOneWidget);
          expect(server.historyReads, 1);

          server.inboxSummaries!.last['unread_count'] = 0;
          harness.router.pop();
          await tester.pumpAndSettle();
          expect(find.byType(StaffChatPage), findsOneWidget);
          expect(find.text('I have a meal question'), findsOneWidget);
          expect(find.text('3'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'manages quick replies from the Chat toolbar in ${mode.name}',
        (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final api = _QuickRepliesApi();
          final harness = await _StaffHarness.open(
            tester,
            mode: mode,
            textScale: 2,
            quickReplies: api.repository,
          );
          harness.router.go(AppRoutes.staffChat);
          await tester.pumpAndSettle();

          Future<void> tap(Finder target) async {
            await tester.ensureVisible(target);
            await tester.tap(target);
            await tester.pumpAndSettle();
          }

          await tap(find.byTooltip('Quick replies'));
          expect(find.text('No quick replies yet'), findsOneWidget);
          await tap(find.text('New reply'));
          final title = find.byType(TextFormField).first;
          final text = find.byType(TextFormField).last;
          await tester.enterText(title, 'Weekly check-in');
          await tester.enterText(text, 'How did meals go this week? 👋');
          tester.view.viewInsets = const FakeViewPadding(bottom: 260);
          await tester.pumpAndSettle();
          await tap(find.text('Save reply'));
          expect(
            find.textContaining('temporarily unavailable'),
            findsOneWidget,
          );
          expect(
            tester.widget<TextFormField>(text).controller!.text,
            contains('👋'),
          );
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await tap(find.text('Save reply'));
          expect(api.createIds, hasLength(2));
          expect(api.createIds.first, api.createIds.last);
          expect(find.text('Weekly check-in'), findsOneWidget);

          final search = find.widgetWithText(TextField, 'Search by title');
          await tester.enterText(search, 'meals');
          await tester.pumpAndSettle();
          expect(find.text('No matching replies'), findsOneWidget);
          await tester.enterText(search, '  WEEKLY ');
          await tester.pumpAndSettle();
          await tester.longPress(find.text('Weekly check-in'));
          await tester.pumpAndSettle();
          expect(find.text('Reply actions'), findsOneWidget);
          expect(
            find.widgetWithText(FitSettingsTile, 'Edit reply'),
            findsOneWidget,
          );
          expect(
            find.widgetWithText(FitSettingsTile, 'Delete reply'),
            findsOneWidget,
          );
          await tap(find.text('Edit reply'));
          await tester.enterText(title, 'Weekly update');
          await tap(find.text('Save reply'));
          expect(find.text('Weekly update'), findsOneWidget);
          expect(api.writes.last, {
            'title': 'Weekly update',
            'text': 'How did meals go this week? 👋',
            'revision': 1,
          });

          await tap(find.byTooltip('Reply actions'));
          await tap(find.text('Delete reply'));
          await tap(find.text('Cancel'));
          expect(api.writes, hasLength(3));
          await tester.drag(find.text('Weekly update'), const Offset(-150, 0));
          await tester.pumpAndSettle();
          final swipeDelete = find
              .byTooltip('Delete saved reply')
              .hitTestable();
          expect(
            find.byTooltip('Edit saved reply').hitTestable(),
            findsOneWidget,
          );
          await tap(swipeDelete);
          await tap(find.widgetWithText(FilledButton, 'Delete'));
          expect(api.writes.last, {'revision': 2});
          expect(find.text('No quick replies yet'), findsOneWidget);
          await tap(find.byTooltip('Close quick replies'));
          expect(find.byType(StaffChatPage), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('refresh keeps loaded inbox pages and waits for previews', (
      tester,
    ) async {
      final server = FakeSupportChatServer();
      Map<String, dynamic> summary(String preview, int unread) => {
        'client_id': 'bina',
        'unread_count': unread,
        'latest': {
          'preview': preview,
          'sender_role': 'client',
          'created_at': DateTime.now().toIso8601String(),
        },
      };
      server.inboxSummaries = [summary('Previous message', 1)];
      final harness = await _StaffHarness.open(tester, inbox: server);
      harness.api.clientPages = const [
        ['Asha'],
        ['Bina'],
      ];
      harness.router.go(AppRoutes.staffChat);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load more clients'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Bina');
      await tester.pumpAndSettle();
      final before = tester.getTopLeft(
        find.byKey(StaffClientDirectoryPage.clientKey('bina')),
      );

      final directory = harness.api.holdNextClientPage = Completer<void>();
      final inbox = server.holdNextInbox = Completer<void>();
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();
      final refreshIndicator = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator),
      );
      final joinedRefresh = refreshIndicator.onRefresh();
      final requestCount = server.requests.length;
      expect(find.text('Previous message'), findsOneWidget);
      expect(find.text('Loading your clients'), findsNothing);
      expect(
        tester.getTopLeft(
          find.byKey(StaffClientDirectoryPage.clientKey('bina')),
        ),
        before,
      );
      expect(find.bySemanticsLabel('Refreshing'), findsOneWidget);

      directory.complete();
      for (
        var frame = 0;
        frame < 10 && server.requests.length == requestCount;
        frame++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(server.requests.length, requestCount + 1);
      expect(find.bySemanticsLabel('Refreshing'), findsOneWidget);
      expect(find.text('Previous message'), findsOneWidget);
      expect(find.text('Asha'), findsNothing);

      server.inboxSummaries = [summary('New message', 2)];
      inbox.complete();
      await tester.pumpAndSettle();
      await joinedRefresh;
      expect(find.bySemanticsLabel('Refreshing'), findsNothing);
      expect(find.text('New message'), findsOneWidget);
      expect(find.text('Asha'), findsNothing);
      expect(
        tester.getTopLeft(
          find.byKey(StaffClientDirectoryPage.clientKey('bina')),
        ),
        before,
      );

      server.inboxStatus = 503;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('Bina'), findsWidgets);
      expect(find.text('New message'), findsNothing);
      expect(
        find.textContaining('Chat previews are unavailable'),
        findsOneWidget,
      );

      server.inboxStatus = 200;
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('New message'), findsOneWidget);
      expect(
        find.textContaining('Chat previews are unavailable'),
        findsNothing,
      );
    });

    testWidgets('a failed client list can be tried again', (tester) async {
      final harness = await _StaffHarness.open(tester);
      harness.api.clientsError = StateError('');
      harness.router.go(AppRoutes.staffChat);
      await tester.pumpAndSettle();
      expect(find.text('Could not load your clients'), findsOneWidget);
      harness.api
        ..clientsError = null
        ..clientPages = const [
          ['Asha'],
        ];
      await tester.tap(find.byKey(const Key('fit_error_retry')));
      await tester.pumpAndSettle();
      expect(find.text('Asha'), findsOneWidget);
    });

    testWidgets('My attendance opens from Shifts and goes back to it', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(tester);
      await tester.tap(find.byKey(StaffTab.shifts.key));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View my attendance'));
      await tester.pumpAndSettle();
      expect(find.byType(StaffAttendancePage), findsOneWidget);
      expect(find.byType(StaffBottomNavigation), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(StaffShiftsPage), findsOneWidget);
      // It can be opened directly too.
      harness.router.go(AppRoutes.staffAttendance);
      await tester.pumpAndSettle();
      expect(find.byType(StaffAttendancePage), findsOneWidget);
    });

    testWidgets('Shifts reads the schedule and own attendance once each', (
      tester,
    ) async {
      final harness = await _StaffHarness.open(tester);
      final before = harness.api.paths.length;
      await tester.tap(find.byKey(StaffTab.shifts.key));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Team schedule'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Bina Rai'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Bina Rai'), findsOneWidget);
      expect(
        harness.api.paths.skip(before),
        unorderedEquals(['staff/shifts', 'staff/attendance']),
      );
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
        audit: true,
        reviews: true,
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

    testWidgets('signing out is in Profile and asks for confirmation', (
      tester,
    ) async {
      await _StaffHarness.open(tester);
      // The dashboard bar keeps a Sign out icon beside the avatar.
      expect(find.byTooltip('Sign out').hitTestable(), findsOneWidget);
      // It asks first.
      await tester.tap(find.byTooltip('Sign out'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(find.byType(StaffHomePage), findsOneWidget);
      // The account menu offers only Profile.
      await tester.tap(find.byKey(_avatar));
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
      await tester.tap(find.byKey(ProfileAvatarButton.profileItemKey));
      await tester.pumpAndSettle();
      // Profile keeps Sign out in its top bar and at the end of the page.
      expect(find.byTooltip('Sign out'), findsOneWidget);
      final signOut = find.byKey(const Key('account_sign_out'));
      await tester.scrollUntilVisible(
        signOut,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(signOut);
      await tester.pumpAndSettle();
      await tester.tap(signOut);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsNothing);
      expect(find.byType(ProfilePage), findsOneWidget);
    });

    testWidgets('a required password change shows no staff tabs', (
      tester,
    ) async {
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
    });
  });

  group('responsive layout', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('320 px at 2x text, ${mode.name}', (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final harness = await _StaffHarness.open(
          tester,
          audit: true,
          reviews: true,
          unread: 120,
          mode: mode,
          textScale: 2,
        );
        harness.api.clientPages = const [
          ['Asha', 'Bina'],
          ['Chandra'],
        ];
        for (final path in [
          for (final tab in StaffTab.values) tab.path,
          AppRoutes.notifications,
          AppRoutes.ownProfile,
          AppRoutes.staffAttendance,
          AppRoutes.staffMealPhotos,
        ]) {
          harness.router.go(path);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: path);
          if (path == AppRoutes.staffMealPhotos) {
            expect(find.byType(StaffMealPhotosPage), findsOneWidget);
          } else {
            // Every tab label stays on screen inside the bar.
            final bar = tester.getRect(find.byType(StaffBottomNavigation));
            for (final key in _visibleTabs(tester)) {
              final tab = tester.getRect(find.byKey(key));
              expect(tab.left, greaterThanOrEqualTo(bar.left), reason: path);
              expect(tab.right, lessThanOrEqualTo(bar.right), reason: path);
            }
          }
          final scrollable = find.byType(Scrollable);
          if (scrollable.evaluate().isNotEmpty) {
            await tester.fling(scrollable.first, const Offset(0, -3000), 3000);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$path scrolled');
          }
        }
        // Let any pending read retry (ApiClient, 400 ms) finish.
        await tester.pump(const Duration(seconds: 2));
      });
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

class _QuickRepliesApi extends Interceptor {
  Map<String, Object?>? _reply;
  final writes = <Map>[];
  final createIds = <Object?>[];

  SupportChatQuickReplyRepository get repository =>
      SupportChatQuickReplyRepository(
        Dio(BaseOptions(baseUrl: 'https://api.example.test/'))
          ..interceptors.add(this),
      );

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    const path = 'support-chat-quick-replies';
    final id = 'a' * 64;
    expect(options.extra[ApiClient.expectedAccountUid], 'staff-1');
    void answer(Map<String, Object?> data) => handler.resolve(
      Response(requestOptions: options, data: {'data': data}),
    );

    if (options.method == 'GET') {
      expect(options.path, path);
      answer({
        'quick_replies': [?_reply],
      });
      return;
    }
    final body = options.data as Map;
    writes.add(body);
    switch ((options.method, options.path)) {
      case ('POST', path):
        createIds.add(body['request_id']);
        if (createIds.length == 1) {
          handler.reject(
            DioException.badResponse(
              statusCode: 503,
              requestOptions: options,
              response: Response(requestOptions: options, statusCode: 503),
            ),
          );
          return;
        }
        _reply = {
          'id': id,
          'title': body['title'],
          'text': body['text'],
          'revision': 1,
        };
        answer({'quick_reply': _reply});
      case ('PATCH', final endpoint) when endpoint == '$path/$id':
        _reply = {
          ..._reply!,
          ...Map<String, Object?>.from(body),
          'revision': 2,
        };
        answer({'quick_reply': _reply});
      case ('POST', final endpoint) when endpoint == '$path/$id/delete':
        _reply = null;
        answer({'deleted': true});
      default:
        fail(
          'Unexpected quick reply request: ${options.method} ${options.path}',
        );
    }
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
