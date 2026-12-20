import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/progress_photo.dart';
import '../../../repo/client/progress_photo_repository.dart';
import '../../../viewmodel/client/progress_photo_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../../shared/photo_preview.dart';
import '../../shared/progress_timestamp.dart';

class ProgressPhotoHistoryPage extends ConsumerStatefulWidget {
  const ProgressPhotoHistoryPage({required this.viewer, super.key});

  final ProgressPhotoViewer viewer;

  static Future<void> open(BuildContext context, ProgressPhotoViewer viewer) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ProgressPhotoHistoryPage(viewer: viewer),
        ),
      );

  @override
  ConsumerState<ProgressPhotoHistoryPage> createState() =>
      _ProgressPhotoHistoryPageState();
}

class _ProgressPhotoHistoryPageState
    extends ConsumerState<ProgressPhotoHistoryPage> {
  AppLifecycleListener? _lifecycle;
  bool get _sharedView => widget.viewer.clientId != widget.viewer.viewerId;
  FutureProvider<List<ProgressPhoto>> get _provider =>
      progressPhotoHistoryProvider(widget.viewer);

  @override
  void initState() {
    super.initState();
    if (_sharedView) {
      _lifecycle = AppLifecycleListener(
        onResume: () {
          if (ModalRoute.isCurrentOf(context) == true) {
            ref.invalidate(_provider);
          }
        },
      );
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  Future<void> _openPhoto(ProgressPhoto photo) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _ProgressPhotoPreviewPage(
          target: (viewer: widget.viewer, photoId: photo.id),
          photo: photo,
        ),
      ),
    );
    if (mounted && _sharedView) ref.invalidate(_provider);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(routeSessionProvider);
    final provider = _provider;
    void refresh() => ref.invalidate(provider);
    return Scaffold(
      appBar: FitAppBar(
        title: 'Progress photo history',
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: session.isLoading
          ? const FitLoadingState(label: 'Checking photo access')
          : !_canView(widget.viewer, session.asData?.value)
          ? const FitErrorState.noAccess(
              title: 'Photos unavailable',
              message: 'Progress photos are unavailable for this account.',
            )
          : ref
                .watch(provider)
                .when(
                  skipLoadingOnRefresh: false,
                  loading: () =>
                      const FitLoadingState(label: 'Loading progress photos'),
                  error: (error, _) => FitErrorState(
                    title: 'Could not load progress photos',
                    message: _readError(error),
                    onRetry: refresh,
                  ),
                  data: (photos) => photos.isEmpty
                      ? const FitEmptyState(
                          icon: Icons.photo_library_outlined,
                          title: 'No progress photos yet.',
                        )
                      : FitPageList.builder(
                          itemCount: photos.length,
                          itemBuilder: (context, index) => FitActionCard(
                            icon: Icons.photo_outlined,
                            title: formatProgressTimestamp(
                              context,
                              photos[index].recordedAt,
                            ),
                            onTap: () => _openPhoto(photos[index]),
                          ),
                        ),
                ),
    );
  }
}

bool _canView(ProgressPhotoViewer viewer, RouteSession? session) =>
    session?.uid == viewer.viewerId &&
    (session?.role == FitNepRole.dietitian ||
        (session?.role == FitNepRole.client &&
            viewer.clientId == viewer.viewerId));

String _readError(Object error) => switch (error) {
  ProgressPhotoReadFailure(:final message) => message,
  _ => 'Please try again to load your progress photos.',
};

class _ProgressPhotoPreviewPage extends ConsumerStatefulWidget {
  const _ProgressPhotoPreviewPage({required this.target, required this.photo});

  final ProgressPhotoTarget target;
  final ProgressPhoto photo;

  @override
  ConsumerState<_ProgressPhotoPreviewPage> createState() =>
      _ProgressPhotoPreviewPageState();
}

class _ProgressPhotoPreviewPageState
    extends ConsumerState<_ProgressPhotoPreviewPage> {
  AppLifecycleListener? _lifecycle;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.target.viewer.clientId != widget.target.viewer.viewerId) {
      _lifecycle = AppLifecycleListener(onResume: _recheckAccess);
      _timer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _recheckAccess(),
      );
    }
  }

  void _recheckAccess() {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    if (!_canView(
      widget.target.viewer,
      ref.read(routeSessionProvider).asData?.value,
    )) {
      return;
    }
    unawaited(
      ref
          .read(progressPhotoPreviewProvider(widget.target).notifier)
          .recheckAccess(),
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
    final session = ref.watch(routeSessionProvider);
    final provider = progressPhotoPreviewProvider(widget.target);
    return Scaffold(
      appBar: const FitAppBar(title: 'Progress photo'),
      body: session.isLoading
          ? const FitLoadingState(label: 'Checking photo access')
          : !_canView(widget.target.viewer, session.asData?.value)
          ? const FitErrorState.noAccess(
              title: 'Photo unavailable',
              message: 'This photo is unavailable for this account.',
            )
          : ref
                .watch(provider)
                .when(
                  skipLoadingOnRefresh: false,
                  loading: () =>
                      const FitLoadingState(label: 'Loading photo preview'),
                  error: (error, _) => FitErrorState(
                    title: 'Could not open this photo',
                    message: _readError(error),
                    onRetry: () => ref.invalidate(provider),
                  ),
                  data: (bytes) => FitPageScroll(
                    children: [
                      Text(
                        formatProgressTimestamp(
                          context,
                          widget.photo.recordedAt,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      PhotoPreview(
                        key: ObjectKey(bytes),
                        bytes: bytes,
                        semanticLabel: 'Uploaded progress photo',
                        onRetry: () => ref.invalidate(provider),
                      ),
                    ],
                  ),
                ),
    );
  }
}
