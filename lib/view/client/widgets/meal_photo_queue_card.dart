import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../model/client/meal_photo.dart';
import '../../../viewmodel/client/meal_photo_queue_controller.dart';

class MealPhotoQueueCard extends ConsumerWidget {
  const MealPhotoQueueCard({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = mealPhotoQueueControllerProvider(clientId);
    final queue = ref.watch(provider);
    final state = queue.value;
    if (queue.hasError) {
      return Card(
        child: ListTile(
          title: const Text('Meal photo queue unavailable'),
          subtitle: const Text(
            'Could not read the photos saved on this device.',
          ),
          trailing: IconButton(
            tooltip: 'Reload upload queue',
            icon: const Icon(Icons.refresh),
            onPressed: () => ref.invalidate(provider),
          ),
        ),
      );
    }
    if (state == null || state.entries.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final controller = ref.read(provider.notifier);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Text('Meal photo uploads', style: theme.textTheme.titleMedium),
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
        _showMessage(context, 'Meal photo uploaded');
      }
    } on MealPhotoFailure catch (failure) {
      if (context.mounted) _showMessage(context, failure.message);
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
      if (context.mounted) _showMessage(context, failure.message);
    }
  }

  void _showMessage(BuildContext context, String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
}
