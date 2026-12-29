import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:fitnep/model/authentication/privacy_preferences.dart';
import 'package:fitnep/model/authorization/account.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/packages/package_models.dart';
import 'package:fitnep/model/packages/package_purchase_entity.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/reminder_preferences_repository.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/view/account/widgets/account_header.dart';
import 'package:fitnep/view/admin/pages/admin_home_page.dart';
import 'package:fitnep/view/authentication/pages/privacy_policy_page.dart';
import 'package:fitnep/view/authentication/pages/privacy_preferences_page.dart';
import 'package:fitnep/view/authentication/pages/terms_and_conditions_page.dart';
import 'package:fitnep/view/onboarding/pages/about_page.dart';
import 'package:fitnep/view/packages/pages/membership_page.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/dietitian/pages/dietitian_home_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/role_home.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/account/own_profile_controller.dart';
import 'package:fitnep/viewmodel/admin/package_management_controller.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/authentication/privacy_preferences_controller.dart';
import 'package:fitnep/viewmodel/authorization/account_session.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/viewmodel/packages/membership_controller.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../support/offline_hosted_session.dart';
import '../../support/reduced_motion.dart';
import '../dietitian/dietitian_fakes.dart' show NoNotifications;

/// Records every request and applies profile saves like the backend does.
class _HubApi extends Fake implements AuthorizationRepository {
  _HubApi(FitNepRole role, {bool audit = false, bool payments = false})
    : account = {
        'id': 'user-1',
        'role': role.name,
        'account_status': 'active',
        'created_at': '2025-03-04T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'full_name': switch (role) {
          FitNepRole.dietitian => 'Dt. Pratik Ojha',
          FitNepRole.admin => 'Mira Karki',
          FitNepRole.staff => 'Hari Shrestha',
          FitNepRole.client => 'Asha Sharma',
        },
        'email': 'user@example.test',
        if (role == FitNepRole.staff) 'audit_read': audit,
        if (role == FitNepRole.staff) 'payments_verify': payments,
        if (role == FitNepRole.client) ...{
          'date_of_birth': '1995-06-15',
          'contact_email': null,
          'contact_phone': null,
          'guardian_consent_confirmed': false,
        },
      };

  final Map<String, dynamic> account;
  final requests = <String>[];
  final saves = <Map<String, dynamic>>[];
  Object? saveError;

  int get profileReads =>
      requests.where((request) => request == 'GET profile/me').length;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    requests.add('$method $path');
    if (path == 'profile/me' && method == 'PATCH') {
      if (saveError case final error?) throw error;
      saves.add(Map.of(data!));
      account.addAll(data);
      return {'account': Map.of(account)};
    }
    return switch (path) {
      'profile/me' => {'account': Map.of(account)},
      'dietitian/consultations' => {'consultations': const []},
      _ => <String, dynamic>{},
    };
  }
}

class _Auth extends AuthenticationController {
  _Auth({this.succeed = true});
  final bool succeed;
  int signOuts = 0;

  @override
  Future<bool> signOut() async {
    signOuts++;
    if (!succeed) {
      state = const AuthenticationActionState(
        errorMessage: 'We couldn’t sign you out. Please try again.',
      );
    }
    return succeed;
  }
}

class _Membership extends MembershipController {
  _Membership(this.purchase);
  final PackagePurchaseEntity? purchase;
  @override
  MembershipState build() => MembershipState(purchase: purchase);
}

class _Privacy extends PrivacyPreferencesController {
  @override
  Future<PrivacyPreferences> build() async => PrivacyPreferences.defaults;
}

