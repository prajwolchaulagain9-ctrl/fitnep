import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../model/client/client_engagement.dart';
import '../../repo/authorization/authorization_repository.dart';

/// The client's own goals, streak and badges, in one audited read. Saving a
/// meal or water invalidates it.
final clientEngagementProvider = FutureProvider.autoDispose
    .family<ClientEngagement, String>(
      (ref, clientId) async => ClientEngagement.fromJson(
        await ref
            .watch(authorizationRepositoryProvider)
            .request('clients/${Uri.encodeComponent(clientId)}/engagement'),
      ),
      retry: (_, _) => null,
    );
