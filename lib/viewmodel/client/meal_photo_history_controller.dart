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
typedef MealPhotoHistoryTarget = ({String clientId, String viewerId});
typedef MealPhotoPreviewTarget = ({
  String clientId,
  String viewerId,
  String photoId,
});

final mealPhotoHistoryControllerProvider = AsyncNotifierProvider.autoDispose
    .family<
      MealPhotoHistoryController,
      MealPhotoHistory,
      MealPhotoHistoryTarget
    >(MealPhotoHistoryController.new, retry: (_, _) => null);

class MealPhotoHistoryController extends AsyncNotifier<MealPhotoHistory> {
  MealPhotoHistoryController(this._target);

  final MealPhotoHistoryTarget _target;
  int _generation = 0;

  @override
  Future<MealPhotoHistory> build() async {
    _generation++;
    final page = await ref
        .watch(mealPhotoRepositoryProvider)
        .list(_target.clientId, viewerId: _target.viewerId);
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
          .list(_target.clientId, after: cursor, viewerId: _target.viewerId);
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

final mealPhotoPreviewProvider = AsyncNotifierProvider.autoDispose
    .family<MealPhotoPreviewController, Uint8List, MealPhotoPreviewTarget>(
      MealPhotoPreviewController.new,
      retry: (_, _) => null,
    );

class MealPhotoPreviewController extends AsyncNotifier<Uint8List> {
  MealPhotoPreviewController(this._target);

  final MealPhotoPreviewTarget _target;
  bool _checkingAccess = false;

  @override
  Future<Uint8List> build() => ref
      .watch(mealPhotoRepositoryProvider)
      .preview(_target.clientId, _target.photoId, viewerId: _target.viewerId);

  Future<void> recheckAccess() async {
    final shown = state.asData?.value;
    if (shown == null || _checkingAccess) return;
    _checkingAccess = true;
    final requestRef = ref;
    try {
      await ref
          .read(mealPhotoRepositoryProvider)
          .get(_target.clientId, _target.photoId, viewerId: _target.viewerId);
    } catch (error, stack) {
      if (requestRef.mounted && identical(state.asData?.value, shown)) {
        state = AsyncError(error, stack);
      }
    } finally {
      _checkingAccess = false;
    }
  }
}

String mealPhotoReadError(Object error, {required bool assignedClient}) {
  return switch (error) {
    MealPhotoFailure(kind: MealPhotoFailureKind.accessDenied)
        when assignedClient =>
      'Meal photos are available to the assigned care team while the client has Share meal photos enabled.',
    MealPhotoFailure(:final message) => message,
    _ => 'Please try again to load the meal photos.',
  };
}
