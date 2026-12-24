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
final _profileItem = find.byKey(ProfileAvatarButton.profileItemKey);
final _signOut = find.byTooltip('Sign out');

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      'opens Profile from the menu in ${theme.brightness.name} mode',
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
        expect(opened, 0);
        await tester.tap(_profileItem);
        await tester.pumpAndSettle();
        expect(opened, 1);
      },
    );
  }

  group('account menu', () {
    testWidgets('tapping the avatar opens the menu and tapping again closes '
        'it', (tester) async {
      await _pump(tester);
      expect(_profileItem, findsNothing);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      expect(_profileItem, findsOneWidget);
      expect(find.text('Test Client'), findsOneWidget);
      // Stays open: nothing closes it on its own.
      await tester.pump(const Duration(seconds: 5));
      expect(_profileItem, findsOneWidget);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      expect(_profileItem, findsNothing);
      // And opens again on the next tap.
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      expect(_profileItem, findsOneWidget);
    });

    testWidgets('a tap outside closes it without acting', (tester) async {
      final harness = await _pump(tester);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 400));
      await tester.pumpAndSettle();
      expect(_profileItem, findsNothing);
      expect(harness.opened, isEmpty);
      // The outside tap only closed the menu; it did not reach the page.
      expect(find.text('Home 0'), findsOneWidget);

      expect(harness.auth.signOuts, 0);
    });

    testWidgets('stays open while the app bar rebuilds', (tester) async {
      await _pump(tester);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      // The page rebuilds underneath (a new unread count and name).
      final state = tester.state<_HomeState>(find.byType(_Home));
      // ignore: invalid_use_of_protected_member
      state.setState(() {
        state.unread = 3;
        state.name = 'Test Client Renamed';
      });
      await tester.pumpAndSettle();
      expect(find.text('Home 3'), findsOneWidget);
      expect(_profileItem, findsOneWidget);
      expect(find.text('Test Client Renamed'), findsOneWidget);
    });

    testWidgets('Profile opens the profile page and closes the menu', (
      tester,
    ) async {
      final harness = await _pump(tester);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      await tester.tap(_profileItem);
      await tester.pumpAndSettle();
      expect(harness.opened, ['profile']);
      expect(_profileItem, findsNothing);
    });

    testWidgets('the menu offers only Profile; the button beside the avatar '
        'signs out once confirmed', (tester) async {
      final harness = await _pump(tester);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsOneWidget);
      expect(_profileItem, findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
      await tester.tap(_avatar);
      await tester.pumpAndSettle();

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
    });

    testWidgets('shows "?" without a name and keeps its tooltip', (
      tester,
    ) async {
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
  });
}
