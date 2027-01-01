import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../client/models/meal_photo_review.dart';
import '../../client/data/meal_photo_repository.dart';

typedef MealPhotoReviewFilters = ({
  String viewerId,
  String? clientId,
  String? uploadDate,
  MealPhotoReviewStatus? status,
});

typedef MealPhotoReviewQueue = ({
  List<MealPhotoReview> reviews,
  Map<String, String> clients,
  String? nextCursor,
  bool loadingMore,
});

final mealPhotoReviewQueueProvider = AsyncNotifierProvider.autoDispose
    .family<
      MealPhotoReviewQueueController,
      MealPhotoReviewQueue,
      MealPhotoReviewFilters
    >(MealPhotoReviewQueueController.new, retry: (_, _) => null);

class MealPhotoReviewQueueController
    extends AsyncNotifier<MealPhotoReviewQueue> {
  MealPhotoReviewQueueController(this._filter);

  final MealPhotoReviewFilters _filter;
  int _generation = 0;

  Future<MealPhotoReviewPage> _fetch(
    MealPhotoRepository repository, {
    String? after,
  }) => repository.reviewQueue(
    viewerId: _filter.viewerId,
    clientId: _filter.clientId,
    uploadDate: _filter.uploadDate,
    status: _filter.status,
    after: after,
  );

  @override
  Future<MealPhotoReviewQueue> build() async {
    _generation++;
    final page = await _fetch(ref.watch(mealPhotoRepositoryProvider));
    return (
      reviews: page.reviews,
      clients: page.clients,
      nextCursor: page.nextCursor,
      loadingMore: false,
    );
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    final cursor = current?.nextCursor;
    if (current == null || cursor == null || current.loadingMore) return;
    final generation = _generation;
    state = AsyncData((
      reviews: current.reviews,
      clients: current.clients,
      nextCursor: cursor,
      loadingMore: true,
    ));
    try {
      final page = await _fetch(
        ref.read(mealPhotoRepositoryProvider),
        after: cursor,
      );
      if (!ref.mounted || generation != _generation) return;
      // Each page returns today's eligible clients, including when a client has no matching photos.
      final reviews = {
        for (final review in current.reviews)
          if (page.clients.containsKey(review.clientId))
            (review.clientId, review.photoId): review,
        for (final review in page.reviews)
          (review.clientId, review.photoId): review,
      };
      state = AsyncData((
        reviews: reviews.values.toList(),
        clients: page.clients,
        nextCursor: page.nextCursor,
        loadingMore: false,
      ));
    } catch (error, stack) {
      if (!ref.mounted || generation != _generation) return;
      // Without a fresh scope check, the earlier page might no longer be shared.
      state = AsyncError(error, stack);
    }
  }
}
