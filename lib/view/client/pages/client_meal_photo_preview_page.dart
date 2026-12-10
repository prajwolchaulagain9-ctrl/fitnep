import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';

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

    return AppPage(
      title: 'Meal photo',
      padding: const EdgeInsets.all(16),
      child: ref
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
            data: (bytes) => _PhotoPreview(
              key: ObjectKey(bytes),
              bytes: bytes,
              onRetry: retry,
            ),
          ),
    );
  }
}

class _PhotoPreview extends StatefulWidget {
  const _PhotoPreview({required this.bytes, required this.onRetry, super.key});

  final Uint8List bytes;
  final VoidCallback onRetry;

  @override
  State<_PhotoPreview> createState() => _PhotoPreviewState();
}

class _PhotoPreviewState extends State<_PhotoPreview> {
  late final image = MemoryImage(widget.bytes);

  @override
  void dispose() {
    image.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InteractiveViewer(
      child: Image(
        image: image,
        height: (MediaQuery.sizeOf(context).height * .62).clamp(160.0, 520.0),
        fit: BoxFit.contain,
        semanticLabel: 'Uploaded meal photo',
        errorBuilder: (_, _, _) => FitErrorState(
          title: 'Could not open this photo',
          message: 'FitNep could not display the photo.',
          onRetry: widget.onRetry,
        ),
      ),
    ),
  );
}
