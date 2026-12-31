import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/support_chat_quick_reply.dart';
import '../data/support_chat_quick_reply_repository.dart';

final supportChatQuickRepliesProvider = FutureProvider.autoDispose
    .family<List<SupportChatQuickReply>, String>(
      (ref, viewerId) =>
          ref.watch(supportChatQuickReplyRepositoryProvider).list(viewerId),
      retry: (_, _) => null,
    );
