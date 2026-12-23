import 'package:fitnep/model/packages/package_models.dart';
import 'package:fitnep/repo/packages/package_repository.dart';
import 'package:fitnep/model/packages/payment_models.dart';
import 'package:fitnep/view/packages/pages/membership_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const package = PackageOption(
  id: 'premium',
  name: 'Premium',
  priceNpr: 5000,
  durationDays: 90,
  durationMonths: 3,
  features: ['Diet Plan, Workout Plan, Weekly Consultation'],
);

Future<void> openMembership(
  WidgetTester tester,
  PackageMembership membership, {
  List<PackagePayment> payments = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        packageMembershipsProvider.overrideWith((ref) async => [membership]),
        paymentHistoryProvider.overrideWith((ref) async => payments),
      ],
      child: const MaterialApp(home: MembershipPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    "Given the Transformation package, when membership shows, then it stays active without an expiry or day count",
    (tester) async {
      final membership = PackageMembership.fromJson({
        'id': 'transformation-1',
        'package': {
          'id': 'transformation',
          'name': 'Transformation Program',
          'price_npr': 51000,
          'duration_months': null,
          'duration_days': null,
          'features': ['Includes the NPR 1,000 doctor consultation fee.'],
        },
        'status': 'active',
        'start_at': '2026-11-21T12:00:00Z',
        'days_remaining': null,
      });
      await openMembership(tester, membership);

      expect(
        find.text('Rs. 51,000 · Until you reach your goal'),
        findsOneWidget,
      );
      expect(find.text('Active until your goal is confirmed'), findsOneWidget);
      expect(find.textContaining('Ends:'), findsNothing);
      expect(find.textContaining('days remaining'), findsNothing);
      expect(find.text('Choose another package'), findsNothing);
    },
  );

  testWidgets(
    "Given a verified scheduled package, when membership shows, then saved terms and dates show",
    (tester) async {
      await openMembership(
        tester,
        PackageMembership(
          id: 'scheduled-1',
          package: package,
          status: MembershipStatus.scheduled,
          daysRemaining: 0,
          startAt: DateTime.utc(2026, 1, 31, 12),
          endAt: DateTime.utc(2026, 4, 30, 12),
        ),
      );

      expect(find.text('Premium'), findsOneWidget);
      expect(find.text('Rs. 5,000 · 3 months'), findsOneWidget);
      expect(
        find.text('Diet Plan, Workout Plan, Weekly Consultation'),
        findsOneWidget,
      );
      expect(find.text('Starts: Jan 31, 2026 5:45\u202fPM'), findsOneWidget);
      expect(find.text('Ends: Apr 30, 2026 5:45\u202fPM'), findsOneWidget);
      expect(find.text('Scheduled'), findsOneWidget);
      expect(find.text('Choose another package'), findsOneWidget);
    },
  );

  testWidgets(
    "Given history with a pending selection and rejected proof, when history shows, then both are visible",
    (tester) async {
      await openMembership(
        tester,
        const PackageMembership(
          id: 'pending-1',
          package: package,
          status: MembershipStatus.pending,
          daysRemaining: 0,
        ),
        payments: [
          PackagePayment(
            id: 'payment-1',
            membershipId: 'pending-1',
            clientName: 'Client A',
            package: package,
            amountNpr: 5000,
            status: PaymentStatus.rejected,
            reference: 'TEST-1',
            qrPayload: 'fitnep-test:TEST-1',
            createdAt: DateTime.utc(2026),
            rejectionReason: 'The screenshot was unreadable.',
          ),
        ],
      );

      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Open checkout'), findsOneWidget);
      expect(find.textContaining('Starts:'), findsNothing);
      expect(find.text('Choose another package'), findsNothing);
      expect(find.text('Payment history'), findsOneWidget);
      expect(find.textContaining('Rejected'), findsOneWidget);
      expect(
        find.textContaining('The screenshot was unreadable.'),
        findsOneWidget,
      );
    },
  );
}
