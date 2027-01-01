import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/authentication/data/password_recovery_service.dart';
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

  // Recovery links are pasted by hand. Links for another action, unclear links
  // with two codes and unsafe addresses must never start a password reset.
  test("Given a recovery link, when it receives a reset code, other action, or duplicate, then it accepts one reset code and rejects the rest", () {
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
  });

  // A reset code found later in an e-mail must not change the password again. A
  // password the server refuses does not use the code up.
  test("Given a server policy rejection or a successful code, when the reset runs, then the rejection is handled and a successful code cannot replay", () async {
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
  });
}
