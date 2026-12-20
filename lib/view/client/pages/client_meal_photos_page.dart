import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/meal_photo_history_section.dart';

class ClientMealPhotosPage extends StatelessWidget {
  const ClientMealPhotosPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const FitAppBar(title: 'Meal photos'),
    body: FitPageList(
      children: [
        MealPhotoHistorySection(
          target: (clientId: clientId, viewerId: clientId),
          onOpenPhoto: (id) =>
              context.push(AppRoutes.clientMealPhotoPreview(id)),
        ),
      ],
    ),
  );
}
