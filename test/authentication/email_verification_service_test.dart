import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/authentication/data/authentication_service.dart';
import 'package:fitnep/authentication/data/email_verification_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _User extends Fake implements User {
  @override
  String get uid => 'client-a';
  @override
  bool emailVerified = false;
  int reloads = 0;
  int tokenRefreshes = 0;
  int verificationLinksSent = 0;
  bool verifiedOnReload = true;
  bool verifiedTokenClaim = true;
  @override
  Future<void> reload() async {
    reloads++;
    emailVerified = verifiedOnReload;
  }

  @override
  Future<void> sendEmailVerification([
    ActionCodeSettings? actionCodeSettings,
  ]) async {
    verificationLinksSent++;
  }

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async {
    expect(forceRefresh, isTrue);
    tokenRefreshes++;
    return _TokenResult(verifiedTokenClaim);
  }
}

class _TokenResult extends Fake implements IdTokenResult {
  _TokenResult(this.verified);
  final bool verified;
  @override
  Map<String, dynamic> get claims => {'email_verified': verified};
}

class _Auth extends Fake implements FirebaseAuth {
  User? user;
  @override
  User? get currentUser => user;
}

class _Result<T> extends Fake implements HttpsCallableResult<T> {
  _Result(this.data);
  @override
  final T data;
}

class _Callable extends Fake implements HttpsCallable {
  dynamic response;
  FirebaseFunctionsException? error;
  Object? parameters;
  int calls = 0;
  void Function()? onCall;
  @override
  Future<HttpsCallableResult<T>> call<T>([dynamic parameters]) async {
    calls++;
    this.parameters = parameters;
    onCall?.call();
    if (error != null) throw error!;
    return _Result<T>(response as T);
  }
}

class _Functions extends Fake implements FirebaseFunctions {
  final send = _Callable()..response = {'resendAfterSeconds': 60};
  final verify = _Callable()..response = {'verified': true};
  final urls = <String>[];
  @override
  HttpsCallable httpsCallable(String name, {HttpsCallableOptions? options}) =>
      name == 'sendSignupEmailCode' ? send : verify;
  @override
  HttpsCallable httpsCallableFromUrl(
    String url, {
    HttpsCallableOptions? options,
  }) {
    urls.add(url);
    return url.endsWith('/send') ? send : verify;
  }
}

void main() {
  late _Auth auth;
  late _User user;
  late _Functions functions;
  late EmailVerificationService service;
  setUp(() {
    user = _User();
    auth = _Auth()..user = user;
    functions = _Functions();
    service = EmailVerificationService(auth: auth, functions: functions);
  });

  // Regression protection: the app needs both the server's yes and a refreshed
  // account that is really verified. Either one alone must not open the app.
  test("Given a false verification or an unverified refreshed user, when the app checks access, then the account cannot unlock the app", () async {
    functions.verify.response = {'verified': false};
    await expectLater(
      service.verifyCode('123456'),
      throwsA(isA<AuthenticationFailure>()),
    );
    expect(user.reloads, 0);
    functions.verify.response = {'verified': true};
    user.verifiedOnReload = false;
    await expectLater(
      service.verifyCode('123456'),
      throwsA(isA<AuthenticationFailure>()),
    );
    expect(user.emailVerified, isFalse);
  });
}
