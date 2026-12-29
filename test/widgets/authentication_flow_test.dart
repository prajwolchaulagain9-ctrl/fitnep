import 'package:fitnep/view/client/pages/client_home_page.dart';
import 'package:fitnep/model/onboarding/client_onboarding_status.dart';

import '../support/empty_package_catalog.dart';
import '../support/offline_hosted_session.dart';

import 'dart:async';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/constants/app_assets.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/repo/authorization/published_diet_plan_cache.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/authentication/pages/login_page.dart';
import 'package:fitnep/view/authentication/pages/signup_page.dart';
import 'package:fitnep/view/routes/app_router.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/shared/role_home.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:fitnep/viewmodel/notifications/notification_controller.dart';
import 'package:fitnep/viewmodel/onboarding/client_onboarding_providers.dart';
import 'package:fitnep/model/shared/app_config.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/memory_session_preference_store.dart';
import '../support/empty_notifications.dart';
import '../support/reduced_motion.dart';

class _User extends Fake implements User {
  @override
  bool get emailVerified => true;
  @override
  String get uid => 'client-1';
}

class _Credential extends Fake implements UserCredential {}

class _Auth extends Fake implements FirebaseAuth {
  _Auth({this.user});

  User? user;
  FirebaseAuthException? signInError;
  String? email;
  String? password;
  int signOuts = 0;
  final changes = StreamController<User?>.broadcast();

  /// Every account the session that opens protected pages was given.
  final routeUsers = <User?>[];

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
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  _Auth auth,
  MemorySessionPreferenceStore preferences, {
  bool reduceMotion = true,
}) async {
  if (reduceMotion) useReducedMotion(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        emptyPackageCatalogOverride,
        emptyMembershipOverride,
        clientOnboardingStatusProvider.overrideWith(
          (ref, uid) async => ClientOnboardingStatus.completed,
        ),
        offlineHostedSessionOverride,
        registrationAcceptedProvider.overrideWith((ref, uid) async => true),
        staffPasswordChangeRequiredProvider.overrideWith((ref) async => false),
        firebaseInitializationProvider.overrideWith((ref) async {}),
        firebaseAuthProvider.overrideWithValue(auth),
        sessionPreferenceStoreProvider.overrideWithValue(preferences),
        routeSessionProvider.overrideWith((ref) async {
          final user = await ref.watch(authenticationStateProvider.future);
          auth.routeUsers.add(user);
          return user == null
              ? null
              : (
                  uid: user.uid,
                  role: FitNepRole.client,
                  auditRead: false,
                  paymentsVerify: false,
                  plansReview: false,
                );
        }),
        notificationControllerProvider.overrideWith(EmptyNotifications.new),
      ],
      child: const FitNepApp(),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(FitNepApp)));
}

Future<void> _close(WidgetTester tester, _Auth auth) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await auth.changes.close();
}

