import 'package:flutter/material.dart';

import '../../../widgets/app_page.dart';
import '../widgets/client_dashboard_cards.dart';

class ClientMealsPage extends StatelessWidget {
  const ClientMealsPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Meals',
    alignment: Alignment.topCenter,
    padding: const EdgeInsets.all(16),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ClientDailyMeals(clientId: clientId),
      ),
    ),
  );
}
