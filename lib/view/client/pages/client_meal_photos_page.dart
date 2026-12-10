import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/app_page.dart';
import '../../routes/app_routes.dart';
import '../widgets/meal_photo_history_section.dart';

class ClientMealPhotosPage extends StatelessWidget {
  const ClientMealPhotosPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Meal photos',
    alignment: Alignment.topCenter,
    padding: const EdgeInsets.all(16),
    child: MealPhotoHistorySection(
      target: (clientId: clientId, viewerId: clientId),
      onOpenPhoto: (id) => context.push(AppRoutes.clientMealPhotoPreview(id)),
    ),
  );
}
