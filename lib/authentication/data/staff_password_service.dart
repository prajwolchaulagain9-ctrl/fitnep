import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/data/api_client.dart';
import '../../shared/data/backend_resolver.dart';
import '../../shared/data/firebase_providers.dart';
import '../../shared/data/token_storage.dart';

/// Replaces the temporary password that an admin gave to a staff account.
final changeTemporaryPasswordProvider = Provider<Future<void> Function(String)>(
  (ref) {
    return (password) async {
      final auth = ref.read(firebaseAuthProvider);
      final user = auth.currentUser;
      if (user == null) throw StateError('Sign in to change your password.');
      final api = ApiClient(
        tokenStorage: TokenStorage(auth: auth, expectedUid: user.uid),
        resolveBackend: ref.read(backendResolverProvider).resolve,
        backendUnavailable: ref.read(backendResolverProvider).unavailable,
      );
      try {
        await api.dio.post<void>(
          'auth/staff/change-temporary-password',
          data: {'new_password': password},
        );
      } finally {
        api.dio.close();
      }
    };
  },
);
