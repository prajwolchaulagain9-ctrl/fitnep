import 'package:flutter/material.dart';

import '../../../widgets/ui/fitnep_ui.dart';

/// UI-ONLY PLACEHOLDER for the client Support Chat tab
/// (`/client/support-chat`, `ClientTab.supportChat`).
///
/// It shows a "not available yet" state and nothing else: no messages, no
/// composer, no API calls, no photo uploads, no consent logic. The real chat
/// (Phase C) replaces [ClientSupportChatPage]'s body; the backend routes,
/// permission (`use_support_chat`), consent (`share_support_chat`) and the
/// approved wording are described in `docs/PROJECT_CONTEXT.md` and
/// `CLAUDE.md` ("Support Chat backend"). Never show sample conversations.
class ClientSupportChatPage extends StatelessWidget {
  const ClientSupportChatPage({super.key});

  static const placeholderKey = Key('client_support_chat_placeholder');

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Support Chat')),
      body: const SafeArea(
        top: false,
        child: FitEmptyState(
          key: placeholderKey,
          icon: Icons.chat_bubble_outline_rounded,
          title: 'Support Chat is coming soon',
          message:
              'You will be able to message your FitNep care team here. '
              'Messaging is not available yet.',
        ),
      ),
    );
  }
}
