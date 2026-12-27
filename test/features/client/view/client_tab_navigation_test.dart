import 'package:fitnep/model/notifications/notification_entity.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';
import 'package:fitnep/model/packages/package_purchase_entity.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/authorization_repository.dart';
import 'package:fitnep/repo/notifications/notification_repository.dart';
import 'package:fitnep/repo/packages/package_purchase_repository.dart';
import 'package:fitnep/view/account/widgets/profile_avatar_button.dart';
import 'package:fitnep/view/authorization/pages/client_records_page.dart';
import 'package:fitnep/view/authorization/pages/profile_page.dart';
import 'package:fitnep/view/shared/top_back_button.dart';
import 'package:fitnep/view/client/pages/client_explore_page.dart';
import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/view/client/pages/client_meals_page.dart';
import 'package:fitnep/view/client/widgets/client_dashboard_cards.dart';
import 'package:fitnep/repo/support_chat/support_chat_repository.dart';
import 'package:fitnep/view/consultations/widgets/consultation_card.dart';
import 'package:fitnep/view/onboarding/pages/dietitian_profile_page.dart';
import 'package:fitnep/view/onboarding/pages/dietitians_page.dart';
import 'package:fitnep/view/onboarding/widgets/onboarding_progress_panel.dart';
import 'package:fitnep/view/client/pages/client_support_chat_page.dart';
import 'package:fitnep/view/client/pages/client_wellness_essentials_page.dart';
import 'package:fitnep/view/client/pages/client_workout_routine_page.dart';
import 'package:fitnep/view/client/pages/client_wellness_page.dart';
import 'package:fitnep/view/client/widgets/client_bottom_navigation.dart';
import 'package:fitnep/view/client/widgets/client_quick_access.dart';
import 'package:fitnep/view/consultations/pages/client_consultations_page.dart';
import 'package:fitnep/view/notifications/pages/notifications_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/repo/client/weight_queue_store.dart';
import 'package:fitnep/repo/client/weight_repository.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/viewmodel/packages/membership_controller.dart';
import 'package:fitnep/view/client/pages/client_water_intake_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../support/fake_water_server.dart';
import '../../../support/offline_hosted_session.dart';
import '../../../support/support_chat_server.dart';
import '../../../support/weight_sources.dart';

