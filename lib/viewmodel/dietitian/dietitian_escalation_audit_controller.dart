import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/support_chat/support_chat_escalation_audit.dart';
import '../../repo/support_chat/support_chat_repository.dart';
import '../authorization/account_session.dart';

final dietitianEscalationAuditControllerProvider = FutureProvider.autoDispose
    .family<List<SupportChatEscalationAudit>, String>((ref, clientId) async {
      final repository = ref.watch(supportChatRepositoryProvider);
      final account = await ref.watch(accountSessionProvider.future);
      if (account == null) return const [];
      return repository.escalationAudit(clientId, viewerId: account.id);
    }, retry: (_, _) => null);
