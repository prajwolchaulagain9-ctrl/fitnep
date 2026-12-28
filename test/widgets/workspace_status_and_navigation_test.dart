import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fitnep/model/admin/client_entity.dart' as admin;
import 'package:fitnep/model/admin/client_model.dart';
import 'package:fitnep/model/authorization/assigned_client.dart';
import 'package:fitnep/model/consultations/consultation.dart';
import 'package:fitnep/model/health_assessment/client_intake.dart';
import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/packages/package_models.dart';
import 'package:fitnep/model/packages/payment_models.dart' as packages;

import '../support/admin_local_datasource.dart';

import 'package:fitnep/model/authentication/privacy_preferences.dart';
import 'package:fitnep/repo/authentication/privacy_preferences_repository.dart';
import 'package:fitnep/repo/health_assessment/intake_history_repository.dart';
import 'package:fitnep/view/authentication/pages/privacy_preferences_page.dart';
import 'package:fitnep/view/health_assessment/pages/intake_history_page.dart';
import 'package:fitnep/repo/admin/client_assignment_repository.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/view/admin/pages/client_list_page.dart';
import 'package:fitnep/view/admin/pages/client_profile_page.dart';
import 'package:fitnep/view/admin/widgets/admin_bottom_navigation.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/consultations/widgets/consultation_details_view.dart';
import 'package:fitnep/view/dietitian/widgets/dietitian_bottom_navigation.dart';
import 'package:fitnep/view/health_assessment/widgets/intake_priority_card.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/packages/pages/payment_details_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/status_badges.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/admin/client_list_controller.dart';
import 'package:fitnep/viewmodel/authentication/privacy_preferences_controller.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/offline_hosted_session.dart';
import '../support/reduced_motion.dart';
import '../features/admin/admin_fakes.dart';
import '../features/dietitian/dietitian_fakes.dart' show NoNotifications;

