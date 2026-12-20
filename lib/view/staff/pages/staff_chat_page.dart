import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';
import '../widgets/staff_client_directory.dart';

/// The staff Chat tab: pick an assigned client to open their Support Chat.
/// The backend has no staff inbox yet, so this list shows no unread counts
/// or last messages, and it never reads a chat by itself.
class StaffChatPage extends StatelessWidget {
  const StaffChatPage({super.key});

  @override
  Widget build(BuildContext context) => StaffClientDirectoryPage(
    title: 'Chat',
    intro:
        'Choose a client to read their messages and reply. A chat opens once '
        'the client’s first diet plan is published and they have Share '
        'Support Chat turned on.',
    onOpen: (client) => context.push(
      AppRoutes.staffClientChat(client.id),
      extra: client.fullName.trim(),
    ),
  );
}

/// One client's Support Chat, for a staff member on their care team.
class StaffChatThreadPage extends StatelessWidget {
  const StaffChatThreadPage({
    required this.clientId,
    required this.viewerId,
    this.clientName,
    super.key,
  });

  final String clientId;
  final String viewerId;
  final String? clientName;

  @override
  Widget build(BuildContext context) {
    final name = clientName?.trim() ?? '';
    return SupportChatThreadView(
      clientId: clientId,
      viewerId: viewerId,
      title: name.isEmpty ? 'Support Chat' : name,
      onOpenPhoto: (recordId) => context.pushNamed<void>(
        AppRoutes.assignedClientMealPhotoPreviewName,
        pathParameters: {'id': clientId, 'photoId': recordId},
      ),
    );
  }
}
