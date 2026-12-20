import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/client/meal_photo.dart';
import '../../../model/client/queued_meal_photo.dart';
import '../../../viewmodel/client/meal_photo_queue_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';

/// Meal photos waiting on this device until they can be sent. Shows nothing
/// while the queue is empty, and brings its own space below it.
class MealPhotoQueueCard extends ConsumerWidget {
  const MealPhotoQueueCard({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = mealPhotoQueueControllerProvider(clientId);
    final queue = ref.watch(provider);
    final state = queue.value;
    if (queue.hasError) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: FitCard(
          child: FitInlineError(
            title: 'Meal photo queue unavailable',
            message: 'Could not read the photos saved on this device.',
            onRetry: () => ref.invalidate(provider),
          ),
        ),
      );
    }
    if (state == null || state.entries.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final controller = ref.read(provider.notifier);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: FitCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text('Meal photo uploads', style: theme.textTheme.titleMedium),
            if (state.entries.any((entry) => entry.requiresMealPhotoSharing) &&
                GoRouter.maybeOf(context) != null)
              TextButton.icon(
                onPressed: () =>
                    context.push(AppRoutes.clientPrivacyPreferences),
                icon: const Icon(Icons.privacy_tip_outlined),
                label: const Text('Privacy preferences'),
              ),
            for (final entry in state.entries)
              Column(
                key: ValueKey(entry.upload.id),
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    '${entry.mealName} · ${MaterialLocalizations.of(context).formatMediumDate(DateTime.parse('${entry.upload.meal.scheduledDate}T00:00:00Z'))}',
                    style: theme.textTheme.titleSmall,
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      state.sending.contains(entry.upload.id)
                          ? 'Uploading…'
                          : entry.blockedMessage ?? 'Queued on this device',
                    ),
                  ),
                  if (!state.sending.contains(entry.upload.id))
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () =>
                              _retry(context, controller, entry.upload.id),
                          child: const Text('Retry queued photo'),
                        ),
                        TextButton(
                          onPressed: () =>
                              _remove(context, controller, entry.upload.id),
                          child: const Text('Remove from queue'),
                        ),
                      ],
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _retry(
    BuildContext context,
    MealPhotoQueueController controller,
    String id,
  ) async {
    try {
      final photo = await controller.send(id);
      if (context.mounted && photo != null) {
        _showMessage(context, 'Meal photo uploaded', FitTone.success);
      }
    } on MealPhotoFailure catch (failure) {
      if (context.mounted) {
        _showMessage(context, failure.message, FitTone.danger);
      }
    }
  }

  Future<void> _remove(
    BuildContext context,
    MealPhotoQueueController controller,
    String id,
  ) async {
    try {
      await controller.remove(id);
    } on MealPhotoFailure catch (failure) {
      if (context.mounted) {
        _showMessage(context, failure.message, FitTone.danger);
      }
    }
  }

  void _showMessage(BuildContext context, String message, FitTone tone) =>
      ScaffoldMessenger.of(context).showMessage(message, tone: tone);
}
