import 'package:fitnep/view/account/widgets/profile_avatar_button.dart';
import 'package:fitnep/view/authentication/widgets/dashboard_sign_out_button.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _Auth extends AuthenticationController {
  int signOuts = 0;

  @override
  Future<bool> signOut() async {
    signOuts++;
    return true;
  }
}

/// A Home-like page whose app bar rebuilds on demand, as it does when the
/// unread count or the profile name changes.
class _Home extends StatefulWidget {
  const _Home({required this.onProfile});

  final VoidCallback onProfile;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  var name = 'Test Client';
  var unread = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Home $unread'),
      actions: [
        ProfileAvatarButton(name: name, onPressed: widget.onProfile),
        const DashboardSignOutButton(),
      ],
    ),
    body: const Center(child: Text('Home body')),
  );
}

Future<({_Auth auth, GoRouter router, List<String> opened})> _pump(
  WidgetTester tester,
) async {
  final auth = _Auth();
  final opened = <String>[];
  final router = GoRouter(
    initialLocation: '/home',
    routes: [
      GoRoute(
        path: '/home',
        builder: (_, _) => _Home(onProfile: () => opened.add('profile')),
      ),
      GoRoute(
        path: AppRoutes.loginPath,
        builder: (_, _) => const Scaffold(body: Text('Login page')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authenticationControllerProvider.overrideWith(() => auth)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return (auth: auth, router: router, opened: opened);
}

final _avatar = find.byTooltip('Profile');
final _signOut = find.byTooltip('Sign out');

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      'Given ${theme.brightness.name} mode, when the avatar is tapped, then Profile opens at once without a menu',
      (tester) async {
        var opened = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  ProfileAvatarButton(name: 'Test', onPressed: () => opened++),
                ],
              ),
            ),
          ),
        );
        expect(find.text('T'), findsOneWidget);
        await tester.tap(_avatar);
        await tester.pumpAndSettle();
        expect(opened, 1);
        expect(find.byType(MenuAnchor), findsNothing);
      },
    );
  }

  testWidgets(
    'Given a changed name and unread count, when the app bar rebuilds, then the initials follow and Profile still opens',
    (tester) async {
      final harness = await _pump(tester);
      final state = tester.state<_HomeState>(find.byType(_Home));
      // ignore: invalid_use_of_protected_member
      state.setState(() {
        state.unread = 3;
        state.name = 'Renamed Client';
      });
      await tester.pumpAndSettle();
      expect(find.text('Home 3'), findsOneWidget);
      expect(find.text('RC'), findsOneWidget);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      expect(harness.opened, ['profile']);
      expect(harness.auth.signOuts, 0);
    },
  );

  testWidgets(
    'Given Sign out beside the avatar, when it is tapped, then it signs out only once confirmed',
    (tester) async {
      final harness = await _pump(tester);
      await tester.tap(_signOut);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(harness.auth.signOuts, 0);
      expect(find.text('Home 0'), findsOneWidget);

      await tester.tap(_signOut);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign_out_confirm')));
      await tester.pumpAndSettle();
      expect(harness.auth.signOuts, 1);
      expect(find.text('Login page'), findsOneWidget);
      expect(harness.opened, isEmpty);
    },
  );

  testWidgets('shows "?" without a name and keeps its tooltip', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [ProfileAvatarButton(name: null, onPressed: () {})],
            ),
          ),
        ),
      ),
    );
    expect(find.text('?'), findsOneWidget);
    expect(_avatar, findsOneWidget);
  });
}
