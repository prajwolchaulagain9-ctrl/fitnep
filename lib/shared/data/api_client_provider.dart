import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'firebase_providers.dart';
import 'token_storage.dart';
import 'api_client.dart';
import 'backend_resolver.dart';
import '../../account/providers/authorization_refresh.dart';
import '../../authentication/data/hosted_session_service.dart';
import '../../authentication/providers/hosted_session_ready.dart';
import 'connection_status.dart';

final tokenStorageProvider = Provider<TokenStorage>(
  (ref) => TokenStorage(auth: ref.watch(firebaseAuthProvider)),
);
final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(
    tokenStorage: ref.watch(tokenStorageProvider),
    resolveBackend: ref.watch(backendResolverProvider).resolve,
    backendUnavailable: ref.watch(backendResolverProvider).unavailable,
    sessionId: ref.watch(hostedSessionServiceProvider).ensure,
    prepareAccountRequest: ref.watch(hostedSessionServiceProvider).wake,
    onSessionEnded: () {
      ref.invalidate(hostedSessionReadyProvider, asReload: true);
      ref.read(authorizationRefreshProvider.notifier).refresh();
    },
    onPermissionDenied: () =>
        ref.read(authorizationRefreshProvider.notifier).refresh(),
  );
  client.dio.interceptors.add(
    ConnectionStatusInterceptor(
      onSuccess: () =>
          ref.read(connectionStatusProvider.notifier).reportSuccess(),
      onFailure: () =>
          ref.read(connectionStatusProvider.notifier).reportFailure(),
    ),
  );
  return client;
});
