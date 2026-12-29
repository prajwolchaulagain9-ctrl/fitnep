import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/view/app.dart';
import 'package:fitnep/view/routes/route_access_gate.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:fitnep/repo/shared/firebase_providers.dart';
import 'package:fitnep/repo/authentication/registration_privacy.dart';
import 'package:fitnep/viewmodel/authentication/authentication_controller.dart';
import 'package:fitnep/widgets/app_startup_view.dart';
import 'package:fitnep/widgets/fitnep_wordmark.dart';
import 'package:fitnep/viewmodel/theme/theme_mode_controller.dart';
import 'package:animations/animations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/offline_hosted_session.dart';
import '../support/memory_session_preference_store.dart';

class _Identity extends Fake implements User {
  @override
  String get uid => 'client-1';
  @override
  bool get emailVerified => true;
  @override
  List<UserInfo> get providerData => [];
}

class _Auth extends Fake implements FirebaseAuth {
  final identity = _Identity();
  @override
  User get currentUser => identity;
  @override
  Stream<User?> authStateChanges() => Stream.value(identity);
}

class _CompletingGoogleSignIn extends AuthenticationController {
  @override
  AuthenticationActionState build() => const AuthenticationActionState(
    pendingAction: AuthenticationAction.googleLogin,
  );
  void finish() => state = const AuthenticationActionState();
}

