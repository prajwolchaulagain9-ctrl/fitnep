import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../shared/photo_preview.dart';

class ClientMealPhotoPreviewPage extends ConsumerStatefulWidget {
  const ClientMealPhotoPreviewPage({
    required this.clientId,
    required this.viewerId,
    required this.photoId,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final String photoId;

  @override
  ConsumerState<ClientMealPhotoPreviewPage> createState() =>
      _MealPhotoPreviewPageState();
}

class _MealPhotoPreviewPageState
    extends ConsumerState<ClientMealPhotoPreviewPage> {
  AppLifecycleListener? _lifecycle;
  Timer? _timer;

  bool get _assignedClient => widget.viewerId != widget.clientId;
  MealPhotoPreviewTarget get _target => (
    clientId: widget.clientId,
    viewerId: widget.viewerId,
    photoId: widget.photoId,
  );

  @override
  void initState() {
    super.initState();
    if (_assignedClient) {
      _lifecycle = AppLifecycleListener(onResume: _recheckAccess);
      _timer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _recheckAccess(),
      );
    }
  }

  void _recheckAccess() {
    if (!_assignedClient ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    unawaited(
      ref.read(mealPhotoPreviewProvider(_target).notifier).recheckAccess(),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = mealPhotoPreviewProvider(_target);
    void retry() => ref.invalidate(provider);

    return Scaffold(
      appBar: const FitAppBar(title: 'Meal photo'),
      body: ref
          .watch(provider)
          .when(
            skipLoadingOnRefresh: false,
            loading: () =>
                const FitLoadingState(label: 'Loading photo preview'),
            error: (error, _) => FitErrorState(
              title: 'Could not open this photo',
              message: mealPhotoReadError(
                error,
                assignedClient: _assignedClient,
              ),
              onRetry: retry,
            ),
            data: (bytes) => FitPageScroll(
              children: [
                PhotoPreview(
                  key: ObjectKey(bytes),
                  bytes: bytes,
                  semanticLabel: 'Uploaded meal photo',
                  onRetry: retry,
                ),
              ],
            ),
          ),
    );
  }
}
