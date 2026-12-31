import 'package:intl/intl.dart';

import '../../shared/models/assigned_client.dart';
import '../../nutrition/models/diet_plan.dart';
import '../../nutrition/models/diet_plan_meals.dart';
import '../../nutrition/models/diet_plan_day.dart' as named;
import '../../nutrition/models/diet_plan_food.dart' as nutrition;
import 'notification_destination_record.dart';
import 'notification_entity.dart';

class NotificationDestinationRecordModel extends NotificationDestinationRecord {
  const NotificationDestinationRecordModel({
    required super.id,
    required super.title,
    required super.description,
    required super.fields,
    super.planDays,
    super.catalogueDays,
    super.planFoods,
    super.readOnly,
    super.usesStructuredPlan,
    super.revision,
    super.planStatus,
    super.planClientId,
  });

  factory NotificationDestinationRecordModel.fromJson(
    Map<String, dynamic> json, {
    required NotificationType type,
    required String referenceId,
  }) {
    final responseId = _firstString(json, const ['id', 'uuid']);
    if (responseId != null && responseId != referenceId) {
      throw const FormatException(
        'The related record does not match the requested reference.',
      );
    }

    final title =
        _firstString(json, _titleKeys(type)) ??
        '${_recordLabel(type)} $referenceId';
    final description = _firstString(json, _descriptionKeys(type));
    final submitted =
        type == NotificationType.dietPlan &&
        json['status'] == AssignedClientPlanStatus.submitted.apiValue;

    final days = type == NotificationType.dietPlan ? json['days'] : null;
    final catalogueDays = named.DietPlanDay.isCatalogueDays(days);
    final status = type == NotificationType.dietPlan ? json['status'] : null;
    return NotificationDestinationRecordModel(
      id: responseId ?? referenceId,
      title: title,
      description: description,
      readOnly: submitted,
      usesStructuredPlan:
          type == NotificationType.dietPlan &&
          (json['days'] != null || json['food_items'] != null),
      revision: type == NotificationType.dietPlan && json['revision'] is int
          ? json['revision'] as int
          : null,
      planStatus: status == null
          ? null
          : AssignedClientPlanStatus.fromApi(status),
      planClientId: type == NotificationType.dietPlan
          ? _firstString(json, const ['client_id'])
          : null,
      fields: List<NotificationDestinationField>.unmodifiable(
        _buildFields(json, type, submitted: submitted),
      ),
      planDays: days != null && !catalogueDays
          ? DietPlanDay.fromJson(days)
          : const [],
      planFoods: type == NotificationType.dietPlan
          ? List.unmodifiable(
              nutrition.DietPlanFood.readList(json['food_items']),
            )
          : const [],
      catalogueDays: catalogueDays
          ? List.unmodifiable(named.DietPlanDay.readList(days))
          : const [],
    );
  }

  static List<String> _titleKeys(NotificationType type) => switch (type) {
    NotificationType.dietPlan => const ['title', 'name', 'plan_name'],
    NotificationType.message => const [
      'title',
      'subject',
      'participant_name',
      'recipient_name',
    ],
    NotificationType.task => const ['title', 'name', 'task_name'],
    NotificationType.payment => const [
      'title',
      'description',
      'invoice_number',
    ],
    NotificationType.assignment => const ['name', 'title'],
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.consultation ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.other => const ['title', 'name'],
  };

  static List<String> _descriptionKeys(NotificationType type) => switch (type) {
    NotificationType.dietPlan => const ['description', 'notes', 'summary'],
    NotificationType.message => const [
      'message',
      'body',
      'content',
      'last_message',
    ],
    NotificationType.task => const ['description', 'notes', 'instructions'],
    NotificationType.payment => const ['notes', 'description'],
    NotificationType.assignment => const ['email'],
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.consultation ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.other => const ['description', 'message'],
  };

