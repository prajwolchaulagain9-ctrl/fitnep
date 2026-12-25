import 'package:flutter/material.dart';

import '../../../model/client/meal_photo.dart';
import '../../../model/client/meal_photo_review.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class MealPhotoFeedbackCard extends StatelessWidget {
  const MealPhotoFeedbackCard({
    required this.review,
    this.showMeal = false,
    this.onOpenPhoto,
    super.key,
  });

  final MealPhotoReview review;
  final bool showMeal;
  final VoidCallback? onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final feedback = review.feedback!;
    final theme = Theme.of(context).textTheme;
    final localizations = MaterialLocalizations.of(context);
    final reviewedAt = nepalWallClock(feedback.reviewedAt);
    final date = localizations.formatMediumDate(reviewedAt);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(reviewedAt),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xs,
        children: [
          Text('Meal photo feedback', style: theme.titleSmall),
          if (review.meal case final meal? when showMeal)
            Text(
              '${mealPhotoTitle(meal)} · ${localizations.formatFullDate(DateTime.parse(meal.scheduledDate))}',
              style: theme.bodySmall,
            ),
          StatusChip(
            label: feedback.rating.label,
            tone: feedback.rating == MealPhotoRating.onTrack
                ? FitTone.success
                : FitTone.warning,
          ),
          Text(feedback.comment, style: theme.bodyMedium),
          Text(feedback.authorName, style: theme.labelLarge),
          Text('$date · $time NPT', style: theme.bodySmall),
          if (onOpenPhoto != null)
            TextButton.icon(
              onPressed: onOpenPhoto,
              icon: const Icon(Icons.photo_outlined),
              label: const Text('View reviewed photo'),
            ),
        ],
      ),
    );
  }
}
