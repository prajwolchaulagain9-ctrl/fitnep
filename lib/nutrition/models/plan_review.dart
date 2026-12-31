class PlanComment {
  const PlanComment({
    required this.id,
    required this.day,
    required this.body,
    required this.authorName,
    required this.resolved,
    this.meal,
    this.authorRole,
    this.createdAt,
    this.resolvedAt,
    this.resolvedByName,
  });

  factory PlanComment.fromJson(Map<String, dynamic> json) => PlanComment(
    id: json['id'] as String,
    day: (json['day'] as num).toInt(),
    meal: json['meal'] as String?,
    body: json['body'] as String? ?? '',
    authorName: json['author_name'] as String? ?? 'Staff',
    authorRole: json['author_role'] as String?,
    resolved: json['resolved'] == true,
    createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
    resolvedAt: DateTime.tryParse(json['resolved_at'] as String? ?? ''),
    resolvedByName: json['resolved_by_name'] as String?,
  );

  final String id;
  final int day;
  final String? meal;
  final String body;
  final String authorName;
  final String? authorRole;
  final bool resolved;
  final DateTime? createdAt;
  final DateTime? resolvedAt;
  final String? resolvedByName;

  String get targetLabel => meal == null ? 'Day $day' : 'Day $day · $meal';
}

class PlanReviewSummary {
  const PlanReviewSummary({
    required this.planId,
    required this.title,
    required this.clientId,
    required this.clientName,
    required this.dietitianName,
    required this.waitingSeconds,
    required this.version,
    this.submittedAt,
  });

  factory PlanReviewSummary.fromJson(Map<String, dynamic> json) =>
      PlanReviewSummary(
        planId: json['plan_id'] as String,
        title: json['title'] as String? ?? 'Diet plan',
        clientId: json['client_id'] as String? ?? '',
        clientName: json['client_name'] as String? ?? 'Client',
        dietitianName: json['dietitian_name'] as String? ?? 'Dietitian',
        submittedAt: DateTime.tryParse(json['submitted_at'] as String? ?? ''),
        waitingSeconds: (json['waiting_seconds'] as num?)?.toInt() ?? 0,
        version: (json['version'] as num?)?.toInt() ?? 1,
      );

  final String planId;
  final String title;
  final String clientId;
  final String clientName;
  final String dietitianName;
  final DateTime? submittedAt;
  final int waitingSeconds;
  final int version;
}

class PlanDiscussion {
  const PlanDiscussion({
    required this.comments,
    required this.canAdd,
    required this.mealsByDay,
  });

  factory PlanDiscussion.fromJson(Map<String, dynamic> json) => PlanDiscussion(
    comments: [
      for (final row in json['comments'] as List? ?? const [])
        PlanComment.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    canAdd: json['can_add'] == true,
    mealsByDay: {
      for (final entry in (json['meals_by_day'] as Map? ?? const {}).entries)
        if (int.tryParse(entry.key as String) case final int day)
          day: List<String>.from(entry.value as List),
    },
  );

  final List<PlanComment> comments;
  final bool canAdd;
  final Map<int, List<String>> mealsByDay;
}

class AcknowledgedPlanWarning {
  const AcknowledgedPlanWarning({
    required this.food,
    required this.conflict,
    required this.reason,
    this.day,
    this.meal,
  });

  factory AcknowledgedPlanWarning.fromJson(Map<String, dynamic> json) =>
      AcknowledgedPlanWarning(
        food: json['food'] as String? ?? 'Food',
        conflict: json['conflict'] as String? ?? 'Food warning',
        reason: json['reason'] as String? ?? '',
        day: (json['day'] as num?)?.toInt(),
        meal: json['meal'] as String?,
      );

  final String food;
  final String conflict;
  final String reason;
  final int? day;
  final String? meal;

  String get location => day == null
      ? 'Plan-wide'
      : meal == null
      ? 'Day $day'
      : 'Day $day · $meal';
}

class PlanReviewDetail {
  const PlanReviewDetail({
    required this.plan,
    required this.clientName,
    required this.dietitianName,
    required this.allergies,
    required this.acknowledgedWarnings,
    this.isAuthor = false,
    this.submittedAt,
  });

  factory PlanReviewDetail.fromJson(Map<String, dynamic> json) =>
      PlanReviewDetail(
        plan: Map<String, dynamic>.from(json['plan'] as Map),
        clientName: json['client_name'] as String? ?? 'Client',
        dietitianName: json['dietitian_name'] as String? ?? 'Dietitian',
        allergies: List<String>.from(json['allergies'] as List? ?? const []),
        isAuthor: json['is_author'] == true,
        acknowledgedWarnings: [
          for (final item in json['acknowledged_warnings'] as List? ?? const [])
            AcknowledgedPlanWarning.fromJson(
              Map<String, dynamic>.from(item as Map),
            ),
        ],
        submittedAt: DateTime.tryParse(
          json['plan'] is Map
              ? (json['plan'] as Map)['submitted_at'] as String? ?? ''
              : '',
        ),
      );

  final Map<String, dynamic> plan;
  final String clientName;
  final String dietitianName;
  final List<String> allergies;
  final bool isAuthor;
  final List<AcknowledgedPlanWarning> acknowledgedWarnings;
  final DateTime? submittedAt;
}
