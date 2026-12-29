import 'dart:math' as math;

import 'package:fitnep/view/authentication/widgets/auth_page.dart';
import 'package:fitnep/view/authentication/widgets/auth_submit_button.dart';
import 'package:fitnep/view/authentication/widgets/google_sign_in_button.dart';
import 'package:fitnep/view/authentication/widgets/verification_code_field.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/view/theme/app_tokens.dart';
import 'package:fitnep/widgets/ui/fit_spinner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/reduced_motion.dart';

void main() {
  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      '${theme.brightness.name} OTP and Google outlines are visible',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Column(
                children: [
                  VerificationCodeField(
                    controller: controller,
                    readOnly: false,
                    hasError: false,
                    incorrectAttempts: 0,
                    onChanged: (_) {},
                    onSubmitted: (_) {},
                  ),
                  GoogleSignInButton(onPressed: () {}),
                ],
              ),
            ),
          ),
        );
        final cells = tester.widgetList<Container>(
          find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).borderRadius ==
                    AppRadius.verificationDigit,
          ),
        );
        expect(cells, hasLength(VerificationCodeField.length));
        for (final cell in cells) {
          final decoration = cell.decoration! as BoxDecoration;
          final boundary = (decoration.border! as Border).top.color;
          expect(
            _contrast(boundary, decoration.color!),
            greaterThanOrEqualTo(3),
          );
          expect(
            _contrast(boundary, theme.scaffoldBackgroundColor),
            greaterThanOrEqualTo(3),
          );
        }

        final google = tester.widget<OutlinedButton>(
          find.byType(OutlinedButton),
        );
        final googleOutline =
            google.style?.side?.resolve({}) ??
            theme.outlinedButtonTheme.style!.side!.resolve({})!;
        expect(
          _contrast(googleOutline.color, theme.scaffoldBackgroundColor),
          greaterThanOrEqualTo(3),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('Loading text keeps contrast throughout repeated theme changes', (
    tester,
  ) async {
    Future<void> render(ThemeMode mode) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: mode,
        themeAnimationDuration: const Duration(milliseconds: 360),
        home: const Scaffold(
          body: Column(
            children: [
              AuthSubmitButton(
                label: 'Log in',
                loadingLabel: 'Logging in…',
                loading: true,
                onPressed: null,
              ),
              GoogleSignInButton(onPressed: null, isLoading: true),
            ],
          ),
        ),
      ),
    );

    await render(ThemeMode.light);
    for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.dark]) {
      await render(mode);
      for (var frame = 0; frame < 7; frame++) {
        await tester.pump(const Duration(milliseconds: 60));
        final filled = tester.widget<FilledButton>(find.byType(FilledButton));
        final outlined = tester.widget<OutlinedButton>(
          find.byType(OutlinedButton),
        );
        for (final (style, label) in [
          (filled.style!, 'Logging in…'),
          (outlined.style!, 'Connecting…'),
        ]) {
          final fill = style.backgroundColor!.resolve({WidgetState.disabled})!;
          final context = tester.element(find.text(label));
          final ink = DefaultTextStyle.of(context).style.color!;
          expect(_contrast(fill, ink), greaterThanOrEqualTo(4.5));
        }
      }
    }
  });

  const sizes = [
    Size(320, 568),
    Size(360, 640),
    Size(360, 800),
    Size(390, 844),
    Size(412, 915),
    Size(430, 932),
    Size(768, 1024),
  ];

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets(
      '${theme.brightness.name} loading fits every viewport and text scale',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final filled = find.byType(FilledButton);
        final outlined = find.byType(OutlinedButton);
        for (final size in sizes) {
          tester.view.physicalSize = size;
          for (final scale in [1.0, 1.3, 1.5, 2.0]) {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            Future<void> render({bool loading = false}) => tester.pumpWidget(
              ProviderScope(
                child: MaterialApp(
                  theme: theme,
                  home: AuthPage(
                    compact: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AuthSubmitButton(
                          label: 'Update password',
                          loadingLabel: 'Updating password…',
                          onPressed: () {},
                          loading: loading,
                        ),
                        GoogleSignInButton(
                          onPressed: () {},
                          isLoading: loading,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await render();
            final idleFilled = tester.getRect(filled);
            final idleOutlined = tester.getRect(outlined);
            await render(loading: true);
            await tester.pump(const Duration(milliseconds: 160));
            expect(
              tester.getRect(filled),
              idleFilled,
              reason: '$size at $scale',
            );
            expect(
              tester.getRect(outlined),
              idleOutlined,
              reason: '$size at $scale',
            );
            expect(tester.widget<FilledButton>(filled).onPressed, isNull);
            expect(tester.widget<OutlinedButton>(outlined).onPressed, isNull);
            expect(
              tester
                  .widget<FilledButton>(filled)
                  .style!
                  .backgroundColor!
                  .resolve({WidgetState.disabled}),
              theme.filledButtonTheme.style!.backgroundColor!.resolve({}),
            );
            for (final (button, label, foreground) in [
              (filled, 'Updating password…', theme.colorScheme.onPrimary),
              (outlined, 'Connecting…', theme.colorScheme.onSurface),
            ]) {
              final spinner = find.descendant(
                of: button,
                matching: find.byType(CircularProgressIndicator),
              );
              expect(
                tester.widget<CircularProgressIndicator>(spinner).color,
                foreground,
              );
              final content = tester
                  .getRect(spinner)
                  .expandToInclude(tester.getRect(find.text(label)));
              expect(
                content.center.dx,
                closeTo(tester.getCenter(button).dx, 1),
              );
            }
            expect(tester.takeException(), isNull);
          }
        }

        tester.view.physicalSize = sizes.first;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        tester.view.viewInsets = const FakeViewPadding(bottom: 230);
        useReducedMotion(tester);
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: theme,
              home: AuthPage(
                compact: true,
                child: AuthSubmitButton(
                  label: 'Log in',
                  loadingLabel: 'Logging in…',
                  loading: true,
                  onPressed: () {},
                ),
              ),
            ),
          ),
        );
        await tester.ensureVisible(filled);
        await tester.pumpAndSettle();
        expect(filled.hitTestable(), findsOneWidget);
        expect(find.byType(FitSpinner), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.bySemanticsLabel('Logging in…'), findsOneWidget);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );
  }
}

double _contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}