  static List<NotificationDestinationField> _buildFields(
    Map<String, dynamic> json,
    NotificationType type, {
    required bool submitted,
  }) {
    final fields = <NotificationDestinationField>[];

    void add(String label, List<String> keys, [Map<String, dynamic>? source]) {
      final value = _firstString(source ?? json, keys);
      if (value != null) {
        fields.add(NotificationDestinationField(label: label, value: value));
      }
    }

    switch (type) {
      case NotificationType.dietPlan:
        add('Version', const ['version']);
        if (json['restored_from_version'] case final int sourceVersion) {
          fields.add(
            NotificationDestinationField(
              label: 'Restored from',
              value: 'Version $sourceVersion',
            ),
          );
          add('Restored by', const ['saved_by_name']);
        }
        if (json['previous_version'] case final int sourceVersion) {
          fields.add(
            NotificationDestinationField(
              label: 'Revised from',
              value: 'Version $sourceVersion',
            ),
          );
        }
        if (submitted) {
          fields.add(
            NotificationDestinationField(
              label: 'Status',
              value: AssignedClientPlanStatus.submitted.label,
            ),
          );
        } else {
          add('Status', const ['status']);
        }
        add('Saved by', const ['saved_by_name']);
        final submission = json['submission'];
        if (submission is Map<String, dynamic>) {
          add('Submission ID', const ['submission_id'], submission);
          add('Plan ID', const ['plan_id'], submission);
          add('Client name', const ['client_name'], submission);
          add('Client ID', const ['client_id'], submission);
          add('Submitting dietitian', const ['dietitian_name'], submission);
          add('Dietitian ID', const ['dietitian_id'], submission);
          final previous = AssignedClientPlanStatus.fromApi(
            submission['previous_status'],
          );
          final next = AssignedClientPlanStatus.fromApi(
            submission['new_status'],
          );
          fields.add(
            NotificationDestinationField(
              label: 'Submission status change',
              value: '${previous.label} \u2192 ${next.label}',
            ),
          );
        }
        final submittedAt = DateTime.tryParse(
          _firstString(
                submission is Map<String, dynamic> ? submission : json,
                const ['submitted_at'],
              ) ??
              '',
        );
        final savedAt =
            submittedAt ??
            DateTime.tryParse(
              _firstString(json, const ['saved_at', 'updated_at']) ?? '',
            );
        if (savedAt != null) {
          fields.add(
            NotificationDestinationField(
              label: submittedAt == null ? 'Last saved' : 'Submitted on',
              value: DateFormat.yMMMd().add_jm().format(savedAt.toLocal()),
            ),
          );
        }
        add('Dietitian', const ['dietitian_name', 'created_by_name']);
        add('Changes requested', const ['return_reason']);
        add('Reason for revision', const ['revision_reason']);
        if (json['foods'] case final List foods) {
          final names = [
            for (final food in foods.whereType<Map>())
              if (food['name'] case final String name) name,
          ];
          if (names.isNotEmpty) {
            fields.add(
              NotificationDestinationField(
                label: 'Foods',
                value: names.join(', '),
              ),
            );
          }
          for (final food in foods.whereType<Map>()) {
            if (food['acknowledgement'] case final Map acknowledgement) {
              final tags = [
                if (acknowledgement['allergens'] case final List allergens)
                  ...allergens.whereType<String>(),
                if (acknowledgement['restrictions']
                    case final List restrictions)
                  ...restrictions.whereType<String>(),
              ];
              fields.add(
                NotificationDestinationField(
                  label: 'Food warning acknowledged',
                  value: '${food['name']} (${tags.join(', ')})',
                ),
              );
            }
          }
        }
        add('Start date', const ['start_date', 'starts_at']);
        add('End date', const ['end_date', 'ends_at']);
        add('Calorie target', const ['calorie_target', 'daily_calories']);
        for (final day in dietPlanDaySummaries(json).entries) {
          fields.add(
            NotificationDestinationField(
              label: 'Day ${day.key}',
              value: day.value,
            ),
          );
        }
      case NotificationType.message:
        add('From', const ['sender_name', 'participant_name']);
        add('Sent at', const ['sent_at', 'created_at']);
      case NotificationType.task:
        add('Status', const ['status']);
        add('Priority', const ['priority']);
        add('Due date', const ['due_date', 'due_at']);
        add('Assigned by', const ['assigned_by_name', 'created_by_name']);
      case NotificationType.payment:
        add('Status', const ['status']);
        final amount = _firstString(json, const ['amount', 'total']);
        final currency = _firstString(json, const ['currency']);
        if (amount != null) {
          fields.add(
            NotificationDestinationField(
              label: 'Amount',
              value: currency == null ? amount : '$currency $amount',
            ),
          );
        }
        add('Payment method', const ['payment_method', 'method']);
        add('Paid at', const ['paid_at', 'payment_date', 'created_at']);
      case NotificationType.assignment:
        add('Email', const ['email']);
        add('Assigned at', const ['assigned_at']);
        add('Status', const ['assignment_status']);
      case NotificationType.intake:
      case NotificationType.membership:
      case NotificationType.consultation:
      case NotificationType.mealReminder:
      case NotificationType.weightReminder:
      case NotificationType.supportChatEscalation:
      case NotificationType.mealPhotoFeedback:
      case NotificationType.other:
        add('Status', const ['status']);
    }

    return fields;
  }

  static String? _firstString(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value == null || value is Map || value is Iterable) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  static String _recordLabel(NotificationType type) => switch (type) {
    NotificationType.dietPlan => 'Diet plan',
    NotificationType.message => 'Conversation',
    NotificationType.task => 'Task',
    NotificationType.payment => 'Payment',
    NotificationType.assignment => 'Assigned client',
    NotificationType.intake ||
    NotificationType.membership ||
    NotificationType.consultation ||
    NotificationType.mealReminder ||
    NotificationType.weightReminder ||
    NotificationType.supportChatEscalation ||
    NotificationType.mealPhotoFeedback ||
    NotificationType.other => 'Record',
  };
}
