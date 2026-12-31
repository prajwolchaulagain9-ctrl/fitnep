import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';

/// The dietitian's read-only, searchable history of one concern support staff
/// shared with them: the client messages staff selected, the client's direct
/// replies and the dietitian's own messages, with who wrote each one and when.
///
/// The server checks the assignment, the client's consent and the open
/// escalation on every request, and marks a new concern as opened on the first
/// one. It never sends the rest of the conversation, staff messages, photos or
/// files, so nothing here offers them.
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
      title: 'Support chat history',
      escalationOnly: true,
      readOnly: true,
      searchEnabled: true,
    );
  }
}
