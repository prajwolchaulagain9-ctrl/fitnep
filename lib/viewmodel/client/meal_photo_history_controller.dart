import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/meal_photo.dart';
import '../../repo/client/meal_photo_repository.dart';

typedef MealPhotoHistory = ({
  List<MealPhoto> photos,
  String? nextCursor,
  bool loadingMore,
  Object? moreError,
});

final mealPhotoHistoryControllerProvider = AsyncNotifierProvider.autoDispose
    .family<MealPhotoHistoryController, MealPhotoHistory, String>(
      MealPhotoHistoryController.new,
      retry: (_, _) => null,
    );

class MealPhotoHistoryController extends AsyncNotifier<MealPhotoHistory> {
  MealPhotoHistoryController(this._clientId);

  final String _clientId;
  int _generation = 0;

  @override
  Future<MealPhotoHistory> build() async {
    _generation++;
    final page = await ref
        .watch(mealPhotoRepositoryProvider)
        .list(_clientId, viewerId: _clientId);
    return (
      photos: page.records,
      nextCursor: page.nextCursor,
      loadingMore: false,
      moreError: null,
    );
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    final cursor = current?.nextCursor;
    if (current == null || cursor == null || current.loadingMore) return;
    final generation = _generation;
    state = AsyncData((
      photos: current.photos,
      nextCursor: cursor,
      loadingMore: true,
      moreError: null,
    ));

    try {
      final page = await ref
          .read(mealPhotoRepositoryProvider)
          .list(_clientId, after: cursor, viewerId: _clientId);
      if (!ref.mounted || generation != _generation) return;
      final seen = current.photos.map((photo) => photo.id).toSet();
      state = AsyncData((
        photos: [
          ...current.photos,
          ...page.records.where((photo) => seen.add(photo.id)),
        ],
        nextCursor: page.nextCursor,
        loadingMore: false,
        moreError: null,
      ));
    } catch (error, stack) {
      if (!ref.mounted || generation != _generation) return;
      if (error case MealPhotoFailure(
        kind: MealPhotoFailureKind.accessDenied ||
            MealPhotoFailureKind.sessionExpired,
      )) {
        state = AsyncError(error, stack);
      } else {
        state = AsyncData((
          photos: current.photos,
          nextCursor: cursor,
          loadingMore: false,
          moreError: error,
        ));
      }
    }
  }
}

final mealPhotoPreviewProvider = FutureProvider.autoDispose
    .family<Uint8List, ({String clientId, String photoId})>(
      (ref, target) => ref
          .watch(mealPhotoRepositoryProvider)
          .preview(target.clientId, target.photoId, viewerId: target.clientId),
      retry: (_, _) => null,
    );
