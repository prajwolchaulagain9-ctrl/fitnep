import 'dart:typed_data';

import '../../nutrition/models/diet_plan_food.dart';
import 'client_meals.dart';
import 'client_photo.dart';

const maxMealPhotoBytes = maxClientPhotoBytes;
const mealPhotoFileMessage = clientPhotoFileMessage;

typedef MealPhotoFormat = ClientPhotoFormat;

class MealPhotoUpload {
  const MealPhotoUpload._(this.id, this.meal, this.format, this.bytes);

  factory MealPhotoUpload({
    String? id,
    required ScheduledMealIdentity meal,
    required Uint8List bytes,
  }) {
    final format = MealPhotoFormat.fromBytes(bytes);
    if (format == null) {
      throw const MealPhotoFailure(
        MealPhotoFailureKind.invalidPhoto,
        mealPhotoFileMessage,
      );
    }
    if (id != null && !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(id)) {
      throw const MealPhotoFailure(
        MealPhotoFailureKind.invalidRequest,
        'Invalid meal photo upload ID.',
      );
    }
    return MealPhotoUpload._(
      id ?? newClientPhotoUploadId(),
      meal,
      format,
      Uint8List.fromList(bytes).asUnmodifiableView(),
    );
  }

  final String id;
  final ScheduledMealIdentity meal;
  final MealPhotoFormat format;
  final Uint8List bytes;
}

class MealPhoto {
  const MealPhoto._(this.id, this.recordedAt, this.format, this.meal);

  factory MealPhoto.fromJson(Object? json) {
    if (json
        case {
          'id': final String id,
          'recorded_at': final String rawRecordedAt,
          'details': final Map<String, dynamic> details,
        }
        when id.isNotEmpty) {
      final recordedAt = DateTime.tryParse(rawRecordedAt);
      final format = MealPhotoFormat.values
          .where((format) => format.contentType == details['content_type'])
          .firstOrNull;
      if (recordedAt != null && format != null) {
        return MealPhoto._(
          id,
          recordedAt,
          format,
          details.containsKey('plan_id')
              ? scheduledMealIdentityFromJson(details)
              : null,
        );
      }
    }
    throw const FormatException('Invalid meal photo record.');
  }

  final String id;
  final DateTime recordedAt;
  final MealPhotoFormat format;
  final ScheduledMealIdentity? meal;
}

String mealPhotoTitle(ScheduledMealIdentity? meal) {
  final key = meal?.mealKey;
  if (key == null) return 'Meal photo';
  if (key.startsWith('meal-')) {
    final index = int.tryParse(key.substring('meal-'.length));
    if (index != null && index >= 0) return 'Meal ${index + 1}';
  }
  for (final slot in DietPlanMeal.values) {
    if (key == 'slot-${slot.name}') return slot.label;
  }
  return 'Scheduled meal';
}

typedef MealPhotoPage = ({List<MealPhoto> records, String? nextCursor});

enum MealPhotoFailureKind {
  invalidPhoto,
  invalidRequest,
  sharingRequired,
  sessionExpired,
  accessDenied,
  notFound,
  conflict,
  connection,
  unavailable,
  invalidResponse,
  queueStorage,
}

class MealPhotoFailure implements Exception {
  const MealPhotoFailure(this.kind, this.message);

  static const sharingRequired = MealPhotoFailure(
    MealPhotoFailureKind.sharingRequired,
    'Enable Share meal photos in Privacy preferences to upload a meal photo.',
  );

  final MealPhotoFailureKind kind;
  final String message;

  bool get retryable =>
      kind == MealPhotoFailureKind.connection ||
      kind == MealPhotoFailureKind.unavailable;

  @override
  String toString() => message;
}
