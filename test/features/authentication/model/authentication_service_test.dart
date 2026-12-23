import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/repo/authentication/authentication_service.dart';
import 'package:fitnep/repo/authentication/google_credential_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/memory_session_preference_store.dart';

class _User extends Fake implements User {
  String? name;
  @override
  String get uid => 'client-1';
  @override
  List<UserInfo> get providerData => [];

  @override
  Future<void> updateDisplayName(String? displayName) async {
    name = displayName;
  }
}

class _Credential extends Fake implements UserCredential {
  _Credential([this.user]);
  @override
  final User? user;
}

class _Google extends Fake implements GoogleCredentialProvider {
  AuthCredential? credential = GoogleAuthProvider.credential(
    idToken: 'test-token',
  );
  @override
  Future<AuthCredential?> authenticate() async => credential;
}

class _Auth extends Fake implements FirebaseAuth {
  User? user;
  FirebaseAuthException? signInError;
  String? email;
  String? password;
  int signIns = 0;
  int signOuts = 0;
  int signUps = 0;
  int googleSignIns = 0;
  AuthCredential? googleCredential;
  final changes = StreamController<User?>.broadcast();

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() async* {
    yield user;
    yield* changes.stream;
  }

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    signIns++;
    this.email = email;
    this.password = password;
    if (signInError != null) throw signInError!;
    user = _User();
    changes.add(user);
    return _Credential();
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    user = null;
    changes.add(null);
  }

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    signUps++;
    this.email = email;
    this.password = password;
    if (signInError != null) throw signInError!;
    user = _User();
    changes.add(user);
    return _Credential(user);
  }

  @override
  Future<UserCredential> signInWithCredential(AuthCredential credential) async {
    googleSignIns++;
    googleCredential = credential;
    user = _User();
    changes.add(user);
    return _Credential(user);
  }
}

void main() {
  late _Auth auth;
  late MemorySessionPreferenceStore preferences;
  late AuthenticationService service;

  setUp(() {
    auth = _Auth();
    preferences = MemorySessionPreferenceStore();
    service = AuthenticationService(
      auth: auth,
      sessionPreferences: preferences,
    );
  });

  tearDown(() async {
    await auth.changes.close();
  });

  test("Given email-password setup, when credentials are installed, then the Google session is restored afterward", () async {
    var emails = 0;
    final service = AuthenticationService(
      auth: auth,
      sessionPreferences: preferences,
      googleCredentials: _Google(),
      afterGoogleSignIn: () async {
        emails++;
        auth.user = null;
      },
    );
    expect(await service.signInWithGoogle(rememberSession: true), isTrue);
    expect(emails, 1);
    expect(auth.googleSignIns, 2);
    expect(auth.currentUser?.uid, 'client-1');
  });

  test(
    "Given sign in with email and password, when it succeeds, then it uses Firebase and stores only the remember preference",
    () async {
      await service.signIn(
        email: ' client@example.com ',
        password: ' Password!12 ',
        rememberSession: true,
      );

      expect(auth.signIns, 1);
      expect(auth.email, 'client@example.com');
      expect(auth.password, ' Password!12 ');
      expect(preferences.rememberSession, isTrue);
      expect(preferences.writes, 1);
    },
  );

  test("Given invalid credentials, when sign in fails, then a safe public error is shown", () async {
    auth.signInError = FirebaseAuthException(code: 'invalid-credential');

    await expectLater(
      service.signIn(
        email: 'client@example.com',
        password: 'wrong',
        rememberSession: false,
      ),
      throwsA(
        isA<AuthenticationFailure>()
            .having((error) => error.code, 'code', 'invalid-credential')
            .having(
              (error) => error.message,
              'message',
              'The email or password is incorrect.',
            ),
      ),
    );
  });

  test("Given an explicitly unremembered session, when restore runs, then it signs the session out", () async {
    auth.user = _User();
    preferences.rememberSession = false;

    await service.restoreSession();

    expect(auth.signOuts, 1);
    expect(auth.currentUser, isNull);
  });

  test("Given a remembered or pre-policy session, when restore runs, then the session is preserved", () async {
    auth.user = _User();
    preferences.rememberSession = true;
    await service.restoreSession();
    expect(auth.signOuts, 0);

    preferences.rememberSession = null;
    await service.restoreSession();
    expect(auth.signOuts, 0);
  });

  test("Given a signed-in user, when they log out, then Firebase state and the remember preference are cleared", () async {
    auth.user = _User();
    preferences.rememberSession = true;

    await service.signOut();

    expect(auth.signOuts, 1);
    expect(auth.currentUser, isNull);
    expect(preferences.rememberSession, isNull);
    expect(preferences.clears, 1);
  });

  test(
    "Given signup data, when signup succeeds, then a Firebase account is created and its display name is saved",
    () async {
      await service.signUp(
        name: ' Test Client ',
        email: ' client@example.com ',
        password: 'Password!12',
      );
      expect(auth.signUps, 1);
      expect(auth.email, 'client@example.com');
      expect(auth.password, 'Password!12');
      expect((auth.user as _User).name, 'Test Client');
      expect(preferences.rememberSession, isTrue);
    },
  );

  test("Given duplicate or weak-password signup errors, when signup fails, then each error is handled", () async {
    for (final code in ['email-already-in-use', 'weak-password']) {
      auth.signInError = FirebaseAuthException(code: code);
      await expectLater(
        service.signUp(
          name: 'Client',
          email: 'client@example.com',
          password: 'bad',
        ),
        throwsA(
          isA<AuthenticationFailure>().having(
            (error) => error.code,
            'code',
            code,
          ),
        ),
      );
    }
    expect(auth.user, isNull);
  });

  test("Given a Google credential, when the user signs in with Google, then the credential is exchanged through Firebase", () async {
    final google = _Google();
    service = AuthenticationService(
      auth: auth,
      sessionPreferences: preferences,
      googleCredentials: google,
    );
    expect(await service.signInWithGoogle(rememberSession: false), isTrue);
    expect(auth.googleCredential?.providerId, 'google.com');
    expect(auth.googleSignIns, 1);
    expect(preferences.rememberSession, isFalse);
  });

  test(
    "Given the Google sign-in prompt, when the user cancels it, then no session is created and persistence does not change",
    () async {
      service = AuthenticationService(
        auth: auth,
        sessionPreferences: preferences,
        googleCredentials: _Google()..credential = null,
      );
      expect(await service.signInWithGoogle(rememberSession: true), isFalse);
      expect(auth.googleSignIns, 0);
      expect(preferences.writes, 0);
      expect(auth.user, isNull);
    },
  );
}