void main() {
  group('status mappings', () {
    test("Given plan statuses, when they show across the app, then they share one tone everywhere", () {
      final expected = {
        AssignedClientPlanStatus.noPlan: FitTone.neutral,
        AssignedClientPlanStatus.draft: FitTone.neutral,
        AssignedClientPlanStatus.submitted: FitTone.info,
        AssignedClientPlanStatus.returned: FitTone.warning,
        AssignedClientPlanStatus.approved: FitTone.success,
        AssignedClientPlanStatus.published: FitTone.success,
        AssignedClientPlanStatus.locked: FitTone.warning,
        AssignedClientPlanStatus.unavailable: FitTone.neutral,
      };
      expect(expected.keys, containsAll(AssignedClientPlanStatus.values));
      for (final MapEntry(:key, :value) in expected.entries) {
        expect(planStatusTone(key), value, reason: key.name);
      }
      expect(
        planStatusTone(
          AssignedClientPlanStatus.published,
          publicationLocked: true,
        ),
        FitTone.warning,
      );
      expect(AssignedClientPlanStatus.submitted.label, 'Submitted for review');
    });

    test("Given membership, package, and intake statuses, when they show, then each uses the shared status tones", () {
      expect(MembershipStatus.values.map(membershipStatusTone), [
        FitTone.warning,
        FitTone.success,
        FitTone.info,
        FitTone.neutral,
      ]);
      expect(packageStatusLabelTone('Active'), FitTone.success);
      expect(packageStatusLabelTone('Pending'), FitTone.warning);
      expect(packageStatusLabelTone('Scheduled'), FitTone.info);
      for (final label in ['Expired', 'Inactive', 'No package', 'Other']) {
        expect(packageStatusLabelTone(label), FitTone.neutral, reason: label);
      }
      expect(
        intakeStatusTone(ClientIntakeStatus.submitted),
        intakeStatusLabelTone('Submitted'),
      );
      expect(
        intakeStatusTone(ClientIntakeStatus.reviewed),
        intakeStatusLabelTone('Reviewed'),
      );
      expect(
        intakeStatusTone(ClientIntakeStatus.informationRequested),
        intakeStatusLabelTone('Pending information'),
      );
      expect(intakeStatusLabelTone('Pending information'), FitTone.warning);
    });

    test("Given payments, consultations, accounts, packages, and roles, when their statuses show, then each uses the shared status tones", () {
      expect(packages.PaymentStatus.values.map(paymentStatusTone), [
        FitTone.warning,
        FitTone.success,
        FitTone.danger,
      ]);
      expect(admin.PaymentStatus.values.map(paymentHistoryTone), [
        FitTone.success,
        FitTone.warning,
        FitTone.danger,
        FitTone.danger,
      ]);
      expect(ConsultationStatus.values.map(consultationStatusTone), [
        FitTone.info,
        FitTone.success,
        FitTone.neutral,
      ]);
      expect(accountStatusTone(active: true), FitTone.success);
      expect(accountStatusTone(active: false), FitTone.danger);
      expect(catalogueStatusTone(active: true), FitTone.success);
      expect(catalogueStatusTone(active: false), FitTone.neutral);
      expect(roleTone, FitTone.brand);
    });
  });

  group('readable status colours', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given every status tone in $mode, when it shows, then it meets WCAG AA",
        (tester) async {
          await tester.pumpWidget(
            _themed(
              mode,
              Column(
                children: [
                  for (final tone in FitTone.values)
                    StatusChip(label: tone.name, tone: tone),
                ],
              ),
            ),
          );
          final context = tester.element(find.byType(Column));
          for (final tone in FitTone.values) {
            final colors = fitToneColors(context, tone);
            expect(
              _contrast(colors.foreground, colors.background),
              greaterThanOrEqualTo(4.5),
              reason: tone.name,
            );
            // The label is real text, so colour never carries meaning alone.
            expect(find.text(tone.name), findsOneWidget);
          }
        },
      );

      testWidgets(
        "Given allergy and condition titles in $mode, when they show, then they are readable",
        (tester) async {
          await tester.pumpWidget(
            _themed(
              mode,
              const Column(
                children: [
                  IntakePriorityCard(
                    title: 'Allergies',
                    values: ['Peanuts'],
                    icon: Icons.warning_amber_rounded,
                    tone: FitTone.danger,
                  ),
                  IntakePriorityCard(
                    title: 'Medical conditions',
                    values: [],
                    icon: Icons.medical_information_outlined,
                    tone: FitTone.warning,
                  ),
                ],
              ),
            ),
          );
          for (final title in ['Allergies', 'Medical conditions']) {
            final text = tester.widget<Text>(find.text(title));
            final card = tester.widget<DecoratedBox>(
              find
                  .ancestor(
                    of: find.text(title),
                    matching: find.byType(DecoratedBox),
                  )
                  .first,
            );
            final background = (card.decoration as BoxDecoration).color!;
            expect(
              _contrast(text.style!.color!, background),
              greaterThanOrEqualTo(4.5),
              reason: title,
            );
          }
        },
      );

      testWidgets(
        "Given consultation chips in $mode, when they show, then they use the shared tones",
        (tester) async {
          await tester.pumpWidget(
            _themed(
              mode,
              const Column(
                children: [
                  ConsultationStatusChip(
                    status: ConsultationStatus.scheduled,
                    upcoming: true,
                  ),
                  ConsultationStatusChip(
                    status: ConsultationStatus.completed,
                    upcoming: false,
                  ),
                  ConsultationStatusChip(
                    status: ConsultationStatus.cancelled,
                    upcoming: false,
                  ),
                ],
              ),
            ),
          );
          final chips = tester
              .widgetList<StatusChip>(find.byType(StatusChip))
              .map((chip) => (chip.label, chip.tone));
          expect(chips, [
            ('Upcoming', FitTone.info),
            ('Completed', FitTone.success),
            ('Cancelled', FitTone.neutral),
          ]);
        },
      );
    }
  });

  group('notification tab badges', () {
    const tabKey = ValueKey('test_notifications_tab');

    Widget bar(int count) => FitTabBar(
      selectedIndex: 0,
      onSelected: (_) {},
      items: [
        const FitTabItem(
          key: ValueKey('test_home_tab'),
          label: 'Home',
          icon: Icons.home_outlined,
          selectedIcon: Icons.home_rounded,
        ),
        FitTabItem(
          key: tabKey,
          label: 'Notifications',
          icon: Icons.notifications_none_rounded,
          selectedIcon: Icons.notifications_rounded,
          badgeCount: count,
        ),
      ],
    );

    testWidgets(
      "Given a notification badge, when its count is zero, counted, or over 99, then it is hidden at zero, counted, capped at 99+, and announced",
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(_themed(ThemeMode.light, bar(0)));
        expect(find.byKey(fitTabBadgeKey(tabKey)), findsNothing);
        expect(find.bySemanticsLabel('Notifications'), findsOneWidget);

        await tester.pumpWidget(_themed(ThemeMode.light, bar(3)));
        expect(find.byKey(fitTabBadgeKey(tabKey)), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Notifications, 3 unread'),
          findsOneWidget,
        );

        await tester.pumpWidget(_themed(ThemeMode.light, bar(150)));
        expect(find.text('99+'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Notifications, 150 unread'),
          findsOneWidget,
        );
        semantics.dispose();
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given the dietitian and admin bars in $mode at 320px and 2x text, when they show, then they fit the screen",
        (tester) async {
          _narrow(tester);
          // Since D1 the dietitian bar has four tabs and no badge (the count
          // is on the Home bell); the admin bar keeps five.
          for (final (navigation, prefix, tabCount, badge) in [
            (const DietitianBottomNavigation(), 'dietitian_tab_', 4, false),
            (const AdminBottomNavigation(), 'admin_tab_', 5, true),
          ]) {
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  unreadNotificationCountProvider.overrideWithValue(120),
                ],
                child: _themed(
                  mode,
                  Scaffold(bottomNavigationBar: navigation),
                  textScale: 2,
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: prefix);
            expect(
              find.text('99+'),
              badge ? findsOneWidget : findsNothing,
              reason: prefix,
            );
            final tabs = find.byWidgetPredicate(
              (widget) =>
                  widget.key is ValueKey<String> &&
                  (widget.key! as ValueKey<String>).value.startsWith(prefix),
            );
            expect(tabs, findsNWidgets(tabCount));
            for (final element in tabs.evaluate()) {
              final rect = tester.getRect(find.byWidget(element.widget));
              expect(rect.right, lessThanOrEqualTo(320), reason: prefix);
              expect(rect.height, greaterThanOrEqualTo(48), reason: prefix);
            }
          }
        },
      );
    }

    testWidgets(
      "Given the notification list, when the badge updates, then it follows the list without new requests",
      (tester) async {
        final repository = _CountingNotifications([
          _notification('a', isRead: false),
          _notification('b', isRead: false),
          _notification('c', isRead: true),
        ]);
        final container = ProviderContainer(
          overrides: [
            notificationRepositoryProvider.overrideWithValue(repository),
          ],
        );
        addTearDown(container.dispose);
        Future<void> pumpBar(Widget navigation) => tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: _themed(
              ThemeMode.light,
              Scaffold(bottomNavigationBar: navigation),
            ),
          ),
        );

        await pumpBar(const AdminBottomNavigation());
        await tester.pumpAndSettle();
        final badge = find.byKey(
          fitTabBadgeKey(const ValueKey('admin_tab_notifications')),
        );
        expect(badge, findsOneWidget);
        expect(find.text('2'), findsOneWidget);

        // Another bar for the same session reuses the loaded list.
        await pumpBar(const DietitianBottomNavigation());
        await tester.pumpAndSettle();
        await pumpBar(const AdminBottomNavigation());
        await tester.pumpAndSettle();
        expect(repository.loads, 1);

        await container
            .read(notificationControllerProvider.notifier)
            .markAsRead('a');
        await tester.pumpAndSettle();
        expect(find.text('1'), findsOneWidget);

        await container
            .read(notificationControllerProvider.notifier)
            .markAllAsRead();
        await tester.pumpAndSettle();
        expect(badge, findsNothing);

        // A new account (the router invalidates the list) loads it afresh.
        repository.items = [_notification('d', isRead: false)];
        container.invalidate(notificationControllerProvider);
        await tester.pumpAndSettle();
        expect(repository.loads, 3);
        expect(find.text('1'), findsOneWidget);
      },
    );
  });

  group('notifications screen', () {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given list and error states in $mode at 320px and 2x text, when they show, then they fit the screen",
        (tester) async {
          _narrow(tester);
          final repository = _CountingNotifications([
            _notification('Plan updated with a long title for small screens'),
            _notification('Payment verified', isRead: true),
          ]);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                notificationRepositoryProvider.overrideWithValue(repository),
                routeSessionProvider.overrideWith((_) async => null),
              ],
              child: _themed(mode, const NotificationsPage(), textScale: 2),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Mark all as read'), findsOneWidget);
          expect(find.text('Unread'), findsOneWidget);
          expect(find.text('1 unread'), findsOneWidget);

          repository.failure = Exception('SocketException: refused');
          await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Could not load notifications'), findsOneWidget);
          expect(find.byKey(const Key('fit_error_retry')), findsOneWidget);
          expect(find.text('Try again'), findsOneWidget);
          expect(find.textContaining('Exception'), findsNothing);

          repository.failure = null;
          // At 2x text the error state scrolls; the button stays reachable.
          await tester.ensureVisible(find.byKey(const Key('fit_error_retry')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('fit_error_retry')));
          await tester.pumpAndSettle();
          expect(
            find.text('Plan updated with a long title for small screens'),
            findsOneWidget,
          );
        },
      );
    }
  });

  group('admin payment history', () {
    test("Given payment records, when they are marked openable, then only real payment records are marked openable", () {
      final model = ClientModel.fromJson({
        ..._clientJson,
        'paymentHistory': [
          {
            'id': 'pay-real',
            'date': '2026-11-01T00:00:00.000Z',
            'amount': 4500,
            'status': 'pending',
            'description': 'Standard',
            'source': 'payment',
          },
          {
            'id': 'pay_old_1',
            'date': '2026-01-01T00:00:00.000Z',
            'amount': 3000,
            'status': 'overdue',
            'description': 'Monthly subscription',
          },
        ],
      });
      expect(model.paymentHistory.map((entry) => entry.isPaymentRecord), [
        true,
        false,
      ]);
      final again = ClientModel.fromJson(model.toJson());
      expect(again.paymentHistory.map((entry) => entry.isPaymentRecord), [
        true,
        false,
      ]);
    });

    testWidgets(
      "Given a real payment and an older entry, when the user opens them, then the real payment opens its details and the older entry stays",
      (tester) async {
        final (router, _) = await _pumpAdmin(
          tester,
          '/admin/clients/client_001',
          clients: _PaymentHistoryClients(),
        );
        // Advance the fixture's profile and audit reads in reduced motion.
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        final real = find.byKey(const ValueKey('payment_history_pay-real'));
        final legacy = find.byKey(const ValueKey('payment_history_pay_old_1'));
        await tester.scrollUntilVisible(legacy, 200);
        await tester.pumpAndSettle();
        expect(real, findsOneWidget);
        expect(
          find.descendant(of: real, matching: find.byType(InkWell)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: legacy, matching: find.byType(InkWell)),
          findsNothing,
        );
        expect(find.text('Overdue'), findsOneWidget);

        final legacyText = find.descendant(
          of: legacy,
          matching: find.text('Monthly subscription'),
        );
        await tester.ensureVisible(legacyText);
        await tester.pumpAndSettle();
        await tester.tap(legacyText);
        await tester.pumpAndSettle();
        expect(find.byType(PaymentDetailsPage), findsNothing);
        expect(find.byType(ClientProfilePage), findsOneWidget);

        await tester.ensureVisible(real);
        await tester.pumpAndSettle();
        await tester.tap(real);
        await tester.pumpAndSettle();
        expect(find.byType(PaymentDetailsPage), findsOneWidget);
        expect(find.text('Standard package'), findsNothing);
        // Let any delayed work started by the details page finish.
        await tester.pump(const Duration(seconds: 2));
        expect(router.canPop(), isTrue);
      },
    );
  });

  group('admin clients sign-out', () {
    for (final (label, width) in [('icon', 1200.0), ('menu', 360.0)]) {
      testWidgets(
        "Given the $label prompt, when it is tapped, then it asks first and then opens the login page",
        (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final auth = _Auth();
          final (router, _) = await _pumpAdmin(
            tester,
            AppRoutes.adminClients,
            auth: auth,
          );
          expect(find.byType(ClientListPage), findsOneWidget);

          Future<void> start() async {
            if (label == 'icon') {
              await tester.tap(find.byTooltip('Sign out'));
            } else {
              await tester.tap(find.byTooltip('More options'));
              await tester.pumpAndSettle();
              await tester.tap(find.text('Sign out'));
            }
            await tester.pumpAndSettle();
          }

          await start();
          expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
          await tester.tap(find.byKey(const Key('sign_out_cancel')));
          await tester.pumpAndSettle();
          expect(auth.signOuts, 0);
          expect(find.byType(ClientListPage), findsOneWidget);

          await start();
          await tester.tap(find.byKey(const Key('sign_out_confirm')));
          await tester.pumpAndSettle();
          expect(auth.signOuts, 1);
          expect(
            router.routeInformationProvider.value.uri.path,
            AppRoutes.loginPath,
          );
        },
      );
    }
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given intake history and privacy states in $mode at 320px and 2x text, when they show, then they fit the screen",
      (tester) async {
        _narrow(tester);
        final history = _History();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              intakeHistoryRepositoryProvider.overrideWithValue(history),
              privacyPreferencesRepositoryProvider.overrideWithValue(
                _BrokenPrivacy(),
              ),
            ],
            child: _themed(
              mode,
              IntakeHistoryPage(clientId: 'c', openVersion: (_, _) async {}),
              textScale: 2,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Version 3'), findsOneWidget);
        expect(find.text('Version 2'), findsOneWidget);
        final first = tester.getRect(find.text('Version 3'));
        final second = tester.getRect(find.text('Version 2'));
        expect(second.top - first.bottom, greaterThan(10), reason: 'cards gap');

        history.failure = true;
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Could not load intake history'), findsOneWidget);
        expect(find.byKey(const Key('fit_error_retry')), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              privacyPreferencesRepositoryProvider.overrideWithValue(
                _BrokenPrivacy(),
              ),
            ],
            child: _themed(mode, const PrivacyPreferencesPage(), textScale: 2),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text('Could not load your privacy choices.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('fit_error_retry')), findsOneWidget);
        expect(find.byTooltip('Privacy Policy'), findsOneWidget);
      },
    );
  }

  testWidgets(
    "Given a plan error on My Plan, when the error shows, then My Plan shows friendly text instead of technical errors",
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authorizationRepositoryProvider.overrideWithValue(_BrokenPlans()),
            routeSessionProvider.overrideWith(
              (_) async => (
                uid: 'client',
                role: FitNepRole.client,
                auditRead: false,
                paymentsVerify: false,
                plansReview: false,
              ),
            ),
          ],
          child: const MaterialApp(
            home: ClientRecordsPage(clientId: 'client', plansOnly: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('FitNep could not load this section. Please try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('FormatException'), findsNothing);
    },
  );
}

// ── Helpers ────────────────────────────────────────────────────────────────

Widget _themed(ThemeMode mode, Widget child, {double textScale = 1}) =>
    MaterialApp(
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: mode,
      builder: (context, app) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: app!,
      ),
      home:
          child is Scaffold ||
              child is NotificationsPage ||
              child is IntakeHistoryPage ||
              child is PrivacyPreferencesPage
          ? child
          : Scaffold(body: SingleChildScrollView(child: child)),
    );

