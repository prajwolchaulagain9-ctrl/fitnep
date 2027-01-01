import 'package:fitnep/nutrition/models/plan_review.dart';
import 'package:fitnep/shared/data/authorization_repository.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/staff/screens/plan_review_page.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('plan review detail', () {
    // The dietitian has to know what to change, so a plan cannot be returned
    // without saying why.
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