class _ReminderRepository extends Fake
    implements ReminderPreferencesRepository {
  ReminderPreferences saved = (
    mealEnabled: false,
    weightEnabled: false,
    mealMinutesBefore: 15,
    mealRevision: 0,
    weightSchedule: null,
    weightCompletedPeriod: null,
    isSaving: false,
  );
  final updates = StreamController<ReminderPreferences>.broadcast();
  Object? loadError;
  int reads = 0;

  @override
  Stream<ReminderPreferences> watch(String uid) async* {
    expect(uid, 'user-1');
    reads++;
    if (loadError case final failure?) throw failure;
    yield saved;
    yield* updates.stream;
  }

  @override
  Future<void> save(
    String uid, {
    bool? mealEnabled,
    bool? weightEnabled,
    int? mealMinutesBefore,
  }) async {
    expect(uid, 'user-1');
    expect([?mealEnabled, ?weightEnabled, ?mealMinutesBefore], hasLength(1));
    saved = (
      mealEnabled: mealEnabled ?? saved.mealEnabled,
      weightEnabled: weightEnabled ?? saved.weightEnabled,
      mealMinutesBefore: mealMinutesBefore ?? saved.mealMinutesBefore,
      mealRevision: saved.mealRevision,
      weightSchedule: saved.weightSchedule,
      weightCompletedPeriod: saved.weightCompletedPeriod,
      isSaving: false,
    );
    updates.add(saved);
  }
}

final _purchase = PackagePurchaseEntity(
  id: 'purchase-1',
  packageId: 'package-1',
  packageName: 'Three-month plan',
  pricePaid: 9000,
  durationMonths: 3,
  featureDescription: 'Meal plans',
  purchasedAt: DateTime.utc(2026, 1, 1),
  expiresAt: DateTime.utc(2099, 4, 1),
);

