import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/progress_photo.dart';
import '../../repo/client/progress_photo_repository.dart';

typedef ProgressPhotoViewer = ({String clientId, String viewerId});
typedef ProgressPhotoTarget = ({ProgressPhotoViewer viewer, String photoId});

final progressPhotoHistoryProvider = FutureProvider.autoDispose
    .family<List<ProgressPhoto>, ProgressPhotoViewer>(
      (ref, viewer) => ref
          .watch(progressPhotoRepositoryProvider)
          .history(viewer.clientId, viewer.viewerId),
      retry: (_, _) => null,
    );

final progressPhotoPreviewProvider = AsyncNotifierProvider.autoDispose
    .family<ProgressPhotoPreviewController, Uint8List, ProgressPhotoTarget>(
      ProgressPhotoPreviewController.new,
      retry: (_, _) => null,
    );

class ProgressPhotoPreviewController extends AsyncNotifier<Uint8List> {
  ProgressPhotoPreviewController(this.target);

  final ProgressPhotoTarget target;
  bool _checkingAccess = false;

  @override
  Future<Uint8List> build() => ref
      .watch(progressPhotoRepositoryProvider)
      .preview(target.viewer.clientId, target.viewer.viewerId, target.photoId);

  Future<void> recheckAccess() async {
    final shown = state.asData?.value;
    if (shown == null || _checkingAccess) return;
    _checkingAccess = true;
    final requestRef = ref;
    try {
      await ref
          .read(progressPhotoRepositoryProvider)
          .checkAccess(
            target.viewer.clientId,
            target.viewer.viewerId,
            target.photoId,
          );
    } catch (error, stack) {
      if (requestRef.mounted && identical(state.asData?.value, shown)) {
        state = AsyncError(error, stack);
        ref.invalidate(progressPhotoHistoryProvider(target.viewer));
      }
    } finally {
      _checkingAccess = false;
    }
  }
}
