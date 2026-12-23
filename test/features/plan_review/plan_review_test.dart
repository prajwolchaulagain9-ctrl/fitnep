import 'package:fitnep/model/authorization/plan_review.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/view/nutrition/pages/plan_comments_page.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/staff/pages/plan_review_page.dart';
import 'package:fitnep/view/staff/pages/plan_review_queue_page.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authorization/plan_review_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('plan review queue', () {
    testWidgets(
      "Given submitted plans, when the review queue opens, then it lists them oldest first with the empty state",
      (tester) async {
        _useTallSurface(tester);
        final api = _ReviewApi(
          reviews: [
            PlanReviewSummary(
              planId: 'p1',
              title: 'Strength plan',
              clientId: 'c1',
              clientName: 'Ananya Jaiswal',
              dietitianName: 'Anjana Gautam',
              submittedAt: DateTime.utc(2026, 12, 1, 8),
              waitingSeconds: 2 * 3600,
              version: 1,
            ),
            PlanReviewSummary(
              planId: 'p2',
              title: 'Sports plan',
              clientId: 'c2',
              clientName: 'Shubhagya Agrawal',
              dietitianName: 'Pratik Ojha',
              submittedAt: DateTime.utc(2026, 12, 2, 8),
              waitingSeconds: 3600,
              version: 2,
            ),
          ],
        );
        await tester.pumpWidget(
          _app(api, const PlanReviewQueuePage(), plansReview: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Ananya Jaiswal'), findsOneWidget);
        expect(find.text('Dietitian: Anjana Gautam'), findsOneWidget);
        expect(find.text('2 hours ago'), findsOneWidget);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('plan_review_p1'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('plan_review_p2'))).dy,
          ),
        );

        api.reviews.clear();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(PlanReviewQueuePage)),
        );
        container.invalidate(planReviewQueueProvider);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('plan_reviews_empty')), findsOneWidget);
        expect(
          find.text('No plans are waiting for review right now.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given a user without review permission, when the review queue opens, then it is denied",
      (tester) async {
        await tester.pumpWidget(
          _app(
            _ReviewApi(),
            const PlanReviewQueuePage(),
            plansReview: false,
            staff: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('You do not have permission to access this feature.'),
          findsOneWidget,
        );
      },
    );
  });

  group('plan review detail', () {
    testWidgets(
      "Given a submitted plan, when the reviewer views days, nutrition, allergies, and warnings and then publishes, then the plan is published",
      (tester) async {
        _useTallSurface(tester);
        final api = _ReviewApi(
          detail: PlanReviewDetail(
            plan: {
              'id': 'p1',
              'title': 'Strength plan',
              'description': 'High protein plan',
              'status': 'submitted',
              'version': 1,
              'revision': 2,
              'client_id': 'c1',
              'food_items': [
                {
                  'food_id': 'bhat-cooked',
                  'name': 'Cooked rice',
                  'amount': 150,
                  'unit': 'g',
                  'slot': {'day': 1, 'meal': 'lunch'},
                  'nutrition': {
                    'standard_portion_size': 100,
                    'calories_kcal': 129,
                    'protein_g': 2.5,
                    'carbohydrates_g': 29.4,
                    'fat_g': 0.17,
                  },
                },
              ],
            },
            clientName: 'Ananya Jaiswal',
            dietitianName: 'Anjana Gautam',
            allergies: ['Peanut'],
            acknowledgedWarnings: const [
              AcknowledgedPlanWarning(
                day: 1,
                meal: 'Breakfast',
                food: 'Chiura',
                conflict: 'Allergy conflict: peanut',
                reason: 'Client approved the swap.',
              ),
            ],
            submittedAt: DateTime.utc(2026, 12, 1, 8),
          ),
        );
        await tester.pumpWidget(
          _app(api, const PlanReviewPage(planId: 'p1'), plansReview: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Strength plan'), findsOneWidget);
        expect(find.text('Day 1'), findsWidgets);
        expect(find.text('Day 15'), findsOneWidget);
        expect(find.text('Cooked rice'), findsOneWidget);
        expect(find.text('193.5 kcal'), findsNWidgets(2));
        expect(find.text('44.1 g carbs'), findsNWidgets(2));
        expect(find.text('Peanut'), findsOneWidget);
        expect(
          find.textContaining('Client approved the swap.'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('publish_plan')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_publish_plan')));
        await tester.pumpAndSettle();
        expect(api.lastAction, 'publish');
        expect(api.lastPath, 'clients/c1/diet-plans/p1');
        expect(api.lastVersion, 1);
        expect(find.text('Plan published.'), findsOneWidget);
      },
    );

    testWidgets(
      "Given the review return form, when staff return a plan, then a written reason is required",
      (tester) async {
        _useTallSurface(tester);
        final api = _ReviewApi(detail: _detail('submitted'));
        await tester.pumpWidget(
          _app(api, const PlanReviewPage(planId: 'p1'), plansReview: true),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('return_plan')));
        await tester.pumpAndSettle();
        final confirm = find.byKey(const Key('confirm_return_plan'));
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        await tester.enterText(
          find.byKey(const Key('return_plan_reason')),
          'Add a lunch option on day 2.',
        );
        await tester.pump();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(api.lastAction, 'return');
        expect(api.lastReason, 'Add a lunch option on day 2.');
      },
    );

    testWidgets(
      "Given a catalogue decision, when it is sent, then it sends the current revision",
      (tester) async {
        _useTallSurface(tester);
        final detail = _detail('submitted');
        detail.plan.remove('days');
        detail.plan['revision'] = 4;
        final api = _ReviewApi(detail: detail);
        await tester.pumpWidget(
          _app(api, const PlanReviewPage(planId: 'p1'), plansReview: true),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('publish_plan')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_publish_plan')));
        await tester.pumpAndSettle();
        expect(api.lastAction, 'publish');
        expect(api.lastRevision, 4);
        expect(api.lastVersion, isNull);
      },
    );

    testWidgets(
      "Given a plan being revised, when the dietitian opens it, then the dietitian reason is shown",
      (tester) async {
        _useTallSurface(tester);
        final detail = _detail('submitted');
        detail.plan['revision_reason'] = 'Client asked for a larger lunch.';
        await tester.pumpWidget(
          _app(
            _ReviewApi(detail: detail),
            const PlanReviewPage(planId: 'p1'),
            plansReview: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('review_revision_reason')), findsOneWidget);
        expect(
          find.text('Reason for revision: Client asked for a larger lunch.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      "Given an already approved plan, when staff open it, then they can publish it",
      (tester) async {
        _useTallSurface(tester);
        final api = _ReviewApi(detail: _detail('approved'));
        await tester.pumpWidget(
          _app(api, const PlanReviewPage(planId: 'p1'), plansReview: true),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('return_plan')), findsNothing);
        await tester.tap(find.text('Publish plan'));
        await tester.pumpAndSettle();
        expect(find.text('Publish this plan?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('confirm_publish_plan')));
        await tester.pumpAndSettle();
        expect(api.lastAction, 'publish');
      },
    );

    testWidgets(
      "Given an admin, when they open a submitted plan, then they can read it without decision buttons",
      (tester) async {
        _useTallSurface(tester);
        await tester.pumpWidget(
          _app(
            _ReviewApi(detail: _detail('submitted')),
            const PlanReviewPage(planId: 'p1'),
            plansReview: true,
            staff: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('publish_plan')), findsNothing);
        expect(find.byKey(const Key('return_plan')), findsNothing);
      },
    );
  });

  group('plan comments', () {
    testWidgets(
      "Given a submitted plan, when comments are listed, added, and resolved, then each comment shows with author and time",
      (tester) async {
        _useTallSurface(tester);
        final api = _ReviewApi(
          comments: [
            PlanComment(
              id: 'c1',
              day: 2,
              meal: 'Lunch',
              body: 'Is the portion right for this client?',
              authorName: 'Anjana Gautam',
              authorRole: 'dietitian',
              resolved: false,
              createdAt: DateTime.utc(2026, 12, 1, 9),
            ),
          ],
        );
        await tester.pumpWidget(
          _app(api, const PlanCommentsPage(planId: 'p1'), plansReview: true),
        );
        await tester.pumpAndSettle();
        expect(find.text('Day 2 · Lunch'), findsOneWidget);
        expect(find.textContaining('Anjana Gautam'), findsOneWidget);
        expect(find.text('Open'), findsOneWidget);

        await tester.tap(find.byKey(const Key('plan_comment_meal_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Breakfast').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('plan_comment_field')),
          'Please add a vegetarian alternative.',
        );
        await tester.tap(find.byKey(const Key('plan_comment_send')));
        await tester.pumpAndSettle();
        expect(
          find.text('Please add a vegetarian alternative.'),
          findsOneWidget,
        );
        expect(api.comments, hasLength(2));
        expect(api.comments.last.meal, 'Breakfast');

        final resolve = find.byKey(const ValueKey('resolve_plan_comment_c1'));
        await tester.ensureVisible(resolve);
        await tester.tap(resolve);
        await tester.pumpAndSettle();
        expect(api.comments.first.resolved, isTrue);
        expect(find.text('Resolved'), findsWidgets);
      },
    );

    test("Given a client, when comments are checked, then comments are hidden from clients by the route permission", () {
      final client = AuthorizationService(FitNepRole.client);
      expect(client.hasPermission('discuss_diet_plans'), isFalse);
      final reviewer = AuthorizationService(
        FitNepRole.staff,
        plansReview: true,
      );
      expect(reviewer.hasPermission('discuss_diet_plans'), isTrue);
      expect(reviewer.hasPermission('review_plans'), isTrue);
      expect(
        AuthorizationService(FitNepRole.staff).hasPermission('review_plans'),
        isFalse,
      );
      expect(
        AuthorizationService(FitNepRole.dietitian)
            .hasPermission('discuss_diet_plans'),
        isTrue,
      );
    });
  });
}

PlanReviewDetail _detail(String status) => PlanReviewDetail(
  plan: {
    'id': 'p1',
    'title': 'Plan',
    'status': status,
    'version': 1,
    'revision': 1,
    'client_id': 'c1',
    'days': const [],
  },
  clientName: 'Client',
  dietitianName: 'Dietitian',
  allergies: const [],
  acknowledgedWarnings: const [],
);

void _useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(
  _ReviewApi api,
  Widget page, {
  required bool plansReview,
  bool staff = true,
}) => ProviderScope(
  overrides: [
    authorizationRepositoryProvider.overrideWithValue(api),
    routeSessionProvider.overrideWith(
      (ref) async => (
        uid: 'staff-1',
        role: staff ? FitNepRole.staff : FitNepRole.admin,
        auditRead: false,
        paymentsVerify: false,
        plansReview: plansReview,
      ),
    ),
  ],
  child: MaterialApp(theme: AppTheme.light, home: page),
);

class _ReviewApi extends Fake implements AuthorizationRepository {
  _ReviewApi({
    List<PlanReviewSummary>? reviews,
    this.detail,
    List<PlanComment>? comments,
  }) : reviews = reviews ?? [],
       comments = comments ?? [];

  final List<PlanReviewSummary> reviews;
  PlanReviewDetail? detail;
  final List<PlanComment> comments;
  String? lastAction;
  String? lastReason;
  String? lastPath;
  int? lastRevision;
  int? lastVersion;

  @override
  Future<List<PlanReviewSummary>> planReviews() async => reviews;

  @override
  Future<PlanReviewDetail> planReview(String planId) async => detail!;

  @override
  Future<PlanDiscussion> planComments(String planId) async => PlanDiscussion(
    comments: comments,
    canAdd: detail?.plan['status'] != 'approved',
    mealsByDay: const {
      1: ['Breakfast'],
    },
  );

  @override
  Future<PlanComment> addPlanComment(
    String planId, {
    required int day,
    String? meal,
    required String body,
  }) async {
    final comment = PlanComment(
      id: 'c${comments.length + 1}',
      day: day,
      meal: meal,
      body: body,
      authorName: 'Reviewer',
      authorRole: 'staff',
      resolved: false,
      createdAt: DateTime.utc(2026, 12, 2),
    );
    comments.add(comment);
    return comment;
  }

  @override
  Future<PlanComment> resolvePlanComment(
    String planId,
    String commentId,
  ) async {
    final index = comments.indexWhere((comment) => comment.id == commentId);
    final old = comments[index];
    final resolved = PlanComment(
      id: old.id,
      day: old.day,
      meal: old.meal,
      body: old.body,
      authorName: old.authorName,
      authorRole: old.authorRole,
      resolved: true,
      createdAt: old.createdAt,
      resolvedByName: 'Reviewer',
    );
    comments[index] = resolved;
    return resolved;
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async {
    lastAction = data?['action'] as String?;
    lastReason = data?['reason'] as String?;
    lastPath = path;
    lastRevision = data?['revision'] as int?;
    lastVersion = data?['version'] as int?;
    return {'plan': detail?.plan ?? {}};
  }
}
