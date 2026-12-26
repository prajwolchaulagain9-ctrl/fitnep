import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/model/client/client_meals.dart';
import 'package:fitnep/model/client/meal_photo.dart';
import 'package:fitnep/model/client/meal_photo_review.dart';
import 'package:fitnep/model/shared/nepal_time.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/onboarding/onboarding_journey.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/client/meal_photo_repository.dart';
import 'package:fitnep/view/client/widgets/meal_photo_history_section.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/viewmodel/client/client_daily_meals.dart';
import 'package:fitnep/viewmodel/consultations/consultation_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/offline_hosted_session.dart';
import '../../../../support/denied_permission_repository.dart';

const _uid = 'client-1';
const _assignedRecords = '/care/clients/$_uid/records';
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given uploaded meal photos in $mode, when the page opens, then the photos open with a protected preview",
      (tester) async {
        final repository = _Photos();
        await _open(tester, repository, mode);

        await _tap(tester, find.text('Uploaded meal photos'));
        expect(find.text('Meal 2'), findsOneWidget);
        expect(find.textContaining('Scheduled '), findsOneWidget);
        expect(repository.previewRequests, isEmpty);
        expect(repository.listRequests, [(_uid, null, _uid)]);

        await _tap(tester, find.text('Meal 2'));
        expect(repository.previewRequests, [(_uid, 'photo-1', _uid)]);
        expect(find.bySemanticsLabel('Uploaded meal photo'), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);

        await _tap(tester, find.byTooltip('Back'));
        expect(find.text('Meal 2'), findsOneWidget);
        expect(find.bySemanticsLabel('Uploaded meal photo'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given meal photos are loaded, when a page or preview fails, then it retries without losing loaded photos",
    (tester) async {
      final repository = _Photos()
        ..failNextPage = true
        ..failPreview = true;
      await _open(
        tester,
        repository,
        ThemeMode.light,
        path: AppRoutes.clientMealPhotos,
      );

      await _tap(tester, find.text('Load more photos'));
      expect(find.text('Meal 2'), findsOneWidget);
      expect(find.text('Page unavailable.'), findsOneWidget);
      await _tap(tester, find.text('Retry loading more photos'));
      expect(find.text('Meal 2'), findsOneWidget);
      expect(find.text('Meal photo'), findsOneWidget);
      expect(find.text('Load more photos'), findsNothing);
      expect(repository.listRequests, [
        (_uid, null, _uid),
        (_uid, 'photo-1', _uid),
        (_uid, 'photo-1', _uid),
      ]);

      await _tap(tester, find.text('Meal photo'));
      expect(find.text('Could not open this photo'), findsOneWidget);
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsNothing);
      await _tap(tester, find.text('Try again'));
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsOneWidget);
      expect(repository.previewRequests, [
        (_uid, 'legacy-photo', _uid),
        (_uid, 'legacy-photo', _uid),
      ]);
    },
  );

  testWidgets(
    "Given a client without permission, when a direct preview route opens, then it requires the client permission",
    (tester) async {
      final repository = _Photos();
      await _open(
        tester,
        repository,
        ThemeMode.dark,
        path: AppRoutes.clientMealPhotoPreview('photo-1'),
        role: FitNepRole.staff,
      );
      expect(find.text('Access denied'), findsOneWidget);
      expect(repository.listRequests, isEmpty);
      expect(repository.previewRequests, isEmpty);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given a dietitian in $mode, when they show or hide record categories, then all categories follow the choice",
      (tester) async {
        final repository = _Photos();
        await _open(
          tester,
          repository,
          mode,
          path: _assignedRecords,
          role: FitNepRole.dietitian,
          viewerId: 'dietitian-1',
        );
        final toggle = find.byTooltip('Show records');
        final category = find.byType(DropdownButtonFormField<String>);
        expect(toggle.hitTestable(), findsOneWidget);
        expect(category, findsNothing);
        await _tap(tester, toggle);
        expect(category.hitTestable(), findsOneWidget);
        await _tap(tester, category);
        for (final other in [
          'Nutrition records',
          'Progress photos',
          'Device activity',
          'Measurement history',
        ]) {
          expect(find.text(other), findsWidgets);
        }
        expect(find.text('Meal photos'), findsNothing);
        await _tap(tester, find.text('Progress photos').last);
        final history = find.text('View photo history');
        expect(history.hitTestable(), findsOneWidget);
        await _tap(tester, find.byTooltip('Hide records'));
        expect(category, findsNothing);
        expect(history, findsNothing);
        await _tap(tester, toggle);
        expect(history.hitTestable(), findsOneWidget);
        expect(find.byType(MealPhotoHistorySection), findsNothing);
        expect(repository.listRequests, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given an admin viewing client plans, when the plan opens, then meal photos are not shown",
    (tester) async {
      final repository = _Photos();
      await _open(
        tester,
        repository,
        ThemeMode.dark,
        path: '/admin/clients/$_uid/plans',
        role: FitNepRole.admin,
        viewerId: 'admin-1',
      );
      expect(find.text('Meal photos'), findsNothing);
      expect(find.byType(MealPhotoHistorySection), findsNothing);
      expect(repository.listRequests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given staff in $mode viewing an assigned client's photos, when sharing is on, then the photos show only with sharing",
      (tester) async {
        const role = FitNepRole.staff;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final repository = _Photos()..sharingEnabled = false;
        final viewer = '${role.name}-1';
        await _open(
          tester,
          repository,
          mode,
          path: _assignedRecords,
          role: role,
          viewerId: viewer,
        );

        final category = find.byType(DropdownButtonFormField<String>);
        await tester.scrollUntilVisible(category, 160);
        await _tap(tester, category);
        expect(find.text('Progress photos'), findsNothing);
        expect(find.text('Measurement history'), findsNothing);
        await _tap(tester, find.text('Meal photos').last);
        final history = find.byType(MealPhotoHistorySection);
        final sharingMessage = find.textContaining('Share meal photos enabled');
        await tester.scrollUntilVisible(
          sharingMessage,
          140,
          scrollable: find.byType(Scrollable).first,
        );
        expect(repository.listRequests, [(_uid, null, viewer)]);
        expect(sharingMessage, findsOneWidget);
        expect(find.text('Meal 2'), findsNothing);

        repository.sharingEnabled = true;
        await _tap(
          tester,
          find.descendant(of: history, matching: find.text('Try again')),
        );
        expect(repository.previewRequests, isEmpty);
        await _tap(tester, find.text('Meal 2'));
        expect(repository.previewRequests, [(_uid, 'photo-1', viewer)]);
        expect(find.bySemanticsLabel('Uploaded meal photo'), findsOneWidget);

        repository.sharingEnabled = false;
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(repository.detailRequests, [(_uid, 'photo-1', viewer)]);
        expect(repository.previewRequests, hasLength(1));
        expect(find.bySemanticsLabel('Uploaded meal photo'), findsNothing);
        expect(sharingMessage, findsOneWidget);

        await _tap(tester, find.byTooltip('Back'));
        await tester.scrollUntilVisible(
          sharingMessage,
          140,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Meal 2'), findsNothing);
        expect(sharingMessage, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given staff photo history, when it loads, then it is newest first, hides on revocation, and returns no stale list",
    (tester) async {
      final repository = _Photos()..oldestFirst = true;
      await _open(
        tester,
        repository,
        ThemeMode.light,
        path: AppRoutes.staffClientMealPhotos(_uid),
        role: FitNepRole.staff,
        viewerId: 'staff-1',
      );
      expect(repository.listRequests, [(_uid, null, 'staff-1')]);
      expect(find.textContaining('a newer one may be missing'), findsOneWidget);
      expect(find.text('Meal 2'), findsNothing);
      await _tap(tester, find.text('Load more photos'));
      expect(find.textContaining('a newer one may be missing'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Meal 2')).dy,
        lessThan(tester.getTopLeft(find.text('Meal photo')).dy),
      );

      // Consent is withdrawn while the app is in the background.
      repository.sharingEnabled = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Meal 2'), findsNothing);
      expect(find.textContaining('Share meal photos enabled'), findsOneWidget);
      expect(repository.previewRequests, isEmpty);
    },
  );

  testWidgets(
    'staff filter the review queue and open the protected photo route',
    (tester) async {
      final repository = _Photos();
      await _open(
        tester,
        repository,
        ThemeMode.dark,
        path: AppRoutes.staffMealPhotos,
        role: FitNepRole.staff,
        viewerId: 'staff-1',
      );
      expect(find.text('Oldest uploads first'), findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('Bina'), findsOneWidget);
      expect(find.textContaining('Plan day'), findsNWidgets(2));
      expect(repository.previewRequests, isEmpty);
      expect(repository.reviewRequests.single, (
        'staff-1',
        null,
        null,
        null,
        null,
      ));

      await _tap(tester, find.text('All clients'));
      await _tap(tester, find.widgetWithText(ListTile, 'Bina'));
      expect(find.text('Asha'), findsNothing);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Reviewed'));
      await _tap(tester, find.text('Upload date'));
      await _tap(tester, find.text('OK'));
      final today = nepalWallClock(DateTime.now())
          .toIso8601String()
          .substring(0, 10);
      expect(repository.reviewRequests.last, (
        'staff-1',
        'client-2',
        today,
        MealPhotoReviewStatus.reviewed,
        null,
      ));
      await tester.scrollUntilVisible(find.text('View photo'), 180);
      await _tap(tester, find.text('View photo'));
      expect(repository.previewRequests.single, (
        'client-2',
        'photo-2',
        'staff-1',
      ));
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsOneWidget);

      repository.sharingEnabled = false;
      await _tap(tester, find.byTooltip('Back'));
      expect(find.text('View photo'), findsNothing);
      expect(find.text('No matching meal photos'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Clear filters'), -180);
      await _tap(tester, find.text('Clear filters'));
      expect(find.text('No shared meal photos'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'staff can retry feedback and the filtered queue refreshes on return',
    (tester) async {
      final repository = _Photos()..failFeedbackOnce = true;
      await _open(
        tester,
        repository,
        ThemeMode.dark,
        path: AppRoutes.staffMealPhotos,
        role: FitNepRole.staff,
        viewerId: 'staff-1',
      );
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Pending'));
      await tester.scrollUntilVisible(find.text('View photo'), 160);
      await _tap(tester, find.text('View photo'));
      final previewScroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('On track'),
        160,
        scrollable: previewScroll,
      );
      await _tap(tester, find.text('On track'));
      await tester.scrollUntilVisible(
        find.byType(TextField),
        160,
        scrollable: previewScroll,
      );
      await tester.enterText(find.byType(TextField), 'Nice variety.');
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Refresh photo and feedback'));
      expect(find.text('Nice variety.'), findsOneWidget);
      final send = find.widgetWithText(FilledButton, 'Send feedback');
      await tester.scrollUntilVisible(send, 160, scrollable: previewScroll);
      await _tap(tester, send);
      expect(find.text('Nice variety.'), findsOneWidget);
      expect(find.text('Feedback confirmation timed out.'), findsOneWidget);
      await _tap(tester, send);
      expect(repository.submissions, [
        (MealPhotoRating.onTrack, 'Nice variety.'),
        (MealPhotoRating.onTrack, 'Nice variety.'),
      ]);
      expect(find.text('Send feedback'), findsNothing);
      await _tap(tester, find.byTooltip('Back'));
      expect(find.text('No matching meal photos'), findsOneWidget);
      final reviewed = find.widgetWithText(ChoiceChip, 'Reviewed');
      await tester.scrollUntilVisible(reviewed, -160);
      await _tap(tester, reviewed);
      await tester.scrollUntilVisible(find.text('Asha'), 160);
      expect(find.text('Asha'), findsOneWidget);
      final previousRequests = repository.reviewRequests.length;
      await _tap(tester, find.byTooltip('Refresh review queue'));
      expect(repository.reviewRequests.length, previousRequests + 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Given a plan updated today, when meals open, then a meal recorded before the update is not shown as pending',
    (tester) async {
      ClientMeal meal(String key, String name) =>
          (key: key, reminderKey: null, name: name, time: null, foods: []);
      await _open(
        tester,
        _Photos(),
        ThemeMode.light,
        schedule: (
          date: '2026-12-10',
          today: '2026-12-10',
          period: null,
          planDay: 1,
          startUnavailable: false,
          planNotStarted: false,
          day: (
            planId: 'plan-1',
            version: 2,
            date: '2026-12-10',
            meals: [meal('meal-0', 'Breakfast'), meal('meal-1', 'Dinner')],
            statuses: {},
            records: {},
            recordedBefore: {'meal-0'},
          ),
        ),
      );
      expect(
        find.byKey(const Key('meals_recorded_before_notice')),
        findsOneWidget,
      );
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('Recorded before plan update'),
        200,
        scrollable: list,
      );
      expect(find.text('Recorded before plan update'), findsOneWidget);
      // Only the other meal still waits.
      await tester.scrollUntilVisible(
        find.text('Pending'),
        200,
        scrollable: list,
      );
      expect(find.text('Pending'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'refresh shows newly published feedback beside its meal and on the photo',
    (tester) async {
      final repository = _Photos();
      await _open(
        tester,
        repository,
        ThemeMode.light,
        schedule: (
          date: '2026-12-10',
          today: '2026-12-10',
          period: null,
          planDay: 1,
          startUnavailable: false,
          planNotStarted: false,
          day: (
            planId: 'plan-1',
            version: 2,
            date: '2026-12-10',
            meals: [
              (
                key: 'meal-1',
                reminderKey: null,
                name: 'Breakfast',
                time: null,
                foods: [],
              ),
            ],
            statuses: {},
            records: {},
            recordedBefore: <String>{},
          ),
        ),
      );
      expect(find.text('Meal photo feedback'), findsNothing);
      await repository.submitReview(
        _uid,
        'photo-1',
        viewerId: 'staff-1',
        rating: MealPhotoRating.needsImprovement,
        comment: 'Add more variety.',
      );
      await _tap(tester, find.byTooltip('Refresh meals and feedback'));
      await tester.scrollUntilVisible(find.text('Add more variety.'), 160);
      expect(find.text('Needs improvement'), findsOneWidget);
      expect(find.text('Staff reviewer'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('View reviewed photo'), 160);
      await _tap(tester, find.text('View reviewed photo'));
      expect(repository.previewRequests.last, (_uid, 'photo-1', _uid));
      await _tap(tester, find.byTooltip('Refresh photo and feedback'));
      expect(repository.ownerFeedbackRequests.last, (null, 'photo-1'));
      await tester.scrollUntilVisible(find.text('Add more variety.'), 160);
      expect(tester.takeException(), isNull);
    },
  );

  for (final role in [FitNepRole.dietitian, FitNepRole.admin]) {
    testWidgets(
      "Given the ${role.name} role, when it tries to open staff photo or chat pages, then it cannot open them",
      (tester) async {
        for (final path in [
          AppRoutes.staffMealPhotos,
          AppRoutes.staffClientMealPhotos(_uid),
          AppRoutes.staffClientChat(_uid),
        ]) {
          final repository = _Photos();
          await _open(
            tester,
            repository,
            ThemeMode.light,
            path: path,
            role: role,
            viewerId: '${role.name}-1',
          );
          expect(find.text('Access denied'), findsOneWidget, reason: path);
          expect(repository.listRequests, isEmpty);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );
  }

  testWidgets(
    "Given an unassigned staff member, when they open a direct photo link, then they cannot open it",
    (tester) async {
      final repository = _Photos()..assigned = false;
      await _open(
        tester,
        repository,
        ThemeMode.dark,
        path: '$_assignedRecords/meal-photos/photo-1',
        role: FitNepRole.staff,
        viewerId: 'unassigned-staff',
      );
      expect(repository.previewRequests, [
        (_uid, 'photo-1', 'unassigned-staff'),
      ]);
      expect(find.bySemanticsLabel('Uploaded meal photo'), findsNothing);
      expect(find.textContaining('assigned care team'), findsOneWidget);
    },
  );
}

Future<void> _open(
  WidgetTester tester,
  _Photos repository,
  ThemeMode mode, {
  String path = AppRoutes.clientMeals,
  FitNepRole role = FitNepRole.client,
  String viewerId = _uid,
  ClientMealSchedule? schedule,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 660);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    overrides: [
      offlineHostedSessionOverride,
      authenticationStateProvider.overrideWith(
        (ref) => Stream.value(_User(viewerId)),
      ),
      staffPasswordChangeRequiredProvider.overrideWith((ref) async => false),
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: viewerId,
          role: role,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      clientOnboardingStatusProvider.overrideWith(
        (ref, uid) async => ClientOnboardingStatus.completed,
      ),
      clientDailyMealsProvider.overrideWith(
        (ref, uid) async =>
            schedule ??
            (
              date: null,
              today: null,
              period: null,
              planDay: null,
              startUnavailable: false,
              planNotStarted: false,
              day: null,
            ),
      ),
      mealPhotoRepositoryProvider.overrideWithValue(repository),
      authorizationRepositoryProvider.overrideWithValue(_Records()),
      assignedOnboardingJourneyProvider.overrideWith(
        (ref, uid) async => ClientOnboardingJourney.fromJson({}),
      ),
      clientConsultationsProvider.overrideWith((ref, uid) async => []),
    ],
  );
  addTearDown(container.dispose);
  final router = container.read(appRouterProvider)..go(path);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

class _User extends Fake implements User {
  _User(this.uid);

  @override
  final String uid;

  @override
  bool get emailVerified => true;
}

class _Photos extends Fake implements MealPhotoRepository {
  final listRequests = <(String, String?, String?)>[];
  final previewRequests = <(String, String, String?)>[];
  final reviewRequests =
      <(String, String?, String?, MealPhotoReviewStatus?, String?)>[];
  final detailRequests = <(String, String, String?)>[];
  final ownerFeedbackRequests = <(String?, String?)>[];
  final submissions = <(MealPhotoRating, String)>[];
  MealPhotoReview? savedReview;
  bool failFeedbackOnce = false;
  bool failNextPage = false;
  bool failPreview = false;
  bool sharingEnabled = true;
  bool assigned = true;

  /// Pages in record-ID order, as the server does: the older photo first.
  bool oldestFirst = false;

  void _checkAccess(String clientId, String? viewerId) {
    if (clientId != viewerId && (!assigned || !sharingEnabled)) {
      throw const MealPhotoFailure(
        MealPhotoFailureKind.accessDenied,
        'Photo access denied.',
      );
    }
  }

  MealPhoto get _scheduledPhoto => MealPhoto.fromJson({
    'id': 'photo-1',
    'recorded_at': '2026-12-10T06:15:00Z',
    'details': {
      'content_type': 'image/png',
      'plan_id': 'plan-1',
      'plan_version': 2,
      'scheduled_date': '2026-12-10',
      'meal_key': 'meal-1',
    },
  });

  @override
  Future<MealPhotoPage> list(
    String clientId, {
    String? after,
    String? viewerId,
  }) async {
    listRequests.add((clientId, after, viewerId));
    _checkAccess(clientId, viewerId);
    if (after != null && failNextPage) {
      failNextPage = false;
      throw const MealPhotoFailure(
        MealPhotoFailureKind.connection,
        'Page unavailable.',
      );
    }
    final recent = _scheduledPhoto;
    if (after == null && !oldestFirst) {
      return (records: [recent], nextCursor: 'photo-1');
    }
    final legacy = MealPhoto.fromJson({
      'id': 'legacy-photo',
      'recorded_at': '2026-12-09T06:15:00Z',
      'details': {'content_type': 'image/png'},
    });
    if (after == null) return (records: [legacy], nextCursor: 'legacy-photo');
    return (records: [recent, legacy], nextCursor: null);
  }

  @override
  Future<MealPhotoReviewPage> reviewQueue({
    required String viewerId,
    String? clientId,
    String? uploadDate,
    MealPhotoReviewStatus? status,
    String? after,
  }) async {
    reviewRequests.add((viewerId, clientId, uploadDate, status, after));
    final photos = [
      savedReview ??
          MealPhotoReview(
            clientId: _uid,
            photoId: 'photo-1',
            recordedAt: _scheduledPhoto.recordedAt,
            meal: _scheduledPhoto.meal,
            status: MealPhotoReviewStatus.pending,
          ),
      MealPhotoReview(
        clientId: 'client-2',
        photoId: 'photo-2',
        recordedAt: DateTime.now(),
        meal: _scheduledPhoto.meal,
        status: MealPhotoReviewStatus.reviewed,
      ),
    ];
    return (
      reviews: sharingEnabled
          ? photos
                .where(
                  (item) =>
                      (clientId == null || item.clientId == clientId) &&
                      (status == null || item.status == status) &&
                      (uploadDate == null ||
                          nepalWallClock(item.recordedAt)
                              .toIso8601String()
                              .startsWith(uploadDate)),
                )
                .toList()
          : const <MealPhotoReview>[],
      clients: sharingEnabled
          ? {_uid: 'Asha', 'client-2': 'Bina'}
          : const <String, String>{},
      nextCursor: null,
    );
  }

  @override
  Future<MealPhotoReview> review(
    String clientId,
    String photoId, {
    required String viewerId,
  }) async {
    _checkAccess(clientId, viewerId);
    if (photoId == savedReview?.photoId) return savedReview!;
    return MealPhotoReview(
      clientId: clientId,
      photoId: photoId,
      recordedAt: _scheduledPhoto.recordedAt,
      meal: _scheduledPhoto.meal,
      status: photoId == 'photo-2'
          ? MealPhotoReviewStatus.reviewed
          : MealPhotoReviewStatus.pending,
    );
  }

  @override
  Future<MealPhotoReview> submitReview(
    String clientId,
    String photoId, {
    required String viewerId,
    required MealPhotoRating rating,
    required String comment,
  }) async {
    _checkAccess(clientId, viewerId);
    submissions.add((rating, comment));
    final review = savedReview ??= MealPhotoReview(
      clientId: clientId,
      photoId: photoId,
      recordedAt: _scheduledPhoto.recordedAt,
      meal: _scheduledPhoto.meal,
      status: MealPhotoReviewStatus.reviewed,
      feedback: MealPhotoFeedback(
        rating: rating,
        comment: comment,
        authorName: 'Staff reviewer',
        reviewedAt: DateTime.utc(2026, 12, 11),
      ),
    );
    if (failFeedbackOnce) {
      failFeedbackOnce = false;
      throw const MealPhotoFailure(
        MealPhotoFailureKind.connection,
        'Feedback confirmation timed out.',
      );
    }
    return review;
  }

  @override
  Future<List<MealPhotoReview>> ownFeedback(
    String clientId, {
    String? photoId,
    String? date,
  }) async {
    ownerFeedbackRequests.add((date, photoId));
    final review = savedReview;
    return [
      if (review != null &&
          review.clientId == clientId &&
          (photoId == null || review.photoId == photoId) &&
          (date == null || review.meal?.scheduledDate == date))
        review,
    ];
  }

  @override
  Future<Uint8List> preview(
    String clientId,
    String recordId, {
    String? viewerId,
  }) async {
    previewRequests.add((clientId, recordId, viewerId));
    _checkAccess(clientId, viewerId);
    if (failPreview) {
      failPreview = false;
      throw const MealPhotoFailure(
        MealPhotoFailureKind.connection,
        'Preview unavailable.',
      );
    }
    return _png;
  }

  @override
  Future<MealPhoto> get(
    String clientId,
    String recordId, {
    String? viewerId,
  }) async {
    detailRequests.add((clientId, recordId, viewerId));
    _checkAccess(clientId, viewerId);
    return _scheduledPhoto;
  }
}

class _Records extends DeniedPermissionRepository {
  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => [];
}
