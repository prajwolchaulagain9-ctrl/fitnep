import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';

/// Staff Support: the client's one-to-one conversation with FitNep support
/// staff, opened from the client dashboard. The server keeps it closed until
/// the first diet plan is published, and refuses new messages while Share
/// Support Chat is off. Clients can only open their own conversation.
class ClientStaffSupportPage extends StatelessWidget {
  const ClientStaffSupportPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context) => SupportChatThreadView(
    clientId: clientId,
    viewerId: clientId,
    title: 'Staff Support',
    onOpenPhoto: (recordId) =>
        context.push<void>(AppRoutes.clientMealPhotoPreview(recordId)),
    onAddPhoto: () => context.push<void>(AppRoutes.clientMeals),
    onOpenPrivacy: () => context.push<void>(AppRoutes.clientPrivacyPreferences),
  );
}
