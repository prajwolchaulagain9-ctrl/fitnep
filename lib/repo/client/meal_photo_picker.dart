import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../model/client/client_meals.dart';
import '../../model/client/meal_photo.dart';
import 'client_photo_picker.dart';

final mealPhotoPickerProvider = Provider<MealPhotoPicker>(
  (ref) => MealPhotoPicker._(ref.watch(clientPhotoPickerProvider)),
);

class MealPhotoPicker {
  MealPhotoPicker(ImagePicker picker) : this._(ClientPhotoPicker(picker));

  MealPhotoPicker._(this._picker);

  final ClientPhotoPicker _picker;

  bool get supportsCamera => _picker.supportsCamera;

  Future<MealPhotoUpload?> pick(
    ScheduledMealIdentity meal,
    ImageSource source,
  ) async {
    try {
      final photo = await _picker.pick(source);
      return photo == null
          ? null
          : MealPhotoUpload(meal: meal, bytes: photo.bytes);
    } on FormatException catch (error) {
      throw MealPhotoFailure(MealPhotoFailureKind.invalidPhoto, error.message);
    }
  }
}

String mealPhotoPickerError(Object error) =>
    error is MealPhotoFailure ? error.message : clientPhotoPickerError(error);
