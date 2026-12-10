import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../model/client/client_meals.dart';
import '../../model/client/meal_photo.dart';

final mealPhotoPickerProvider = Provider<MealPhotoPicker>(
  (ref) => MealPhotoPicker(ImagePicker()),
);

class MealPhotoPicker {
  MealPhotoPicker(this._picker);

  final ImagePicker _picker;

  bool get supportsCamera => _picker.supportsImageSource(ImageSource.camera);

  Future<MealPhotoUpload?> pick(
    ScheduledMealIdentity meal,
    ImageSource source,
  ) async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 78,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    final length = await file.length();
    if (length == 0 || length > maxMealPhotoBytes) {
      throw const MealPhotoFailure(
        MealPhotoFailureKind.invalidPhoto,
        mealPhotoFileMessage,
      );
    }
    return MealPhotoUpload(meal: meal, bytes: await file.readAsBytes());
  }
}

String mealPhotoPickerError(Object error) => switch (error) {
  MealPhotoFailure(:final message) => message,
  PlatformException(code: 'camera_access_denied') =>
    'Allow camera access in Settings or choose a photo from your gallery.',
  PlatformException(
    code: 'camera_access_restricted' || 'no_available_camera',
  ) =>
    'The camera is unavailable. Choose a photo from your gallery.',
  PlatformException(code: 'photo_access_denied') =>
    'Allow photo access in Settings or take a photo instead.',
  PlatformException(code: 'photo_access_restricted') =>
    'Photo library access is restricted on this device.',
  _ => 'Could not open that photo. Please try again.',
};
