import 'package:fitnep/model/packages/package_models.dart';
import 'package:fitnep/model/packages/payment_models.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/view/packages/pages/membership_page.dart';
import 'package:fitnep/view/packages/widgets/payment_widgets.dart';
import 'package:fitnep/view/routes/app_routes.dart';
import 'package:fitnep/view/theme/app_theme.dart';
import 'package:fitnep/widgets/ui/fitnep_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../../support/theme_colors.dart';

typedef _Expected = ({
  Color normal,
  Color active,
  Color border,
  Color activeText,
  Color activeTint,
});

// Light mode as it was before the dark mode refinement of 2026-12-26.
const Map<Brightness, _Expected> _colors = {
  Brightness.light: (
    normal: Color(0xFFFBFAF5),
    active: Color(0xFFFBFAF5),
    border: Color(0xFFDADDCF),
    activeText: AppColors.success,
    activeTint: AppColors.statusActiveContainer,
  ),
  Brightness.dark: (
    normal: Color(0xFF17191E),
    active: Color(0xFF22252C),
    border: Color(0xFF313540),
    activeText: Color(0xFF83C9A5),
    activeTint: Color(0xFF1D2B25),
  ),
};

PackageMembership _membership(MembershipStatus status) => PackageMembership(
  id: status.name,
  package: const PackageOption(
    id: 'premium',
    name: 'Premium',
    priceNpr: 5000,
    durationDays: 90,
    durationMonths: 3,
    features: ['Diet Plan'],
  ),
  status: status,
  daysRemaining: status == MembershipStatus.active ? 46 : 0,
  startAt: DateTime.utc(2026, 11, 10),
  endAt: DateTime.utc(2027, 2, 8),
);

void main() {
  for (final MapEntry(key: brightness, value: expected) in _colors.entries) {
    final mode = '${brightness.name} mode';
    var loads = 0;

    Future<void> open(WidgetTester tester, List<MembershipStatus> statuses) {
      loads = 0;
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const MembershipPage()),
          GoRoute(
            path: AppRoutes.clientPackages,
            builder: (_, _) => const Scaffold(body: Text('packages page')),
          ),
          GoRoute(
            path: '/checkout/:membershipId',
            name: AppRoutes.clientCheckoutName,
            builder: (_, state) => Scaffold(
              body: Text('checkout ${state.pathParameters['membershipId']}'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      return tester.pumpWidget(
        ProviderScope(
          overrides: [
            packageMembershipsProvider.overrideWith((ref) async {
              loads++;
              return [for (final status in statuses) _membership(status)];
            }),
            paymentHistoryProvider.overrideWith(
              (ref) async => const <PackagePayment>[],
            ),
          ],
          child: MaterialApp.router(
            theme: brightness == Brightness.dark
                ? AppTheme.dark
                : AppTheme.light,
            routerConfig: router,
          ),
        ),
      );
    }

    testWidgets(
      'Given memberships of every status in $mode, then only the active card is featured and its badge is unchanged',
      (tester) async {
        // Narrow and tall, so every card is on screen.
        tester.view.physicalSize = const Size(320, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await open(tester, MembershipStatus.values);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        for (final status in MembershipStatus.values) {
          final card = find.byWidgetPredicate(
            (widget) =>
                widget is MembershipCard && widget.member.status == status,
          );
          final surface = tester.widget<Material>(
            find.descendant(of: card, matching: find.byType(Material)).first,
          );
          final fill = status == MembershipStatus.active
              ? expected.active
              : expected.normal;
          expect(surface.color, fill, reason: status.name);
          expect(
            (surface.shape! as RoundedRectangleBorder).side,
            BorderSide(color: expected.border),
            reason: status.name,
          );
          // Everything written straight on the card stays readable.
          final texts = tester.renderObjectList<RenderParagraph>(
            find.descendant(
              of: card,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is RichText &&
                    widget.text.toPlainText() != 'Active' &&
                    widget.text.toPlainText().length > 1,
              ),
            ),
          );
          expect(texts, isNotEmpty);
          for (final text in texts) {
            expect(
              contrast(text.text.style!.color!, fill),
              greaterThanOrEqualTo(4.5),
              reason: text.text.toPlainText(),
            );
          }
        }

        final badge = find.widgetWithText(StatusChip, 'Active');
        expect(tester.widget<StatusChip>(badge).tone, FitTone.success);
        final tone = fitToneColors(tester.element(badge), FitTone.success);
        expect(tone.foreground, expected.activeText);
        expect(tone.background, expected.activeTint);
        final label = tester.renderObject<RenderParagraph>(find.text('Active'));
        expect(label.text.style!.color, expected.activeText);
        expect(find.text('46 days remaining'), findsOneWidget);
        expect(find.text('This package has ended.'), findsOneWidget);
      },
    );

    testWidgets(
      'Given an active membership in $mode, then refreshing and choosing another package still work',
      (tester) async {
        await open(tester, [MembershipStatus.active, MembershipStatus.expired]);
        await tester.pumpAndSettle();
        expect(loads, 1);
        await tester.tap(find.byTooltip('Refresh membership and payments'));
        await tester.pumpAndSettle();
        expect(loads, 2);
        final choose = find.text('Choose another package');
        await tester.ensureVisible(choose);
        await tester.tap(choose);
        await tester.pumpAndSettle();
        expect(find.text('packages page'), findsOneWidget);
      },
    );

    testWidgets(
      'Given a pending selection in $mode, then its checkout still opens',
      (tester) async {
        await open(tester, [MembershipStatus.pending]);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Open checkout'));
        await tester.tap(find.text('Open checkout'));
        await tester.pumpAndSettle();
        expect(find.text('checkout pending'), findsOneWidget);
      },
    );
  }
}
