import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../viewmodel/client/meal_photo_history_controller.dart';
import '../../../widgets/ui/fitnep_ui.dart';
import '../../client/widgets/meal_photo_history_section.dart';
import '../../routes/app_routes.dart';
import '../widgets/staff_client_directory.dart';
import '../../shared/top_back_button.dart';

/// Pick an assigned client to see their meal photos. Opened from Home.
class StaffMealPhotosPage extends StatelessWidget {
  const StaffMealPhotosPage({super.key});

  @override
  Widget build(BuildContext context) => StaffClientDirectoryPage(
    title: 'Meal photos',
    intro:
        'Choose a client to see their meal photos. Photos show only while the '
        'client has Share meal photos turned on.',
    onOpen: (client) => context.push(
      AppRoutes.staffClientMealPhotos(client.id),
      extra: client.fullName.trim(),
    ),
  );
}

/// One client's meal photos, from the existing staff-only photo history. The
/// server checks assignment and consent on every request, and the list is
/// checked again when staff return to the app.
class StaffClientMealPhotosPage extends ConsumerStatefulWidget {
  const StaffClientMealPhotosPage({
    required this.clientId,
    required this.viewerId,
    this.clientName,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final String? clientName;

  @override
  ConsumerState<StaffClientMealPhotosPage> createState() =>
      _StaffClientMealPhotosPageState();
}

class _StaffClientMealPhotosPageState
    extends ConsumerState<StaffClientMealPhotosPage> {
  late final AppLifecycleListener _lifecycle;

  MealPhotoHistoryTarget get _target =>
      (clientId: widget.clientId, viewerId: widget.viewerId);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () =>
          ref.invalidate(mealPhotoHistoryControllerProvider(_target)),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = mealPhotoHistoryControllerProvider(_target);
    final name = widget.clientName?.trim() ?? '';
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Meal photos'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => ref.invalidate(provider),
            icon: const Icon(Icons.refresh),
          ),
          const TopBackButton(),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (name.isNotEmpty) ...[
                    SectionHeader(title: name),
                    const SizedBox(height: 8),
                  ],
                  MealPhotoHistorySection(
                    target: _target,
                    onOpenPhoto: (photoId) => context.pushNamed(
                      AppRoutes.assignedClientMealPhotoPreviewName,
                      pathParameters: {
                        'id': widget.clientId,
                        'photoId': photoId,
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
