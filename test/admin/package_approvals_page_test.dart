import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitnep/routes/app_routes.dart';
import 'package:fitnep/routes/route_access_gate.dart';
import 'package:fitnep/shared/theme/app_theme.dart';
import 'package:fitnep/authentication/widgets/hosted_session_gate.dart';
import 'package:fitnep/authentication/providers/hosted_session_ready.dart';
import 'package:fitnep/notifications/models/notification_destination_record.dart';
import 'package:fitnep/notifications/providers/notification_destination_controller.dart';
import 'package:fitnep/packages/models/package_models.dart';
import 'package:fitnep/packages/data/package_repository.dart';
import 'package:fitnep/packages/models/payment_models.dart';
import 'package:fitnep/packages/screens/checkout_page.dart';
import 'package:fitnep/admin/screens/package_approvals_page.dart';
import 'package:fitnep/packages/screens/payment_details_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../support/offline_hosted_session.dart';

const package = PackageOption(
  id: 'basic',
  name: 'Basic',
  priceNpr: 2500,
  durationDays: 30,
  features: ['Nutrition support'],
);
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOor6//DwAFewJ94ITM6gAAAABJRU5ErkJggg==',
);

class _User extends Fake implements User {
  _User(this.uid);

  @override
  final String uid;
}

class _Picker extends Fake implements ImagePicker {
  Uint8List bytes = Uint8List.fromList([1, 2, 3]);
  Future<XFile?>? selection;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async => selection ?? XFile.fromData(bytes, name: 'proof.png');
}

class _Repository extends Fake implements PackageRepository {
  final decision = Completer<void>();
  final submission = Completer<void>();
  PaymentStatus status = PaymentStatus.pending;
  int decisions = 0;
  int submissions = 0;
  bool legacy = false;
  String? rejectionReason;
  final adjustments = <PaymentAdjustment>[];

  PackagePayment get record => PackagePayment(
    id: 'payment-1',
    membershipId: 'membership-1',
    clientName: 'Client A',
    package: package,
    amountNpr: 2500,
    status: status,
    reference: 'TEST-1',
    qrPayload: 'fitnep-test:TEST-1',
    createdAt: DateTime.utc(2026),
    revision: 1,
    reviewedByName: decisions > 0 ? 'Reviewer A' : null,
    rejectionReason: rejectionReason,
  );

  @override
  Future<PackageCheckout?> checkout() async => const PackageCheckout(
    membershipId: 'membership-1',
    package: package,
    amountNpr: 2500,
    reference: 'TEST-1',
    qrPayload: 'fitnep-test:TEST-1',
  );

  @override
  Future<PackagePayment> submitProof({
    required String membershipId,
    required String clientId,
    required String reference,
    required String requestId,
    required Uint8List bytes,
    required String contentType,
  }) async {
    expect(membershipId, 'membership-1');
    expect(clientId, 'u-client');
    expect(reference, 'TEST-1');
    expect(requestId, isNotEmpty);
    expect(bytes, png);
    expect(contentType, 'image/png');
    submissions++;
    await submission.future;
    return record;
  }

  @override
  Future<List<PackagePayment>> reviewQueue(PaymentStatus status) async =>
      this.status == status ? [record] : [];

  @override
  Future<PaymentDetails?> paymentDetails(String id) async =>
      legacy ? null : (payment: record, adjustments: [...adjustments]);

  @override
  Future<void> addAdjustment({
    required String paymentId,
    required String reason,
    required num amountDeltaNpr,
    required String requestId,
  }) async {
    expect(paymentId, 'payment-1');
    expect(requestId, isNotEmpty);
    adjustments.add(
      PaymentAdjustment(
        amountDeltaNpr: amountDeltaNpr,
        reason: reason,
        createdAt: DateTime.utc(2026),
      ),
    );
  }

  @override
  Future<Uint8List> paymentProof(String id) async => png;

  @override
  Future<PackagePayment> reviewPayment(
    PackagePayment payment, {
    String? reason,
  }) async {
    expect(payment.id, 'payment-1');
    expect(payment.revision, 1);
    decisions++;
    await decision.future;
    rejectionReason = reason;
    status = reason == null ? PaymentStatus.verified : PaymentStatus.rejected;
    return record;
  }
}

