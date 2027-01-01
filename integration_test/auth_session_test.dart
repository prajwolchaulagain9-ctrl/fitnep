import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fitnep/authentication/data/authentication_service.dart';
import 'package:fitnep/shared/data/token_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/memory_session_preference_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const uid = 'session-client';
  const email = 'client@example.invalid';
  late MockFirebaseAuth auth;
  late MemorySessionPreferenceStore preferences;
  late TokenStorage tokens;

  AuthenticationService session() =>
      AuthenticationService(auth: auth, sessionPreferences: preferences);

  setUp(() {
    auth = MockFirebaseAuth(
      mockUser: MockUser(uid: uid, email: email),
    );
    preferences = MemorySessionPreferenceStore();
    tokens = TokenStorage(auth: auth, expectedUid: uid);
  });

  // "Remember me" must survive a restart, and signing out must end it
  // completely.
  testWidgets(
    'Given a remembered login, when the session is restored, then access continues until sign-out',
    (_) async {
      await session().signIn(
        email: email,
        password: 'fake-password',
        rememberSession: true,
      );
      expect(preferences.rememberSession, isTrue);

      final restored = session();
      await restored.restoreSession();
      expect(tokens.currentUid, uid);

      await restored.signOut();
      expect(auth.currentUser, isNull);
      expect(preferences.rememberSession, isNull);
      await expectLater(tokens.readAccessToken(), throwsStateError);
    },
  );

  // Without "Remember me", a restart must not leave a usable token on the
  // phone.
  testWidgets(
    'Given a temporary login, when the session is restored, then account access ends',
    (_) async {
      await session().signIn(
        email: email,
        password: 'fake-password',
        rememberSession: false,
      );
      expect(tokens.currentUid, uid);
      expect(preferences.rememberSession, isFalse);

      await session().restoreSession();
      expect(auth.currentUser, isNull);
      await expectLater(tokens.readAccessToken(), throwsStateError);
    },
  );
}