Future<({GoRouter router, ProviderContainer container})> _open(
  WidgetTester tester,
  _HubApi api,
  String location, {
  _Auth? auth,
  ThemeMode mode = ThemeMode.light,
  double textScale = 1,
  String? signInMethod,
  PackagePurchaseEntity? purchase,
  _ReminderRepository? reminderRepository,
}) async {
  useReducedMotion(tester);
  final account = FitNepAccount.fromJson(api.account);
  final reminders = reminderRepository ?? _ReminderRepository();
  if (reminderRepository == null) addTearDown(reminders.updates.close);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: account.id,
          role: account.role,
          auditRead: account.auditRead,
          paymentsVerify: account.paymentsVerify,
          plansReview: false,
        ),
      ),
      accountSessionProvider.overrideWith((ref) => Stream.value(account)),
      authorizationRepositoryProvider.overrideWithValue(api),
      reminderPreferencesRepositoryProvider.overrideWithValue(reminders),
      authenticationControllerProvider.overrideWith(() => auth ?? _Auth()),
      notificationRepositoryProvider.overrideWithValue(NoNotifications()),
      signInMethodProvider.overrideWith((ref) => signInMethod),
      membershipControllerProvider.overrideWith(() => _Membership(purchase)),
      clientOnboardingStatusProvider.overrideWith(
        (ref, uid) async => ClientOnboardingStatus.completed,
      ),
      privacyPreferencesControllerProvider.overrideWith(_Privacy.new),
      packageMembershipsProvider.overrideWith(
        (ref) async => const <PackageMembership>[],
      ),
      paymentHistoryProvider.overrideWith((ref) async => const []),
      paymentCheckoutProvider.overrideWith((ref) async => null),
      paymentReviewQueueProvider.overrideWith((ref, status) async => const []),
      activePackagesProvider.overrideWith((ref) async => const []),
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
  return (router: router, container: container);
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    "Given a full name, when initials are made, then they use up to two words",
    () {
      expect(accountInitials('Asha Sharma Thapa'), 'AS');
      expect(accountInitials('  mira '), 'M');
      expect(accountInitials(''), '?');
    },
  );

  group('each role sees the right groups', () {
    testWidgets(
      "Given the client role, when the account hub opens, then the client sees the client groups",
      (tester) async {
        await _open(
          tester,
          _HubApi(FitNepRole.client),
          AppRoutes.ownProfile,
          purchase: _purchase,
          signInMethod: 'Google',
        );
        expect(find.byType(ProfilePage), findsOneWidget);
        expect(find.byKey(const Key('account_header_name')), findsOneWidget);
        expect(find.text('Asha Sharma'), findsWidgets);
        expect(find.text('AS'), findsOneWidget);
        expect(find.text('Client'), findsOneWidget);
        expect(find.text('Member since March 2025'), findsOneWidget);
        expect(find.text('Date of birth'), findsOneWidget);
        expect(find.text('Contact email (optional)'), findsOneWidget);
        expect(find.text('Phone number (optional)'), findsOneWidget);
        await _scrollTo(tester, find.text('Health information'));
        await _scrollTo(tester, find.byKey(const Key('account_membership')));
        expect(find.text('Three-month plan • Active'), findsOneWidget);
        await _scrollTo(tester, find.byKey(const Key('account_privacy')));
        await _scrollTo(
          tester,
          find.byKey(const Key('account_sign_in_method')),
        );
        expect(find.text('Google'), findsOneWidget);
        await _scrollTo(tester, find.byKey(const Key('account_sign_out')));
        expect(find.byKey(const Key('account_staff_payments')), findsNothing);
      },
    );

    testWidgets(
      "Given reminder settings, when the user changes them, then each saves independently and reloads",
      (tester) async {
        final store = _ReminderRepository();
        addTearDown(store.updates.close);
        final api = _HubApi(FitNepRole.client);
        await _open(
          tester,
          api,
          AppRoutes.ownProfile,
          reminderRepository: store,
        );

        final meal = find.widgetWithText(SwitchListTile, 'Meal reminders');
        final weight = find.widgetWithText(
          SwitchListTile,
          'Weight update reminders',
        );
        final time = find.text('Meal reminder time');
        Future<void> tapSetting(Finder finder) async {
          await Scrollable.ensureVisible(
            tester.element(finder),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        bool enabled(Finder finder) =>
            tester.widget<SwitchListTile>(finder).value;

        expect(store.reads, 1);
        await _scrollTo(tester, meal);
        expect(find.text('Notification settings'), findsOneWidget);
        expect(enabled(meal), isFalse);
        expect(enabled(weight), isFalse);
        expect(find.text('15 minutes before'), findsOneWidget);
        expect(
          find.text('Not set. No weight reminders are scheduled.'),
          findsOneWidget,
        );

        await tapSetting(meal);
        expect(enabled(meal), isTrue);
        expect(enabled(weight), isFalse);
        await tapSetting(weight);
        expect(enabled(meal), isTrue);
        expect(enabled(weight), isTrue);
        await tapSetting(time);
        final options = tester.widgetList<RadioListTile<int>>(
          find.byType(RadioListTile<int>),
        );
        expect(options.map((option) => option.value), [5, 10, 15, 30, 60]);
        await tester.tap(find.text('60 minutes before').hitTestable());
        await tester.pumpAndSettle();
        await tapSetting(meal);
        expect(enabled(meal), isFalse);
        expect(enabled(weight), isTrue);
        expect(find.text('60 minutes before'), findsOneWidget);
        expect(store.saved, (
          mealEnabled: false,
          weightEnabled: true,
          mealMinutesBefore: 60,
          mealRevision: 0,
          weightSchedule: null,
          weightCompletedPeriod: null,
          isSaving: false,
        ));

        await tapSetting(find.text('Weight update schedule'));
        await tester.tap(find.text('Save schedule'));
        await tester.pumpAndSettle();
        expect(find.text('Enter 1 to 365 days.'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(
          api.requests,
          isNot(contains('PUT clients/user-1/weight-reminder-schedule')),
        );

        await _open(
          tester,
          api,
          AppRoutes.ownProfile,
          reminderRepository: store,
        );
        expect(store.reads, 2);
        await _scrollTo(tester, meal);
        expect(enabled(meal), isFalse);
        expect(enabled(weight), isTrue);
        expect(find.text('60 minutes before'), findsOneWidget);
      },
    );

    testWidgets(
      "Given Firebase denies access, when the reminder page opens, then the reminder switches stay visible",
      (tester) async {
        final store = _ReminderRepository()
          ..loadError = FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          );
        addTearDown(store.updates.close);
        await _open(
          tester,
          _HubApi(FitNepRole.client),
          AppRoutes.ownProfile,
          reminderRepository: store,
        );

        final meal = find.widgetWithText(SwitchListTile, 'Meal reminders');
        final weight = find.widgetWithText(
          SwitchListTile,
          'Weight update reminders',
        );
        await _scrollTo(tester, meal);
        expect(tester.widget<SwitchListTile>(meal).onChanged, isNull);
        expect(tester.widget<SwitchListTile>(weight).onChanged, isNull);
        expect(
          find.text('Firebase denied access to your reminder settings.'),
          findsOneWidget,
        );

        final retry = find.byKey(const Key('fit_error_retry'));
        await Scrollable.ensureVisible(tester.element(retry), alignment: 0.5);
        await tester.pumpAndSettle();
        store.loadError = null;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(meal).onChanged, isNotNull);
        expect(tester.widget<SwitchListTile>(weight).onChanged, isNotNull);
      },
    );

    for (final role in [FitNepRole.dietitian, FitNepRole.admin]) {
      testWidgets(
        'Given the ${role.name} role, when the account hub opens, then it shows only the role fields and no client groups',
        (tester) async {
          await _open(tester, _HubApi(role), AppRoutes.ownProfile);
          expect(find.text(role.label), findsOneWidget);
          expect(find.text('Full name'), findsOneWidget);
          // Only clients have these fields and groups.
          expect(find.text('Date of birth'), findsNothing);
          expect(find.text('Contact email (optional)'), findsNothing);
          expect(find.text('Health information'), findsNothing);
          expect(find.text('Notification settings'), findsNothing);
          expect(find.byKey(const Key('account_membership')), findsNothing);
          expect(find.byKey(const Key('account_privacy')), findsNothing);
          expect(find.byKey(const Key('account_staff_audit')), findsNothing);
          await _scrollTo(tester, find.byKey(const Key('account_sign_out')));
        },
      );
    }

    for (final (audit, payments) in [
      (false, false),
      (true, false),
      (false, true),
      (true, true),
    ]) {
      testWidgets(
        "Given the staff role with audit $audit and payments $payments, when the account hub opens, then the staff sees the matching groups",
        (tester) async {
          await _open(
            tester,
            _HubApi(FitNepRole.staff, audit: audit, payments: payments),
            AppRoutes.ownProfile,
          );
          expect(find.text('Staff'), findsOneWidget);
          expect(find.text('Date of birth'), findsNothing);
          expect(find.byKey(const Key('account_membership')), findsNothing);
          expect(find.text('Notification settings'), findsNothing);
          String label(bool value) => value ? 'Allowed' : 'Not allowed';
          for (final (key, value) in [
            ('account_staff_payments', payments),
            ('account_staff_audit', audit),
          ]) {
            final tile = find.byKey(Key(key));
            await _scrollTo(tester, tile);
            expect(
              find.descendant(of: tile, matching: find.text(label(value))),
              findsOneWidget,
            );
          }
          // Display only: no admin-only destinations appear in the hub.
          for (final text in [
            'Users and roles',
            'Staff accounts',
            'Payment approvals',
            'Audit logs',
            'Package management',
          ]) {
            expect(find.text(text), findsNothing);
          }
        },
      );
    }
  });

  group('profile editing', () {
    testWidgets(
      "Given a client edits contact details, when the details are saved once, then Save is disabled while the details are unchanged",
      (tester) async {
        final api = _HubApi(FitNepRole.client);
        await _open(tester, api, AppRoutes.ownProfile);
        final save = find.byKey(const Key('profile_save'));
        await _scrollTo(tester, save);
        expect(tester.widget<FilledButton>(save).onPressed, isNull);

        await tester.enterText(
          find.byKey(const Key('profile_phone')),
          '+977 980-1234567',
        );
        await tester.enterText(
          find.byKey(const Key('profile_contact_email')),
          'asha.contact@example.test',
        );
        await tester.pump();
        await _scrollTo(tester, save);
        await tester.tap(save);
        await tester.pump();
        await tester.tap(save, warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(api.saves, hasLength(1));
        expect(api.saves.single, {
          'full_name': 'Asha Sharma',
          'date_of_birth': '1995-06-15',
          'contact_email': 'asha.contact@example.test',
          'contact_phone': '+977 980-1234567',
          'guardian_consent_confirmed': false,
        });
        expect(find.text('Profile updated.'), findsOneWidget);
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
      },
    );

    testWidgets(
      "Given a non-client role edits a profile, when the profile is saved, then only the name is sent",
      (tester) async {
        final api = _HubApi(FitNepRole.staff);
        await _open(tester, api, AppRoutes.ownProfile);
        await tester.enterText(
          find.byKey(const Key('profile_full_name')),
          'Hari Prasad Shrestha',
        );
        await tester.pump();
        await _scrollTo(tester, find.byKey(const Key('profile_save')));
        await tester.tap(find.byKey(const Key('profile_save')));
        await tester.pumpAndSettle();
        expect(api.saves.single, {'full_name': 'Hari Prasad Shrestha'});
        expect(find.text('Hari Prasad Shrestha'), findsWidgets);
      },
    );

    testWidgets(
      "Given invalid profile input, when the user submits the form, then the error is caught before any request",
      (tester) async {
        final api = _HubApi(FitNepRole.client);
        await _open(tester, api, AppRoutes.ownProfile);
        final save = find.byKey(const Key('profile_save'));
        final error = find.byKey(const Key('profile_error'));

        Future<void> attempt(String key, String value, String message) async {
          await tester.enterText(find.byKey(Key(key)), value);
          await tester.pump();
          await _scrollTo(tester, save);
          await tester.tap(save);
          await tester.pumpAndSettle();
          expect(
            tester.widget<FitErrorText>(error).message,
            message,
            reason: '$key = $value',
          );
        }

        await attempt('profile_full_name', '   ', 'Enter your full name.');
        await tester.enterText(
          find.byKey(const Key('profile_full_name')),
          'Asha Sharma',
        );
        await attempt(
          'profile_date_of_birth',
          '1995-13-40',
          'Enter a valid date of birth in YYYY-MM-DD format.',
        );
        await tester.enterText(
          find.byKey(const Key('profile_date_of_birth')),
          '1995-06-15',
        );
        await attempt(
          'profile_contact_email',
          'not-an-email',
          'Enter a valid contact email.',
        );
        await tester.enterText(
          find.byKey(const Key('profile_contact_email')),
          '',
        );
        await attempt(
          'profile_phone',
          '12-34',
          'Enter a phone number with 7 to 15 digits.',
        );
        expect(api.saves, isEmpty);
      },
    );

    testWidgets(
      "Given an under-18 date of birth, when the profile is saved, then guardian consent is requested",
      (tester) async {
        final api = _HubApi(FitNepRole.client);
        await _open(tester, api, AppRoutes.ownProfile);
        final now = DateTime.now();
        await tester.enterText(
          find.byKey(const Key('profile_date_of_birth')),
          '${now.year - 15}-01-01',
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
      },
    );

    testWidgets(
      "Given the server rejects a profile save, when the rejection arrives, then it is shown and nothing is lost",
      (tester) async {
        final api = _HubApi(FitNepRole.admin)
          ..saveError = const AuthorizationFailure(
            'Supply a full name of 1 to 120 characters.',
          );
        await _open(tester, api, AppRoutes.ownProfile);
        await tester.enterText(
          find.byKey(const Key('profile_full_name')),
          'Mira K.',
        );
        await tester.pump();
        await _scrollTo(tester, find.byKey(const Key('profile_save')));
        await tester.tap(find.byKey(const Key('profile_save')));
        await tester.pumpAndSettle();
        expect(
          find.text('Supply a full name of 1 to 120 characters.'),
          findsOneWidget,
        );
        expect(find.text('Mira K.'), findsOneWidget);
      },
    );

    testWidgets(
      "Given the profile fails to load, when the error is shown, then Try again is offered",
      (tester) async {
        final api = _FailingOnce(FitNepRole.dietitian);
        await _open(tester, api, AppRoutes.ownProfile);
        expect(find.text('Profile unavailable'), findsOneWidget);
        await tester.tap(find.byKey(const Key('fit_error_retry')));
        await tester.pumpAndSettle();
        expect(find.byType(AccountHeader), findsOneWidget);
      },
    );

    testWidgets(
      "Given the profile fails to load, when the error is shown, then appearance and sign-out are still offered",
      (tester) async {
        final api = _FailingOnce(FitNepRole.client);
        await _open(tester, api, AppRoutes.ownProfile);
        expect(find.text('Profile unavailable'), findsOneWidget);
        // Sign-out stays in the app bar until the profile loads.
        expect(find.byTooltip('Sign out').hitTestable(), findsOneWidget);
        // Appearance and the information pages need no profile data.
        for (final key in [
          'account_appearance',
          'account_about',
          'account_privacy_policy',
          'account_terms',
        ]) {
          await _scrollTo(tester, find.byKey(Key(key)));
          expect(find.byKey(Key(key)), findsOneWidget, reason: key);
        }
        await _scrollTo(tester, find.byKey(const Key('account_appearance')));
        await tester.tap(find.byKey(const Key('account_appearance')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Dark').last);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('account_appearance')),
            matching: find.text('Dark'),
          ),
          findsOneWidget,
        );
        // Personal details and sign-out from the loaded hub are not shown.
        expect(find.byKey(const Key('account_sign_out')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  for (final (role, homePath, homeType, before, after) in [
    (
      FitNepRole.dietitian,
      AppRoutes.dietitianHome,
      DietitianHomePage,
      'Pratik',
      'Sita',
    ),
    (FitNepRole.admin, AppRoutes.adminHome, AdminHomePage, 'Mira', 'Sita'),
  ]) {
    testWidgets(
      "Given the ${role.name} Home page, when the user changes their name, then the greeting updates without repeated profile requests",
      (tester) async {
        final api = _HubApi(role);
        final (:router, container: _) = await _open(tester, api, homePath);
        expect(find.byType(homeType), findsOneWidget);
        expect(
          find.textContaining(RegExp('^👋 Good \\w+, $before\$')),
          findsOneWidget,
        );
        expect(api.profileReads, 1);

        router.go(AppRoutes.ownProfile);
        await tester.pumpAndSettle();
        // Opening the hub reloads once for fresh data.
        expect(api.profileReads, 2);
        await tester.enterText(
          find.byKey(const Key('profile_full_name')),
          role == FitNepRole.dietitian ? 'Dt. Sita Rai' : 'Sita Rai',
        );
        await tester.pump();
        await _scrollTo(tester, find.byKey(const Key('profile_save')));
        await tester.tap(find.byKey(const Key('profile_save')));
        await tester.pumpAndSettle();

        for (var visit = 0; visit < 2; visit++) {
          router.go(homePath);
          await tester.pumpAndSettle();
          expect(
            find.textContaining(RegExp('^👋 Good \\w+, $after\$')),
            findsOneWidget,
          );
          router.go(AppRoutes.notifications);
          await tester.pumpAndSettle();
        }
        // Returning Home never fetched the profile again.
        expect(api.profileReads, 2);
      },
    );
  }

  for (final (role, homePath, title, firstName, fullName) in [
    (FitNepRole.client, AppRoutes.clientHome, 'FitNep', 'Asha', 'Asha Sharma'),
    (
      FitNepRole.staff,
      AppRoutes.staffHome,
      'Staff dashboard',
      'Hari',
      'Hari Shrestha',
    ),
    (
      FitNepRole.dietitian,
      AppRoutes.dietitianHome,
      'Dietitian dashboard',
      'Pratik',
      'Dt. Pratik Ojha',
    ),
    (
      FitNepRole.admin,
      AppRoutes.adminHome,
      'Admin/CEO dashboard',
      'Mira',
      'Mira Karki',
    ),
  ]) {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'Given the ${role.name} Home in $mode, when it shows, then it greets by first name, the avatar opens their own Profile and Sign out works',
        (tester) async {
          final auth = _Auth();
          final (:router, container: _) = await _open(
            tester,
            _HubApi(role),
            homePath,
            auth: auth,
            mode: mode,
          );
          String path() => router.routeInformationProvider.value.uri.path;
          Finder inBar(Finder button) =>
              find.descendant(of: find.byType(AppBar), matching: button);

          // The same greeting on every Home, once, with nothing added to it.
          expect(inBar(find.text(title)), findsWidgets);
          final greeting = find.byType(RoleGreeting);
          expect(greeting, findsOneWidget);
          final text = tester.widget<Text>(
            find.descendant(of: greeting, matching: find.byType(Text)),
          );
          expect(
            text.data,
            matches(
              RegExp(
                '^👋 Good (morning|afternoon|evening|night), $firstName\$',
              ),
            ),
          );
          expect(
            text.style,
            Theme.of(tester.element(greeting)).textTheme.titleLarge,
          );

          // Profile opens at once and is this person's own.
          final avatar = inBar(find.byTooltip('Profile'));
          expect(
            tester.getTopLeft(inBar(find.byTooltip('Sign out'))).dx,
            greaterThan(tester.getTopLeft(avatar).dx),
          );
          await tester.tap(avatar);
          await tester.pumpAndSettle();
          expect(find.byType(ProfilePage), findsOneWidget);
          expect(
            tester
                .widget<Text>(find.byKey(const Key('account_header_name')))
                .data,
            fullName,
          );
          expect(find.text(role.label), findsOneWidget);

          // Back on Home, Sign out asks first and then signs out.
          router.go(homePath);
          await tester.pumpAndSettle();
          expect(greeting, findsOneWidget);
          await tester.tap(inBar(find.byTooltip('Sign out')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('sign_out_cancel')));
          await tester.pumpAndSettle();
          expect((auth.signOuts, path()), (0, homePath));
          await tester.tap(inBar(find.byTooltip('Sign out')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('sign_out_confirm')));
          await tester.pumpAndSettle();
          expect((auth.signOuts, path()), (1, AppRoutes.loginPath));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  group('sign out', () {
    testWidgets(
      "Given the sign-out prompt, when the user cancels or confirms, then cancel keeps the session and confirm opens login",
      (tester) async {
        final auth = _Auth();
        final (:router, container: _) = await _open(
          tester,
          _HubApi(FitNepRole.dietitian),
          AppRoutes.ownProfile,
          auth: auth,
        );
        final button = find.byKey(const Key('account_sign_out'));
        await _scrollTo(tester, button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text('Sign out?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('sign_out_cancel')));
        await tester.pumpAndSettle();
        expect(auth.signOuts, 0);
        expect(
          router.routeInformationProvider.value.uri.path,
          '/account/profile',
        );

        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sign_out_confirm')));
        await tester.pumpAndSettle();
        expect(auth.signOuts, 1);
        expect(
          router.routeInformationProvider.value.uri.path,
          AppRoutes.loginPath,
        );
      },
    );

    testWidgets(
      "Given sign-out fails, when the user confirms, then the page stays put and explains the failure",
      (tester) async {
        final auth = _Auth(succeed: false);
        final (:router, container: _) = await _open(
          tester,
          _HubApi(FitNepRole.admin),
          AppRoutes.ownProfile,
          auth: auth,
        );
        await _scrollTo(tester, find.byKey(const Key('account_sign_out')));
        await tester.tap(find.byKey(const Key('account_sign_out')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sign_out_confirm')));
        await tester.pumpAndSettle();
        expect(auth.signOuts, 1);
        expect(
          router.routeInformationProvider.value.uri.path,
          '/account/profile',
        );
        expect(
          find.text('We couldn’t sign you out. Please try again.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given a signed-out visitor, when they open the account hub, then they are sent to login",
      (tester) async {
        useReducedMotion(tester);
        final container = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            offlineHostedSessionOverride,
            authenticationStateProvider.overrideWith(
              (ref) => Stream.value(null),
            ),
          ],
        );
        addTearDown(container.dispose);
        final router = container.read(appRouterProvider);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        router.go(AppRoutes.ownProfile);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          AppRoutes.loginPath,
        );
      },
    );
  });

  testWidgets(
    "Given the account hub, when the user taps a hub link, then the existing page opens",
    (tester) async {
      final (:router, container: _) = await _open(
        tester,
        _HubApi(FitNepRole.client),
        AppRoutes.ownProfile,
      );
      for (final (key, page) in [
        ('account_membership', MembershipPage),
        ('account_privacy', PrivacyPreferencesPage),
        ('account_about', AboutPage),
        ('account_privacy_policy', PrivacyPolicyPage),
        ('account_terms', TermsAndConditionsPage),
      ]) {
        router.go(AppRoutes.ownProfile);
        await tester.pumpAndSettle();
        await _scrollTo(tester, find.byKey(Key(key)));
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget, reason: key);
        expect(tester.takeException(), isNull, reason: key);
      }
    },
  );

  testWidgets(
    "Given the account hub, when the user changes appearance, then the theme changes",
    (tester) async {
      final (router: _, :container) = await _open(
        tester,
        _HubApi(FitNepRole.admin),
        AppRoutes.ownProfile,
      );
      await _scrollTo(tester, find.byKey(const Key('account_appearance')));
      await tester.tap(find.byKey(const Key('account_appearance')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('appearance_dark')));
      await tester.pumpAndSettle();
      expect(container.read(themeModeProvider), ThemeMode.dark);
      expect(find.text('Dark'), findsOneWidget);
      expect(container.read(ownProfileProvider).value, isNotNull);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the account hub at 320px and 2x text for every role ($mode), when it opens, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final api in [
          _HubApi(FitNepRole.client),
          _HubApi(FitNepRole.dietitian),
          _HubApi(FitNepRole.admin),
          _HubApi(FitNepRole.staff, audit: true, payments: true),
        ]) {
          await _open(
            tester,
            api,
            AppRoutes.ownProfile,
            mode: mode,
            textScale: 2,
            signInMethod: 'Google, Email and password',
            purchase: _purchase,
          );
          final role = api.account['role'];
          expect(tester.takeException(), isNull, reason: '$role');
          await _scrollTo(tester, find.byKey(const Key('account_sign_out')));
          expect(tester.takeException(), isNull, reason: '$role scrolled');
        }
      },
    );
  }
}

class _FailingOnce extends _HubApi {
  _FailingOnce(super.role);
  bool failed = false;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    if (path == 'profile/me' && !failed) {
      failed = true;
      throw const AuthorizationFailure(
        'FitNep could not load your account data. Please try again.',
      );
    }
    return super.request(path, method: method, data: data, query: query);
  }
}
