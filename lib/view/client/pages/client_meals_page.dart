import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../repo/notifications/android_meal_reminders.dart';
import '../../../viewmodel/notifications/meal_reminder_sync.dart';
import '../../../widgets/app_page.dart';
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

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Meals',
    alignment: Alignment.topCenter,
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: () => context.push(AppRoutes.clientMealPhotos),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Uploaded meal photos'),
        ),
        MealPhotoQueueCard(clientId: widget.clientId),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ClientDailyMeals(clientId: widget.clientId),
          ),
        ),
      ],
    ),
  );
}
