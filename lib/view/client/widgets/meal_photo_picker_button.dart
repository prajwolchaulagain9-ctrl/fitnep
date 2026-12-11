import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../model/client/client_meals.dart';
import '../../../model/client/meal_photo.dart';
import '../../../model/client/queued_meal_photo.dart';
import '../../../repo/client/meal_photo_picker.dart';
import '../../../viewmodel/client/meal_photo_queue_controller.dart';
import '../../../viewmodel/client/meal_photo_upload_controller.dart';
import '../../routes/app_routes.dart';

class MealPhotoPickerButton extends ConsumerWidget {
  const MealPhotoPickerButton({
    required this.clientId,
    required this.meal,
    required this.mealName,
    super.key,
  });

  final String clientId;
  final ScheduledMealIdentity meal;
  final String mealName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = (clientId: clientId, meal: meal);
    final state = ref.watch(mealPhotoUploadControllerProvider(target));
    final hasDraft = state.draft != null;
    final queued =
        ref
            .watch(mealPhotoQueueControllerProvider(clientId))
            .value
            ?.entries
            .any((entry) => entry.upload.meal == meal) ??
        false;
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          onPressed: queued && !hasDraft
              ? null
              : () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  isDismissible: false,
                  enableDrag: false,
                  constraints: const BoxConstraints(maxWidth: 480),
                  builder: (_) =>
                      _MealPhotoPickerSheet(target: target, mealName: mealName),
                ),
          icon: Icon(
            hasDraft ? Icons.photo_outlined : Icons.add_a_photo_outlined,
          ),
          label: Text(
            hasDraft
                ? 'Review meal photo'
                : queued
                ? 'Photo in upload queue'
                : 'Add meal photo',
          ),
        ),
        if (state.result.value != null)
          Semantics(
            liveRegion: true,
            child: Text(
              'Photo uploaded',
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ),
      ],
    );
  }
}

class _MealPhotoPickerSheet extends ConsumerStatefulWidget {
  const _MealPhotoPickerSheet({required this.target, required this.mealName});

  final MealPhotoUploadTarget target;
  final String mealName;

  @override
  ConsumerState<_MealPhotoPickerSheet> createState() =>
      _MealPhotoPickerSheetState();
}

class _MealPhotoPickerSheetState extends ConsumerState<_MealPhotoPickerSheet> {
  bool _picking = false;
  String? _error;
  MealPhotoUploadController get _controller =>
      ref.read(mealPhotoUploadControllerProvider(widget.target).notifier);

  Future<void> _pick(ImageSource source) async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final photo = await ref
          .read(mealPhotoPickerProvider)
          .pick(widget.target.meal, source);
      if (mounted && photo != null) _controller.select(photo);
    } catch (error) {
      if (mounted) setState(() => _error = mealPhotoPickerError(error));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _upload() async {
    if (_picking) return;
    setState(() => _error = null);
    final accepted = await _controller.upload(widget.mealName);
    if (mounted && accepted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Future<void> _remove(MealPhotoUpload photo) async {
    setState(() => _error = null);
    try {
      final queue = mealPhotoQueueControllerProvider(widget.target.clientId);
      if (ref
              .read(queue)
              .value
              ?.entries
              .any((entry) => entry.upload.id == photo.id) ==
          true) {
        await ref.read(queue.notifier).remove(photo.id);
      }
      if (mounted) _controller.select(null);
    } on MealPhotoFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final state = ref.watch(mealPhotoUploadControllerProvider(widget.target));
    final photo = state.draft;
    final queue = ref
        .watch(mealPhotoQueueControllerProvider(widget.target.clientId))
        .value;
    final uploading =
        state.result.isLoading || (queue?.sending.contains(photo?.id) ?? false);
    final busy = uploading || _picking;
    final queuedEntry = queue?.entries
        .where((entry) => entry.upload.id == photo?.id)
        .firstOrNull;
    final queued = queuedEntry != null;
    final failure = state.result.error;
    final sharingRequired =
        queuedEntry?.requiresMealPhotoSharing ??
        (failure is MealPhotoFailure &&
            failure.kind == MealPhotoFailureKind.sharingRequired);
    final message =
        _error ??
        queuedEntry?.blockedMessage ??
        switch (failure) {
          MealPhotoFailure(kind: MealPhotoFailureKind.sharingRequired)
              when !sharingRequired =>
            null,
          MealPhotoFailure(:final message) => message,
          null => null,
          _ => 'Could not upload this photo. Please try again.',
        };
    final date = DateTime.parse(
      '${widget.target.meal.scheduledDate}T00:00:00Z',
    );
    return PopScope(
      canPop: !busy,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 16),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Meal photo',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close meal photo',
                    onPressed: busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                '${widget.mealName} · ${MaterialLocalizations.of(context).formatMediumDate(date)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (photo != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ColoredBox(
                    color: colors.surfaceContainerHighest,
                    child: Image.memory(
                      photo.bytes,
                      height: 176,
                      fit: BoxFit.contain,
                      semanticLabel: 'Selected meal photo',
                      errorBuilder: (context, _, _) => const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Could not preview this photo.'),
                      ),
                    ),
                  ),
                ),
              if (busy)
                LinearProgressIndicator(
                  semanticsLabel: uploading
                      ? 'Uploading photo'
                      : 'Opening photo',
                ),
              if (message != null)
                Semantics(
                  liveRegion: true,
                  child: Text(message, style: TextStyle(color: colors.error)),
                ),
              if (sharingRequired && GoRouter.maybeOf(context) != null)
                TextButton.icon(
                  onPressed: busy
                      ? null
                      : () => context.push(AppRoutes.clientPrivacyPreferences),
                  icon: const Icon(Icons.privacy_tip_outlined),
                  label: const Text('Privacy preferences'),
                ),
              if (ref.watch(mealPhotoPickerProvider).supportsCamera)
                OutlinedButton.icon(
                  onPressed: busy || queued
                      ? null
                      : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Take photo'),
                ),
              OutlinedButton.icon(
                onPressed: busy || queued
                    ? null
                    : () => _pick(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Choose from gallery'),
              ),
              if (photo != null) ...[
                FilledButton.icon(
                  onPressed: busy ? null : _upload,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(
                    uploading
                        ? 'Uploading photo…'
                        : queued || failure != null
                        ? 'Retry upload'
                        : 'Upload photo',
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : () => _remove(photo),
                  child: const Text('Remove photo'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
