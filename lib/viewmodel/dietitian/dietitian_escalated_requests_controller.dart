import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/authorization/role_permissions.dart';
import '../../model/support_chat/support_chat_escalation.dart';
import '../../repo/support_chat/support_chat_repository.dart';
import '../authorization/account_session.dart';

final dietitianEscalatedRequestsControllerProvider =
    FutureProvider.autoDispose<List<SupportChatEscalation>>((ref) async {
      final repository = ref.watch(supportChatRepositoryProvider);
      final account = await ref.watch(accountSessionProvider.future);
      if (account?.role != FitNepRole.dietitian) return const [];
      return repository.escalatedRequests(viewerId: account!.id);
    }, retry: (_, _) => null);