void main() {
  testWidgets(
    "Given all four client tabs, when they open, then each page opens and the bar stays",
    (tester) async {
      final container = _container(_ClientApi());
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.clientHomeName);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(find.textContaining(RegExp(r'^Good \w+, Tab$')), findsOneWidget);
      expect(find.byKey(const Key('client_home_bmi_tile')), findsOneWidget);
      expect(find.text('25.0'), findsOneWidget);
      expect(find.text('64 kg'), findsOneWidget);

      await tester.tap(find.byKey(const Key('client_home_bmi_tile')));
      await tester.pumpAndSettle();
      expect(find.byType(ClientWellnessPage), findsOneWidget);
      expect(find.byType(ClientBottomNavigation), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);

      final expectations = <ClientTab, (String, Type)>{
        ClientTab.plan: (AppRoutes.clientRecords, ClientRecordsPage),
        ClientTab.supportChat: (
          AppRoutes.clientSupportChat,
          ClientSupportChatPage,
        ),
        ClientTab.consultations: (
          AppRoutes.clientConsultations,
          ClientConsultationsPage,
        ),
        ClientTab.home: (AppRoutes.clientHome, ClientHomePage),
      };
      expect(expectations.keys.toSet(), ClientTab.values.toSet());
      for (final MapEntry(key: tab, value: (path, page))
          in expectations.entries) {
        await tester.tap(find.byKey(ValueKey('client_tab_${tab.name}')));
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, path);
        expect(find.byType(page), findsOneWidget, reason: tab.label);
        final bar = tester.widget<ClientBottomNavigation>(
          find.byType(ClientBottomNavigation),
        );
        expect(bar.current, tab);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    "Given the Progress page, when a client opens water intake and adds entries, then the entries are added",
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = FakeWaterServer();
      final container = _container(_ClientApi(water: server));
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.clientWellness);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final shortcut = find.text('Water Tracker');
      await tester.scrollUntilVisible(shortcut.hitTestable(), 250);
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      Finder total(String amount) => find.descendant(
        of: find.byType(ClientWaterIntakePage),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.key == ClientWaterIntakePage.totalKey &&
              widget.data == amount,
        ),
      );
      expect(total('0 ml'), findsOneWidget);

      for (final (amount, sum) in [('250', '250 ml'), ('300', '550 ml')]) {
        final custom = find.byKey(ClientWaterIntakePage.customKey);
        await tester.ensureVisible(custom);
        await tester.tap(custom);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField), amount);
        await tester.tap(find.widgetWithText(FilledButton, 'Add'));
        await tester.pumpAndSettle();
        expect(total(sum), findsOneWidget);
      }
      expect(server.entries.map((entry) => entry['amount_ml']), [250, 300]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given the client workspace, when the user taps the bell or avatar, then Notifications or Profile opens",
    (tester) async {
      final container = _container(_ClientApi());
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.clientHomeName);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ClientHomePage.notificationButtonKey));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsPage), findsOneWidget);
      // A deeper page: the back arrow at the top right returns to Home.
      expect(find.byKey(TopBackButton.buttonKey), findsOneWidget);
      // Not a tab: the bar stays for moving on, with no tab highlighted.
      expect(
        tester
            .widget<ClientBottomNavigation>(find.byType(ClientBottomNavigation))
            .current,
        isNull,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);

      // The avatar shows the client's initials and opens the account hub,
      // which keeps privacy preferences, appearance and sign-out.
      final avatar = find.byKey(ClientHomePage.profileButtonKey);
      expect(
        find.descendant(of: avatar, matching: find.text('TC')),
        findsOneWidget,
      );
      // The avatar opens the account menu; tapping it again, or anywhere
      // outside, closes it.
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(find.byKey(ProfileAvatarButton.profileItemKey), findsOneWidget);
      expect(find.byType(MenuItemButton), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(find.byKey(ProfileAvatarButton.profileItemKey), findsNothing);
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 300));
      await tester.pumpAndSettle();
      expect(find.byKey(ProfileAvatarButton.profileItemKey), findsNothing);
      expect(find.byType(ClientHomePage), findsOneWidget);
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ProfileAvatarButton.profileItemKey));
      await tester.pumpAndSettle();
      expect(find.byType(ProfilePage), findsOneWidget);
      // Sign out stays at the top right once the profile has loaded, beside
      // the back button to Home.
      expect(find.byTooltip('Sign out'), findsOneWidget);
      expect(find.byKey(TopBackButton.buttonKey), findsOneWidget);
      expect(
        tester
            .widget<ClientBottomNavigation>(find.byType(ClientBottomNavigation))
            .current,
        isNull,
      );
      final hub = find.byType(Scrollable).first;
      for (final key in [
        'account_privacy',
        'account_appearance',
        'account_sign_out',
      ]) {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          200,
          scrollable: hub,
        );
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
      await tester.scrollUntilVisible(
        find.byKey(const Key('account_privacy')),
        -200,
        scrollable: hub,
      );
      await tester.tap(find.byKey(const Key('account_privacy')));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AppBar, 'Privacy preferences'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  // The carousel is on Home only (owner decision D1).
  for (final (route, page) in [(AppRoutes.clientHome, ClientHomePage)]) {
    testWidgets(
      "Given the $page, when Quick Access shows, then all four cards appear in one row",
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final container = _container(_ClientApi());
        addTearDown(container.dispose);
        final router = container.read(appRouterProvider);
        router.go(route);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget);

        final carousel = find.byKey(ClientQuickAccessCarousel.carouselKey);
        await tester.scrollUntilVisible(
          carousel,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<SingleChildScrollView>(carousel).scrollDirection,
          Axis.horizontal,
        );
        Finder card(ClientQuickAccess item) =>
            find.byKey(ValueKey('client_quick_access_${item.name}'));
        final cards = ClientQuickAccess.values;
        expect(cards.map((item) => item.title), [
          'Wellness Essentials',
          'Workout Routine',
          'Explore',
          'Progress',
        ]);
        expect(
          find.descendant(
            of: find.byKey(ClientQuickAccessCarousel.carouselKey),
            matching: find.text('Nutrition'),
          ),
          findsNothing,
        );
        // Every card is built, in one row, all the same size: no grid and
        // no shrinking to fit.
        final rects = [for (final item in cards) tester.getRect(card(item))];
        for (final rect in rects.skip(1)) {
          expect(rect.top, rects.first.top);
          expect(rect.size, rects.first.size);
        }
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].left, greaterThan(rects[i - 1].right));
        }
        // At 320 px only part of the row is on screen.
        expect(rects.first.left, lessThan(320));
        expect(rects.last.right, greaterThan(320));
        expect(rects.first.width, greaterThanOrEqualTo(150));

        // A horizontal swipe reveals the last card and leaves the page
        // where it was vertically.
        final pageScroll = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels;
        await tester.drag(carousel, const Offset(-900, 0));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(card(ClientQuickAccess.progress)).right,
          lessThanOrEqualTo(320),
        );
        expect(
          tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position
              .pixels,
          pageScroll,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    "Given each Quick Access card, when it is tapped, then it opens its page",
    (tester) async {
      final container = _container(_ClientApi());
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.clientHomeName);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final carousel = find.byKey(ClientQuickAccessCarousel.carouselKey);

      Future<void> open(ClientQuickAccess item) async {
        final card = find.byKey(ValueKey('client_quick_access_${item.name}'));
        await tester.scrollUntilVisible(
          carousel,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.dragUntilVisible(card, carousel, const Offset(-120, 0));
        await tester.pumpAndSettle();
        await tester.tap(card);
        await tester.pumpAndSettle();
      }

      // Wellness Essentials: a finished "coming soon" page, no products.
      await open(ClientQuickAccess.wellnessEssentials);
      expect(find.byType(ClientWellnessEssentialsPage), findsOneWidget);
      expect(find.text('Wellness Essentials is coming soon'), findsOneWidget);
      for (final word in ['Buy', 'Price', 'Add to cart', 'Checkout']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Workout Routine: locked for every client until approval exists.
      final workout = find.byKey(
        const ValueKey('client_quick_access_workoutRoutine'),
      );
      expect(
        find.descendant(of: workout, matching: find.text('Locked')),
        findsOneWidget,
      );
      await open(ClientQuickAccess.workoutRoutine);
      expect(find.byType(ClientWorkoutRoutinePage), findsOneWidget);
      expect(find.text('Your workout routine is locked'), findsOneWidget);
      await tester.tap(find.byKey(const Key('workout_routine_consultations')));
      await tester.pumpAndSettle();
      expect(find.byType(ClientConsultationsPage), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('client_tab_home')));
      await tester.pumpAndSettle();

      // Explore: the stories page, empty for now. It is no longer a tab, so
      // the card is its entry point: the bar stays, nothing is highlighted,
      // and Back returns to Home.
      await open(ClientQuickAccess.explore);
      expect(find.byType(ClientExplorePage), findsOneWidget);
      expect(find.byKey(const Key('explore_stories_empty')), findsOneWidget);
      expect(
        tester
            .widget<ClientBottomNavigation>(find.byType(ClientBottomNavigation))
            .current,
        isNull,
      );
      expect(find.byKey(const ValueKey('client_tab_explore')), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ClientHomePage), findsOneWidget);

      // Progress: the existing BMI and weight page.
      await open(ClientQuickAccess.progress);
      expect(find.byType(ClientWellnessPage), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Progress'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    "Given the Explore page, when it opens, then it shows the stories empty state and no carousel",
    (tester) async {
      final container = _container(_ClientApi());
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.clientExplore);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ClientExplorePage), findsOneWidget);
      expect(find.text('No success stories yet'), findsOneWidget);
      expect(
        find.text(
          'Success stories from FitNep clients will appear here once '
          'clients choose to share them.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(ClientQuickAccessCarousel.carouselKey), findsNothing);
      expect(find.byType(ClientQuickAccessCard), findsNothing);
      // Explore is not a tab: the bar stays with nothing highlighted.
      expect(
        tester
            .widget<ClientBottomNavigation>(find.byType(ClientBottomNavigation))
            .current,
        isNull,
      );
      // Home's Quick access header has no Explore link any more.
      await tester.tap(find.byKey(const ValueKey('client_tab_home')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Quick access'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widget<SectionHeader>(
              find.widgetWithText(SectionHeader, 'Quick access'),
            )
            .actionLabel,
        isNull,
      );
    },
  );

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final route in [AppRoutes.clientHome]) {
      testWidgets(
        "Given Quick Access in $mode at 320px and 2x text ($route), when it opens, then it fits the screen",
        (tester) async {
          tester.view.physicalSize = const Size(320, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final container = _container(_ClientApi());
          addTearDown(container.dispose);
          final router = container.read(appRouterProvider);
          router.go(route);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp.router(
                theme: AppTheme.light,
                darkTheme: AppTheme.dark,
                themeMode: mode,
                routerConfig: router,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final carousel = find.byKey(ClientQuickAccessCarousel.carouselKey);
          await tester.scrollUntilVisible(
            carousel,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(
            Theme.of(tester.element(carousel)).brightness,
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          );
          // Wider cards with large text: about one card at a time.
          final first = tester.getRect(
            find.byKey(
              const ValueKey('client_quick_access_wellnessEssentials'),
            ),
          );
          expect(first.width, greaterThan(200));
          for (final item in ClientQuickAccess.values) {
            final card = find.byKey(
              ValueKey('client_quick_access_${item.name}'),
            );
            await tester.dragUntilVisible(
              card,
              carousel,
              const Offset(-150, 0),
            );
            await tester.pumpAndSettle();
            expect(
              find.descendant(of: card, matching: find.text(item.title)),
              findsOneWidget,
              reason: item.title,
            );
            expect(tester.takeException(), isNull, reason: item.title);
          }
          for (final page in [
            AppRoutes.clientWellnessEssentials,
            AppRoutes.clientWorkoutRoutine,
          ]) {
            router.go(page);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: page);
          }
        },
      );
    }
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the Explore empty state in $mode at 320px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final container = _container(_ClientApi());
        addTearDown(container.dispose);
        final router = container.read(appRouterProvider);
        router.go(AppRoutes.clientExplore);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: mode,
              routerConfig: router,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final empty = find.byKey(const Key('explore_stories_empty'));
        expect(empty, findsOneWidget);
        expect(
          Theme.of(tester.element(empty)).brightness,
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      "Given the client dashboard in $mode at 320px and 2x text, when it opens, then it fits the screen",
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final container = _container(_ClientApi());
        addTearDown(container.dispose);
        final router = container.read(appRouterProvider);
        router.goNamed(AppRoutes.clientHomeName);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: mode,
              routerConfig: router,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final list = find.byType(Scrollable).first;
        // The three account controls fit beside the title.
        expect(
          find.byKey(ClientHomePage.notificationButtonKey).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(ClientHomePage.profileButtonKey).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(ClientHomePage.signOutButtonKey).hitTestable(),
          findsOneWidget,
        );
        for (final key in [
          'client_home_bmi_tile',
          'client_home_weight_tile',
          'client_home_sleep_tile',
          'client_home_steps_tile',
          'client_quick_access_progress',
          'client_home_dietitians_link',
        ]) {
          await tester.scrollUntilVisible(
            find.byKey(Key(key)),
            200,
            scrollable: list,
          );
          expect(tester.takeException(), isNull, reason: key);
        }
        await tester.scrollUntilVisible(
          find.text('Payments'),
          200,
          scrollable: list,
        );
        expect(tester.takeException(), isNull);
        // Only notices the app really sends; no Training card without a
        // working workout feature.
        for (final shown in ['Diet plans', 'Intake requests', 'Payments']) {
          expect(find.text(shown), findsOneWidget, reason: shown);
        }
        for (final hidden in [
          'Training',
          'Messages',
          'Tasks',
          'Strength, mobility and movement',
        ]) {
          expect(find.text(hidden), findsNothing, reason: hidden);
        }
      },
    );
  }

  testWidgets(
    "Given the consultations tab, when it opens, then it lists upcoming and past consultations without booking",
    (tester) async {
      final api = _ClientApi(
        consultations: [
          _consultation('past', DateTime.utc(2024, 1, 5, 4), 'completed'),
          _consultation('next', DateTime.utc(2099, 1, 5, 4), 'scheduled'),
        ],
      );
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [authorizationRepositoryProvider.overrideWithValue(api)],
          child: const MaterialApp(
            home: ClientConsultationsPage(clientId: 'tab-client'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Upcoming'), findsWidgets);
      expect(find.text('Past consultations'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Payment verified'), findsOneWidget);
      expect(find.textContaining('Schedule'), findsNothing);
      expect(find.textContaining('Book'), findsNothing);
    },
  );

  testWidgets(
    "Given the Home page, when it opens, then it shows upcoming consultations and the tab keeps history",
    (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _ClientApi(
        consultations: [
          _consultation(
            'appointment',
            DateTime.utc(2099, 1, 5, 4),
            'scheduled',
          ),
        ],
      );
      final container = _container(api);
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.clientHomeName);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final homeConsultationCard = find.byType(ConsultationCard);
      final consultationDetails = find.descendant(
        of: homeConsultationCard,
        matching: find.text('Synthetic Dietitian'),
      );
      expect(consultationDetails, findsOneWidget);

      api.consultations[0] = _consultation(
        'appointment',
        DateTime.utc(2024, 1, 5, 4),
        'completed',
      );
      await tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator).first)
          .onRefresh();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: homeConsultationCard,
          matching: find.text('Consultation'),
        ),
        findsNothing,
      );
      expect(consultationDetails, findsNothing);

      await tester.tap(find.byKey(const ValueKey('client_tab_consultations')));
      await tester.pumpAndSettle();
      expect(find.byType(ClientConsultationsPage), findsOneWidget);
      expect(find.text('Past consultations'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Synthetic Dietitian'), findsOneWidget);
    },
  );

  testWidgets(
    'Given the Home page, when it is pulled down, then the goals are read again once and updated',
    (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _ClientApi();
      final container = _container(api);
      addTearDown(container.dispose);
      container.read(appRouterProvider).goNamed(AppRoutes.clientHomeName);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: container.read(appRouterProvider),
          ),
        ),
      );
      await tester.pumpAndSettle();
      int reads() => api._water.requests
          .where((request) => request.endsWith('/engagement'))
          .length;
      expect(reads(), 1);
      expect(find.text('0% done today'), findsOneWidget);

      api._water.engagement = engagementJson(percent: 55);
      await tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator).first)
          .onRefresh();
      await tester.pumpAndSettle();
      expect(reads(), 2);
      expect(find.text('55% done today'), findsOneWidget);
    },
  );

  group('Support Chat tab', () {
    Future<GoRouter> pumpAt(
      WidgetTester tester,
      String location, {
      ThemeMode mode = ThemeMode.light,
      double textScale = 1,
    }) async {
      final container = _container(_ClientApi());
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.go(location);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets(
      "Given the client navigation bar, when it is built, then it contains exactly Home, My Plan, Support Chat, Consultation",
      (tester) async {
        await pumpAt(tester, AppRoutes.clientHome);
        expect(ClientTab.values.map((tab) => tab.label), [
          'Home',
          'My Plan',
          'Support Chat',
          'Consultation',
        ]);
        for (final tab in ClientTab.values) {
          expect(
            find.byKey(ValueKey('client_tab_${tab.name}')),
            findsOneWidget,
            reason: tab.label,
          );
        }
        expect(find.byKey(const ValueKey('client_tab_explore')), findsNothing);
        expect(ClientTab.supportChat.icon, Icons.chat_bubble_outline_rounded);
      },
    );

    testWidgets(
      "Given any client tab reached in any way, when it opens, then it shows no back arrow",
      (tester) async {
        final router = await pumpAt(tester, AppRoutes.clientHome);
        for (final tab in [...ClientTab.values.skip(1), ClientTab.home]) {
          await tester.tap(find.byKey(ValueKey('client_tab_${tab.name}')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(TopBackButton.buttonKey),
            findsNothing,
            reason: tab.label,
          );
        }
        // Explore is pushed from Home's Quick access, so it has one.
        router.push(AppRoutes.clientExplore);
        await tester.pumpAndSettle();
        expect(find.byType(ClientExplorePage), findsOneWidget);
        expect(find.byKey(TopBackButton.buttonKey), findsOneWidget);
        await tester.tap(find.byKey(TopBackButton.buttonKey));
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          AppRoutes.clientHome,
        );
      },
    );

    testWidgets(
      "Given the Support Chat tab, when it opens, then it opens the client's own chat",
      (tester) async {
        final router = await pumpAt(tester, AppRoutes.clientHome);
        await tester.tap(find.byKey(const ValueKey('client_tab_supportChat')));
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          '/client/support-chat',
        );
        expect(find.byType(ClientSupportChatPage), findsOneWidget);
        expect(
          tester
              .widget<ClientSupportChatPage>(find.byType(ClientSupportChatPage))
              .clientId,
          'tab-client',
        );
        expect(find.text('Support Chat is coming soon'), findsNothing);
        expect(find.byKey(const Key('client_chat_empty')), findsOneWidget);
        expect(find.byKey(const Key('client_chat_input')), findsOneWidget);
        expect(
          tester
              .widget<ClientBottomNavigation>(
                find.byType(ClientBottomNavigation),
              )
              .current,
          ClientTab.supportChat,
        );
        // The other tabs still work from here.
        await tester.tap(
          find.byKey(const ValueKey('client_tab_consultations')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ClientConsultationsPage), findsOneWidget);
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given chat and the navigation bar in ${mode.name} mode at 320px and 2x text, when they open, then they fit the screen",
        (tester) async {
          tester.view.physicalSize = const Size(320, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await pumpAt(
            tester,
            AppRoutes.clientSupportChat,
            mode: mode,
            textScale: 2,
          );
          expect(tester.takeException(), isNull);
          expect(find.byType(ClientSupportChatPage), findsOneWidget);
          expect(
            Theme.of(tester.element(find.byKey(const Key('client_chat_input'))))
                .brightness,
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          );
          for (final tab in ClientTab.values) {
            final rect = tester.getRect(
              find.byKey(ValueKey('client_tab_${tab.name}')),
            );
            expect(rect.left, greaterThanOrEqualTo(0), reason: tab.label);
            expect(rect.right, lessThanOrEqualTo(320), reason: tab.label);
            expect(rect.height, greaterThanOrEqualTo(48), reason: tab.label);
          }
          final scrollable = find.byType(Scrollable);
          if (scrollable.evaluate().isNotEmpty) {
            await tester.fling(scrollable.first, const Offset(0, -800), 2000);
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Home health overview and My Plan (client Home task)', () {
    const tileKeys = [
      Key('client_home_bmi_tile'),
      Key('client_home_weight_tile'),
      Key('client_home_sleep_tile'),
      Key('client_home_steps_tile'),
    ];

    Future<GoRouter> pumpHome(
      WidgetTester tester, {
      _ClientApi? api,
      bool measured = true,
      ThemeMode mode = ThemeMode.light,
      double textScale = 1,
    }) async {
      final container = _container(api ?? _ClientApi(), measured: measured);
      addTearDown(container.dispose);
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.clientHomeName);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: mode,
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return router;
    }

    Finder inTile(Key key, String text) =>
        find.descendant(of: find.byKey(key), matching: find.text(text));

    /// Every text drawn inside a tile.
    List<String> tileTexts(WidgetTester tester, Key key) => tester
        .widgetList<Text>(
          find.descendant(of: find.byKey(key), matching: find.byType(Text)),
        )
        .map((text) => text.data ?? '')
        .toList();

    void expectNotConnected(WidgetTester tester) {
      expect(tileTexts(tester, tileKeys[2]), [
        'Sleep Tracking',
        '—',
        'Not connected',
      ]);
      expect(tileTexts(tester, tileKeys[3]), [
        'Steps Counter',
        '—',
        'Not connected',
      ]);
    }

    testWidgets(
      "Given health overview cards, when they show, then they show real BMI and weight, and honest Sleep and Steps",
      (tester) async {
        await pumpHome(tester);
        for (final key in tileKeys) {
          expect(find.byKey(key), findsOneWidget, reason: '$key');
        }
        // BMI and weight come from the recorded setup measurements.
        expect(inTile(tileKeys[0], '25.0'), findsOneWidget);
        expect(inTile(tileKeys[1], '64 kg'), findsOneWidget);
        expect(inTile(tileKeys[1], 'Height 160 cm'), findsOneWidget);
        // Sleep and Steps say they are not connected: no hours, no counts.
        expectNotConnected(tester);
        for (final key in tileKeys.skip(2)) {
          final texts = tileTexts(tester, key).join(' ');
          expect(texts, isNot(matches(RegExp(r'\d'))), reason: '$key');
        }
        expect(
          find.descendant(
            of: find.byKey(tileKeys[2]),
            matching: find.byIcon(Icons.bedtime_outlined),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(tileKeys[3]),
            matching: find.byIcon(Icons.directions_walk_rounded),
          ),
          findsOneWidget,
        );
        // BMI still opens the wellness page.
        await tester.tap(find.byKey(tileKeys[0]));
        await tester.pumpAndSettle();
        expect(find.byType(ClientWellnessPage), findsOneWidget);
      },
    );

    testWidgets(
      "Given an unpaid client without measurements, when health overview shows, then it shows no invented values",
      (tester) async {
        await pumpHome(tester, api: _ClientApi(paid: false), measured: false);
        for (final key in tileKeys) {
          expect(find.byKey(key), findsOneWidget, reason: '$key');
        }
        expect(tileTexts(tester, tileKeys[0]), [
          'BMI',
          '—',
          'Not recorded yet',
        ]);
        expect(tileTexts(tester, tileKeys[1]), [
          'Current Weight',
          '—',
          'Not recorded yet',
        ]);
        expectNotConnected(tester);
        expect(find.textContaining(' kg'), findsNothing);
        // Progress explains what is missing.
        await tester.tap(find.byKey(tileKeys[0]));
        await tester.pumpAndSettle();
        expect(find.byType(ClientWellnessPage), findsOneWidget);
      },
    );

    testWidgets(
      "Given the Home page, when a client opens Our dietitians and a profile, then back leads to the listing and then Home",
      (tester) async {
        await pumpHome(tester);
        final link = find.byKey(const Key('client_home_dietitians_link'));
        await tester.scrollUntilVisible(
          link,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        for (final text in [
          'Our dietitians',
          'Meet the FitNep nutrition team',
        ]) {
          expect(
            find.descendant(of: link, matching: find.text(text)),
            findsOneWidget,
          );
        }
        await tester.ensureVisible(link);
        await tester.pumpAndSettle();
        await tester.tap(link);
        await tester.pumpAndSettle();
        expect(find.byType(DietitiansPage), findsOneWidget);

        final profile = find.byKey(
          const Key('dietitian_view_profile_pratik-ojha'),
        );
        await tester.ensureVisible(profile);
        await tester.pumpAndSettle();
        await tester.tap(profile);
        await tester.pumpAndSettle();
        expect(find.byType(DietitianProfilePage), findsOneWidget);
        expect(find.text('Dt. Pratik Ojha'), findsOneWidget);

        await tester.tap(find.byTooltip('Back'));
        await tester.pumpAndSettle();
        expect(find.byType(DietitianProfilePage), findsNothing);
        final back = find.byTooltip('Back');
        await tester.ensureVisible(back);
        await tester.pumpAndSettle();
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.byType(ClientHomePage), findsOneWidget);
      },
    );

    testWidgets(
      "Given submitted BMI measurements, when Home and Progress show, then both use the same measurements",
      (tester) async {
        await pumpHome(
          tester,
          api: _ClientApi(
            weights: [
              {
                'details': {'weight_kg': 70, 'height_cm': 175},
                'recorded_at': '2026-03-01T04:00:00Z',
              },
            ],
          ),
        );
        expect(inTile(tileKeys[0], '22.9'), findsOneWidget);
        expect(inTile(tileKeys[1], '70 kg'), findsOneWidget);
        expect(inTile(tileKeys[1], 'Height 175 cm'), findsOneWidget);

        await tester.tap(find.byKey(tileKeys[0]));
        await tester.pumpAndSettle();
        expect(find.byType(ClientWellnessPage), findsOneWidget);
        expect(find.text('22.9 kg/m²'), findsOneWidget);
      },
    );

    testWidgets(
      "Given the Home page, when it shows, then it keeps its sections without repeating Nutrition and Meals, which My Plan offers",
      (tester) async {
        await pumpHome(tester);
        final list = find.byType(Scrollable).first;
        // Still on Home: onboarding, consultation, quick access, membership.
        await tester.scrollUntilVisible(
          find.byType(ClientOnboardingProgressCard),
          200,
          scrollable: list,
        );
        expect(find.byType(ClientOnboardingProgressCard), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byType(ConsultationCard),
          200,
          scrollable: list,
        );
        expect(find.byType(ConsultationCard), findsOneWidget);
        await tester.scrollUntilVisible(
          find.byKey(ClientQuickAccessCarousel.carouselKey),
          200,
          scrollable: list,
        );
        await tester.scrollUntilVisible(
          find.widgetWithText(SectionHeader, 'Membership'),
          200,
          scrollable: list,
        );
        expect(
          find.widgetWithText(SectionHeader, 'Membership'),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('client_home_dietitians_link')),
          200,
          scrollable: list,
        );
        // No longer on Home.
        for (final text in ['Your plan today', 'Nutrition', 'View nutrition']) {
          expect(find.text(text), findsNothing, reason: text);
        }
        expect(find.byType(ClientMealsShortcut), findsNothing);

        // My Plan has the diet plans, records and the Meals link.
        await tester.tap(find.byKey(const ValueKey('client_tab_plan')));
        await tester.pumpAndSettle();
        expect(find.byType(ClientRecordsPage), findsOneWidget);
        expect(find.text('Published diet plans'), findsOneWidget);
        final meals = find.byKey(const Key('client_plan_meals_link'));
        expect(meals, findsOneWidget);
        await tester.ensureVisible(meals);
        await tester.pumpAndSettle();
        await tester.tap(meals.hitTestable());
        await tester.pumpAndSettle();
        expect(find.byType(ClientMealsPage), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(ClientRecordsPage), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Records'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Records'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        "Given health overview in ${mode.name} mode at 360px, when it opens, then two cards are side by side",
        (tester) async {
          tester.view.physicalSize = const Size(360, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await pumpHome(tester, mode: mode);
          expect(tester.takeException(), isNull);
          Rect rect(Key key) => tester.getRect(find.byKey(key));
          expect(rect(tileKeys[0]).top, rect(tileKeys[1]).top);
          for (final key in tileKeys.take(2)) {
            expect(rect(key).right, lessThanOrEqualTo(360), reason: '$key');
          }
          expect(
            Theme.of(tester.element(find.byKey(tileKeys[2]))).brightness,
            mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
          );
        },
      );

      testWidgets(
        "Given health overview in ${mode.name} mode at 320px and 2x text, when it opens, then it fits the screen",
        (tester) async {
          tester.view.physicalSize = const Size(320, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          Rect rect(Key key) => tester.getRect(find.byKey(key));
          // 2x text: one column, nothing cut off or overflowing.
          await pumpHome(tester, mode: mode, textScale: 2);
          expect(tester.takeException(), isNull);
          final list = find.byType(Scrollable).first;
          for (final key in tileKeys) {
            await tester.scrollUntilVisible(
              find.byKey(key),
              150,
              scrollable: list,
            );
            expect(tester.takeException(), isNull, reason: '$key');
            expect(rect(key).left, greaterThanOrEqualTo(0));
            expect(rect(key).right, lessThanOrEqualTo(320));
          }
          expect(rect(tileKeys[1]).top, greaterThan(rect(tileKeys[0]).top));
          expectNotConnected(tester);
        },
      );
    }
  });
}

ProviderContainer _container(_ClientApi api, {bool measured = true}) {
  return ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      offlineHostedSessionOverride,
      clientOnboardingProgressProvider.overrideWith(
        (ref, uid) async => measured
            ? const ClientOnboardingProgress(
                status: ClientOnboardingStatus.completed,
                heightCm: 160,
                weightKg: 64,
              )
            : const ClientOnboardingProgress(
                status: ClientOnboardingStatus.completed,
              ),
      ),
      registrationAcceptedProvider.overrideWith((ref, uid) async => true),
      routeSessionProvider.overrideWith(
        (ref) async => (
          uid: 'tab-client',
          role: FitNepRole.client,
          auditRead: false,
          paymentsVerify: false,
          plansReview: false,
        ),
      ),
      authorizationRepositoryProvider.overrideWithValue(api),
      notificationRepositoryProvider.overrideWithValue(_NoNotifications()),
      supportChatRepositoryProvider.overrideWithValue(
        FakeSupportChatServer().repository,
      ),
      packagePurchaseRepositoryProvider.overrideWithValue(_NoPurchase()),
      weightRepositoryProvider.overrideWithValue(MemoryWeightRepository()),
      weightQueueStoreProvider.overrideWithValue(MemoryWeightQueueStore()),
    ],
  );
}

Map<String, dynamic> _consultation(String id, DateTime at, String status) => {
  'id': id,
  'client_id': 'tab-client',
  'scheduled_at': at.toIso8601String(),
  'duration_minutes': 30,
  'mode': 'video',
  'status': status,
  'dietitian_name': 'Synthetic Dietitian',
};

class _ClientApi extends Fake implements AuthorizationRepository {
  _ClientApi({
    this.consultations = const [],
    this.weights = const [],
    this.paid = true,
    FakeWaterServer? water,
  }) : _water = water ?? FakeWaterServer();

  final List<Map<String, dynamic>> consultations;
  final List<Map<String, dynamic>> weights;
  final FakeWaterServer _water;

  /// False: a registered client who has not paid for a package yet.
  final bool paid;

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? data,
    Map<String, dynamic>? query,
    Map<String, dynamic>? extra,
  }) async => switch (path) {
    'clients/tab-client/water-intake' ||
    'clients/tab-client/water-intake/undo' ||
    'clients/tab-client/engagement' => await _water.answer(path, method, data),
    'consultations/me' => {'consultations': consultations},
    'onboarding/me' => {
      'onboarding': {
        'steps': [
          for (final (key, state) in [
            ('registration', 'completed'),
            ('package', paid ? 'completed' : 'in_progress'),
            ('payment', paid ? 'completed' : 'locked'),
            ('intake', paid ? 'in_progress' : 'locked'),
            ('consultation', 'locked'),
            ('plan', 'locked'),
          ])
            {'key': key, 'label': key, 'state': state},
        ],
        'current_step': paid ? 'intake' : 'package',
        'completed_count': paid ? 3 : 1,
        'total': 6,
      },
    },
    'profile/me' => {
      'account': {
        'id': 'tab-client',
        'role': 'client',
        'account_status': 'active',
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-01-01T00:00:00Z',
        'full_name': 'Tab Client',
        'email': 'tab@example.test',
        'date_of_birth': '1990-01-01',
      },
    },
    _ => <String, dynamic>{},
  };

  @override
  Future<List<Map<String, dynamic>>> all(
    String path,
    String key, {
    Map<String, dynamic>? query,
  }) async => path == 'clients/tab-client/weight-history' ? weights : const [];

  @override
  Future<PublishedPlanRows> publishedPlans(String clientId) async =>
      (rows: const <Map<String, dynamic>>[], sessionId: null);
}

class _NoNotifications extends Fake implements NotificationRepository {
  @override
  Future<List<NotificationEntity>> getNotifications() async => const [];
}

class _NoPurchase extends Fake implements PackagePurchaseRepository {
  @override
  Future<PackagePurchaseEntity?> getCurrentPurchase() async => null;
}