void _narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

NotificationEntity _notification(String title, {bool isRead = false}) =>
    NotificationEntity(
      id: title,
      recipientId: 'user-1',
      title: title,
      message: 'Notification message',
      type: NotificationType.dietPlan,
      referenceId: 'plan-1',
      isRead: isRead,
      createdAt: DateTime.utc(2026, 12, 1),
    );

class _CountingNotifications implements NotificationRepository {
  _CountingNotifications(this.items);

  List<NotificationEntity> items;
  Object? failure;
  int loads = 0;

  @override
  Future<List<NotificationEntity>> getNotifications() async {
    loads++;
    if (failure case final error?) throw error;
    return items;
  }

  @override
  Future<void> markAsRead(String notificationId) async {
    items = [
      for (final item in items)
        item.id == notificationId ? item.copyWith(isRead: true) : item,
    ];
  }

  @override
  Future<void> markAllAsRead() async {
    items = [for (final item in items) item.copyWith(isRead: true)];
  }
}

class _Auth extends AuthenticationController {
  int signOuts = 0;

  @override
  Future<bool> signOut() async {
    signOuts++;
    return true;
  }
}

class _History extends Fake implements IntakeHistoryRepository {
  bool failure = false;

  @override
  Future<IntakeHistoryPageData> listVersions(
    String clientId, {
    int? before,
  }) async {
    if (failure) throw Exception('offline');
    return (
      versions: [
        (version: 3, submittedAt: DateTime.utc(2026, 11, 2)),
        (version: 2, submittedAt: DateTime.utc(2026, 10, 2)),
      ],
      nextBefore: null,
    );
  }
}

