import 'package:dio/dio.dart';
import 'package:fitnep/authentication/data/staff_password_service.dart';
import 'package:fitnep/authentication/screens/change_staff_password_page.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/authentication/providers/authentication_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  late List<String> sent;
  late int? refusal;
  late _SignOut signOut;

  Future<void> open(WidgetTester tester) async {
    sent = [];
    refusal = null;
    signOut = _SignOut();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authenticationControllerProvider.overrideWith(() => signOut),
          changeTemporaryPasswordProvider.overrideWithValue((password) async {
            sent.add(password);
            if (refusal case final code?) {
              final request = RequestOptions();
              throw DioException.badResponse(
                statusCode: code,
                requestOptions: request,
                response: Response(requestOptions: request, statusCode: code),
              );
            }
          }),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const ChangeStaffPasswordPage(),
              ),
              GoRoute(
                path: '/welcome',
                name: AppRoutes.welcome,
                builder: (_, _) => const Text('welcome'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> submit(
    WidgetTester tester,
    String password,
    String confirmation,
  ) async {
    await tester.enterText(find.byType(TextFormField).first, password);
    await tester.enterText(find.byType(TextFormField).last, confirmation);
    await tester.ensureVisible(find.text('Change password'));
    await tester.tap(find.text('Change password'));
    await tester.pumpAndSettle();
  }

  // The temporary password is known to the admin who created it, so the person
  // must replace it and sign in again with their own.
  testWidgets(
    'Given a temporary password, when staff enter short, mismatched or valid replacements, then only a valid change is sent once and signs them out',
    (tester) async {
      await open(tester);
      await submit(tester, 'short', 'short');
      expect(
        find.text('Use at least 8 characters and at most 128 bytes.'),
        findsOneWidget,
      );
      await submit(tester, 'Long-enough-1', 'Long-enough-2');
      expect(find.text('Passwords must match.'), findsOneWidget);
      expect(sent, isEmpty);

      await submit(tester, 'Long-enough-1', 'Long-enough-1');
      expect(sent, ['Long-enough-1']);
      expect(signOut.count, 1);
      expect(find.text('welcome'), findsOneWidget);
    },
  );
}

class _SignOut extends AuthenticationController {
  int count = 0;

  @override
  Future<bool> signOut() async {
    count++;
    return true;
  }
}
