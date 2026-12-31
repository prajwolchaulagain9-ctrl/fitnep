import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../support_chat/models/support_chat_escalation_audit.dart';
import '../../support_chat/data/support_chat_repository.dart';
import '../../account/providers/account_session.dart';

final dietitianEscalationAuditControllerProvider = FutureProvider.autoDispose
    .family<List<SupportChatEscalationAudit>, String>((ref, clientId) async {
      final repository = ref.watch(supportChatRepositoryProvider);
      final account = await ref.watch(accountSessionProvider.future);
      if (account == null) return const [];
      return repository.escalationAudit(clientId, viewerId: account.id);
    }, retry: (_, _) => null);
