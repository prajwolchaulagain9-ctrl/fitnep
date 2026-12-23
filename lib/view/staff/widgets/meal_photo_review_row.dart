import 'package:flutter/material.dart';

import '../../../model/client/meal_photo.dart';
import '../../../model/client/meal_photo_review.dart';
import '../../../model/shared/nepal_time.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class MealPhotoReviewRow extends StatelessWidget {
  const MealPhotoReviewRow({
    required this.review,
    required this.clientName,
    required this.onOpenPhoto,
    super.key,
  });

  final MealPhotoReview review;
  final String clientName;
  final VoidCallback onOpenPhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final uploaded = nepalWallClock(review.recordedAt);
    final uploadDate = localizations.formatMediumDate(uploaded);
    final uploadTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(uploaded),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final reviewed = review.status == MealPhotoReviewStatus.reviewed;
    return FitCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacing.sm,
            children: [
              const IconBadge(icon: Icons.photo_outlined, tone: FitTone.info),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(clientName, style: theme.textTheme.titleMedium),
                    Text(mealPhotoTitle(review.meal)),
                  ],
                ),
              ),
            ],
          ),
          Text(
            [
              if (review.meal case final meal?)
                'Plan day · ${localizations.formatMediumDate(DateTime.parse(meal.scheduledDate))}',
              'Uploaded $uploadDate · $uploadTime NPT',
            ].join('\n'),
            style: theme.textTheme.bodySmall,
          ),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(
                label: reviewed ? 'Reviewed' : 'Pending',
                tone: reviewed ? FitTone.success : FitTone.warning,
              ),
              TextButton.icon(
                onPressed: onOpenPhoto,
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('View photo'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
