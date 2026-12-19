import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/meal_photo.dart';
import '../../../model/nutrition/diet_plan_food.dart';
import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';

class MealPhotoHistorySection extends ConsumerWidget {
  const MealPhotoHistorySection({
    required this.target,
    required this.onOpenPhoto,
    super.key,
  });

  final MealPhotoHistoryTarget target;
  final ValueChanged<String> onOpenPhoto;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = mealPhotoHistoryControllerProvider(target);
    final assignedClient = target.clientId != target.viewerId;
    return ref
        .watch(provider)
        .when(
          skipLoadingOnRefresh: false,
          loading: () => const FitLoadingState(label: 'Loading meal photos'),
          error: (error, _) => FitErrorState(
            title: 'Could not load meal photos',
            message: mealPhotoReadError(error, assignedClient: assignedClient),
            onRetry: () => ref.invalidate(provider),
          ),
          data: (history) =>
              history.photos.isEmpty && history.nextCursor == null
              ? FitEmptyState(
                  icon: Icons.photo_library_outlined,
                  title: 'No uploaded meal photos',
                  message: assignedClient
                      ? 'Photos shared by this client will appear here.'
                      : 'Upload a photo from a scheduled meal to see it here.',
                )
              : _MealPhotoList(
                  history: history,
                  assignedClient: assignedClient,
                  onOpenPhoto: onOpenPhoto,
                  onLoadMore: ref.read(provider.notifier).loadMore,
                ),
        );
  }
}

class _MealPhotoList extends StatelessWidget {
  const _MealPhotoList({
    required this.history,
    required this.assignedClient,
    required this.onOpenPhoto,
    required this.onLoadMore,
  });

  final MealPhotoHistory history;
  final bool assignedClient;
  final ValueChanged<String> onOpenPhoto;
  final VoidCallback onLoadMore;

  /// The server pages photos by record ID, not by time, so newest first holds
  /// for the photos loaded so far.
  List<MealPhoto> get _newestFirst => [...history.photos]
    ..sort((first, second) => second.recordedAt.compareTo(first.recordedAt));

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      if (history.nextCursor != null)
        const Text(
          'Not every photo is loaded yet, so a newer one may be missing.',
        ),
      for (final photo in _newestFirst)
        _MealPhotoRow(
          key: ValueKey(photo.id),
          photo: photo,
          onTap: () => onOpenPhoto(photo.id),
        ),
      if (history.moreError case final error?)
        Semantics(
          liveRegion: true,
          child: Text(
            mealPhotoReadError(error, assignedClient: assignedClient),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      if (history.nextCursor != null)
        if (history.loadingMore)
          const FitLoadingState(label: 'Loading more photos')
        else
          OutlinedButton(
            onPressed: onLoadMore,
            child: Text(
              history.moreError == null
                  ? 'Load more photos'
                  : 'Retry loading more photos',
            ),
          ),
    ],
  );
}

class _MealPhotoRow extends StatelessWidget {
  const _MealPhotoRow({required this.photo, required this.onTap, super.key});

  final MealPhoto photo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final uploaded = photo.recordedAt.toLocal();
    final uploadedTime = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(uploaded),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final meal = photo.meal;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: const IconBadge(
          icon: Icons.photo_outlined,
          tone: FitTone.brand,
        ),
        title: Text(_mealTitle(photo)),
        subtitle: Text(
          [
            if (meal != null)
              'Scheduled ${localizations.formatMediumDate(DateTime.parse('${meal.scheduledDate}T00:00:00Z'))}',
            'Uploaded ${localizations.formatMediumDate(uploaded)} · $uploadedTime',
          ].join('\n'),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  String _mealTitle(MealPhoto photo) {
    final mealKey = photo.meal?.mealKey;
    if (mealKey == null) return 'Meal photo';
    if (mealKey.startsWith('meal-')) {
      final index = int.tryParse(mealKey.substring('meal-'.length));
      if (index != null && index >= 0) return 'Meal ${index + 1}';
    }
    for (final meal in DietPlanMeal.values) {
      if (mealKey == 'slot-${meal.name}') return meal.label;
    }
    return 'Scheduled meal';
  }
}
