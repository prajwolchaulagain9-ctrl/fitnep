import 'package:flutter/material.dart';

import '../../../widgets/app_page.dart';
import '../widgets/client_dashboard_cards.dart';
import '../widgets/meal_photo_queue_card.dart';

class ClientMealsPage extends StatelessWidget {
  const ClientMealsPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Meals',
    alignment: Alignment.topCenter,
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MealPhotoQueueCard(clientId: clientId),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ClientDailyMeals(clientId: clientId),
          ),
        ),
      ],
    ),
  );
}
