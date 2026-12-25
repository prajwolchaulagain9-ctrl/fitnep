import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/meal_photo_review.dart';
import '../../repo/client/meal_photo_repository.dart';
import 'meal_photo_history_controller.dart';

final mealPhotoFeedbackProvider = FutureProvider.autoDispose
    .family<MealPhotoReview?, MealPhotoPreviewTarget>((ref, target) async {
      final repository = ref.watch(mealPhotoRepositoryProvider);
      if (target.clientId != target.viewerId) {
        return repository.review(
          target.clientId,
          target.photoId,
          viewerId: target.viewerId,
        );
      }
      final reviews = await repository.ownFeedback(
        target.clientId,
        photoId: target.photoId,
      );
      return reviews.firstOrNull;
    }, retry: (_, _) => null);

typedef MealPhotoFeedbackDay = ({String clientId, String date});

final dailyMealPhotoFeedbackProvider = FutureProvider.autoDispose
    .family<List<MealPhotoReview>, MealPhotoFeedbackDay>((ref, target) {
      return ref
          .watch(mealPhotoRepositoryProvider)
          .ownFeedback(target.clientId, date: target.date);
    }, retry: (_, _) => null);
