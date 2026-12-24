import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../model/authorization/account.dart';
import '../../../model/authorization/role_permissions.dart';
import '../../../repo/authorization/authorization_repository.dart';
import '../../../repo/support_chat/support_chat_repository.dart';
import '../../../viewmodel/authorization/account_session.dart';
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
class DietitianSupportConversationPage extends ConsumerStatefulWidget {
  const DietitianSupportConversationPage({required this.clientId, super.key});

  final String clientId;

  @override
  ConsumerState<DietitianSupportConversationPage> createState() =>
      _DietitianSupportConversationPageState();
}

class _DietitianSupportConversationPageState
    extends ConsumerState<DietitianSupportConversationPage> {
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      final session = await ref.read(accountSessionProvider.future);
      if (session == null || session.role != FitNepRole.dietitian) {
        if (!mounted) return;
        setState(() {
          _error = 'You do not have permission to access this conversation.';
          _loading = false;
        });
        return;
      }

      // Proactive authorization pre-check: verify the dietitian is assigned
      // to this client before rendering the conversation.
      final canAccess = await ref
          .read(authorizationRepositoryProvider)
          .canAccessSupportChat(clientId: widget.clientId, viewerId: session.id);
      if (!mounted) return;
      if (!canAccess) {
        setState(() {
          _error = 'You are not assigned to this client’s conversation.';
          _loading = false;
        });
        return;
      }

      // Mark the conversation as in progress when the assigned dietitian
      // first opens it. Idempotent: the backend is a no-op if already
      // in_progress or resolved.
      try {
        await ref
            .read(supportChatRepositoryProvider)
            .markEscalationInProgress(widget.clientId, viewerId: session.id);
      } catch (_) {
        // Non-fatal: the conversation can still be displayed.
      }

      if (!mounted) return;
      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is AuthorizationFailure
            ? error.message
            : 'Could not load this conversation. Please try again.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return FitErrorState(
        key: const Key('dietitian_support_conversation_error'),
        title: 'Conversation unavailable',
        message: _error!,
        onRetry: () {
          setState(() {
            _error = null;
            _loading = true;
          });
          _initialize();
        },
      );
    }
    if (_loading) {
      return const FitLoadingState(label: 'Loading conversation');
    }
    final viewerId = ref.read(accountSessionProvider).value?.id ?? '';
    return SupportChatThreadView(
      key: ValueKey((widget.clientId, viewerId)),
      clientId: widget.clientId,
      viewerId: viewerId,
      title: 'Support Chat History',
      showEscalation: false,
      escalationOnly: false,
      readOnly: true,
      searchEnabled: true,
      onOpenPhoto: (recordId) => context.pushNamed<void>(
        AppRoutes.assignedClientMealPhotoPreviewName,
        pathParameters: {'id': widget.clientId, 'photoId': recordId},
      ),
    );
  }
}
