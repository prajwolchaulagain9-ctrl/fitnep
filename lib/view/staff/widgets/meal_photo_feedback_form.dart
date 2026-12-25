import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/meal_photo.dart';
import '../../../model/client/meal_photo_review.dart';
import '../../../repo/client/meal_photo_repository.dart';
import '../../../viewmodel/client/meal_photo_feedback_controller.dart';
import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class MealPhotoFeedbackForm extends ConsumerStatefulWidget {
  const MealPhotoFeedbackForm({required this.target, super.key});

  final MealPhotoPreviewTarget target;

  @override
  ConsumerState<MealPhotoFeedbackForm> createState() =>
      _MealPhotoFeedbackFormState();
}

class _MealPhotoFeedbackFormState extends ConsumerState<MealPhotoFeedbackForm> {
  MealPhotoRating? _rating;
  String _comment = '';
  String? _error;
  bool _sending = false;

  Future<void> _submit() async {
    final target = widget.target;
    final rating = _rating;
    if (rating == null ||
        _comment.isEmpty ||
        _comment.length > 500 ||
        _sending) {
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(mealPhotoRepositoryProvider)
          .submitReview(
            target.clientId,
            target.photoId,
            viewerId: target.viewerId,
            rating: rating,
            comment: _comment,
          );
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      ref.invalidate(mealPhotoFeedbackProvider(target));
      ScaffoldMessenger.of(context)
          .showMessage('Feedback sent.', tone: FitTone.success);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is MealPhotoFailure
            ? error.message
            : 'Could not send feedback. Please try again.',
      );
      if (error is MealPhotoFailure) {
        if (error.kind == MealPhotoFailureKind.conflict) {
          ref.invalidate(mealPhotoFeedbackProvider(target));
        }
        if (error.kind == MealPhotoFailureKind.accessDenied ||
            error.kind == MealPhotoFailureKind.sessionExpired ||
            error.kind == MealPhotoFailureKind.sharingRequired) {
          ref.invalidate(mealPhotoPreviewProvider(target));
          ref.invalidate(mealPhotoFeedbackProvider(target));
        }
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => FitCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        Text('Send feedback', style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            for (final rating in MealPhotoRating.values)
              ChoiceChip(
                label: Text(rating.label),
                selected: rating == _rating,
                onSelected: _sending
                    ? null
                    : (selected) {
                        setState(() => _rating = selected ? rating : null);
                      },
              ),
          ],
        ),
        TextField(
          readOnly: _sending,
          decoration: const InputDecoration(labelText: 'Feedback comment'),
          minLines: 2,
          maxLines: 4,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          onChanged: (value) => setState(() {
            _comment = value.trim();
            _error = _comment.length > 500
                ? 'Shorten the comment to 500 characters.'
                : null;
          }),
        ),
        if (_error case final error?) FitInlineError(message: error),
        FilledButton.icon(
          onPressed:
              _rating == null ||
                  _comment.isEmpty ||
                  _comment.length > 500 ||
                  _sending
              ? null
              : _submit,
          icon: const Icon(Icons.send_outlined),
          label: Text(_sending ? 'Sending feedback…' : 'Send feedback'),
        ),
      ],
    ),
  );
}