void main() {
  testWidgets(
    'Google credential refresh finishes before account checks or consent UI',
    (tester) async {
      var checks = 0;
      final preferences = MemorySessionPreferenceStore()
        ..rememberSession = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            offlineHostedSessionOverride,
            firebaseInitializationProvider.overrideWith((ref) async {}),
            firebaseAuthProvider.overrideWithValue(_Auth()),
            sessionPreferenceStoreProvider.overrideWithValue(preferences),
            authenticationControllerProvider.overrideWith(
              _CompletingGoogleSignIn.new,
            ),
            staffPasswordChangeRequiredProvider.overrideWith((ref) async {
              await ref.watch(authenticationSettledProvider.future);
              checks++;
              return false;
            }),
            routeSessionProvider.overrideWith((ref) async {
              await ref.watch(authenticationSettledProvider.future);
              return (
                uid: 'client-1',
                role: FitNepRole.client,
                auditRead: false,
                paymentsVerify: false,
                plansReview: false,
              );
            }),
            registrationAcceptedProvider.overrideWith(
              (ref, uid) async => false,
            ),
          ],
          child: const FitNepApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(checks, 0);
      expect(find.byType(AppStartupView), findsOneWidget);
      expect(find.text('Access unavailable'), findsNothing);
      expect(find.text('Before you continue'), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FitNepApp)),
      );
      (container.read(
        authenticationControllerProvider.notifier,
      ) as _CompletingGoogleSignIn).finish();
      await tester.pumpAndSettle();
      expect(checks, 1);
      expect(find.text('Before you continue'), findsOneWidget);
      expect(find.text('Access unavailable'), findsNothing);
    },
  );

  test('FitNep palettes keep text and controls readable in both modes', () {
    expect(AppTheme.light.scaffoldBackgroundColor, const Color(0xFFF5F5EC));
    expect(AppTheme.light.colorScheme.primary, const Color(0xFF52613B));
    expect(AppTheme.dark.scaffoldBackgroundColor, const Color(0xFF0B0C0F));
    expect(AppTheme.dark.colorScheme.primary, const Color(0xFF83C9A5));
    expect(
      AppTheme.light.colorScheme.primaryContainer,
      const Color(0xFFE9EDDC),
    );
    expect(AppTheme.dark.colorScheme.primaryContainer, const Color(0xFF25302C));
    expect(AppTheme.light.cardTheme.color, const Color(0xFFFBFAF5));
    expect(AppTheme.dark.cardTheme.color, const Color(0xFF17191E));
    expect(
      AppTheme.dark.bottomSheetTheme.backgroundColor,
      const Color(0xFF17191E),
    );
    expect(AppTheme.dark.dialogTheme.backgroundColor, const Color(0xFF17191E));
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05));
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final c = theme.colorScheme;
      final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
      expect(cardShape.borderRadius, AppRadius.card);
      expect(
        cardShape.side.color,
        theme.brightness == Brightness.dark
            ? const Color(0xFF313540)
            : c.outlineVariant,
      );
      expect(
        contrast(cardShape.side.color, theme.cardTheme.color!),
        lessThan(1.5),
      );
      expect(contrast(c.onSurface, c.surface), greaterThanOrEqualTo(4.5));
      final input = theme.inputDecorationTheme;
      final idleFill = WidgetStateProperty.resolveAs(input.fillColor!, {});
      expect(contrast(c.outline, idleFill), greaterThanOrEqualTo(3));
      expect(contrast(c.onSurfaceVariant, idleFill), greaterThanOrEqualTo(4.5));
      final focusedLabel = WidgetStateProperty.resolveAs(
        input.floatingLabelStyle!,
        {WidgetState.focused},
      );
      final focusedFill = WidgetStateProperty.resolveAs(input.fillColor!, {
        WidgetState.focused,
      });
      expect(
        contrast(focusedLabel.color!, focusedFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(c.onSurface, focusedFill), greaterThanOrEqualTo(4.5));
      final selection = theme.textSelectionTheme;
      final highlightedFill = Color.alphaBlend(
        selection.selectionColor!,
        focusedFill,
      );
      expect(contrast(c.onSurface, highlightedFill), greaterThanOrEqualTo(4.5));
      expect(
        contrast(selection.cursorColor!, focusedFill),
        greaterThanOrEqualTo(3),
      );
      final hoveredFill = Color.alphaBlend(input.hoverColor!, idleFill);
      expect(contrast(c.outline, hoveredFill), greaterThanOrEqualTo(3));
      expect(
        contrast(c.onSurfaceVariant, focusedFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(input.focusedBorder!.borderSide.color, focusedFill),
        greaterThanOrEqualTo(3),
      );
      expect(contrast(c.error, focusedFill), greaterThanOrEqualTo(4.5));
      expect(
        contrast(c.onSurface, theme.cardTheme.color!),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.primary, c.tertiaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      final filled = theme.filledButtonTheme.style!;
      final pressedFill = Color.alphaBlend(
        filled.overlayColor!.resolve({WidgetState.pressed})!,
        filled.backgroundColor!.resolve({})!,
      );
      expect(
        contrast(filled.foregroundColor!.resolve({})!, pressedFill),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onSurfaceVariant, c.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(contrast(c.onPrimary, c.primary), greaterThanOrEqualTo(4.5));
      expect(
        contrast(c.onInverseSurface, c.inverseSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onTertiaryContainer, c.tertiaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.primary, theme.scaffoldBackgroundColor),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onSurfaceVariant, c.surfaceContainerHighest),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.outline, c.surfaceContainerHighest),
        greaterThanOrEqualTo(3),
      );
      expect(
        contrast(c.onPrimaryContainer, c.primaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.primary, c.primaryContainer),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(c.onSurfaceVariant, theme.cardTheme.color!),
        greaterThanOrEqualTo(4.5),
      );
      for (final background
          in theme.brightness == Brightness.light
              ? [AppColors.heroGradientStart, AppColors.heroGradientEnd]
              : [AppColors.darkFeatured]) {
        expect(
          contrast(c.onSurfaceVariant, background),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
    expect(
      contrast(AppColors.logoForeground, AppColors.logoBackground),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrast(AppColors.darkLogoForeground, AppColors.darkLogoBackground),
      greaterThanOrEqualTo(4.5),
    );
  });

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      'fields show focus and validation on a narrow ${theme.brightness.name} screen',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                children: [
                  const TextField(
                    decoration: InputDecoration(
                      labelText: 'Name',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  TextFormField(
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                    forceErrorText: 'Enter a valid email',
                  ),
                ],
              ),
            ),
          ),
        );

        final name = find.byType(InputDecorator).first;
        final email = find.byType(InputDecorator).last;
        final input = theme.inputDecorationTheme;
        final idleFill = WidgetStateProperty.resolveAs(input.fillColor!, {});
        final focusedFill = WidgetStateProperty.resolveAs(input.fillColor!, {
          WidgetState.focused,
        });
        expect(focusedFill, isNot(idleFill));
        Color? iconColor(IconData icon) =>
            IconTheme.of(tester.element(find.byIcon(icon))).color;
        final colors = theme.colorScheme;
        expect(name, paints..rrect(color: idleFill));
        expect(iconColor(Icons.person_outline), colors.onSurfaceVariant);

        await tester.tap(name);
        await tester.enterText(find.byType(TextField).first, 'FitNep');
        await tester.pumpAndSettle();
        expect(
          name,
          paints
            ..rrect(color: focusedFill)
            ..path(color: colors.primary),
        );
        expect(iconColor(Icons.person_outline), colors.primary);
        final editor = tester.widget<EditableText>(
          find.byType(EditableText).first,
        );
        expect(editor.cursorColor, colors.primary);
        expect(editor.selectionColor, theme.textSelectionTheme.selectionColor);

        await tester.tap(email);
        await tester.pumpAndSettle();
        expect(
          email,
          paints
            ..rrect(color: focusedFill)
            ..path(color: theme.colorScheme.error),
        );
        expect(name, paints..rrect(color: idleFill));
        expect(iconColor(Icons.person_outline), colors.onSurfaceVariant);
        expect(iconColor(Icons.email_outlined), colors.error);
        expect(find.text('Enter a valid email'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'launcher appearance follows restored and selected theme modes',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      FlutterSecureStorage.setMockInitialValues({'fitnep_theme_mode': 'dark'});
      addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
      const channel = MethodChannel('fitnep/launcher_icon');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final modes = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'setMode');
        modes.add(call.arguments as String);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final scope = ProviderContainer();
      addTearDown(scope.dispose);
      scope.listen(themeModeProvider, (_, _) {}, fireImmediately: true);
      await Future<void>.delayed(Duration.zero);
      expect(scope.read(themeModeProvider), ThemeMode.dark);
      expect(modes, ['dark']);

      final controller = scope.read(themeModeProvider.notifier);
      controller.select(ThemeMode.light);
      await Future<void>.delayed(Duration.zero);
      controller.select(ThemeMode.dark);
      controller.select(ThemeMode.system);
      await Future<void>.delayed(Duration.zero);

      expect(scope.read(themeModeProvider), ThemeMode.system);
      expect(modes, ['dark', 'light', 'system']);
      expect(
        await const FlutterSecureStorage().read(key: 'fitnep_theme_mode'),
        'system',
      );
    },
  );

  testWidgets('the FitNep logo follows changes to the active theme', (
    tester,
  ) async {
    Future<void> render(ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Center(child: FitNepWordmark()),
        ),
      );
      await tester.pumpAndSettle();
    }

    final logo = find.byType(FitNepWordmark);
    final name = find.descendant(of: logo, matching: find.text('FitNep'));
    final filter = find.descendant(
      of: logo,
      matching: find.byType(ColorFiltered),
    );
    await render(AppTheme.light);
    expect(tester.widget<Text>(name).style?.color, AppColors.logoForeground);
    expect(find.text('Your Health Partner'), findsOneWidget);
    final light = tester.widget<ColorFiltered>(filter).colorFilter;
    await render(AppTheme.dark);
    expect(
      tester.widget<Text>(name).style?.color,
      AppColors.darkLogoForeground,
    );
    expect(find.text('Your Health Partner'), findsOneWidget);
    expect(tester.widget<ColorFiltered>(filter).colorFilter, isNot(light));
    final image = tester.widget<Image>(
      find.descendant(of: logo, matching: find.byType(Image)),
    );
    expect((image.image as AssetImage).assetName, FitNepWordmark.assetPath);
  });

  testWidgets('reduced motion removes shared-axis page movement', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('Destination')),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(SharedAxisTransition), findsNothing);
    expect(find.text('Destination'), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