void main() {
  // Signing out first clears the saved plan from this storage. Without a fake
  // one, that never finishes in a widget test and the sign-out never starts.
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Login brings the full email error back into view from Done', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final auth = _Auth();
    final container = await _open(tester, auth, MemorySessionPreferenceStore());
    container.read(appRouterProvider).goNamed(AppRoutes.login);
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'invalid');
    await tester.showKeyboard(fields.last);
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    await tester.ensureVisible(fields.last);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final error = find.text('Enter a valid email address.');
    expect(error.hitTestable(), findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(error).didExceedMaxLines,
      isFalse,
    );
    expect(auth.email, isNull);
    await _close(tester, auth);
  });

  testWidgets(
    "Given a signed-out user, when they open a protected route, then they are redirected away",
    (tester) async {
      final auth = _Auth();
      final container = await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(),
      );

      container.read(appRouterProvider).go(AppRoutes.clientHome);
      await tester.pumpAndSettle();

      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.text('Client Home'), findsNothing);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given the Login page, when the user opens the public privacy policy and returns, then Login shows again",
    (tester) async {
      final auth = _Auth();
      final container = await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(),
      );
      final router = container.read(appRouterProvider);
      router.goNamed(AppRoutes.login);
      await tester.pumpAndSettle();

      final policyLink = find.byKey(const Key('login_privacy_policy_button'));
      await tester.ensureVisible(policyLink);
      await tester.tap(policyLink);
      await tester.pumpAndSettle();
      expect(find.text('How FitNep handles your data'), findsOneWidget);
      expect(auth.currentUser, isNull);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given Firebase login, when the user logs in, then client home opens and the user can log out",
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      final auth = _Auth();
      final preferences = MemorySessionPreferenceStore();
      final container = await _open(tester, auth, preferences);

      if (AppConfig.useFirebaseEmulators) {
        await tester.tap(find.text('View welcome screen'));
        await tester.pumpAndSettle();
      }

      final welcomeLogin = find.byKey(const Key('welcome_login_button'));
      await tester.ensureVisible(welcomeLogin);
      await tester.tap(welcomeLogin);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(0),
        ' client@example.com ',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Password!12');
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();

      expect(auth.email, 'client@example.com');
      expect(auth.password, 'Password!12');
      expect(preferences.rememberSession, isTrue);
      expect(find.byType(ClientHomePage), findsOneWidget);
      final cache = container.read(publishedDietPlanCacheProvider);
      final load = cache.beginLoad();
      await cache.finishLoad('client-1', load, {
        'id': 'saved-plan',
        'status': 'published',
        'version': 1,
      });
      final signOut = find.byKey(ClientHomePage.signOutButtonKey);
      expect(signOut.hitTestable(), findsOneWidget);
      await tester.tap(signOut);
      await tester.pumpAndSettle();

      // Sign-out asks first; cancelling keeps the session.
      expect(find.text('Sign out?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign_out_cancel')));
      await tester.pumpAndSettle();
      expect(auth.signOuts, 0);
      expect(find.text('Sign out?'), findsNothing);
      expect(find.byType(ClientHomePage), findsOneWidget);
      expect((await cache.read('client-1'))?.plan.id, 'saved-plan');

      await tester.tap(signOut);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign_out_confirm')));
      await tester.pumpAndSettle();

      expect(auth.signOuts, 1);
      expect(preferences.rememberSession, isNull);
      expect(await PublishedDietPlanCache().read('client-1'), isNull);
      expect(find.byType(LoginPage), findsOneWidget);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given a login failure, when it shows, then Firebase details are not exposed",
    (tester) async {
      final auth = _Auth()
        ..signInError = FirebaseAuthException(code: 'invalid-credential');
      await _open(tester, auth, MemorySessionPreferenceStore());

      final welcomeLogin = find.byKey(const Key('welcome_login_button'));
      await tester.ensureVisible(welcomeLogin);
      await tester.tap(welcomeLogin);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).at(0),
        'client@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'wrong');
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
      await tester.pumpAndSettle();

      expect(find.text('The email or password is incorrect.'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(1))
            .controller
            ?.text,
        isEmpty,
      );
      await _close(tester, auth);
    },
  );

  for (final (brightness, screenSize) in [
    (Brightness.light, const Size(320, 640)),
    (Brightness.dark, const Size(430, 932)),
  ]) {
    testWidgets('Login keeps the ${brightness.name} retry close and aligned', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screenSize;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final auth = _Auth()
        ..signInError = FirebaseAuthException(code: 'network-request-failed');
      final container = await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(),
      );
      container.read(appRouterProvider).goNamed(AppRoutes.login);
      await tester.pumpAndSettle();

      final greeting = find.byKey(const Key('login_greeting'));
      expect(
        tester.widget<Text>(greeting).data,
        matches(RegExp(r'^Good (morning|afternoon|evening|night)\.$')),
      );
      expect(
        find.text('Please log in to your FitNep account.'),
        findsOneWidget,
      );
      expect(Theme.of(tester.element(greeting)).brightness, brightness);
      final email = find.byType(TextFormField).first;
      await tester.enterText(email, 'client@example.com');
      await tester.enterText(find.byType(TextFormField).last, 'Password!12');
      final login = find.widgetWithText(FilledButton, 'Log in');
      await tester.ensureVisible(login);
      await tester.pumpAndSettle();
      await tester.tap(login);
      await tester.pumpAndSettle();

      final message = find.textContaining(
        'could not reach the sign-in service',
      );
      final retry = find.widgetWithText(TextButton, 'Try again');
      expect(
        find.descendant(
          of: retry,
          matching: find.byIcon(Icons.refresh_rounded),
        ),
        findsOneWidget,
      );
      final retryRect = tester.getRect(retry);
      final emailRect = tester.getRect(email);
      final messageBottom = tester.getRect(message).bottom;
      expect(retryRect.left, emailRect.left);
      expect(retryRect.height, greaterThanOrEqualTo(kMinInteractiveDimension));
      expect(
        retryRect.center.dy,
        closeTo((messageBottom + emailRect.top) / 2, 4),
      );

      auth.signInError = null;
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(auth.password, 'Password!12');
      expect(find.byType(ClientHomePage), findsOneWidget);
      await _close(tester, auth);
    });
  }

  testWidgets('Login greeting fades to the start and focuses email', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final auth = _Auth();
    final container = await _open(
      tester,
      auth,
      MemorySessionPreferenceStore(),
      reduceMotion: false,
    );
    final router = container.read(appRouterProvider);
    unawaited(router.pushNamed<void>(AppRoutes.login));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final greeting = find.byKey(const Key('login_greeting'));
    final mask = find.ancestor(of: greeting, matching: find.byType(ShaderMask));
    expect(tester.widget<ShaderMask>(mask).blendMode, BlendMode.dstIn);
    Future<int?> maskAlpha([int pixel = 0]) => tester.runAsync(() async {
      const bounds = Rect.fromLTWH(0, 0, 120, 1);
      final shader = tester.widget<ShaderMask>(mask).shaderCallback(bounds);
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(bounds, Paint()..shader = shader);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(120, 1);
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      picture.dispose();
      return pixels!.getUint8(pixel * 4 + 3);
    });
    double position() => tester.getTopLeft(greeting).dx;
    final opening = tester.getTopLeft(mask).dx;
    await tester.pump(const Duration(milliseconds: 400));
    expect(position(), closeTo(opening, .1));
    expect(await maskAlpha(), 255);
    await tester.pump(const Duration(seconds: 1));
    final start = position();
    await tester.pump(const Duration(seconds: 1));
    expect(position(), closeTo(start - 45, .1));
    expect(await maskAlpha(), lessThan(64));

    final press = await tester.startGesture(tester.getCenter(mask));
    await tester.pump(const Duration(seconds: 1));
    expect(position(), closeTo(start - 45, .1));
    await press.cancel();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(position(), closeTo(start - 67.5, .1));

    final end =
        opening +
        tester.getSize(mask).width * .94 -
        tester.getSize(greeting).width;
    final remaining = position() - end;
    await tester.pump(
      Duration(microseconds: (remaining / 45 * 1000000).round()) +
          const Duration(milliseconds: 100),
    );
    expect(position(), closeTo(end, .1));
    await tester.pump(const Duration(milliseconds: 600));
    expect(position(), closeTo(end, .1));
    await tester.pump(const Duration(milliseconds: 250));
    expect(position(), closeTo(end, .1));
    expect(await maskAlpha(60), 255);
    await tester.pump(const Duration(milliseconds: 130));
    expect(position(), closeTo(end, .1));
    expect(await maskAlpha(60), inExclusiveRange(0, 255));
    await tester.pump(const Duration(milliseconds: 100));
    expect(position(), closeTo(opening, .1));
    expect(await maskAlpha(60), lessThan(64));
    await tester.pump(const Duration(milliseconds: 170));
    expect(position(), closeTo(opening, .1));
    expect(await maskAlpha(), 255);
    await tester.pump(const Duration(milliseconds: 900));
    expect(position(), closeTo(opening, .1));
    await tester.pump(const Duration(milliseconds: 170));
    expect(position(), inExclusiveRange(opening - 4.5, opening));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    final paused = position();
    await tester.pump(const Duration(seconds: 1));
    expect(position(), paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(position(), lessThan(paused));

    final email = find.byType(TextFormField).first;
    final emailField = find.descendant(
      of: email,
      matching: find.byType(TextField),
    );
    final emailFocus = tester.widget<TextField>(emailField).focusNode!;
    await tester.enterText(email, 'client@example.com');
    emailFocus.unfocus();
    await tester.pump();
    await tester.ensureVisible(mask);
    await tester.tapAt(tester.getCenter(mask));
    await tester.pump();
    expect(emailFocus.hasFocus, isTrue);
    expect(
      tester.widget<TextFormField>(email).controller!.text,
      'client@example.com',
    );
    expect(find.byType(LoginPage), findsOneWidget);
    expect(router.canPop(), isTrue);
    await _close(tester, auth);
  });

  testWidgets('Login swaps the mountain palettes in the same viewport', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 932);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final auth = _Auth();
    final container = await _open(
      tester,
      auth,
      MemorySessionPreferenceStore(),
      reduceMotion: false,
    );
    container.read(appRouterProvider).goNamed(AppRoutes.login);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final light = find.byKey(const ValueKey(AppAssets.himalayaLight));
    final dark = find.byKey(const ValueKey(AppAssets.himalayaDark));
    final logo = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image == const AssetImage(AppAssets.transparentWordmark),
    );
    final viewport = tester.getRect(light);
    final logoBounds = tester.getRect(logo);
    expect(viewport.width, 430);
    expect(tester.getCenter(logo).dx, viewport.center.dx);
    expect(
      tester.getCenter(find.byTooltip('Back')).dx,
      lessThan(tester.getCenter(find.byTooltip('Use dark theme')).dx),
    );

    await tester.tap(find.byTooltip('Use dark theme'));
    await tester.pump();
    await tester.pump(AppMotion.fast * .75);
    expect(tester.getRect(dark), viewport);
    expect(tester.getRect(light), viewport);
    expect(tester.widget<Image>(dark).fit, tester.widget<Image>(light).fit);
    expect(tester.getRect(logo), logoBounds);
    await tester.pump(AppMotion.fast * 2);
    await tester.pump();
    expect(light, findsNothing);
    expect(tester.getRect(dark), viewport);
    expect(tester.widget<Image>(logo).color, AppTheme.dark.colorScheme.primary);

    final field = find.byType(EditableText).first;
    await tester.enterText(field, 'client@example.com');
    final input = tester.widget<EditableText>(field);
    await tester.tap(find.byTooltip('Use light theme'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(find.byTooltip('Use dark theme'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tap(find.byTooltip('Use light theme'));
    await tester.pump();
    await tester.pump(AppMotion.theme);
    await tester.pump();
    expect(tester.getRect(light), viewport);
    expect(dark, findsNothing);
    expect(logo, findsOneWidget);
    expect(tester.widget<EditableText>(field).focusNode, same(input.focusNode));
    expect(input.focusNode.hasFocus, isTrue);
    expect(input.controller.text, 'client@example.com');
    input.focusNode.unfocus();

    tester.platformDispatcher.textScaleFactorTestValue = 1.75;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();
    final greeting = find.byKey(const Key('login_greeting'));
    final prompt = find.text('Please log in to your FitNep account.');
    expect(
      find.ancestor(of: greeting, matching: find.byType(ShaderMask)),
      findsNothing,
    );
    expect(
      tester.getTopLeft(prompt).dy,
      greaterThan(tester.getBottomLeft(greeting).dy),
    );
    expect(tester.takeException(), isNull);
    await _close(tester, auth);
  });

  testWidgets('Signup supports iOS interactive back and keeps login input', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 932);
    addTearDown(tester.view.reset);
    final auth = _Auth();
    final container = await _open(
      tester,
      auth,
      MemorySessionPreferenceStore(),
      reduceMotion: false,
    );
    final router = container.read(appRouterProvider);
    router.goNamed(AppRoutes.login);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    final email = find.byType(EditableText).first;
    await tester.enterText(email, 'client@example.com');
    unawaited(router.pushNamed<void>(AppRoutes.signup));
    await tester.pumpAndSettle();
    final page = find.byType(SignupPage);
    final route = ModalRoute.of(tester.element(page))! as PageRoute<void>;
    expect(route.popGestureEnabled, isTrue);
    await tester.dragFrom(const Offset(5, 300), const Offset(370, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(page, findsNothing);
    expect(
      tester.widget<EditableText>(email).controller.text,
      'client@example.com',
    );
    expect(tester.takeException(), isNull);
    await _close(tester, auth);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets(
    'The dark login ticker updates at noon while the screen stays open',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 932);
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      // 06:15 UTC is noon in Nepal.
      var now = DateTime.utc(2026, 12, 28, 6, 14, 59);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: RoleGreeting(
              name: null,
              greetingKey: key,
              now: () => now,
              onLoginTap: () {},
            ),
          ),
        ),
      );
      final greeting = find.byKey(key);
      expect(tester.widget<Text>(greeting).data, 'Good morning.');
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<Text>(greeting).data, 'Good afternoon.');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    "Given a remembered session, when the app starts, then client home opens",
    (tester) async {
      final auth = _Auth(user: _User());
      await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(rememberSession: true),
      );

      expect(find.byType(ClientHomePage), findsOneWidget);
      expect(auth.signOuts, 0);
      await _close(tester, auth);
    },
  );

  testWidgets(
    "Given an unremembered session, when the app starts, then it signs out before protected UI appears",
    (tester) async {
      final auth = _Auth(user: _User());
      await _open(
        tester,
        auth,
        MemorySessionPreferenceStore(rememberSession: false),
      );

      expect(find.text('App Under Development'), findsNothing);
      expect(find.byType(ClientHomePage), findsNothing);
      expect(find.text('Learn about FitNep'), findsOneWidget);
      expect(auth.signOuts, 1);
      // Protected pages were never given the old account, not even briefly.
      expect(auth.routeUsers, everyElement(isNull));
      await _close(tester, auth);
    },
  );
}
