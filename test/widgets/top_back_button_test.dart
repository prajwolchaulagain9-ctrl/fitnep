import 'package:fitnep/view/shared/top_back_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

Widget _page(String title, {List<Widget> actions = const []}) => Scaffold(
  appBar: AppBar(
    automaticallyImplyLeading: false,
    title: Text(title),
    actions: [...actions, const TopBackButton()],
  ),
  body: Text('$title body'),
);

final _back = find.byKey(TopBackButton.buttonKey);

void main() {
  group('TopBackButton', () {
    testWidgets(
      "Given the first page and a pushed page, when the top back button shows, then it is hidden on the first page and shown on the pushed page",
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(navigatorKey: navigator, home: _page('Root')),
        );
        expect(_back, findsNothing);
        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => _page('Details')),
        );
        await tester.pumpAndSettle();
        expect(_back, findsOneWidget);
        expect(find.byType(BackButton), findsOneWidget);
        expect(find.byTooltip('Back'), findsOneWidget);
        // At the top right, after the page's own actions, never at the left.
        expect(
          tester.getCenter(_back).dx,
          greaterThan(tester.getCenter(find.text('Details')).dx),
        );
        await tester.tap(_back);
        await tester.pumpAndSettle();
        expect(find.text('Root body'), findsOneWidget);
        expect(_back, findsNothing);
      },
    );

    testWidgets(
      "Given a full-screen dialog, when it opens, then it gets a close button",
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(navigatorKey: navigator, home: _page('Root')),
        );
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => _page('Editor'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CloseButton), findsOneWidget);
        expect(find.byType(BackButton), findsNothing);
        await tester.tap(_back);
        await tester.pumpAndSettle();
        expect(find.text('Root body'), findsOneWidget);
      },
    );

    testWidgets(
      "Given a page that guards leaving, when the user taps back, then the guard is respected",
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        var asked = 0;
        await tester.pumpWidget(
          MaterialApp(navigatorKey: navigator, home: _page('Root')),
        );
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) asked++;
              },
              child: _page('Unsaved'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(_back);
        await tester.pumpAndSettle();
        expect(asked, 1);
        expect(find.text('Unsaved body'), findsOneWidget);
      },
    );

    testWidgets(
      "Given page actions, when the top back button shows, then the page actions stay and the back button comes last",
      (tester) async {
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(navigatorKey: navigator, home: _page('Root')),
        );
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => _page(
              'Details',
              actions: [
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: () {},
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Refresh'), findsOneWidget);
        expect(
          tester.getCenter(_back).dx,
          greaterThan(tester.getCenter(find.byTooltip('Refresh')).dx),
        );
      },
    );

    testWidgets(
      "Given go_router navigation, when go and push run, then go replaces the page and push adds one",
      (tester) async {
        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            GoRoute(path: '/home', builder: (_, _) => _page('Home')),
            GoRoute(path: '/plans', builder: (_, _) => _page('Plans')),
            GoRoute(path: '/notifications', builder: (_, _) => _page('Alerts')),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        expect(_back, findsNothing);
        // Switching tabs replaces the page: no back arrow, no history.
        router.go('/plans');
        await tester.pumpAndSettle();
        expect(find.text('Plans body'), findsOneWidget);
        expect(_back, findsNothing);
        // A deeper page is pushed and returns to the page it came from.
        router.push('/notifications');
        await tester.pumpAndSettle();
        expect(_back, findsOneWidget);
        await tester.tap(_back);
        await tester.pumpAndSettle();
        expect(find.text('Plans body'), findsOneWidget);
        expect(router.routeInformationProvider.value.uri.path, '/plans');
      },
    );
  });
}
