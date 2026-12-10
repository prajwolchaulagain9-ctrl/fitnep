import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../model/client/client_meals.dart';
import '../../../model/client/meal_photo.dart';
import '../../../repo/client/meal_photo_picker.dart';

class MealPhotoPickerButton extends ConsumerStatefulWidget {
  const MealPhotoPickerButton({
    required this.meal,
    required this.mealName,
    super.key,
  });

  final ScheduledMealIdentity meal;
  final String mealName;

  @override
  ConsumerState<MealPhotoPickerButton> createState() =>
      _MealPhotoPickerButtonState();
}

class _MealPhotoPickerButtonState extends ConsumerState<MealPhotoPickerButton> {
  MealPhotoUpload? _selected;

  Future<void> _openPicker() async {
    final picker = ref.read(mealPhotoPickerProvider);
    final result = await showModalBottomSheet<({MealPhotoUpload? photo})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => _MealPhotoPickerSheet(
        meal: widget.meal,
        mealName: widget.mealName,
        initialPhoto: _selected,
        picker: picker,
      ),
    );
    if (mounted && result != null) setState(() => _selected = result.photo);
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: _openPicker,
    icon: Icon(
      _selected == null ? Icons.add_a_photo_outlined : Icons.photo_outlined,
    ),
    label: Text(_selected == null ? 'Add meal photo' : 'Review meal photo'),
  );
}

class _MealPhotoPickerSheet extends StatefulWidget {
  const _MealPhotoPickerSheet({
    required this.meal,
    required this.mealName,
    required this.initialPhoto,
    required this.picker,
  });

  final ScheduledMealIdentity meal;
  final String mealName;
  final MealPhotoUpload? initialPhoto;
  final MealPhotoPicker picker;

  @override
  State<_MealPhotoPickerSheet> createState() => _MealPhotoPickerSheetState();
}

class _MealPhotoPickerSheetState extends State<_MealPhotoPickerSheet> {
  late MealPhotoUpload? _photo = widget.initialPhoto;
  bool _picking = false;
  String? _error;

  Future<void> _pick(ImageSource source) async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final photo = await widget.picker.pick(widget.meal, source);
      if (mounted && photo != null) setState(() => _photo = photo);
    } catch (error) {
      if (mounted) setState(() => _error = mealPhotoPickerError(error));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _finish(MealPhotoUpload? photo) =>
      Navigator.pop(context, (photo: photo));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photo = _photo;
    final date = DateTime.parse('${widget.meal.scheduledDate}T00:00:00Z');
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 16),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text('Meal photo', style: theme.textTheme.titleLarge),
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
            if (_picking)
              const LinearProgressIndicator(semanticsLabel: 'Opening photo'),
            if (_error case final message?)
              Semantics(
                liveRegion: true,
                child: Text(message, style: TextStyle(color: colors.error)),
              ),
            if (widget.picker.supportsCamera)
              OutlinedButton.icon(
                onPressed: _picking ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Take photo'),
              ),
            OutlinedButton.icon(
              onPressed: _picking ? null : () => _pick(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Choose from gallery'),
            ),
            if (photo != null) ...[
              FilledButton(
                onPressed: _picking ? null : () => _finish(photo),
                child: const Text('Use photo'),
              ),
              TextButton(
                onPressed: _picking ? null : () => _finish(null),
                child: const Text('Remove photo'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
