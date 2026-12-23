import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/repo/authentication/password_recovery_service.dart';
import 'package:flutter_test/flutter_test.dart';

class TestPasswordStatus extends Fake implements PasswordValidationStatus {
  TestPasswordStatus({this.isValid = true});

  @override
  final bool isValid;
  @override
  bool get meetsMinPasswordLength => isValid;
  @override
  bool get meetsMaxPasswordLength => true;
  @override
  bool get meetsLowercaseRequirement => true;
  @override
  bool get meetsUppercaseRequirement => isValid;
  @override
  bool get meetsDigitsRequirement => true;
  @override
  bool get meetsSymbolsRequirement => true;
}

class TestRecoveryAuth extends Fake implements FirebaseAuth {
  User? signedInUser;
  @override
  User? get currentUser => signedInUser;
  FirebaseAuthException? requestError;
  FirebaseAuthException? codeError;
  FirebaseAuthException? confirmError;
  bool strongPassword = true;
  bool used = false;
  bool policyOffline = false;
  bool signOutFails = false;
  int signOuts = 0;
  String? requestedEmail;
  String? confirmedPassword;

  @override
  Future<void> sendPasswordResetEmail({
    required String email,
    ActionCodeSettings? actionCodeSettings,
  }) async {
    requestedEmail = email;
    if (requestError != null) throw requestError!;
  }

  @override
  Future<String> verifyPasswordResetCode(String code) async {
    if (codeError != null) throw codeError!;
    if (used) throw FirebaseAuthException(code: 'invalid-action-code');
    return 'client@example.com';
  }

  @override
  Future<PasswordValidationStatus> validatePassword(
    FirebaseAuth auth,
    String? password,
  ) async {
    if (policyOffline) throw StateError('Network failure');
    return TestPasswordStatus(isValid: strongPassword);
  }

  @override
  Future<void> confirmPasswordReset({
    required String code,
    required String newPassword,
  }) async {
    if (confirmError != null) throw confirmError!;
    if (used) throw FirebaseAuthException(code: 'invalid-action-code');
    used = true;
    confirmedPassword = newPassword;
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    if (signOutFails) throw StateError('Device sign-out failed');
    signedInUser = null;
  }
}

class TestRecoveryUser extends Fake implements User {
  TestRecoveryUser(this.uid, {String? sessionToken})
    : refreshToken = sessionToken ?? 'refresh-$uid';
  @override
  final String uid;
  @override
  final String? refreshToken;
  FirebaseAuthException? tokenError;
  bool forcedRefresh = false;
  void Function()? onRefresh;
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    forcedRefresh = forceRefresh;
    onRefresh?.call();
    if (tokenError != null) throw tokenError!;
    return 'test-id-token';
  }
}

