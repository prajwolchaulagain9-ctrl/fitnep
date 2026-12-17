import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/progress_photo.dart';
import '../../../repo/client/progress_photo_repository.dart';
import '../../../viewmodel/client/progress_photo_history_controller.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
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
    return AppPage(
      title: 'Progress photo history',
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.all(16),
      child: session.isLoading
          ? const FitLoadingState(label: 'Checking photo access')
          : !_canView(widget.viewer, session.asData?.value)
          ? const Text('Progress photos are unavailable for this account.')
          : ref
                .watch(provider)
                .when(
                  skipLoadingOnRefresh: false,
                  loading: () =>
                      const FitLoadingState(label: 'Loading progress photos'),
                  error: (error, _) => FitErrorState(
                    title: 'Could not load progress photos',
                    message: _readError(error),
                    onRetry: () => ref.invalidate(provider),
                  ),
                  data: (photos) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton.icon(
                          onPressed: () => ref.invalidate(provider),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh'),
                        ),
                      ),
                      if (photos.isEmpty)
                        const FitCard(child: Text('No progress photos yet.')),
                      for (final photo in photos)
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            leading: const Icon(Icons.photo_outlined),
                            title: Text(
                              formatProgressTimestamp(
                                context,
                                photo.recordedAt,
                              ),
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _openPhoto(photo),
                          ),
                        ),
                    ],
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
    return AppPage(
      title: 'Progress photo',
      padding: const EdgeInsets.all(16),
      child: session.isLoading
          ? const FitLoadingState(label: 'Checking photo access')
          : !_canView(widget.target.viewer, session.asData?.value)
          ? const Text('This photo is unavailable for this account.')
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
                  data: (bytes) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      Text(
                        formatProgressTimestamp(
                          context,
                          widget.photo.recordedAt,
                        ),
                      ),
                      _ProgressPhotoImage(key: ObjectKey(bytes), bytes: bytes),
                    ],
                  ),
                ),
    );
  }
}

class _ProgressPhotoImage extends StatefulWidget {
  const _ProgressPhotoImage({required this.bytes, super.key});

  final Uint8List bytes;

  @override
  State<_ProgressPhotoImage> createState() => _ProgressPhotoImageState();
}

class _ProgressPhotoImageState extends State<_ProgressPhotoImage> {
  late final _image = MemoryImage(widget.bytes);

  @override
  void dispose() {
    _image.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InteractiveViewer(
      child: Image(
        image: _image,
        fit: BoxFit.contain,
        height: (MediaQuery.sizeOf(context).height * .62).clamp(160.0, 520.0),
        semanticLabel: 'Uploaded progress photo',
        errorBuilder: (_, _, _) => const Padding(
          padding: EdgeInsets.all(16),
          child: Text('FitNep could not display this photo.'),
        ),
      ),
    ),
  );
}
