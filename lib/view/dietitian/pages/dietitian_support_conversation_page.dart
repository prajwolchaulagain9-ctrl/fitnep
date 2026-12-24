import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/ui/fitnep_ui.dart';
import '../../routes/app_routes.dart';
import '../../routes/route_access_gate.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';

/// The dietitian's read-only view of a client's complete Staff Support
/// conversation history.
///
/// Displays all messages in chronological order with author name, role
/// (Client, Staff or Dietitian), message content, attachments and date/time.
/// The history is read-only: no composer, reply or delete actions are shown.
class DietitianSupportConversationPage extends ConsumerWidget {
  const DietitianSupportConversationPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final viewerId = ref.watch(routeSessionProvider).asData?.value?.uid;
    if (viewerId == null) {
      return const Scaffold(
        body: FitLoadingState(label: 'Loading conversation'),
      );
    }
    return SupportChatThreadView(
      key: ValueKey((clientId, viewerId)),
      clientId: clientId,
      viewerId: viewerId,
      title: 'Support Chat History',
      showEscalation: false,
      escalationOnly: false,
      readOnly: true,
      searchEnabled: true,
      onOpenPhoto: (recordId) => context.pushNamed<void>(
        AppRoutes.assignedClientMealPhotoPreviewName,
        pathParameters: {'id': clientId, 'photoId': recordId},
      ),
    );
  }
}
