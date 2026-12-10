import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/meal_photo.dart';
import '../../../model/nutrition/diet_plan_food.dart';
import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

class ClientMealPhotosPage extends ConsumerWidget {
  const ClientMealPhotosPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = mealPhotoHistoryControllerProvider(clientId);
    return AppPage(
      title: 'Meal photos',
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.all(16),
      child: ref
          .watch(provider)
          .when(
            skipLoadingOnRefresh: false,
            loading: () => const FitLoadingState(label: 'Loading meal photos'),
            error: (error, _) => FitErrorState(
              title: 'Could not load meal photos',
              message: _errorMessage(error),
              onRetry: () => ref.invalidate(provider),
            ),
            data: (history) =>
                history.photos.isEmpty && history.nextCursor == null
                ? const FitEmptyState(
                    icon: Icons.photo_library_outlined,
                    title: 'No uploaded meal photos',
                    message:
                        'Upload a photo from a scheduled meal to see it here.',
                  )
                : _MealPhotoList(
                    history: history,
                    onLoadMore: ref.read(provider.notifier).loadMore,
                  ),
          ),
    );
  }
}

String _errorMessage(Object error) => error is MealPhotoFailure
    ? error.message
    : 'Try again to load your uploaded meal photos.';

class _MealPhotoList extends StatelessWidget {
  const _MealPhotoList({required this.history, required this.onLoadMore});

  final MealPhotoHistory history;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      for (final photo in history.photos)
        _MealPhotoRow(key: ValueKey(photo.id), photo: photo),
      if (history.moreError case final error?)
        Semantics(
          liveRegion: true,
          child: Text(
            _errorMessage(error),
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
  const _MealPhotoRow({required this.photo, super.key});

  final MealPhoto photo;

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
        onTap: () => context.push(AppRoutes.clientMealPhotoPreview(photo.id)),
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
