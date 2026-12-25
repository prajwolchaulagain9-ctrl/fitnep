import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../widgets/meal_photo_history_section.dart';

class ClientMealPhotosPage extends ConsumerWidget {
  const ClientMealPhotosPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = (clientId: clientId, viewerId: clientId);
    final provider = mealPhotoHistoryControllerProvider(target);
    Future<void> refresh() =>
        ref.refresh(provider.future).then<void>((_) {}, onError: (Object _) {});

    return Scaffold(
      appBar: FitAppBar(
        title: 'Meal photos',
        actions: [
          IconButton(
            tooltip: 'Refresh meal photos',
            onPressed: ref.watch(provider).isLoading ? null : refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FitPageList(
        onRefresh: refresh,
        children: [
          MealPhotoHistorySection(
            target: target,
            onOpenPhoto: (id) =>
                context.push(AppRoutes.clientMealPhotoPreview(id)),
          ),
        ],
      ),
    );
  }
}
