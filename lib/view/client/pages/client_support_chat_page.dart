import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';

/// The client's Support Chat tab: their one conversation with the assigned
/// FitNep support staff. The server keeps it closed until the first diet plan
/// is published, and refuses new messages while Share Support Chat is off.
/// Meal photos are added on the Meals page, where each belongs to a planned
/// meal, and then appear here.
class ClientSupportChatPage extends StatelessWidget {
  const ClientSupportChatPage({
    required this.clientId,
    this.title = 'Support Chat',
    super.key,
  });

  final String clientId;
  final String title;

  @override
  Widget build(BuildContext context) => SupportChatThreadView(
    key: ValueKey(clientId),
    clientId: clientId,
    viewerId: clientId,
    title: title,
    showEscalation: true,
    onOpenPhoto: (recordId) =>
        context.push<void>(AppRoutes.clientMealPhotoPreview(recordId)),
    onAddPhoto: () => context.push<void>(AppRoutes.clientMeals),
    onOpenPrivacy: () => context.push<void>(AppRoutes.clientPrivacyPreferences),
  );
}