void main() {
  late TestRecoveryAuth auth;
  late PasswordRecoveryService service;
  setUp(() {
    auth = TestRecoveryAuth();
    service = PasswordRecoveryService(auth);
  });

  test(
    "Given a revoked refresh and a fresh login for the same account, when the refresh fails, then the fresh login is preserved",
    () async {
      final user = TestRecoveryUser('client', sessionToken: 'old-session')
        ..tokenError = FirebaseAuthException(code: 'user-token-expired');
      final next = TestRecoveryUser('client', sessionToken: 'new-session');
      auth.signedInUser = user;
      user.onRefresh = () => auth.signedInUser = next;
      await service.signOutIfSessionRevoked();
      expect(auth.signedInUser, same(next));
      expect(auth.signOuts, 0);
    },
  );

  test(
    "Given a session refresh, when it sees a revoked session or a network error, then it signs out the revoked session and preserves network errors",
    () async {
      final user = TestRecoveryUser('client');
      auth.signedInUser = user;
      expect(await service.signOutIfSessionRevoked(), isFalse);
      expect(user.forcedRefresh, isTrue);
      user.tokenError = FirebaseAuthException(code: 'network-request-failed');
      await expectLater(
        service.signOutIfSessionRevoked(),
        throwsA(isA<FirebaseAuthException>()),
      );
      expect(auth.signedInUser, same(user));
      user.tokenError = FirebaseAuthException(code: 'user-token-expired');
      expect(await service.signOutIfSessionRevoked(), isTrue);
      expect(auth.signedInUser, isNull);
    },
  );

  test(
    "Given a revoked refresh for one account, when a different account has just signed in, then the new account is not signed out",
    () async {
      final user = TestRecoveryUser('old')
        ..tokenError = FirebaseAuthException(code: 'user-token-expired');
      final next = TestRecoveryUser('new');
      auth.signedInUser = user;
      user.onRefresh = () => auth.signedInUser = next;
      await service.signOutIfSessionRevoked();
      expect(auth.signedInUser, same(next));
      expect(auth.signOuts, 0);
    },
  );

  test(
    "Given a successful password reset, when cleanup fails, then the reset is preserved and only sign-out is retried",
    () async {
      auth.signOutFails = true;
      await expectLater(
        service.confirm('valid_code', 'Stronger!12'),
        throwsA(
          isA<RecoveryFailure>().having(
            (e) => e.passwordUpdated,
            'reset succeeded',
            true,
          ),
        ),
      );
      expect(auth.used, isTrue);
      auth.signOutFails = false;
      await service.clearLocalSession();
      expect(auth.signOuts, 2);
      expect(auth.confirmedPassword, 'Stronger!12');
    },
  );

  test("Given registered and missing emails, when recovery starts, then they return equivalent completion", () async {
    await service.request('  client@example.com  ');
    expect(auth.requestedEmail, 'client@example.com');
    auth.requestError = FirebaseAuthException(code: 'user-not-found');
    await service.request('missing@example.com');
    auth.requestError = FirebaseAuthException(code: 'user-disabled');
    await service.request('disabled@example.com');
  });

  test(
    "Given a malformed email or offline delivery, when recovery runs, then a malformed email never sends and offline delivery remains retryable",
    () async {
      await expectLater(
        service.request('invalid'),
        throwsA(isA<RecoveryFailure>()),
      );
      expect(auth.requestedEmail, isNull);
      auth.requestError = FirebaseAuthException(code: 'network-request-failed');
      await expectLater(
        service.request('client@example.com'),
        throwsA(
          isA<RecoveryFailure>().having(
            (e) => e.invalidLink,
            'retryable',
            false,
          ),
        ),
      );
    },
  );

  test(
    "Given a recovery link, when it receives a reset code, other action, or duplicate, then it accepts one reset code and rejects the rest",
    () {
      expect(
        PasswordRecoveryService.actionCode(
          'https://fitnep-88908.firebaseapp.com/__/auth/action?mode=resetPassword&oobCode=valid_code',
        ),
        'valid_code',
      );
      for (final link in [
        'https://example.com/?mode=verifyEmail&oobCode=valid_code',
        'https://example.com/?mode=resetPassword&oobCode=valid_code&oobCode=another_code',
        'javascript:alert(1)',
        'short',
      ]) {
        expect(
          () => PasswordRecoveryService.actionCode(link),
          throwsA(isA<RecoveryFailure>()),
        );
      }
    },
  );

  test(
    "Given an expired code or network error, when verification runs, then the expired code is terminal and the network error is retryable",
    () async {
      auth.codeError = FirebaseAuthException(code: 'expired-action-code');
      await expectLater(
        service.verify('valid_code'),
        throwsA(
          isA<RecoveryFailure>().having((e) => e.invalidLink, 'expired', true),
        ),
      );
      auth.codeError = FirebaseAuthException(code: 'network-request-failed');
      await expectLater(
        service.verify('valid_code'),
        throwsA(
          isA<RecoveryFailure>().having(
            (e) => e.invalidLink,
            'retryable',
            false,
          ),
        ),
      );
    },
  );

  test(
    "Given a password that misses policy requirements, when it is submitted, then the missing requirements are explained before the code is consumed",
    () async {
      auth.strongPassword = false;
      await expectLater(
        service.confirm('valid_code', 'weak'),
        throwsA(
          isA<RecoveryFailure>().having(
            (e) => e.message,
            'explanation',
            contains('uppercase'),
          ),
        ),
      );
      expect(auth.used, isFalse);
      auth.strongPassword = true;
      auth.policyOffline = true;
      await expectLater(
        service.confirm('valid_code', 'Stronger!12'),
        throwsA(isA<RecoveryFailure>()),
      );
      expect(auth.used, isFalse);
    },
  );

  test(
    "Given a server policy rejection or a successful code, when the reset runs, then the rejection is handled and a successful code cannot replay",
    () async {
      auth.confirmError = FirebaseAuthException(
        code: 'password-does-not-meet-requirements',
      );
      await expectLater(
        service.confirm('valid_code', 'Stronger!12'),
        throwsA(isA<RecoveryFailure>()),
      );
      auth.confirmError = null;
      await service.confirm('valid_code', '  Stronger!12  ');
      expect(auth.confirmedPassword, '  Stronger!12  ');
      expect(auth.signOuts, 1);
      await expectLater(
        service.confirm('valid_code', 'Different!12'),
        throwsA(
          isA<RecoveryFailure>().having((e) => e.invalidLink, 'used', true),
        ),
      );
    },
  );
}