class _BrokenPrivacy extends Fake implements PrivacyPreferencesRepository {
  @override
  Future<PrivacyPreferences> loadPreferences() async =>
      throw Exception('offline');
}

class _BrokenPlans extends Fake implements AuthorizationRepository {
  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async =>
      throw const FormatException('Unexpected character at 1');
}

const _clientJson = <String, dynamic>{
  'id': 'client_001',
  'name': 'Asha Sharma',
  'email': 'asha@example.test',
  'status': 'active',
  'joinDate': '2026-01-01T00:00:00.000Z',
  'assignedDietitianId': '',
  'assignedDietitianName': '',
};

/// Gives the first client one real payment record and one older entry.
class _PaymentHistoryClients extends AdminLocalDatasource {
  @override
  Future<admin.ClientEntity> getClientById(String id) async =>
      (await super.getClientById(id)).copyWith(
        paymentHistory: [
          admin.PaymentHistoryEntry(
            id: 'pay-real',
            date: DateTime.utc(2026, 11, 1),
            amount: 4500,
            status: admin.PaymentStatus.pending,
            description: 'Standard package',
            isPaymentRecord: true,
          ),
          admin.PaymentHistoryEntry(
            id: 'pay_old_1',
            date: DateTime.utc(2026, 1, 1),
            amount: 3000,
            status: admin.PaymentStatus.overdue,
            description: 'Monthly subscription',
          ),
        ],
      );
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);

Future<(GoRouter, ProviderContainer)> _pumpAdmin(
  WidgetTester tester,
  String location, {
  AdminLocalDatasource? clients,
  AuthenticationController? auth,
}) async {
  useReducedMotion(tester);
  final base = DateTime.utc(2026, 12, 1);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: 'admin-1',
          role: FitNepRole.admin,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      accountSessionProvider.overrideWith(
        (ref) => Stream.value(adminAccount()),
      ),
      authorizationRepositoryProvider.overrideWithValue(AdminApi()),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
      clientAssignmentRepositoryProvider.overrideWithValue(
        ClientAssignmentRepository(
          Dio(BaseOptions(baseUrl: 'https://fitnep.test/')),
        ),
      ),
      adminDatasourceProvider.overrideWithValue(
        clients ?? AdminLocalDatasource(),
      ),
      paymentDetailsProvider.overrideWith(
        (ref, id) async => (
          payment: pendingPayment(id, base),
          adjustments: const <packages.PaymentAdjustment>[],
        ),
      ),
      paymentProofProvider.overrideWith((ref, id) async => _png),
      if (auth != null)
        authenticationControllerProvider.overrideWith(() => auth),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider);
  router.go(location);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (router, container);
}
