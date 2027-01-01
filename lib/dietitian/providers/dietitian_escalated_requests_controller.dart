import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/models/role_permissions.dart';
import '../../support_chat/models/support_chat_escalation.dart';
import '../../support_chat/data/support_chat_repository.dart';
import '../../account/providers/account_session.dart';

final dietitianEscalatedRequestsControllerProvider =
    FutureProvider.autoDispose<List<SupportChatEscalation>>((ref) async {
      final repository = ref.watch(supportChatRepositoryProvider);
      final account = await ref.watch(accountSessionProvider.future);
      if (account?.role != FitNepRole.dietitian) return const [];
      return repository.escalatedRequests(viewerId: account!.id);
    }, retry: (_, _) => null);
