import '../../shared/models/assigned_client.dart';
import '../../nutrition/models/diet_plan.dart';
import '../../nutrition/models/diet_plan_day.dart' as named;
import '../../nutrition/models/diet_plan_food.dart' as nutrition;
import 'notification_entity.dart';

class NotificationDestinationRequest {
  final NotificationType type;
  final String referenceId;

  const NotificationDestinationRequest({
    required this.type,
    required this.referenceId,
  });

  @override
  bool operator ==(Object other) {
    return other is NotificationDestinationRequest &&
        other.type == type &&
        other.referenceId == referenceId;
  }

  @override
  int get hashCode => Object.hash(type, referenceId);
}

class NotificationDestinationRecord {
  final String id;
  final String title;
  final String? description;
  final List<NotificationDestinationField> fields;
  final List<DietPlanDay> planDays;
  final List<named.DietPlanDay> catalogueDays;
  final List<nutrition.DietPlanFood> planFoods;
  final bool readOnly;
  final bool usesStructuredPlan;
  final int? revision;
  final AssignedClientPlanStatus? planStatus;

  /// The plan's client. Only sent to staff, to open the review screen.
  final String? planClientId;

  const NotificationDestinationRecord({
    required this.id,
    required this.title,
    required this.description,
    required this.fields,
    this.planDays = const [],
    this.catalogueDays = const [],
    this.planFoods = const [],
    this.readOnly = false,
    this.usesStructuredPlan = false,
    this.revision,
    this.planStatus,
    this.planClientId,
  });
}

class NotificationDestinationField {
  final String label;
  final String value;

  const NotificationDestinationField({
    required this.label,
    required this.value,
  });
}
