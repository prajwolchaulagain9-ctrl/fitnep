import 'diet_plan_day.dart';

/// A diet plan template from the library shared by all dietitians.
///
/// Templates hold meal content only. Any dietitian may view, use and
/// duplicate one; only its creator ([isOwner]) may edit or delete it. The
/// backend enforces this, so [isOwner] only decides which actions are shown.
class PlanTemplateSummary {
  const PlanTemplateSummary({
    required this.id,
    required this.title,
    required this.description,
    required this.ownerName,
    required this.isOwner,
    required this.dayCount,
    required this.mealCount,
    required this.revision,
    this.sourceTemplateId,
    this.updatedAt,
  });

  static const titleMaxLength = 120;
  static const descriptionMaxLength = 2000;

  final String id;
  final String title;
  final String description;
  final String ownerName;
  final bool isOwner;
  final int dayCount;
  final int mealCount;
  final int revision;
  final String? sourceTemplateId;
  final DateTime? updatedAt;

  factory PlanTemplateSummary.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final title = json['title'];
    final ownerName = json['owner_name'];
    final isOwner = json['is_owner'];
    final dayCount = json['day_count'];
    final mealCount = json['meal_count'];
    final revision = json['revision'];
    final description = json['description'] ?? '';
    final source = json['source_template_id'];
    if (id is! String ||
        id.isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        description is! String ||
        ownerName is! String ||
        isOwner is! bool ||
        dayCount is! int ||
        dayCount < 1 ||
        mealCount is! int ||
        mealCount < 0 ||
        revision is! int ||
        revision < 1 ||
        (source != null && source is! String)) {
      throw const FormatException('Invalid plan template.');
    }
    final updatedAt = json['updated_at'];
    return PlanTemplateSummary(
      id: id,
      title: title,
      description: description,
      ownerName: ownerName,
      isOwner: isOwner,
      dayCount: dayCount,
      mealCount: mealCount,
      revision: revision,
      sourceTemplateId: source as String?,
      updatedAt: updatedAt is String ? DateTime.tryParse(updatedAt) : null,
    );
  }
}

/// A template with its day-by-day content.
class PlanTemplate extends PlanTemplateSummary {
  const PlanTemplate({
    required super.id,
    required super.title,
    required super.description,
    required super.ownerName,
    required super.isOwner,
    required super.dayCount,
    required super.mealCount,
    required super.revision,
    required this.days,
    super.sourceTemplateId,
    super.updatedAt,
  });

  final List<DietPlanDay> days;

  factory PlanTemplate.fromJson(Map<String, dynamic> json) {
    final summary = PlanTemplateSummary.fromJson(json);
    final days = DietPlanDay.readList(json['days']);
    if (days.isEmpty) throw const FormatException('Invalid plan template.');
    return PlanTemplate(
      id: summary.id,
      title: summary.title,
      description: summary.description,
      ownerName: summary.ownerName,
      isOwner: summary.isOwner,
      dayCount: summary.dayCount,
      mealCount: summary.mealCount,
      revision: summary.revision,
      sourceTemplateId: summary.sourceTemplateId,
      updatedAt: summary.updatedAt,
      days: days,
    );
  }
}

/// The content a dietitian saves as a template.
class PlanTemplateDraft {
  const PlanTemplateDraft({
    required this.title,
    required this.description,
    required this.days,
  });

  final String title;
  final String description;
  final List<DietPlanDay> days;

  Map<String, dynamic> toJson() => {
    'title': title.trim(),
    'description': description.trim(),
    'days': [for (final day in days) day.toJson()],
  };
}

/// The template library as listed: summaries only.
class PlanTemplateList {
  const PlanTemplateList({
    required this.templates,
    required this.ownCount,
    required this.ownMax,
  });

  final List<PlanTemplateSummary> templates;
  final int ownCount;
  final int ownMax;

  bool get ownFull => ownCount >= ownMax;

  factory PlanTemplateList.fromJson(Map<String, dynamic> json) {
    final templates = json['templates'];
    final counts = json['counts'];
    final limits = json['limits'];
    if (templates is! List || counts is! Map || limits is! Map) {
      throw const FormatException('Invalid template library.');
    }
    final own = counts['own'];
    final ownMax = limits['own_max'];
    if (own is! int || ownMax is! int) {
      throw const FormatException('Invalid template library.');
    }
    return PlanTemplateList(
      templates: [
        for (final item in templates)
          if (item is Map)
            PlanTemplateSummary.fromJson(Map<String, dynamic>.from(item))
          else
            throw const FormatException('Invalid plan template.'),
      ],
      ownCount: own,
      ownMax: ownMax,
    );
  }
}
