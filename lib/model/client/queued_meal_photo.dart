import 'dart:convert';

import 'client_meals.dart';
import 'meal_photo.dart';

typedef QueuedMealPhoto = ({
  MealPhotoUpload upload,
  String mealName,
  String? blockedMessage,
});

QueuedMealPhoto queuedMealPhotoFromJson(Object? value) {
  if (value case {
    'id': final String id,
    'meal': final Map<String, dynamic> meal,
    'meal_name': final String mealName,
    'bytes': final String bytes,
  }) {
    return (
      upload: MealPhotoUpload(
        id: id,
        meal: scheduledMealIdentityFromJson(meal),
        bytes: base64Decode(bytes),
      ),
      mealName: mealName,
      blockedMessage: (value as Map)['blocked_message'] as String?,
    );
  }
  throw const FormatException('Invalid queued meal photo.');
}

extension QueuedMealPhotoJson on QueuedMealPhoto {
  // Existing queues persist the message rather than the failure kind.
  bool get requiresMealPhotoSharing =>
      blockedMessage == MealPhotoFailure.sharingRequired.message;

  Map<String, Object> toJson() => {
    'id': upload.id,
    'meal': upload.meal.toJson(),
    'meal_name': mealName,
    'bytes': base64Encode(upload.bytes),
    'blocked_message': ?blockedMessage,
  };
}
