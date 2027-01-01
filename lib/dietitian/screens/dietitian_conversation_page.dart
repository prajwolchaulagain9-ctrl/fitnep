import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/ui/fitnep_ui.dart';
import '../../routes/route_access_gate.dart';
import '../../support_chat/widgets/support_chat_thread_view.dart';

class DietitianConversationPage extends ConsumerWidget {
  const DietitianConversationPage({required this.clientId, super.key});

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
      title: 'Escalated conversation',
      showEscalation: true,
      escalationOnly: true,
    );
  }
}