Future<void> _open(
  WidgetTester tester,
  _Repository repository, {
  FitNepRole role = FitNepRole.admin,
  String initialLocation = '/',
  _Picker? picker,
  Future<String?> Function()? checkSession,
}) async {
  final uid = 'u-${role.name}';
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(path: '/', builder: (_, _) => const PackageApprovalsPage()),
      GoRoute(
        path: AppRoutes.clientCheckout,
        name: AppRoutes.clientCheckoutName,
        builder: (_, state) {
          final checkout = CheckoutPage(
            membershipId: state.pathParameters['membershipId']!,
          );
          return checkSession == null
              ? checkout
              : HostedSessionGate(uid: uid, child: checkout);
        },
      ),
      GoRoute(
        path: AppRoutes.paymentDetails,
        name: AppRoutes.paymentDetailsName,
        builder: (_, state) =>
            PaymentDetailsPage(paymentId: state.pathParameters['id']!),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (checkSession != null) ...[
          offlineHostedSessionOverride,
          hostedSessionReadyProvider.overrideWith((ref, uid) => checkSession()),
        ],
        packageAccountProvider.overrideWith((ref) => Stream.value(_User(uid))),
        packageRepositoryProvider.overrideWithValue(repository),
        notificationDestinationProvider.overrideWith(
          (ref, request) async => NotificationDestinationRecord(
            id: request.referenceId,
            title: 'Legacy receipt',
            description: null,
            fields: const [],
          ),
        ),
        routeSessionProvider.overrideWith(
          (ref) async => (
            uid: uid,
            role: role,
            auditRead: false,
            paymentsVerify: role == FitNepRole.staff,
            plansReview: false,
          ),
        ),
        if (picker != null)
          paymentImagePickerProvider.overrideWithValue(picker),
      ],
      child: MaterialApp.router(
        theme: AppTheme.light,
        routerConfig: router,
        builder: checkSession == null
            ? null
            : (_, child) => HostedSessionObserver(child: child!),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openRecord(WidgetTester tester) async {
  await tester.tap(find.text('Basic'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pump();
}

void main() {
  // Payments are checked by hand. The client only sends a supported image,
  // once, and never gets the button that verifies it.
  testWidgets(
    "Given checkout proof, when it validates and submits, then it submits without typed fields",
    (tester) async {
      final repository = _Repository();
      final picker = _Picker();
      await _open(
        tester,
        repository,
        role: FitNepRole.client,
        initialLocation: '/client/checkout/membership-1',
        picker: picker,
      );
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Test QR · non-payable'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('TEST-1'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Submit proof for review'),
            )
            .onPressed,
        isNull,
      );
      await _tap(tester, 'Choose proof image');
      await tester.pumpAndSettle();
      expect(find.textContaining('Choose a JPEG, PNG or WebP'), findsOneWidget);
      picker.bytes = png;
      await _tap(tester, 'Choose proof image');
      await tester.pumpAndSettle();
      await _tap(tester, 'Submit proof for review');
      await _tap(tester, 'Submit proof for review');
      expect(repository.submissions, 1);
      repository.submission.complete();
      await tester.pumpAndSettle();
      expect(find.text('Payment details'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Verify payment'), findsNothing);
    },
  );

  // Verifying activates the membership, so it stays locked until the proof was
  // shown and checked, and a double tap must not decide twice.
  testWidgets(
    "Given a reviewer checks displayed proof, when they verify it once, then verification runs once",
    (tester) async {
      final repository = _Repository();
      await _open(tester, repository, role: FitNepRole.staff);
      expect(find.textContaining('Client A'), findsOneWidget);
      expect(find.textContaining('TEST-1'), findsOneWidget);
      await _openRecord(tester);
      expect(find.text('Test QR · non-payable'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Verify payment'),
            )
            .onPressed,
        isNull,
      );

      final proof = tester.widget<Image>(find.byType(Image));
      final proofContext = tester.element(find.byType(Image));
      await tester.runAsync(
        () async => precacheImage(proof.image, proofContext),
      );
      await tester.pumpAndSettle();
      await _tap(
        tester,
        'I checked the QR, submitted proof and selected package.',
      );
      await _tap(tester, 'Verify payment');
      await _tap(tester, 'Verify payment');
      expect(repository.decisions, 1);
      repository.decision.complete();
      await tester.pumpAndSettle();
      expect(find.text('Verified'), findsOneWidget);
      expect(find.text('Reviewed by Reviewer A'), findsOneWidget);
      expect(find.text('Log adjustment'), findsNothing);
      GoRouter.of(tester.element(find.byType(PaymentDetailsPage))).pop();
      await tester.pumpAndSettle();
      expect(
        find.text('No payments are awaiting verification.'),
        findsOneWidget,
      );
    },
  );

  // The client has to know what to correct, so a rejection without a reason is
  // never sent.
  testWidgets(
    "Given a reviewer rejects a payment, when they enter a reason, then the saved decision shows",
    (tester) async {
      final repository = _Repository()..decision.complete();
      await _open(tester, repository);
      await _openRecord(tester);
      await _tap(tester, 'Reject payment');
      await tester.pumpAndSettle();
      await _tap(tester, 'Confirm rejection');
      expect(find.text('Enter a reason.'), findsOneWidget);
      expect(repository.decisions, 0);
      await tester.enterText(
        find.byType(TextFormField),
        'Upload a clear screenshot.',
      );
      await _tap(tester, 'Confirm rejection');
      await tester.pumpAndSettle();
      expect(repository.rejectionReason, 'Upload a clear screenshot.');
      expect(find.text('Rejected'), findsOneWidget);
      expect(find.text(repository.rejectionReason!), findsOneWidget);
    },
  );
}
