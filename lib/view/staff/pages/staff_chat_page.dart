import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../routes/app_routes.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';
import '../../../viewmodel/support_chat/support_chat_firestore_controller.dart';
import '../widgets/staff_client_directory.dart';

/// The staff Chat tab: pick an assigned client to open their Support Chat.
/// The backend has no staff inbox yet, so this list shows no unread counts
/// or last messages, and it never reads a chat by itself.
class StaffChatPage extends StatelessWidget {
  const StaffChatPage({super.key});

  @override
  Widget build(BuildContext context) => StaffClientDirectoryPage(
    title: 'Chat',
    chat: true,
    intro: 'Chat opens after the first plan is published and the client enables Support Chat sharing.',
    onOpen: (client) => context.push(
      AppRoutes.staffClientChat(client.id),
      extra: client.fullName.trim(),
    ),
  );
}

/// One client's Support Chat, for a staff member on their care team.
class StaffChatThreadPage extends ConsumerStatefulWidget {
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
  ConsumerState<StaffChatThreadPage> createState() =>
      _StaffChatThreadPageState();
}

class _StaffChatThreadPageState extends ConsumerState<StaffChatThreadPage> {
  @override
  void initState() {
    super.initState();
    // Mark the conversation as read when staff opens it.
    unawaited(ref
        .read(supportChatControllerProvider.notifier)
        .markConversationRead(
          conversationId: widget.clientId,
          participantUid: widget.viewerId,
        ));
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.clientName?.trim() ?? '';
    return SupportChatThreadView(
      clientId: widget.clientId,
      viewerId: widget.viewerId,
      title: name.isEmpty ? 'Support Chat' : name,
      onOpenPhoto: (recordId) => context.pushNamed<void>(
        AppRoutes.assignedClientMealPhotoPreviewName,
        pathParameters: {'id': widget.clientId, 'photoId': recordId},
      ),
    );
  }
}
