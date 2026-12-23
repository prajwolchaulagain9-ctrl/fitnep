import 'package:fitnep/view/account/widgets/profile_avatar_button.dart';
import 'package:fitnep/view/routes/app_routes.dart';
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
      actions: [ProfileAvatarButton(name: name, onPressed: widget.onProfile)],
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
final _signOutItem = find.byKey(ProfileAvatarButton.signOutItemKey);

void main() {
  group('account menu', () {
    testWidgets(
      "Given the profile avatar, when it is tapped twice, then the first tap opens the menu and the second closes it",
      (tester) async {
        await _pump(tester);
        expect(_profileItem, findsNothing);
        await tester.tap(_avatar);
        await tester.pumpAndSettle();
        expect(_profileItem, findsOneWidget);
        expect(_signOutItem, findsOneWidget);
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
      },
    );

    testWidgets(
      "Given the avatar menu is open, when the user taps outside, then the menu closes without acting",
      (tester) async {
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
      },
    );

    testWidgets(
      "Given the avatar menu is open, when the app bar rebuilds, then the menu stays open",
      (tester) async {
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
      },
    );

    testWidgets(
      "Given the avatar menu, when Profile is tapped, then the profile page opens and the menu closes",
      (tester) async {
        final harness = await _pump(tester);
        await tester.tap(_avatar);
        await tester.pumpAndSettle();
        await tester.tap(_profileItem);
        await tester.pumpAndSettle();
        expect(harness.opened, ['profile']);
        expect(_profileItem, findsNothing);
      },
    );

    testWidgets(
      "Given the avatar menu, when Sign out is tapped, then it asks first and signs out only when confirmed",
      (tester) async {
        final harness = await _pump(tester);
        await tester.tap(_avatar);
        await tester.pumpAndSettle();
        await tester.tap(_signOutItem);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sign_out_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('sign_out_cancel')));
        await tester.pumpAndSettle();
        expect(harness.auth.signOuts, 0);
        expect(find.text('Home 0'), findsOneWidget);

        await tester.tap(_avatar);
        await tester.pumpAndSettle();
        await tester.tap(_signOutItem);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sign_out_confirm')));
        await tester.pumpAndSettle();
        expect(harness.auth.signOuts, 1);
        expect(find.text('Login page'), findsOneWidget);
      },
    );

    testWidgets(
      "Given an avatar without a name, when it shows, then it shows \\\"?\\\" and keeps its tooltip",
      (tester) async {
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
      },
    );
  });
}
