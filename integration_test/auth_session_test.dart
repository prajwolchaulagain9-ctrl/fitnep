import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:fitnep/repo/authentication/authentication_service.dart';
import 'package:fitnep/repo/shared/token_storage.dart';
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

  testWidgets('Remembered login survives restoration until explicit sign-out', (
    _,
  ) async {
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
  });

  testWidgets('Temporary login loses account access on session restoration', (
    _,
  ) async {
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
  });
}
