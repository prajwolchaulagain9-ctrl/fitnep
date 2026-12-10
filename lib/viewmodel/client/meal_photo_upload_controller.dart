import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_meals.dart';
import '../../model/client/meal_photo.dart';
import '../../repo/client/meal_photo_repository.dart';

typedef MealPhotoUploadTarget = ({String clientId, ScheduledMealIdentity meal});
typedef MealPhotoUploadState = ({
  MealPhotoUpload? draft,
  AsyncValue<MealPhoto?> result,
});

final mealPhotoUploadControllerProvider = NotifierProvider.autoDispose
    .family<
      MealPhotoUploadController,
      MealPhotoUploadState,
      MealPhotoUploadTarget
    >(MealPhotoUploadController.new);

class MealPhotoUploadController extends Notifier<MealPhotoUploadState> {
  MealPhotoUploadController(this._target);

  final MealPhotoUploadTarget _target;

  @override
  MealPhotoUploadState build() => (draft: null, result: const AsyncData(null));

  void select(MealPhotoUpload? photo) {
    if (state.result.isLoading ||
        (photo != null && photo.meal != _target.meal)) {
      return;
    }
    state = (draft: photo, result: const AsyncData(null));
  }

  Future<MealPhoto?> upload() async {
    final draft = state.draft;
    if (draft == null || state.result.isLoading) return null;

    state = (draft: draft, result: const AsyncLoading());
    final result = await AsyncValue.guard(
      () =>
          ref.read(mealPhotoRepositoryProvider).upload(_target.clientId, draft),
    );
    if (!ref.mounted) return null;
    // The same draft carries the original upload ID for a safe retry.
    state = (draft: result.hasError ? draft : null, result: result);
    return result.value;
  }
}
