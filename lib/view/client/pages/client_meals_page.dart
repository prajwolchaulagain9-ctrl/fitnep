import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../repo/notifications/android_meal_reminders.dart';
import '../../../viewmodel/client/client_daily_meals.dart';
import '../../../viewmodel/client/meal_photo_feedback_controller.dart';
import '../../../viewmodel/notifications/meal_reminder_sync.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/client_dashboard_cards.dart';
import '../widgets/meal_photo_queue_card.dart';

class ClientMealsPage extends ConsumerStatefulWidget {
  const ClientMealsPage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<ClientMealsPage> createState() => _ClientMealsPageState();
}

class _ClientMealsPageState extends ConsumerState<ClientMealsPage> {
  @override
  void initState() {
    super.initState();
    if (AndroidMealReminders.supported) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.invalidate(mealReminderSyncProvider);
      });
    }
  }

  Future<void> _refresh() async {
    final clientId = widget.clientId;
    try {
      final schedule = await ref.refresh(
        clientDailyMealsProvider(clientId).future,
      );
      final date = schedule.date;
      if (!mounted || date == null || schedule.day == null) return;
      await ref
          .refresh(
            dailyMealPhotoFeedbackProvider((clientId: clientId, date: date))
                .future,
          )
          .then<void>((_) {});
    } catch (_) {
      // Meals and feedback each render their own retry state.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: FitAppBar(
      title: 'Meals',
      actions: [
        IconButton(
          tooltip: 'Refresh meals and feedback',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: FitPageScroll(
      onRefresh: _refresh,
      children: [
        OutlinedButton.icon(
          onPressed: () => context.push(AppRoutes.clientMealPhotos),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Uploaded meal photos'),
        ),
        const SizedBox(height: AppSpacing.md),
        MealPhotoQueueCard(clientId: widget.clientId),
        FitCard(child: ClientDailyMeals(clientId: widget.clientId)),
      ],
    ),
  );
}
