import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../model/client/client_photo.dart';
import '../../../repo/client/client_photo_picker.dart';
import '../../../repo/client/progress_photo_repository.dart';
import '../../../viewmodel/authentication/privacy_preferences_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../shared/photo_preview.dart';
import '../pages/progress_photo_history_page.dart';

class ProgressPhotoCard extends StatelessWidget {
  const ProgressPhotoCard({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) {
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          const SectionHeader(title: 'Progress photos'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _openPicker(context),
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text('Add progress photo'),
              ),
              TextButton.icon(
                onPressed: () => ProgressPhotoHistoryPage.open(context, (
                  clientId: clientId,
                  viewerId: clientId,
                )),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('View photo history'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openPicker(BuildContext context) async {
    final uploaded = await showFitSheet<bool>(
      context,
      dismissible: false,
      builder: (_) => _ProgressPhotoSheet(clientId: clientId),
    );
    if (uploaded == true && context.mounted) {
      ScaffoldMessenger.of(context)
          .showMessage('Progress photo uploaded.', tone: FitTone.success);
    }
  }
}

class _ProgressPhotoSheet extends ConsumerStatefulWidget {
  const _ProgressPhotoSheet({required this.clientId});

  final String clientId;

  @override
  ConsumerState<_ProgressPhotoSheet> createState() =>
      _ProgressPhotoSheetState();
}

class _ProgressPhotoSheetState extends ConsumerState<_ProgressPhotoSheet> {
  ({ClientPhoto photo, String uploadId})? _selection;
  bool _picking = false;
  bool _uploading = false;
  String? _error;

  bool get _busy => _picking || _uploading;

  @override
  void dispose() {
    _evictPreview();
    super.dispose();
  }

  void _evictPreview() {
    if (_selection case final selection?) {
      MemoryImage(selection.photo.bytes).evict();
    }
  }

  Future<void> _pick(ImageSource source) async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final photo = await ref.read(clientPhotoPickerProvider).pick(source);
      if (mounted && photo != null) {
        _evictPreview();
        setState(() {
          _selection = (photo: photo, uploadId: newClientPhotoUploadId());
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = clientPhotoPickerError(error));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _upload() async {
    final selection = _selection;
    final preferences = ref.read(privacyPreferencesControllerProvider);
    if (selection == null ||
        _busy ||
        preferences.asData?.value.shareProgressPhotos != true) {
      return;
    }
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      await ref
          .read(progressPhotoRepositoryProvider)
          .upload(
            widget.clientId,
            selection.photo,
            uploadId: selection.uploadId,
          );
      if (mounted) Navigator.pop(context, true);
    } on ProgressPhotoUploadFailure catch (error) {
      if (!mounted) return;
      if (error.accessDenied) {
        ref.invalidate(privacyPreferencesControllerProvider);
      }
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preferences = ref.watch(privacyPreferencesControllerProvider);
    final canUpload = preferences.asData?.value.shareProgressPhotos == true;
    final photo = _selection?.photo;
    final error = _error;

    return PopScope(
      canPop: !_busy,
      child: FitSheetBody(
        title: 'Progress photo',
        trailing: IconButton(
          tooltip: 'Close progress photo',
          onPressed: _busy ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.md,
            children: [
              if (photo != null)
                SelectedPhoto(
                  bytes: photo.bytes,
                  semanticLabel: 'Selected progress photo',
                ),
              if (_busy || preferences.isLoading)
                LinearProgressIndicator(
                  semanticsLabel: _uploading
                      ? 'Uploading photo'
                      : _picking
                      ? 'Opening photo'
                      : 'Checking sharing preferences',
                ),
              if (error != null && (canUpload || preferences.hasError))
                FitErrorText(error),
              if (preferences.hasError)
                FitInlineError(
                  message:
                      'Could not check your progress photo sharing preference.',
                  onRetry: () =>
                      ref.invalidate(privacyPreferencesControllerProvider),
                )
              else if (preferences.asData != null && !canUpload) ...[
                const Text(
                  'Enable Share progress photos in Privacy preferences to upload. '
                  'Your assigned dietitian can then view your progress photos.',
                ),
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () => context.push(AppRoutes.clientPrivacyPreferences),
                  icon: const Icon(Icons.privacy_tip_outlined),
                  label: const Text('Privacy preferences'),
                ),
              ],
              if (canUpload) ...[
                if (ref.watch(clientPhotoPickerProvider).supportsCamera)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _pick(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('Take photo'),
                  ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Choose from gallery'),
                ),
                if (photo != null)
                  FilledButton.icon(
                    onPressed: _busy ? null : _upload,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text(
                      _uploading ? 'Uploading photo…' : 'Upload photo',
                    ),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
