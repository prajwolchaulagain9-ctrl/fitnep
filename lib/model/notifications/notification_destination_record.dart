import '../authorization/diet_plan.dart' as structured;
import '../nutrition/diet_plan_day.dart';
import '../nutrition/diet_plan_food.dart' as nutrition;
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
  final List<structured.DietPlanDay> structuredDays;
  final List<nutrition.DietPlanFood> planFoods;
  final bool readOnly;
  final int? revision;

  const NotificationDestinationRecord({
    required this.id,
    required this.title,
    required this.description,
    required this.fields,
    this.planDays = const [],
    this.structuredDays = const [],
    this.planFoods = const [],
    this.readOnly = false,
    this.revision,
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
